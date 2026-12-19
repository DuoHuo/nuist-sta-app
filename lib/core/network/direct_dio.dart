import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'mock_transport.dart';
import '../debug/debug_environment.dart';
import '../logging/http_diagnostics.dart';
import 'shared_http_pool.dart';

/// PU 的独立 HTTPS 出口。模拟请求只转交白名单内的参数。
///
/// 与其他直连公网出口共享底层传输连接池，保留独立的 [Dio]、域名白名单与诊断策略。
Dio createPuDio() {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 20),
      followRedirects: false,
      validateStatus: (status) => status == 200,
      responseType: ResponseType.plain,
    ),
  )..httpClientAdapter = CoreHttpPools.directPublic.acquire();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        final uri = options.uri;
        if (uri.origin != 'https://apis.pocketuni.net' ||
            uri.userInfo.isNotEmpty) {
          handler.reject(
            DioException(
              requestOptions: options,
              error: ArgumentError('PU 请求地址无效'),
            ),
          );
          return;
        }
        handler.next(options);
      },
    ),
  );
  installHttpDiagnostics(dio);
  if (kDebugMode) {
    dio.interceptors.add(const DebugCampusInterceptor(DebugModule.pu));
  }
  return dio;
}

/// 小公交沿用地图的公开直连协议，不共享账号或校园 VPN，仅共享直连公网传输连接池。
Dio createShuttleDio() => Dio(
  BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 12),
  ),
)..httpClientAdapter = CoreHttpPools.directPublic.acquire();

/// 图书公网封面直连出口，复用公网直连连接池，不经校园 VPN 或门户 Cookie。
Dio createPublicCoverDio() {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
    ),
  )..httpClientAdapter = CoreHttpPools.directPublic.acquire();
  if (kDebugMode) {
    dio.interceptors.insert(
      0,
      const DebugCampusInterceptor(DebugModule.library),
    );
  }
  installHttpDiagnostics(dio);
  return dio;
}
