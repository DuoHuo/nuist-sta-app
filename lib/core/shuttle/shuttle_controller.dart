import 'dart:async';

import 'package:flutter/foundation.dart';

import '../logging/app_log.dart';
import 'shuttle_api.dart';
import 'shuttle_models.dart';

/// 页面持有的当前车辆状态，按页面可见性与前后台生命周期启停。
///
/// 轮询策略：
/// - 前台活跃时，有在线车辆保持 [activePollInterval]（3 秒）轮询；
/// - 连续无在线车辆（空列表或全部离线）按 3s → 10s → 30s 退避，检测到在线车辆或
///   前后台切回/重开页面时立即恢复 3 秒活跃轮询；
/// - 车辆快照内容（坐标、朝向、在线状态、车速、定位时间与量化方向）完全未变化且
///   加载/错误态未切换时跳过 `notifyListeners()`。
class ShuttleController extends ChangeNotifier {
  ShuttleController(this.source);

  static final _log = AppLog.logger('shuttle.controller');

  /// 有在线车辆或刚恢复前台时的活跃轮询间隔。
  static const Duration activePollInterval = Duration(seconds: 3);

  /// 连续无在线车辆（或连续失败）的第一档退避间隔。
  static const Duration backoffStep1Interval = Duration(seconds: 10);

  /// 连续无在线车辆（或连续失败）的最大退避间隔。
  static const Duration backoffStep2Interval = Duration(seconds: 30);

  final ShuttleSource source;
  List<ShuttleVehicle> _vehicles = const [];
  Map<String, ShuttleDirection> _directions = const {};
  Timer? _timer;
  bool _active = false;
  bool _disposed = false;
  bool _busy = false;
  bool _failureNotified = false;
  bool _hasLoaded = false;
  int _consecutiveFailures = 0;
  int _consecutiveNoOnlinePolls = 0;
  Stopwatch? _failureWatch;
  DateTime? _lastUpdatedAt;
  int _generation = 0;

  /// 最新成功响应中的完整车辆列表。
  List<ShuttleVehicle> get vehicles => _vehicles;

  /// 当前车辆的四向显示状态。
  Map<String, ShuttleDirection> get directions => _directions;

  /// 当前是否处于活跃轮询态。
  bool get isActive => _active;

  /// 是否已至少成功加载过一次快照。
  bool get hasLoaded => _hasLoaded;

  /// 是否正在执行拉取。
  bool get isRefreshing => _busy;

  /// 最近一次刷新是否失败。
  bool get hasError => _consecutiveFailures > 0;

  /// 最近一次成功更新的本机时间。
  DateTime? get lastUpdatedAt => _lastUpdatedAt;

  /// 当前计划的下一次轮询间隔，供测试检查退避与恢复状态。
  @visibleForTesting
  Duration get currentPollInterval => _nextPollInterval();

  /// 页面首次获取失败时的轻量提示。
  VoidCallback? onFirstFailure;

