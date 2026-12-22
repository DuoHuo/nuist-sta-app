import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/logging/app_log.dart';
import 'campus_bus_api.dart';
import 'campus_bus_models.dart';
import 'campus_bus_route_data.dart';
import 'campus_bus_tracker.dart';
import 'campus_bus_tracker_models.dart';

/// 「小公交」小程序视图与轮询控制器。
///
/// 独立负责按页面可见性与前后台生命周期启停轮询（有车 3 秒，连续无车/失败按
/// 3s → 10s → 30s 退避），并在其上驱动 [CampusBusTracker] 双线追踪、线路筛选与选中态。
class CampusBusController extends ChangeNotifier {
  /// 构造页面控制器；[source]、[tracker] 与 [clock] 均可由测试注入。
  CampusBusController({
    CampusBusSource? source,
    CampusBusTracker? tracker,
    DateTime Function()? clock,
  }) : _source = source ?? CampusBusApi(),
       _tracker = tracker ?? CampusBusTracker(),
       _clock = clock ?? DateTime.now;

  static final _log = AppLog.logger('campus_bus.controller');

  /// 有在线车辆或刚恢复前台时的活跃轮询间隔。
  static const Duration activePollInterval = Duration(seconds: 3);

  /// 连续无在线车辆（或连续失败）的第一档退避间隔。
  static const Duration backoffStep1Interval = Duration(seconds: 10);

  /// 连续无在线车辆（或连续失败）的最大退避间隔。
  static const Duration backoffStep2Interval = Duration(seconds: 30);

  final CampusBusSource _source;
  final CampusBusTracker _tracker;
  final DateTime Function() _clock;

  List<CampusBusVehicle> _rawVehicles = const [];
  List<TrackedCampusBus> _trackedVehicles = const [];
  CampusBusLineFilter _filter = CampusBusLineFilter.all;
  String? _selectedVehicleId;
  String? _selectedStationId;

  Timer? _timer;
  bool _active = false;
  bool _disposed = false;
  bool _busy = false;
  bool _manualRefreshing = false;
  bool _failureNotified = false;
  bool _hasLoaded = false;
  int _consecutiveFailures = 0;
  int _consecutiveNoOnlinePolls = 0;
  Stopwatch? _failureWatch;
  DateTime? _lastUpdatedAt;
  int _generation = 0;

  /// 当前线路筛选模式。
  CampusBusLineFilter get filter => _filter;

  /// 当前在线且位于校园环路上的追踪车辆列表。
  List<TrackedCampusBus> get trackedVehicles => _trackedVehicles;

  /// 原始完整车辆快照（含离线或离环车辆）。
  List<CampusBusVehicle> get rawVehicles => _rawVehicles;

  /// 原始在线车辆总数（含尚未进入环路容差的车辆）。
  int get onlineVehicleCount => _rawVehicles.where((v) => v.online).length;

  /// 当前选中的车辆 ID（弹层打开时用于拓扑图高亮）。
  String? get selectedVehicleId => _selectedVehicleId;

  /// 当前选中的站点 ID（弹层打开时用于拓扑图高亮）。
  String? get selectedStationId => _selectedStationId;

  /// 当前是否处于活跃轮询态。
  bool get isActive => _active;

  /// 是否已至少成功拉取过一次车辆数据。
  bool get hasLoaded => _hasLoaded;

  /// 是否正在执行由用户主动触发的手动刷新（用于顶部刷新按钮禁用与旋转态）。
  bool get isRefreshing => _manualRefreshing;

  /// 最近一次拉取是否失败。
  bool get hasError => _consecutiveFailures > 0;

  /// 最近一次成功更新的本机时间。
  DateTime? get lastUpdatedAt => _lastUpdatedAt;

  /// 当前是否处于参考高峰时段。
  bool get isInPeakWindow => isCampusBusPeakWindow(_clock());

  /// 当前计划的下一次轮询间隔，供测试检查退避与恢复状态。
  @visibleForTesting
  Duration get currentPollInterval => _nextPollInterval();

  /// 首次拉取失败回调。
  VoidCallback? onFirstFailure;

  /// 随页面可见性与前后台状态启停轮询，切回前台时重置空闲退避。
  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _consecutiveNoOnlinePolls = 0;
    if (!active && _manualRefreshing) {
      _manualRefreshing = false;
      notifyListeners();
    }
    if (active) {
      unawaited(_refresh());
    }
  }

  /// 立即执行一次手动刷新并重置空闲退避；若当前未活跃则不发起请求。
  Future<void> refreshNow() async {
    if (_disposed || !_active) return;
    _log.debug('manual.refresh');
    _consecutiveNoOnlinePolls = 0;
    _timer?.cancel();
    _timer = null;
    if (!_manualRefreshing) {
      _manualRefreshing = true;
      notifyListeners();
    }
    if (_busy) {
      _generation++;
      return;
    }
    await _refresh();
  }

  /// 切换顶部线路筛选模式（全部 / 普通环线 / 高峰线）。
  void setFilter(CampusBusLineFilter next) {
    if (_disposed || _filter == next) return;
    _filter = next;
    notifyListeners();
  }

  /// 记录拓扑图上的当前选中车辆 ID；传 null 清除高亮。
  void selectVehicle(String? vehicleId) {
    if (_disposed || _selectedVehicleId == vehicleId) return;
    _selectedVehicleId = vehicleId;
    if (vehicleId != null) _selectedStationId = null;
    notifyListeners();
  }

  /// 记录拓扑图上的当前选中站点 ID；传 null 清除高亮。
  void selectStation(String? stationId) {
    if (_disposed || _selectedStationId == stationId) return;
    _selectedStationId = stationId;
    if (stationId != null) _selectedVehicleId = null;
    notifyListeners();
  }

  /// 按车号查找当前环路上正在运行的车辆快照；已离线时返回 null。
  TrackedCampusBus? findTrackedVehicle(String vehicleId) {
    for (final item in _trackedVehicles) {
      if (item.id == vehicleId) return item;
    }
    return null;
  }

  /// 查询指定站点的内环（蓝）/ 外环（黄）到站预测汇总。
  CampusBusStationArrivalSummary stationSummary(String stationId) =>
      _tracker.arrivalsForStation(stationId, _trackedVehicles, filter: _filter);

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
    List<CampusBusVehicle> previous,
    List<CampusBusVehicle> next,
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

  Future<void> _refresh() async {
    if (!_active || _busy || _disposed) return;
    final generation = _generation;
    _busy = true;
    try {
      final result = await _log.operation(
        'vehicles.refresh',
        () async {
          final items = await _source.load();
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
      final now = _clock();
      _lastUpdatedAt = now;

      final hasOnline = result.any((v) => v.online);
      if (hasOnline) {
        _consecutiveNoOnlinePolls = 0;
      } else {
        _consecutiveNoOnlinePolls++;
      }

      final changed = !_sameVehicles(_rawVehicles, result);
      _hasLoaded = true;
      if (changed || firstLoad) {
        _rawVehicles = List.unmodifiable(result);
        _trackedVehicles = _tracker.update(_rawVehicles, now: now);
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
      if (!_disposed && _active && generation != _generation) {
        unawaited(_refresh());
      } else {
        if (_manualRefreshing) {
          _manualRefreshing = false;
          if (!_disposed) {
            notifyListeners();
          }
        }
        if (!_disposed && _active) {
          _scheduleNextPoll(generation);
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _manualRefreshing = false;
    _timer?.cancel();
    _timer = null;
    onFirstFailure = null;
    _source.close();
    _tracker.reset();
    super.dispose();
  }
}
