import 'dart:io';

import 'package:flutter/foundation.dart';

import '../logging/app_log.dart';
import '../refresh/silent_refresh.dart';
import 'weather_api.dart';
import 'weather_models.dart';
import 'weather_store.dart';

/// 天气拉取函数签名，与 [WeatherApi.fetch] 一致。
typedef WeatherFetch = Future<WeatherFetchResult> Function({
  String? etag,
  String? lastModified,
});

/// 校园天气状态控制器（首页与课表共享同一单例）。
///
/// - 冷启动先读本地缓存与已关闭预警 ID，立刻渲染；
/// - 静默刷新自带 15 分钟节流，下拉刷新可强制触发；
/// - 缓存超过 24 小时后，首页不展示过期实况温度；
/// - 首页与课表提示条共享同一套按 `alert.id` 记录的已关闭集合，
///   天气半屏内仍常驻显示所有生效预警。
class WeatherController extends ChangeNotifier {
  static final _log = AppLog.logger('core.weather.controller');

  /// 静默刷新节流间隔（15 分钟）。
  static const Duration kSilentRefreshInterval = Duration(minutes: 15);

  /// 实况缓存最大有效时长（24 小时）。
  static const Duration kRealtimeMaxAge = Duration(hours: 24);

  WeatherController._()
    : _fetcher = null,
      _readCache = WeatherStore.readCache,
      _saveCache = WeatherStore.saveCache,
      _readDismissedAlertIds = WeatherStore.readDismissedAlertIds,
      _saveDismissedAlertIds = WeatherStore.saveDismissedAlertIds,
      _now = DateTime.now;

  /// 测试用构造：外部依赖全部可注入，未注入的存储为空操作。
  @visibleForTesting
  WeatherController.test({
    required WeatherFetch fetch,
    Future<WeatherCache?> Function()? readCache,
    Future<void> Function(WeatherCache)? saveCache,
    Future<Set<String>> Function()? readDismissedAlertIds,
    Future<void> Function(Set<String>)? saveDismissedAlertIds,
    DateTime Function()? now,
    WeatherData? initialData,
    Set<String> initialDismissedAlertIds = const {},
  }) : _fetcher = fetch,
       _readCache = readCache ?? (() async => null),
       _saveCache = saveCache ?? ((_) async {}),
       _readDismissedAlertIds =
           readDismissedAlertIds ?? (() async => <String>{}),
       _saveDismissedAlertIds = saveDismissedAlertIds ?? ((_) async {}),
       _now = now ?? DateTime.now,
       _cache = initialData == null
           ? null
           : WeatherCache(
               data: initialData,
               fetchedAt: (now ?? DateTime.now)(),
             ),
       _dismissedAlertIds = Set<String>.of(initialDismissedAlertIds),
       _initialized = initialData != null;

  /// 全局单例。
  static final WeatherController instance = WeatherController._();

  final WeatherFetch? _fetcher;
  final Future<WeatherCache?> Function() _readCache;
  final Future<void> Function(WeatherCache) _saveCache;
  final Future<Set<String>> Function() _readDismissedAlertIds;
  final Future<void> Function(Set<String>) _saveDismissedAlertIds;
  final DateTime Function() _now;

  Future<void>? _started;
  Future<void>? _inFlightRefresh;
  bool _initialized = false;
  bool _disposed = false;
  WeatherCache? _cache;
  Set<String> _dismissedAlertIds = <String>{};

  static bool get _inFlutterTest {
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }

  /// 当前时间（便于测试注入时钟）。
  DateTime get now => _now();

  /// 是否已完成首次启动加载。
  bool get initialized => _initialized;

  /// 当前天气数据；尚无缓存或未拉取时为 null。
  WeatherData? get data => _cache?.data;

  /// 是否存在可用天气数据。
  bool get hasData => _cache != null;

  /// 实况数据是否新鲜（非空且距 `updated_at` 不超过 24 小时）。
  bool get isRealtimeFresh {
    final current = data;
    if (current == null || current.realtime == null) return false;
    return !current.isRealtimeStale(_now());
  }

  /// 所有生效预警（已按 `red > orange > yellow > blue > null` 排序），
  /// 供天气半屏顶部常驻展示。
  List<WeatherAlert> get activeAlerts => data?.alerts ?? const [];

  /// 未被用户关闭的生效预警列表，供首页与课表顶部提示条共用。
  List<WeatherAlert> get bannerAlerts => [
    for (final alert in activeAlerts)
      if (!_dismissedAlertIds.contains(alert.id)) alert,
  ];

  /// 提示条优先展示的最高级别未关闭预警。
  WeatherAlert? get topBannerAlert =>
      bannerAlerts.isEmpty ? null : bannerAlerts.first;

  /// 已关闭的预警 ID 只读视图。
  Set<String> get dismissedAlertIds => Set.unmodifiable(_dismissedAlertIds);

  /// 今天的并集日数据（如存在）。
  WeatherDay? get todayDay => data?.dayForDate(_now());

  /// 查找指定日期的完整逐日预报（`skycon != null`）。
  WeatherDay? dailyForecastFor(DateTime date) =>
      data?.dailyForecastForDate(date);