  /// 进入页面/图层或恢复前台立即刷新并重置退避，停用后停止轮询并忽略尚未返回的响应。
  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    _generation++;
    _timer?.cancel();
    _timer = null;
    // 切回后台或重新进入前台均重置空闲退避，确保恢复前台后立刻以 3s 活跃轮询起步。
    _consecutiveNoOnlinePolls = 0;
    if (active) {
      unawaited(_refresh());
    }
  }

  /// 主动触发一次立即刷新（重置空闲退避）；若当前未活跃则不发起请求。
  Future<void> refreshNow() async {
    if (_disposed || !_active) return;
    _consecutiveNoOnlinePolls = 0;
    _timer?.cancel();
    _timer = null;
    if (_busy) {
      _generation++;
      return;
    }
    await _refresh();
  }

  Duration _nextPollInterval() {
    if (_consecutiveFailures >= 5) return backoffStep2Interval;
    if (_consecutiveFailures >= 3) return backoffStep1Interval;
    if (_consecutiveNoOnlinePolls >= 3) return backoffStep2Interval;
    if (_consecutiveNoOnlinePolls == 2) return backoffStep1Interval;
    return activePollInterval;
  }

  void _scheduleNextPoll(int generation) {
    if (_disposed || !_active || generation != _generation) return;
    _timer?.cancel();
    _timer = Timer(_nextPollInterval(), () {
      _timer = null;
      if (_disposed || !_active || generation != _generation) return;
      unawaited(_refresh());
    });
  }

  static bool _sameVehicles(
    List<ShuttleVehicle> previous,
    List<ShuttleVehicle> next,
  ) {
    if (previous.length != next.length) return false;
    for (var i = 0; i < previous.length; i++) {
      final a = previous[i];
      final b = next[i];
      if (a.id != b.id ||
          a.online != b.online ||
          a.heading != b.heading ||
          a.speedKmh != b.speedKmh ||
          a.gpsTime != b.gpsTime ||
          a.point.longitude != b.point.longitude ||
          a.point.latitude != b.point.latitude) {
        return false;
      }
    }
    return true;
  }

  static bool _sameDirections(
    Map<String, ShuttleDirection> previous,
    Map<String, ShuttleDirection> next,
  ) {
    if (previous.length != next.length) return false;
    for (final entry in next.entries) {
      if (previous[entry.key] != entry.value) return false;
    }
    return true;
  }

  Future<void> _refresh() async {
    if (!_active || _busy || _disposed) return;
    final generation = _generation;
    _busy = true;
    try {
      final result = await _log.operation(
        'vehicles.refresh',
        () async {
          final items = await source.load();
          if (!_disposed &&
              _active &&
              generation == _generation &&
              _consecutiveFailures > 0) {
            _log.info(
              'vehicles.recovered',
              fields: {
                'attempts': _consecutiveFailures,
                'duration_ms': _failureWatch?.elapsedMilliseconds ?? 0,
                'vehicle_count': items.length,
              },
            );
          }
          return items;
        },
        resultFields: (items) => {'vehicle_count': items.length},
        successLevel: AppLogLevel.debug,
        failureEvent: 'vehicles.refresh_failed',
        errorFields: (_) => {
          'attempts': _consecutiveFailures + 1,
          'has_cache': _hasLoaded,
          'outcome': _hasLoaded ? 'cache_fallback' : 'unavailable',
        },
        failureLevelForError: (_) =>
            !_disposed &&
                _active &&
                generation == _generation &&
                _consecutiveFailures == 0
            ? AppLogLevel.warning
            : AppLogLevel.debug,
      );
      if (_disposed || !_active || generation != _generation) return;
      final hadError = _consecutiveFailures > 0;
      final firstLoad = !_hasLoaded;
      _consecutiveFailures = 0;
      _failureWatch = null;
      _lastUpdatedAt = DateTime.now();

      final hasOnline = result.any((v) => v.online);
      if (hasOnline) {
        _consecutiveNoOnlinePolls = 0;
      } else {
        _consecutiveNoOnlinePolls++;
      }

      final nextDirections = <String, ShuttleDirection>{
        for (final v in result)
          v.id: ShuttleDirection.fromHeading(v.heading, _directions[v.id]),
      };
      final changed =
          !_sameVehicles(_vehicles, result) ||
          !_sameDirections(_directions, nextDirections);
      _hasLoaded = true;
      if (changed) {
        _directions = Map.unmodifiable(nextDirections);
        _vehicles = List.unmodifiable(result);
      }
      if (changed || firstLoad || hadError) {
        notifyListeners();
      }
    } catch (_) {
      final becameError = _consecutiveFailures == 0;
      if (!_disposed && _active && generation == _generation) {
        _consecutiveFailures++;
        _failureWatch ??= Stopwatch()..start();
        if (becameError) {
          notifyListeners();
        }
      }
      if (!_disposed &&
          _active &&
          generation == _generation &&
          !_hasLoaded &&
          !_failureNotified) {
        _failureNotified = true;
        onFirstFailure?.call();
      }
    } finally {
      _busy = false;
      if (!_disposed && _active) {
        if (generation != _generation) {
          unawaited(_refresh());
        } else {
          _scheduleNextPoll(generation);
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    onFirstFailure = null;
    source.close();
    super.dispose();
  }
}
