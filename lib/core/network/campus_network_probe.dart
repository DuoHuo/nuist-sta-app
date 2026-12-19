import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../config/campus_config.dart';
import '../logging/app_log.dart';
import 'vpn_http_adapter.dart';

/// 校内直连探针默认总超时（含建连与读响应）。
const Duration kCampusProbeTimeout = Duration(milliseconds: 150);

/// 同一网络世代内探针结果的默认缓存有效期。
const Duration kCampusProbeCacheTtl = Duration(seconds: 60);

/// 底层探针请求执行器，便于单测替换为本地桩或模拟超时。
typedef CampusProbeRequester = Future<CampusNetworkState> Function(
  Uri uri,
  Duration timeout,
);

/// 校内直连网络探针。
///
/// 通过直连校内地址判断是否位于校园网内，具备：
/// - 连接类型前置短路：仅移动数据直接 0ms 返回 [CampusNetworkState.offCampus]，
///   断网返回 [CampusNetworkState.unknown]，仅在存在 Wi-Fi/以太网或未知时发探针；
/// - 世代（epoch）缓存与单飞合流：同一网络世代内并发请求只发一次探针并复用结果；
/// - 切网/回前台即时失效：立即递增世代、清空缓存、清理已挂载的直连连接池并广播变化。
class CampusNetworkProbe {
  CampusNetworkProbe({
    Uri? probeUri,
    this.timeout = kCampusProbeTimeout,
    this.cacheTtl = kCampusProbeCacheTtl,
    DateTime Function()? now,
    CampusProbeRequester? probeRequest,
  }) : _probeUri = probeUri ?? Uri.http(CampusHosts.campusProbe, '/api/v1/ip'),
       _now = now ?? DateTime.now,
       _probeRequest = probeRequest ?? defaultProbeRequest;

  /// 全局共享探针实例，供 [vpnDio]、[VpnGateway] 与 [CampusWebVpn] 共用。
  static final instance = CampusNetworkProbe();

  static final _log = AppLog.logger('core.network.probe');

  final Uri _probeUri;
  final Duration timeout;
  final Duration cacheTtl;
  final DateTime Function() _now;
  final CampusProbeRequester _probeRequest;

  final _epochChanges = StreamController<int>.broadcast();
  final _directPools = <WeakReference<DirectPoolResettable>>[];

  int _networkEpoch = 0;
  Set<ConnectivityResult>? _connectionTypes;
  CampusNetworkState? _cachedState;
  int? _cachedEpoch;
  DateTime? _cachedAt;
  Future<CampusNetworkState>? _inFlight;
  int? _inFlightEpoch;

  /// 当前网络世代号，每次切网或主动失效递增。
  int get networkEpoch => _networkEpoch;

  /// 网络世代变更事件流；供 WebView 代理协调器监听切网与回前台重评估。
  Stream<int> get onEpochChanged => _epochChanges.stream;

  /// 弱引用挂载直连连接池；切网或探针失效时自动关闭旧直连连接，避免内存泄漏。
  void attachDirectPool(DirectPoolResettable pool) {
    _directPools.removeWhere((ref) {
      final target = ref.target;
      return target == null || identical(target, pool);
    });
    _directPools.add(WeakReference<DirectPoolResettable>(pool));
  }

  /// 同步首次黏性连接快照（不视为一次切网事件）。
  ///
  /// 若当前明确为 Wi-Fi 或有线网，顺带在后台预探测热身。
  void syncInitialConnectivity(List<ConnectivityResult> results) {
    final next = results.isEmpty ? null : results.toSet();
    _connectionTypes = next;
    if (next == null) return;
    if (_isOffline(next) || !_canReachCampusDirectly(next)) {
      _cachedState = null;
      _cachedEpoch = null;
      _cachedAt = null;
      return;
    }
    warmup();
  }

  /// 网络类型发生变化时立即更新快照并失效旧世代缓存与直连连接池。
  void onConnectivityChanged(List<ConnectivityResult> results) {
    _connectionTypes = results.isEmpty ? null : results.toSet();
    invalidate(reason: 'connectivity_changed');
  }

  /// 立即递增世代、清空探针缓存；当 [discardPools] 为 true 时同时关闭已挂载的旧直连连接池。
  void invalidate({String reason = 'manual', bool discardPools = true}) {
    _networkEpoch++;
    _cachedState = null;
    _cachedEpoch = null;
    _cachedAt = null;
    _inFlight = null;
    _inFlightEpoch = null;
    if (discardPools) {
      _discardAttachedDirectPools();
    }
    _log.debug(
      'probe.invalidated',
      fields: {
        'epoch': _networkEpoch,
        'reason': reason,
        'discard_pools': discardPools,
      },
    );
    if (!_epochChanges.isClosed) {
      _epochChanges.add(_networkEpoch);
    }
  }

