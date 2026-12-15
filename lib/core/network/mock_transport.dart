import 'dart:convert';

import 'package:dio/dio.dart';

import '../config/api_endpoints.dart';
import '../config/campus_config.dart';
import '../logging/http_diagnostics.dart';
import '../debug/debug_environment.dart';

/// 门户会在 Dio 拦截器运行前登录。先按服务和目标接口选择传输，
/// 只有真实业务才继续执行会话建立、Cookie 和 VPN 准备。
Future<Response<dynamic>> Function(RequestOptions)? debugPortalSender(
  String service,
  RequestOptions request,
) {
  final module = switch (service) {
    'jwxt.wdkb' || 'jwxt.studentWdksapApp' => DebugModule.timetable,
    'jwxt.cjcx' => DebugModule.score,
    'jwxt.kxjas' => DebugModule.freeClassroom,
    'iportal' =>
      request.uri.path == '/cus/jxmh/czjl'
          ? DebugModule.academic
          : DebugModule.studentInfo,
    'icard' => DebugModule.electricity,
    'library' => DebugModule.library,
    'innovation' => DebugModule.innovationCredit,
    'labor' => DebugModule.laborScore,
    _ => throw UnsupportedError('调试环境未登记该门户服务'),
  };
  return module.mocked ? (options) => _send(module, options) : null;
}

/// 公开目录、公告和独立登录的 PU 在各自的 Dio 首个拦截器完成分流。
class DebugCampusInterceptor extends Interceptor {
  const DebugCampusInterceptor([this._module]);
  final DebugModule? _module;

  @override
  void onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final host = options.uri.host;
    final module =
        _module ??
        (host == CampusHosts.library.toLowerCase() ||
                host == "img.hwlsp.cn" ||
                RegExp(r'^img3m[0-9]\.ddimg\.cn$').hasMatch(host)
            ? DebugModule.library
            : host == CampusHosts.bulletin.toLowerCase()
            ? DebugModule.bulletin
            : null);
    if (module == null || !module.mocked) {
      handler.next(options);
      return;
    }
    try {
      handler.resolve(await _send(module, options));
    } on DioException catch (error) {
      handler.reject(error);
    } catch (error, stack) {
      handler.reject(
        DioException(requestOptions: options, error: error, stackTrace: stack),
      );
    }
  }
}

final _bulletin = RegExp(
  r'^/(?:[a-z][a-z0-9]{1,7}(?:/[0-9]+)?\.htm|info/1000/[0-9]+\.htm)?$',
);
final _book = RegExp(
  r'^/meta-local/opac/bibs/[A-Za-z0-9_-]{1,180}/(infos|holdings|cover\.png)$',
);
final _jwxt = RegExp(
  r'^/jwapp/sys/(wdkb|studentWdksapApp|cjcx|kxjas)/(modules/\w+|WdksapController)/\w+\.do$',
);
const _search = '/meta-local/opac/search/';

bool _supported(DebugModule module, Uri uri) {
  final path = uri.path;
  final host = uri.host;
  return switch (module) {
    DebugModule.pu =>
      host == 'apis.pocketuni.net' &&
          const {
            '/apis/credit/index',
            '/apis/credit/activityList',
            '/apis/credit/apply',
            '/apis/credit/applyList',
            '/apis/activity/myList',
            '/apis/activity/info',
          }.contains(path),
    DebugModule.bulletin =>
      host == CampusHosts.bulletin.toLowerCase() && _bulletin.hasMatch(path),
    DebugModule.library =>
      host == CampusHosts.library.toLowerCase() &&
          (path == _search ||
              path == '${_search}extend3' ||
              path == '/meta-local/opac/users/loans' ||
              _book.hasMatch(path)),
    DebugModule.studentInfo || DebugModule.academic =>
      host == CampusHosts.iportal.toLowerCase() &&
          const {
            '/getLoginUserAndGuest',
            '/execTemplateMethod',
            '/cus/jxmh/czjl',
          }.contains(path),
    DebugModule.laborScore =>
      host == CampusHosts.labor.toLowerCase() &&
          const {
            '/ResultManage/StudentResult',
            '/ResultManage/ZYLDScoreHZ/Index4DefaultGrades',
            '/Activity/StudentJiFen/Index',
          }.contains(path),
    DebugModule.innovationCredit =>
      host == CampusHosts.cxxf.toLowerCase() &&
          (path == '/XueFen/SummaryQuery/Index' ||
              path == '/XueFen/Summary/Index'),
    DebugModule.electricity =>
      host == CampusHosts.icard.toLowerCase() &&
          path == '/charge/feeitem/getThirdData',
    DebugModule.timetable || DebugModule.score || DebugModule.freeClassroom =>
      host == CampusHosts.jwxt.toLowerCase() && _jwxt.hasMatch(path),
    _ => false,
  };
}

