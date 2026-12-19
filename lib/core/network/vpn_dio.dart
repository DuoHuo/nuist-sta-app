import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'campus_network_probe.dart';
import 'mock_transport.dart';
import '../logging/http_diagnostics.dart';
import 'shared_http_pool.dart';
import 'vpn_gateway.dart';
import 'vpn_http_adapter.dart';

export 'vpn_http_adapter.dart'
    show
        CampusNetworkDetector,
        CampusNetworkState,
        VpnConnector,
        clearVpnRequestMetadata,
        forceVpnKey,
        resolveForceVpn;

/// 创建显式使用校园网络的 Dio，不影响其他客户端或原生组件。
///
/// forceVpn 默认为 false：默认通过 [CampusNetworkProbe] 探测校园网，确认在校时直连，
/// 校外或未知时使用 VPN。单次请求可通过 `Options(extra: {forceVpnKey: true})`
/// 覆盖客户端默认值；强制 VPN 失败不会降级直连。
///
/// 使用默认网关、默认探针与默认系统根证书时，自动复用 [CoreHttpPools.campusVpnDefault] 底层连接池；
/// 传入自定义 `connector`、自定义探针或自定义 TLS 参数（如单测或独立信任上下文）时保持独立私有连接池，
/// 除非调用方显式指定同一信任域下的 [sharedPool]。
Dio vpnDio({
  BaseOptions? options,
  bool forceVpn = false,
  Duration preparationTimeout = const Duration(seconds: 70),
  VpnConnector? connector,
  CampusNetworkDetector? detectCampusNetwork,
  CampusNetworkProbe? campusProbe,
  void Function({String reason, bool discardPools})? onInvalidateCampusNetwork,
  SecurityContext? securityContext,
  SecurityContext Function()? securityContextProvider,
  bool Function(X509Certificate, String, int)? onBadCertificate,
  SharedVpnTransportPool? sharedPool,
}) {
  final dio = Dio(options);
  final probe =
      campusProbe ??
      (detectCampusNetwork == null ? CampusNetworkProbe.instance : null);
  final usesDefaultProbe =
      campusProbe == null ||
      identical(campusProbe, CampusNetworkProbe.instance);
  final resolvedPool =
      sharedPool ??
      (connector == null &&
              detectCampusNetwork == null &&
              usesDefaultProbe &&
              onInvalidateCampusNetwork == null &&
              securityContext == null &&
              securityContextProvider == null &&
              onBadCertificate == null
          ? CoreHttpPools.campusVpnDefault
          : null);
  final adapter = VpnHttpClientAdapter(
    connector: connector ?? VpnGateway.instance,
    forceVpn: forceVpn,
    preparationTimeout: preparationTimeout,
    detectCampusNetwork:
        detectCampusNetwork ??
        campusProbe?.detect ??
        () async =>
            await VpnGateway.campusNetworkDetector?.call() ??
            CampusNetworkState.unknown,
    onInvalidateCampusNetwork:
        onInvalidateCampusNetwork ??
        (probe == null
            ? null
            : ({
                String reason = 'direct_transport_failed',
                bool discardPools = false,
              }) =>
                  probe.invalidate(reason: reason, discardPools: discardPools)),
    securityContext: securityContext,
    securityContextProvider: securityContextProvider,
    onBadCertificate: onBadCertificate,
    sharedPool: resolvedPool,
    createHttpClient: () =>
        HttpClient(context: securityContextProvider?.call() ?? securityContext)
          ..badCertificateCallback = onBadCertificate,
  );
  probe?.attachDirectPool(adapter.directPoolTarget);
  dio.httpClientAdapter = adapter;
  if (kDebugMode) dio.interceptors.insert(0, const DebugCampusInterceptor());
  dio.interceptors.add(VpnIdempotentRetryInterceptor(dio, adapter));
  installHttpDiagnostics(dio);
  return dio;
}
