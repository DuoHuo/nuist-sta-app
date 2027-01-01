import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/auth/portal_exceptions.dart';
import '../../core/auth/portal_http.dart' show portalLog;
import '../../core/auth/portal_session.dart';
import '../../core/auth/safe_message.dart';
import '../../core/auth/service_auth_spec.dart';
import '../../core/auth/session_executor.dart';
import '../../core/config/campus_config.dart';
import '../../core/logging/app_log.dart';
import '../../core/logging/diagnostic_error.dart';
import 'academic_monitor_models.dart';

/// 教务 EMAP「学业监测统计 / 个人学业监测报告」接口（应用 `xyjctjapp`）。
///
/// 核心数据接口位于 `byshapp` 路径下，异步重算位于 `xyjctjapp/dzrefresh/` 与
/// `jwpubapp/api/zxjd/` 下。
class AcademicMonitorApi {
  AcademicMonitorApi._();

  static final _log = AppLog.logger('academic_monitor.api');
  static final _base = 'https://${CampusHosts.jwxt}';

  static final Uri _indexUrl = Uri.parse(
    '$_base/jwapp/sys/xyjctjapp/*default/index.do?EMAP_LANG=zh',
  );
  static final _refererUrl = '$_base/jwapp/sys/xyjctjapp/*default/index.do?';

  static final Uri _studentInfoUrl = Uri.parse(
    '$_base/jwapp/sys/byshapp/api/grbg/queryXsjbxx.do',
  );
  static final Uri _performanceUrl = Uri.parse(
    '$_base/jwapp/sys/byshapp/api/grbg/queryXyzhbx.do',
  );
  static final Uri _termCreditsUrl = Uri.parse(
    '$_base/jwapp/sys/byshapp/modules/grbg/cxxsxqxf.do',
  );
  static final Uri _executeRefreshUrl = Uri.parse(
    '$_base/jwapp/sys/xyjctjapp/dzrefresh/execute.do',
  );
  static final Uri _queryProcessUrl = Uri.parse(
    '$_base/jwapp/sys/jwpubapp/api/zxjd/queryProcess.do',
  );

  /// 已确认角色时在应用建会话阶段设置；默认与其余教务小程序保持一致不写死。
  @visibleForTesting
  static String? rolePreCallRoleId;

  static JwxtAppSpec get _spec => JwxtAppSpec(
    appId: 'xyjctjapp',
    indexUrl: _indexUrl.toString(),
    refererUrl: _refererUrl,
    roleId: rolePreCallRoleId,
  );

  /// 测试时替换统一鉴权执行器。
  @visibleForTesting
  static SessionExecutor? debugExecutor;

  /// 测试时调整轮询间隔，避免单测等待真实秒数。
  @visibleForTesting
  static Duration pollInterval = const Duration(seconds: 1);

  /// 测试时限制最大轮询次数。
  @visibleForTesting
  static int maxPollAttempts = 40;

  /// 直接拉取最新已计算的学业监测报告（快路径，不触发后台重算）。
  static Future<AcademicMonitorReport> fetch({String? programCode}) async {
    final info = await _fetchStudentInfo();
    final program = _selectProgram(info.programs, programCode);
    final results = await Future.wait([
      _fetchPerformance(program.code),
      _fetchTermCreditsSafely(program.code),
    ]);
    final xyzhbx = results[0] as Map<String, dynamic>;
    final termCredits = results[1] as List<MonitorTermCredit>;
    try {
      return AcademicMonitorReport.fromApi(
        program: program,
        programs: info.programs,
        expectedGraduationDate: info.expectedGraduationDate,
        xyzhbx: xyzhbx,
        termCredits: termCredits,
      );
    } on FormatException catch (error, stackTrace) {
      throw DiagnosticException(
        '学业监测响应结构不符合预期',
        code: 'response_schema_mismatch',
        stage: 'response.validate',
        cause: error,
        causeStackTrace: stackTrace,
        context: const {'endpoint': 'monitor.performance', 'service': 'jwxt'},
      );
    }
  }