Map<String, dynamic> _query(Uri uri) {
  final query = uri.queryParameters;
  return {
    if (uri.path.endsWith('/users/loans'))
      for (final key in ['page', 'pageSize'])
        if (int.tryParse(query[key] ?? '') case final int n) key: n,
    if (uri.path.endsWith('/extend3')) 'coversOnly': 'true',
    if (uri.path == '/Activity/StudentJiFen/Index' &&
        const {'生活', '服务'}.contains(query['pc']))
      'pc': query['pc'],
  };
}

/// 只传模拟查询所需的选择值。原始正文可能含学号、检索词或房间号。
Map<String, dynamic> _body(DebugModule module, RequestOptions request) {
  if (module == DebugModule.pu) {
    final data = request.data as Map;
    return {
      for (final key in ['id', 'page', 'limit', 'type'])
        if (data[key] is int) key: data[key],
      if (data['ids'] case final List ids) 'ids': ids.whereType<int>().toList(),
    };
  }
  if (module != DebugModule.electricity &&
      module != DebugModule.timetable &&
      module != DebugModule.freeClassroom) {
    return {};
  }
  final fields = Uri.splitQueryString(request.data as String);
  if (module == DebugModule.electricity) {
    return {
      'level': fields['level'],
      if (RegExp(r'^debug-room-[0-9]+$').hasMatch(fields['room_id'] ?? ''))
        'room_id': fields['room_id'],
    };
  }
  final term = RegExp(r'^\d{4}-\d{4}-[1-3]$');
  final date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  final result = <String, dynamic>{
    for (final entry in {
      'XNXQDM': term,
      'XN': RegExp(r'^\d{4}-\d{4}$'),
      'XQ': RegExp(r'^[1-7]$'),
      'RQ': date,
      'KSRQ': date,
      'JSRQ': date,
    }.entries)
      if (entry.value.hasMatch(fields[entry.key] ?? ''))
        entry.key: fields[entry.key],
  };
  if (fields['requestParamStr'] case final String raw) {
    final code = jsonDecode(raw)['XNXQDM'] as String;
    if (term.hasMatch(code)) {
      result['requestParamStr'] = jsonEncode({'XNXQDM': code});
    }
  }
  if (request.uri.path.endsWith('/cxjsqk.do')) {
    final rows = jsonDecode(fields['querySetting']!) as List;
    result['querySetting'] = jsonEncode([
      for (final row in rows)
        if (row['name'] == 'JXLDM' &&
            RegExp(r'^debug-\d+$').hasMatch(row['value'] as String))
          {'name': 'JXLDM', 'value': row['value']},
    ]);
  }
  return result;
}

/// 只替换传输目标和允许外发的参数，沿用调用方的状态校验、超时和取消策略。
RequestOptions _debugRequest(
  RequestOptions original,
  String path,
  Map<String, dynamic> query, {
  Map<String, dynamic>? data,
}) {
  final host = original.uri.host;
  final post = original.method == 'POST';
  final request = RequestOptions(
    baseUrl: DebugEnvironment.origin,
    extra: httpDiagnosticTarget(host, path),
    path: '/$host$path',
    method: original.method,
    queryParameters: query,
    data: post ? data ?? const <String, dynamic>{} : null,
    contentType: post ? Headers.jsonContentType : null,
    responseType: original.responseType,
    cancelToken: original.cancelToken,
    connectTimeout: original.connectTimeout,
    sendTimeout: original.sendTimeout,
    receiveTimeout: original.receiveTimeout,
    followRedirects: false,
    maxRedirects: 0,
    validateStatus: original.validateStatus,
    receiveDataWhenStatusError: original.receiveDataWhenStatusError,
  );
  original.cancelToken?.requestOptions = request;
  return request;
}

