import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/logging/app_log.dart';
import '../../core/shuttle/shuttle_api.dart';
import '../../core/shuttle/shuttle_controller.dart';
import '../../core/shuttle/shuttle_models.dart';
import 'campus_bus_route_data.dart';
import 'campus_bus_tracker.dart';
import 'campus_bus_tracker_models.dart';

/// 「小公交」小程序视图控制器。
///
/// 复用核心层 [ShuttleController] 的轮询、退避与生命周期控制，并在其之上叠加
/// [CampusBusTracker] 环路追踪引擎、线路筛选态与当前选中项。
class CampusBusController extends ChangeNotifier {
  /// 构造页面控制器；[source] 与 [tracker] 均可由测试注入。
  CampusBusController({
    ShuttleSource? source,
    CampusBusTracker? tracker,
    DateTime Function()? clock,
  }) : _core = ShuttleController(source ?? ShuttleApi()),
       _tracker = tracker ?? CampusBusTracker(),
       _clock = clock ?? DateTime.now {
    _core.addListener(_handleCoreChanged);
  }

  static final _log = AppLog.logger('campus_bus.controller');

  final ShuttleController _core;
  final CampusBusTracker _tracker;
  final DateTime Function() _clock;

  CampusBusLineFilter _filter = CampusBusLineFilter.all;
  List<TrackedCampusBus> _trackedVehicles = const [];
  String? _selectedVehicleId;
  String? _selectedStationId;
  bool _disposed = false;

  /// 当前线路筛选模式。
  CampusBusLineFilter get filter => _filter;

  /// 当前在线且位于校园环路上的追踪车辆列表。
  List<TrackedCampusBus> get trackedVehicles => _trackedVehicles;

  /// 原始完整车辆快照（含离线或离环车辆）。
  List<ShuttleVehicle> get rawVehicles => _core.vehicles;

  /// 原始在线车辆总数（含尚未进入环路容差的车辆）。
  int get onlineVehicleCount => _core.vehicles.where((v) => v.online).length;

  /// 当前选中的车辆 ID（弹层打开时用于拓扑图高亮）。
  String? get selectedVehicleId => _selectedVehicleId;

  /// 当前选中的站点 ID（弹层打开时用于拓扑图高亮）。
  String? get selectedStationId => _selectedStationId;

  /// 是否已至少成功拉取过一次车辆数据。
  bool get hasLoaded => _core.hasLoaded;

  /// 是否正在执行网络请求。
  bool get isRefreshing => _core.isRefreshing;

  /// 最近一次拉取是否失败。
  bool get hasError => _core.hasError;

  /// 最近一次成功更新的本机时间。
  DateTime? get lastUpdatedAt => _core.lastUpdatedAt;

  /// 当前是否处于参考高峰时段。
  bool get isInPeakWindow => isCampusBusPeakWindow(_clock());

  /// 首次拉取失败回调（透传核心控制器）。
  VoidCallback? get onFirstFailure => _core.onFirstFailure;
  set onFirstFailure(VoidCallback? callback) => _core.onFirstFailure = callback;

  /// 随页面可见性与前后台状态启停轮询。
  void setActive(bool active) {
    if (_disposed) return;
    _core.setActive(active);
  }

  /// 立即执行一次手动刷新。
  Future<void> refreshNow() async {
    if (_disposed) return;
    _log.debug('manual.refresh');
    await _core.refreshNow();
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

  void _handleCoreChanged() {
    if (_disposed) return;
    _trackedVehicles = _tracker.update(_core.vehicles, now: _clock());
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _core.removeListener(_handleCoreChanged);
    _core.dispose();
    _tracker.reset();
    super.dispose();
  }
}