  /// 幂等启动：读缓存和已关闭预警状态，必要时发起静默刷新。
  /// [forceRefresh] 用于每次打开课表时立即执行条件请求。
  Future<void> ensureStarted({bool forceRefresh = false}) => _initialized
      ? (forceRefresh ? refresh(force: true) : Future.value())
      : (_started ??= _start(forceRefresh: forceRefresh));

  Future<void> _start({required bool forceRefresh}) async {
    try {
      if (_fetcher == null && _inFlutterTest) {
        _initialized = true;
        return;
      }
      await _loadLocalState();
      _initialized = true;
      _notify();
      if (!forceRefresh && _shouldThrottleSilentRefresh()) {
        return;
      }
      await refresh(force: forceRefresh);
    } finally {
      _initialized = true;
      _started = null;
    }
  }

  Future<void> _loadLocalState() async {
    try {
      final stored = await _readCache();
      if (stored != null && _cache == null) {
        _cache = stored;
      }
    } catch (error, stackTrace) {
      _log.warning('cache.read_failed', error: error, stackTrace: stackTrace);
    }
    var mergedEarlyDismissed = false;
    try {
      final storedDismissed = await _readDismissedAlertIds();
      final merged = {...storedDismissed, ..._dismissedAlertIds};
      mergedEarlyDismissed = merged.length > storedDismissed.length;
      _dismissedAlertIds = merged;
    } catch (error, stackTrace) {
      _log.warning(
        'dismissed_alerts.load_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (mergedEarlyDismissed) {
      try {
        await _saveDismissedAlertIds(_dismissedAlertIds);
      } catch (error, stackTrace) {
        _log.warning(
          'dismissed_alerts.write_failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  bool _shouldThrottleSilentRefresh() {
    final cache = _cache;
    if (cache == null) return false;
    final currentNow = _now();
    final sinceFetched = currentNow.difference(cache.fetchedAt);
    if (!sinceFetched.isNegative && sinceFetched < kSilentRefreshInterval) {
      return true;
    }
    final latestServerTs = cache.data.updatedAt >= cache.data.alertsUpdatedAt
        ? cache.data.updatedAt
        : cache.data.alertsUpdatedAt;
    if (latestServerTs > 0) {
      final serverUpdatedAt = DateTime.fromMillisecondsSinceEpoch(
        latestServerTs * 1000,
        isUtc: true,
      );
      final sinceServer = currentNow.toUtc().difference(serverUpdatedAt);
      if (!sinceServer.isNegative && sinceServer < kSilentRefreshInterval) {
        return true;
      }
    }
    return false;
  }

  /// 刷新天气数据。
  ///
  /// - [force] 为 false 时遵守 15 分钟静默节流；
  /// - [force] 为 true 时（如下拉刷新）绕过节流立即发起条件请求；
  /// - 并发请求自动合流，失败时保留现有缓存并记录日志。
  Future<void> refresh({bool force = false}) {
    if (_fetcher == null && _inFlutterTest) {
      SilentRefresh.skipCurrent(reason: 'flutter_test');
      return Future.value();
    }
    if (!force && _shouldThrottleSilentRefresh()) {
      SilentRefresh.skipCurrent(reason: 'throttled');
      return Future.value();
    }
    final existing = _inFlightRefresh;
    if (existing != null) {
      return SilentRefresh.join(existing);
    }
    final future = SilentRefresh.track(() => _doRefresh());
    _inFlightRefresh = future;
    future.whenComplete(() {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
      }
    });
    return future;
  }

  Future<void> _doRefresh() async {
    final api = _fetcher == null ? WeatherApi() : null;
    final fetch = _fetcher ?? api!.fetch;
    try {
      await _log.operation('refresh', () async {
        final cache = _cache;
        var result = await fetch(
          etag: cache?.etag,
          lastModified: cache?.lastModified,
        );
        if (result.notModified && cache == null) {
          result = await fetch();
          if (result.notModified) {
            throw const FormatException('没有可复用的天气缓存');
          }
        }
        if (result.notModified) {
          if (cache != null) {
            _cache = WeatherCache(
              data: cache.data,
              fetchedAt: _now(),
              etag: cache.etag,
              lastModified: cache.lastModified,
            );
            await _saveCache(_cache!);
          }
        } else {
          final nextData = result.data;
          if (nextData == null) {
            throw const FormatException('天气响应缺少数据正文');
          }
          _cache = WeatherCache(
            data: nextData,
            fetchedAt: _now(),
            etag: result.etag,
            lastModified: result.lastModified,
          );
          await _saveCache(_cache!);
        }
        _notify();
      }, successLevel: AppLogLevel.debug);
    } catch (error, stackTrace) {
      _log.warning('refresh.failed', error: error, stackTrace: stackTrace);
      SilentRefresh.failCurrent(reason: 'weather_refresh_failed');
    } finally {
      api?.close();
    }
  }

  /// 在顶部提示条中关闭指定预警（首页与课表同步生效并持久化）。
  Future<void> dismissAlert(String alertId) async {
    if (alertId.isEmpty || _dismissedAlertIds.contains(alertId)) return;
    _dismissedAlertIds = {..._dismissedAlertIds, alertId};
    _notify();
    try {
      await _saveDismissedAlertIds(_dismissedAlertIds);
    } catch (error, stackTrace) {
      _log.warning(
        'dismissed_alerts.write_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
