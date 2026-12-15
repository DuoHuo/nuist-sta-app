import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/campus_config.dart';
import '../logging/http_diagnostics.dart';
import 'debug_settings.dart';

/// 读取快照时同时持有服务端给出的强 ETag，保存时使用原版本。
typedef DebugSnapshot = ({DebugSettings settings, String etag});

/// 与真实业务客户端完全分离。仅连接固定 HTTPS 源，并禁止跟随重定向。
class DebugServerClient {
  DebugServerClient() : this._(debugServerOrigin);

  DebugServerClient._(this.origin, [HttpClientAdapter? adapter])
    : _dio = Dio(
        BaseOptions(
          baseUrl: origin,
          connectTimeout: const Duration(seconds: 5),
          sendTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 8),
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: (status) => status != null,
        ),
      ) {
    if (!kDebugMode) throw UnsupportedError('此构建没有调试服务');
    if (!isDebugOrigin(origin)) throw const FormatException('未配置有效的调试域名');
    if (adapter != null) _dio.httpClientAdapter = adapter;
    installHttpDiagnostics(_dio);
  }

  /// 测试复用正式协议，只替换传输层。
  @visibleForTesting
  factory DebugServerClient.forTesting(HttpClientAdapter adapter) =>
      DebugServerClient._('https://debug.test', adapter);

  final String origin;
  final Dio _dio;
  String? _authorization;
  final _loggedIn = ValueNotifier<bool>(false);

  /// 专用管理权限只在当前引擎中有效。所有业务读取均不携带管理凭据。
  ValueListenable<bool> get loggedIn => _loggedIn;

  /// 校验独立调试账号。仅向固定的管理接口发送 HTTP Basic 请求头。
  Future<void> login(String user, String password) async {
    if (user.isEmpty ||
        password.isEmpty ||
        user.contains(':') ||
        !RegExp(r'^[ -~]+$').hasMatch(user) ||
        !RegExp(r'^[ -~]+$').hasMatch(password)) {
      throw const FormatException('请填写有效的独立调试账号和密码');
    }
    final value = 'Basic ${base64Encode(ascii.encode('$user:$password'))}';
    final response = await _admin('GET', '/catalog', authorization: value);
    if (response.statusCode != 200 ||
        response.data is! Map ||
        (response.data as Map)['systems'] is! List) {
      throw StateError('未能验证调试管理员身份');
    }
    _authorization = value;
    _loggedIn.value = true;
  }

  /// 立即停止后续管理操作。
  void logout() {
    _authorization = null;
    _loggedIn.value = false;
  }

  Future<Response<Object?>> _admin(
    String method,
    String path, {
    String? authorization,
    String? etag,
    Object? data,
  }) async {
    final auth = authorization ?? _authorization;
    if (auth == null) throw StateError('请先登录调试管理员');
    final Response<Object?> response;
    try {
      response = await _dio.request<Object?>(
        '$_api$path',
        data: data,
        options: Options(
          method: method,
          headers: {'Authorization': auth, 'If-Match': ?etag},
        ),
      );
    } on DioException {
      // 管理请求使用独立客户端，错误不得带出凭据或请求详情。
      throw StateError('调试管理请求失败，请检查网络和服务状态');
    }
    if (response.statusCode == 401) {
      if (_authorization == auth) logout();
      throw StateError('调试账号或密码无效，请重新登录');
    }
    if (response.statusCode == 503) throw StateError('调试管理服务尚未就绪');
    return response;
  }

  static const _api = '/debug/v1';

  DebugSnapshot _snapshot(Response<Object?> response, {bool session = false}) {
    if (response.statusCode == 412) {
      throw StateError('服务端已更新，请重新读取后再编辑');
    }
    final tag = response.headers.value('etag');
    if (response.statusCode != 200 ||
        tag == null ||
        !RegExp(r'^"[^"]+"$').hasMatch(tag)) {
      throw const FormatException('服务没有返回带版本的调试配置');
    }
    const initial = DebugSettings(mode: DebugMode.server);
    final data = response.data;
    if (!session) return (settings: initial.withState(data), etag: tag);
    if (data case {'settings': final state, 'studentId': final id}) {
      final settings = initial.withState(state);
      if (id == (settings.bound ? debugStudentId : null)) {
        return (settings: settings, etag: tag);
      }
    }
    throw const FormatException('模拟会话与绑定状态不一致');
  }

  /// 认证子系统只返回合成账号及本次启动使用的场景快照。
  Future<DebugSnapshot> session() async => _snapshot(
    await _dio.get<Object?>(
      '/${CampusHosts.authserver.toLowerCase()}/authserver/session',
      options: Options(
        extra: httpDiagnosticTarget(
          CampusHosts.authserver,
          '/authserver/session',
        ),
      ),
    ),
    session: true,
  );

  /// 读取完整配置。不会自动修改正在运行的环境。
  Future<DebugSnapshot> read() async =>
      _snapshot(await _dio.get<Object?>('$_api/state'));

  /// 提交基于原快照的完整编辑，拒绝覆盖其他控制台的修改。
  Future<DebugSnapshot> write(DebugSettings next, String etag) async {
    if (!next.anyServer) {
      throw StateError('真实环境不允许写入调试服务');
    }
    return _snapshot(
      await _admin('PUT', '/state', data: next.toState(), etag: etag),
    );
  }

  /// 调试模块共用独立的 Dio，业务请求不继承管理员身份。
  Future<Response<dynamic>> business(RequestOptions request) {
    if (request.uri.origin != origin) throw StateError('调试服务原点不匹配');
    return _dio.fetch<dynamic>(request);
  }

  void close() {
    logout();
    _dio.close(force: true);
    _loggedIn.dispose();
  }
}
