import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/auth/portal_http.dart' show portalLog;
import '../../core/auth/portal_session.dart';
import '../../core/auth/safe_message.dart';
import '../../core/auth/service_auth_spec.dart';
import '../../core/auth/session_executor.dart';
import '../../core/config/campus_config.dart';
import '../../core/logging/diagnostic_error.dart';
import 'score_models.dart';

/// 教务 EMAP「学生成绩」应用（cjcx）的接口。
///
/// 应用会话及失效后的单次重登由统一鉴权执行器维护。
class ScoreApi {
  ScoreApi._();

  static final _base = 'https://${CampusHosts.jwxt}';
  static final Uri _indexUrl = Uri.parse(
    '$_base/jwapp/sys/cjcx/*default/index.do?EMAP_LANG=zh',
  );
  static final Uri _queryUrl = Uri.parse(
    '$_base/jwapp/sys/cjcx/modules/cjcx/xscjcx.do',
  );
  static final Uri _fitnessQueryUrl = Uri.parse(
    '$_base/jwapp/sys/cjcx/modules/tccj/cxxstcpccj.do',
  );

  static final _spec = JwxtAppSpec(
    appId: 'cjcx',
    indexUrl: _indexUrl.toString(),
    refererUrl: _indexUrl.toString(),
  );

  /// 测试时替换统一鉴权执行器。
  @visibleForTesting
  static SessionExecutor? debugExecutor;

  /// 查询有效的课程成绩。
  static Future<ScoreReport> fetch() async {
    final result = await _queryRows(
      _queryUrl,
      endpoint: 'score.query',
      sectionName: 'xscjcx',
      allowAlternateSection: true,
      body: {
        'querySetting': jsonEncode([
          {
            'name': 'SFYX',
            'caption': '是否有效',
            'builder': 'm_value_equal',
            'linkOpt': 'AND',
            'value': '1',
          },
        ]),
        '*json': '1',
        '*order': '-XNXQDM,-KCH,-KXH',
        'pageSize': '1000',
        'pageNumber': '1',
      },
    );
    return ScoreReport(
      records: result.rows
          .whereType<Map<String, dynamic>>()
          .map(ScoreRecord.fromRow)
          .toList(),
      fetchedAt: DateTime.now(),
    );
  }

  /// 查询当前账号的全部体测批次总分。
  static Future<List<FitnessScoreBatch>> fetchFitnessScores() async {
    const endpoint = 'score.fitness';
    final rows = <Map<String, dynamic>>[];
    var received = 0;
    int? expectedTotal;
    for (var page = 1; ; page++) {
      final result = await _queryRows(
        _fitnessQueryUrl,
        endpoint: endpoint,
        sectionName: 'cxxstcpccj',
        body: {
          'querySetting': '[]',
          '*json': '1',
          'pageSize': '5000',
          'pageNumber': '$page',
        },
      );
      rows.addAll(result.rows.whereType<Map<String, dynamic>>());
      received += result.rows.length;
      final rawTotalSize = result.totalSize;
      final totalSize = int.tryParse('${rawTotalSize ?? ''}');
      if (rawTotalSize != null && (totalSize == null || totalSize < 0)) {
        throw const DiagnosticException(
          '教务体测成绩总条数无效',
          code: 'response_total_invalid',
          stage: 'response.validate',
          context: {'endpoint': endpoint, 'service': 'jwxt'},
        );
      }
      // 没有总条数的首屏按单页处理，后续页没有总条数时沿用首屏的值。
      expectedTotal ??= totalSize;
      if (expectedTotal == null || received >= expectedTotal) break;
      if (result.rows.isEmpty) {
        throw const DiagnosticException(
          '教务体测成绩分页不完整',
          code: 'response_rows_incomplete',
          stage: 'response.validate',
          context: {'endpoint': endpoint, 'service': 'jwxt'},
        );
      }
    }
    return FitnessScoreBatch.fromRows(rows);
  }

  static Future<({List<dynamic> rows, Object? totalSize})> _queryRows(
    Uri url, {
    required String endpoint,
    required String sectionName,
    required Map<String, String> body,
    bool allowAlternateSection = false,
  }) async {
    final encoded = body.entries
        .map((entry) => '${entry.key}=${Uri.encodeComponent(entry.value)}')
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
          idempotent: true,
        );
    requireServiceSuccess(response, endpoint: endpoint, service: 'jwxt');
    final raw = response.data;
    final context = {'endpoint': endpoint, 'service': 'jwxt'};

    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map<String, dynamic>) {
        throw DiagnosticException(
          '教务成绩响应不是对象',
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
            '教务成绩接口返回错误：',
            decoded['msg'],
            fallback: '教务成绩接口返回错误，请稍后重试',
          ),
          code: 'service_rejected',
          stage: 'response.validate',
          context: {...context, 'response_code': code},
        );
      }
      final datas = decoded['datas'];
      final section = datas is Map<String, dynamic>
          ? datas[sectionName] ??
                (allowAlternateSection ? _findRowsSection(datas) : null)
          : null;
      if (section is! Map<String, dynamic> || section['rows'] is! List) {
        throw DiagnosticException(
          '教务成绩响应缺少成绩列表',
          code: 'response_rows_missing',
          stage: 'response.validate',
          context: context,
        );
      }
      return (rows: section['rows'] as List, totalSize: section['totalSize']);
    } on FormatException catch (error, stackTrace) {
      throw DiagnosticException(
        '教务成绩响应不是有效 JSON',
        code: 'response_invalid_json',
        stage: 'response.decode',
        cause: error,
        causeStackTrace: stackTrace,
        context: context,
      );
    }
  }

  /// EMAP 一般把结果放在 `datas.xscjcx.rows`，部分版本会给模块名加
  /// 前缀。找不到固定键时，退化为寻找第一个带 rows 的数据段。
  static Map<String, dynamic>? _findRowsSection(Map<String, dynamic> datas) {
    for (final value in datas.values) {
      if (value is Map<String, dynamic> && value['rows'] is List) {
        return value;
      }
    }
    return null;
  }
}