  /// 触发教务后台重算任务，轮询完成后重新拉取学业监测报告。
  static Future<AcademicMonitorReport> recalculateAndFetch({
    String? programCode,
    void Function(String statusText)? onProgress,
  }) async {
    onProgress?.call('正在提交重算任务…');
    final taskKey = await _startRecalculate();
    onProgress?.call('正在等待教务系统计算…');
    await _waitForProcess(taskKey, onProgress: onProgress);
    onProgress?.call('正在获取最新报告…');
    return fetch(programCode: programCode);
  }

  static Future<
    ({List<MonitorProgram> programs, String? expectedGraduationDate})
  >
  _fetchStudentInfo() async {
    final decoded = await _postJson(
      _studentInfoUrl,
      endpoint: 'monitor.student_info',
    );
    final datas = decoded['datas'];
    final section = datas is Map<String, dynamic> ? datas['queryXsjbxx'] : null;
    if (section is! Map<String, dynamic>) {
      throw const DiagnosticException(
        '学业监测基本信息响应缺少数据',
        code: 'response_section_missing',
        stage: 'response.validate',
        context: {'endpoint': 'monitor.student_info', 'service': 'jwxt'},
      );
    }
    final jbxx = section['jbxx'];
    final expectedGraduationDate = jbxx is Map
        ? jbxx['YJBYRQ']?.toString().trim()
        : null;
    final rawPrograms = section['faArr'];
    final programs = rawPrograms is List
        ? rawPrograms
              .whereType<Map>()
              .map(
                (item) =>
                    MonitorProgram.fromRow(Map<String, dynamic>.from(item)),
              )
              .where((item) => item.code.isNotEmpty)
              .toList(growable: false)
        : const <MonitorProgram>[];
    if (programs.isEmpty) {
      throw const DiagnosticException(
        '未查询到有效的培养方案信息',
        code: 'monitor_program_empty',
        stage: 'response.validate',
        context: {'endpoint': 'monitor.student_info', 'service': 'jwxt'},
      );
    }
    return (
      programs: programs,
      expectedGraduationDate:
          expectedGraduationDate == null || expectedGraduationDate.isEmpty
          ? null
          : expectedGraduationDate,
    );
  }

  static MonitorProgram _selectProgram(
    List<MonitorProgram> programs,
    String? requestedCode,
  ) {
    if (requestedCode != null && requestedCode.isNotEmpty) {
      for (final program in programs) {
        if (program.code == requestedCode) return program;
      }
    }
    for (final program in programs) {
      if (program.isMajor) return program;
    }
    return programs.first;
  }

  static Future<Map<String, dynamic>> _fetchPerformance(
    String programCode,
  ) async {
    final decoded = await _postJson(
      _performanceUrl,
      endpoint: 'monitor.performance',
      body: {'PYFADM': programCode, 'SCLX': '04'},
    );
    final datas = decoded['datas'];
    final section = datas is Map<String, dynamic> ? datas['queryXyzhbx'] : null;
    if (section is! Map<String, dynamic> || section['fanbx'] is! Map) {
      throw const DiagnosticException(
        '学业监测报告响应缺少方案树数据',
        code: 'response_section_missing',
        stage: 'response.validate',
        context: {'endpoint': 'monitor.performance', 'service': 'jwxt'},
      );
    }
    return section;
  }

  static Future<List<MonitorTermCredit>> _fetchTermCreditsSafely(
    String programCode,
  ) async {
    try {
      final decoded = await _postJson(
        _termCreditsUrl,
        endpoint: 'monitor.term_credits',
        body: {'PYFADM': programCode},
      );
      final datas = decoded['datas'];
      final section = datas is Map<String, dynamic> ? datas['cxxsxqxf'] : null;
      final rows = section is Map<String, dynamic> ? section['rows'] : null;
      if (rows is! List) return const [];
      return rows
          .whereType<Map>()
          .map(
            (item) =>
                MonitorTermCredit.fromRow(Map<String, dynamic>.from(item)),
          )
          .toList(growable: false);
    } on PortalCredentialError {
      rethrow;
    } catch (error, stackTrace) {
      // 分学期汇总为辅助信息，偶发异常不阻断主报告展示。
      _log.warning(
        'monitor.term_credits_degraded',
        error: error,
        stackTrace: stackTrace,
      );
      return const [];
    }
  }

