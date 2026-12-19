import 'package:dio/dio.dart';

import '../config/api_endpoints.dart';
import '../debug/debug_environment.dart';
import 'mock_transport.dart';
import '../logging/app_log.dart';
import '../logging/http_diagnostics.dart';
import 'client_metadata.dart';
import 'shared_http_pool.dart';

final _ownedOrigin = Uri.parse(kApiBase);

/// 判断初始请求是否指向自有服务的 HTTPS 原点。
bool isOwnedApiUri(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == _ownedOrigin.host &&
    uri.port == _ownedOrigin.port &&
    uri.userInfo.isEmpty;

/// 当前网络出口是否提供 WakeUp 示例口令。
bool get providesWakeupExample =>
    DebugModule.timetableShare.mocked &&
    DebugEnvironment.configured &&
    DebugEnvironment.startupError == null;

/// 创建自有服务专用客户端，不复用门户会话。
///
/// 各业务保留独立的 [Dio]、超时、拦截器与诊断边界，底层通过 [CoreHttpPools.ownedApi]
/// 共享传输连接池；调用者仍需关闭所创建的客户端（关闭仅解绑自身句柄，不影响其他业务）。
/// 统一追加元数据，不清理调用方的其他请求头。初始请求只允许访问自有服务。
/// 模拟模式在加载元数据与采集请求正文前接管。
Dio createOwnedApiDio({
  BaseOptions? options,
  Future<ClientMetadata> Function()? metadataProvider,
}) {
  final dio = Dio(
    options ??
        BaseOptions(
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
        ),
  )..httpClientAdapter = CoreHttpPools.ownedApi.acquire();
  final load = metadataProvider ?? ClientMetadataProvider.instance.get;
  final log = AppLog.logger('community.network');
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) async {
        if (!isOwnedApiUri(request.uri)) {
          handler.reject(
            DioException(
              requestOptions: DebugEnvironment.enabled
                  ? RequestOptions()
                  : request,
              type: DioExceptionType.unknown,
              error: StateError('自有服务客户端不允许访问此地址'),
            ),
          );
          return;
        }
        if (DebugEnvironment.enabled &&
            handleDebugOwnedRequest(request, handler)) {
          return;
        }
        try {
          request.headers.addAll((await load()).headers);
        } catch (error, stackTrace) {
          // 平台元数据不可用时仍标明新协议，让公告接口采用无版本限制的安全结果。
          request.headers.addAll(const ClientMetadata().headers);
          log.warning(
            'metadata.unavailable',
            fields: {'secret_context': true, 'stage': 'metadata.load'},
            error: error,
            stackTrace: stackTrace,
          );
        }
        handler.next(request);
      },
    ),
  );
  installHttpDiagnostics(dio);
  return dio;
}