Future<Response<dynamic>> _send(
  DebugModule module,
  RequestOptions original,
) async {
  DebugEnvironment.requireReady();
  final uri = original.uri;
  if (!_supported(module, uri)) throw UnsupportedError('未登记的调试接口');
  final request = _debugRequest(
    original,
    uri.path,
    _query(uri),
    data: original.method == 'POST' ? _body(module, original) : null,
  );
  final response = await DebugEnvironment.server.business(request);
  if (uri.path == _search) {
    response.data = _filterLibrarySearch(
      response.data as String,
      original.data,
    );
  }
  // 解析器依据原始 URI 校验借阅响应、解析公告相对地址。
  response.requestOptions = original;
  return response;
}

/// 检索词仅在本机用于筛选调试服务的公开书目，分页结果仍由馆藏解析器读取。
String _filterLibrarySearch(String raw, Object? originalData) {
  final response = jsonDecode(raw);
  if (response
      case {
        'code': 0,
        'data': {'dataList': final List rows, 'total': final int total},
      }
      when total == rows.length) {
    final request = originalData as Map;
    final query = (request['queryFieldList'] as List).single as Map;
    final fields = switch (query['field']) {
      'all' => ['title', 'author', 'isbn', 'callno'],
      'titles' => ['title'],
      'authors' => ['author'],
      'isbns' => ['isbn'],
      _ => throw const FormatException('不支持的图书馆检索字段'),
    };
    String normalize(String value) =>
        value.trim().toLowerCase().replaceAll('-', '');
    final keyword = normalize((query['values'] as List).single as String);
    final results = rows
        .where(
          (row) => fields.any((key) {
            final value = row[key];
            return value != null &&
                normalize(value.toString()).contains(keyword);
          }),
        )
        .toList();
    final page = request['page'] as int;
    final size = request['pageSize'] as int;
    response['data']['dataList'] = results
        .skip((page - 1) * size)
        .take(size)
        .toList();
    response['data']['total'] = results.length;
    return jsonEncode(response);
  }
  // 错误响应交给原解析器处理，不能把失败当成检索结果为空。
  return raw;
}

const _check = '$kUpdateEndpoint/check';
const _revoked = '$kUpdateEndpoint/debug/status';
final _statusPath = RegExp(
  '^${RegExp.escape(Uri.parse(kUpdateEndpoint).path)}/[A-Za-z0-9_-]{1,128}/status\$',
);

/// 调用方已核实自有服务原点。仅对明确选用真实来源的接口返回 false。
/// 调试请求重新构造，原身份头、查询、分享口令和课表正文不进入网络或诊断。
bool handleDebugOwnedRequest(
  RequestOptions original,
  RequestInterceptorHandler handler,
) {
  final uri = original.uri;
  final canonical = '${uri.origin}${uri.path}';
  final module = switch ((original.method, canonical)) {
    ('GET', kAnnouncementEndpoint) => DebugModule.announcement,
    ('GET', kContributorsEndpoint) => DebugModule.contributors,
    ('GET', _) when canonical.startsWith('$kContributorsEndpoint/avatars/') =>
      DebugModule.contributors,
    ('GET', kWeatherEndpoint) => DebugModule.weather,
    ('GET', _check) => DebugModule.updates,
    ('GET', _) when _statusPath.hasMatch(uri.path) => DebugModule.updates,
    ('POST', kTimetableWakeupEndpoint || kTimetableWakeupImportEndpoint) =>
      DebugModule.timetableShare,
    _ => null,
  };
  if (module != null && !module.mocked) return false;

  // 调试贡献者仅有昵称，没有头像接口。未登记的请求不允许转发或回到生产。
  final unsupported =
      module == null ||
      (module == DebugModule.contributors &&
          canonical != kContributorsEndpoint);
  if (unsupported ||
      !DebugEnvironment.configured ||
      DebugEnvironment.startupError != null) {
    handler.reject(
      DioException(
        requestOptions: RequestOptions(),
        error: StateError(
          DebugEnvironment.startupError ??
              (unsupported ? '调试环境未开放此接口' : '调试域名尚未配置'),
        ),
      ),
    );
    return true;
  }

  // 真实修订标识不发往调试服务。
  final endpoint = module == DebugModule.updates && canonical != _check
      ? _revoked
      : canonical;
  handler.next(
    _debugRequest(original, Uri.parse(endpoint).path, {
      if (endpoint == kWeatherEndpoint) 'campus': 'nuist',
      if (endpoint == _check) 'abi': 'arm64-v8a',
    }),
  );
  return true;
}