  static Future<String> _startRecalculate() async {
    final decoded = await _postJson(
      _executeRefreshUrl,
      endpoint: 'monitor.execute',
      idempotent: false,
    );
    final datas = decoded['datas'];
    final taskKey = datas is Map<String, dynamic>
        ? datas['execute']?.toString().trim() ?? ''
        : '';
    if (taskKey.isEmpty) {
      throw const DiagnosticException(
        '教务重算任务未返回进度标识',
        code: 'monitor_execute_key_missing',
        stage: 'response.validate',
        context: {'endpoint': 'monitor.execute', 'service': 'jwxt'},
      );
    }
    return taskKey;
  }

  static Future<void> _waitForProcess(
    String taskKey, {
    void Function(String statusText)? onProgress,
  }) async {
    for (var attempt = 0; attempt < maxPollAttempts; attempt++) {
      final decoded = await _postJson(
        _queryProcessUrl,
        endpoint: 'monitor.process',
        body: {'ZXJDKEY': taskKey},
      );
      final data = decoded['data'];
      if (data is! Map<String, dynamic>) {
        throw const DiagnosticException(
          '教务重算进度响应缺少数据',
          code: 'response_section_missing',
          stage: 'response.validate',
          context: {'endpoint': 'monitor.process', 'service': 'jwxt'},
        );
      }
      final flag = '${data['ZXBZ'] ?? ''}'.trim();
      final total = int.tryParse('${data['ZS'] ?? ''}');
      final done = int.tryParse('${data['YWCS'] ?? ''}');
      if (flag == '0' || (total != null && total > 0 && done == total)) {
        return;
      }
      if (total != null && total > 0 && done != null) {
        onProgress?.call('正在计算学业数据（$done/$total）…');
      }
      if (pollInterval > Duration.zero) {
        await Future<void>.delayed(pollInterval);
      }
    }
    throw const DiagnosticException(
      '教务重算耗时较长，请稍后下拉刷新查看',
      code: 'monitor_process_timeout',
      stage: 'response.poll',
      context: {'endpoint': 'monitor.process', 'service': 'jwxt'},
    );
  }

  static Future<Map<String, dynamic>> _postJson(
    Uri url, {
    required String endpoint,
    Map<String, String> body = const {},
    bool idempotent = true,
  }) async {
    final encoded = body.isEmpty
        ? null
        : body.entries
              .map(
                (entry) => '${entry.key}=${Uri.encodeComponent(entry.value)}',
              )
              .join('&');
    final response = await (debugExecutor ?? PortalSession.instance.executor)
        .execute(
          _spec,
          () => RequestOptions(
            path: url.toString(),
            method: 'POST',
            data: encoded,
            contentType: 'application/x-www-form-urlencoded; charset=UTF-8',
            responseType: ResponseType.plain,
            headers: {
              'Accept': 'application/json, text/javascript, */*; q=0.01',
              'X-Requested-With': 'XMLHttpRequest',
              'Origin': _base,
            },
          ),
          idempotent: idempotent,
        );
    requireServiceSuccess(response, endpoint: endpoint, service: 'jwxt');
    final raw = response.data;
    final context = {'endpoint': endpoint, 'service': 'jwxt'};

    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map<String, dynamic>) {
        throw DiagnosticException(
          '学业监测响应不是对象',
          code: 'response_schema_mismatch',
          stage: 'response.validate',
          context: context,
        );
      }
      final code = '${decoded['code'] ?? ''}';
      if (code.isNotEmpty && code != '0') {
        portalLog(
          'response.rejected',
          fields: {'service': 'jwxt', 'response_code': code},
        );
        throw DiagnosticException(
          prefixedServerMessage(
            '学业监测接口返回错误：',
            decoded['msg'],
            fallback: '学业监测接口返回错误，请稍后重试',
          ),
          code: 'service_rejected',
          stage: 'response.validate',
          context: {...context, 'response_code': code},
        );
      }
      return decoded;
    } on FormatException catch (error, stackTrace) {
      throw DiagnosticException(
        '学业监测响应不是有效 JSON',
        code: 'response_invalid_json',
        stage: 'response.decode',
        cause: error,
        causeStackTrace: stackTrace,
        context: context,
      );
    }
  }
}