  /// 当前处于 Wi-Fi 或有线网且无有效缓存时，后台静默预探测热身。
  void warmup() {
    final types = _connectionTypes;
    if (types == null || _isOffline(types) || !_canReachCampusDirectly(types)) {
      return;
    }
    final epoch = _networkEpoch;
    final cachedAt = _cachedAt;
    if (_cachedState != null &&
        _cachedEpoch == epoch &&
        cachedAt != null &&
        _now().difference(cachedAt) < cacheTtl) {
      return;
    }
    if (_inFlight != null && _inFlightEpoch == epoch) return;
    unawaited(
      detect().then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  /// 探测当前是否处于校内直连网络环境。
  Future<CampusNetworkState> detect() =>
      _detect(allowReprobeOnEpochChange: true);

  Future<CampusNetworkState> _detect({
    required bool allowReprobeOnEpochChange,
  }) async {
    final types = _connectionTypes;
    if (types != null) {
      if (_isOffline(types)) return CampusNetworkState.unknown;
      if (!_canReachCampusDirectly(types)) return CampusNetworkState.offCampus;
    }
    final epoch = _networkEpoch;
    final cached = _cachedState;
    final cachedAt = _cachedAt;
    if (cached != null &&
        _cachedEpoch == epoch &&
        cachedAt != null &&
        _now().difference(cachedAt) < cacheTtl) {
      return cached;
    }
    final active = _inFlight;
    if (active != null && _inFlightEpoch == epoch) {
      final state = await active;
      if (allowReprobeOnEpochChange && _networkEpoch != epoch) {
        return _detect(allowReprobeOnEpochChange: false);
      }
      return state;
    }
    final watch = Stopwatch()..start();
    late final Future<CampusNetworkState> probe;
    probe =
        () async {
          CampusNetworkState result;
          try {
            result = await _probeRequest(_probeUri, timeout);
          } catch (_) {
            result = CampusNetworkState.offCampus;
          } finally {
            watch.stop();
          }
          if (_networkEpoch == epoch) {
            if (result == CampusNetworkState.onCampus ||
                result == CampusNetworkState.offCampus) {
              _cachedState = result;
              _cachedEpoch = epoch;
              _cachedAt = _now();
            }
            _log.debug(
              'probe.completed',
              fields: {
                'state': result.name,
                'epoch': epoch,
                'duration_ms': watch.elapsedMilliseconds,
              },
            );
          }
          return result;
        }().whenComplete(() {
          if (identical(_inFlight, probe)) {
            _inFlight = null;
            _inFlightEpoch = null;
          }
        });
    _inFlight = probe;
    _inFlightEpoch = epoch;
    final state = await probe;
    if (allowReprobeOnEpochChange && _networkEpoch != epoch) {
      return _detect(allowReprobeOnEpochChange: false);
    }
    return state;
  }

  /// 默认 HTTP 直连探针实现：不走代理、不带 Cookie、禁止重定向、严格校验响应体。
  static Future<CampusNetworkState> defaultProbeRequest(
    Uri uri,
    Duration timeout,
  ) async {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionTimeout = timeout;
    try {
      return await () async {
        final request = await client.getUrl(uri);
        request
          ..followRedirects = false
          ..maxRedirects = 0;
        request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
        request.headers.set(HttpHeaders.connectionHeader, 'close');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          return CampusNetworkState.offCampus;
        }
        final bytes = <int>[];
        const maxBytes = 4096;
        await for (final chunk in response) {
          if (bytes.length + chunk.length > maxBytes) {
            return CampusNetworkState.offCampus;
          }
          bytes.addAll(chunk);
        }
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is! Map) return CampusNetworkState.offCampus;
        final code = decoded['code'];
        if (code is! int || code != 200) return CampusNetworkState.offCampus;
        final data = decoded['data'];
        if (data is! String) return CampusNetworkState.offCampus;
        final ip = data.trim();
        if (ip.isEmpty || InternetAddress.tryParse(ip) == null) {
          return CampusNetworkState.offCampus;
        }
        return CampusNetworkState.onCampus;
      }().timeout(timeout);
    } catch (_) {
      return CampusNetworkState.offCampus;
    } finally {
      client.close(force: true);
    }
  }

  static bool _isOffline(Set<ConnectivityResult> types) =>
      types.isNotEmpty &&
      types.every((result) => result == ConnectivityResult.none);

  static bool _canReachCampusDirectly(Set<ConnectivityResult> types) =>
      types.contains(ConnectivityResult.wifi) ||
      types.contains(ConnectivityResult.ethernet);

  void _discardAttachedDirectPools() {
    _directPools.removeWhere((ref) {
      final target = ref.target;
      if (target == null) return true;
      target.discardDirectPool();
      return false;
    });
  }

  /// 测试清理内部缓存与连接快照。
  @visibleForTesting
  void resetForTesting() {
    _networkEpoch = 0;
    _connectionTypes = null;
    _cachedState = null;
    _cachedEpoch = null;
    _cachedAt = null;
    _inFlight = null;
    _inFlightEpoch = null;
    _directPools.clear();
  }

  /// 测试结束时关闭内部事件流。
  @visibleForTesting
  Future<void> dispose() async {
    _directPools.clear();
    await _epochChanges.close();
  }
}
