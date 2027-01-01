import 'package:flutter/foundation.dart';

import '../../core/auth/portal_exceptions.dart';
import '../../core/auth/portal_identity.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/time_format.dart';
import 'academic_monitor_api.dart';
import 'academic_monitor_models.dart';
import 'academic_monitor_store.dart';

/// 学业监测详情页的状态控制器。
///
/// 仅在用户点入「学业概览 → 查看详情」后才按需请求教务系统，不随外部学业概览
/// 卡片自动发教务请求；下拉刷新走快路径，点击右上角更新按钮触发教务后台重算。
class AcademicMonitorController extends ChangeNotifier {
  AcademicMonitorController._()
    : _readCache = AcademicMonitorStore.read,
      _saveCache = AcademicMonitorStore.save,
      _clearCache = AcademicMonitorStore.clear,
      _fetch = AcademicMonitorApi.fetch,
      _recalculate = AcademicMonitorApi.recalculateAndFetch,
      _bindingCheck = PortalIdentity.isBound;

  /// 测试使用独立实例，避免请求学校接口或修改真实缓存。
  @visibleForTesting
  AcademicMonitorController.forTesting({
    required this._readCache,
    required this._saveCache,
    Future<void> Function()? clearCache,
    required Future<AcademicMonitorReport> Function({String? programCode})
    fetch,
    required this._bindingCheck,
    Future<AcademicMonitorReport> Function({
      String? programCode,
      void Function(String statusText)? onProgress,
    })?
    recalculate,
  }) : _clearCache = clearCache ?? _noopClear,
       _fetch = fetch,
       _recalculate =
           recalculate ??
           (({programCode, onProgress}) => fetch(programCode: programCode));

  static Future<void> _noopClear() async {}

  final Future<AcademicMonitorReport?> Function() _readCache;
  final Future<void> Function(AcademicMonitorReport) _saveCache;
  final Future<void> Function() _clearCache;
  final Future<AcademicMonitorReport> Function({String? programCode}) _fetch;
  final Future<AcademicMonitorReport> Function({
    String? programCode,
    void Function(String statusText)? onProgress,
  })
  _recalculate;
  final Future<bool> Function() _bindingCheck;

  static final AcademicMonitorController instance =
      AcademicMonitorController._();

  AcademicMonitorReport? _report;
  String? _selectedProgramCode;
  bool _loading = false;
  bool _manualRefreshing = false;
  bool _recalculating = false;
  String? _recalculateHint;
  String? _error;
  bool _portalBound = true;
  bool _cacheLoaded = false;
  Future<void>? _loadingCache;
  bool _started = false;
  Future<void>? _starting;
  Future<void>? _refreshing;
  int _bindingGeneration = 0;

  AcademicMonitorReport? get report => _report;
  String? get selectedProgramCode =>
      _selectedProgramCode ?? _report?.programCode;
  bool get loading => _loading;
  bool get manualRefreshing => _manualRefreshing;
  bool get recalculating => _recalculating;
  String? get recalculateHint => _recalculateHint;
  String? get error => _error;
  bool get portalBound => _portalBound;

  /// 仅读取本地缓存并检查门户绑定状态，不发起远端网络请求；重复调用只执行一次。
  Future<void> ensureCacheLoaded() {
    if (_cacheLoaded) return _loadingCache ?? Future.value();
    _cacheLoaded = true;
    return _loadingCache = _loadCacheAndBinding();
  }

  /// 进入详情页时调用：先读本地缓存，缓存为空或过期时按需拉取教务报告。
  Future<void> ensureStarted() {
    if (_started) return _starting ?? Future.value();
    _started = true;
    return _starting = _start();
  }

  /// 测试用：重置控制器状态并使在途异步操作失效。
  @visibleForTesting
  void debugReset() {
    _bindingGeneration++;
    _report = null;
    _selectedProgramCode = null;
    _loading = false;
    _manualRefreshing = false;
    _recalculating = false;
    _recalculateHint = null;
    _error = null;
    _portalBound = true;
    _cacheLoaded = false;
    _loadingCache = null;
    _started = false;
    _starting = null;
    _refreshing = null;
  }

  Future<void> _readInitialCache(int generation) async {
    final cached = await _readCache();
    if (generation != _bindingGeneration) return;
    _report = cached;
    _selectedProgramCode ??= cached?.programCode;
    notifyListeners();
  }

  Future<void> _loadCacheAndBinding() async {
    final generation = _bindingGeneration;
    await _readInitialCache(generation);
    if (generation != _bindingGeneration) return;
    final bound = await _bindingCheck();
    if (generation != _bindingGeneration) return;
    _portalBound = bound;
    notifyListeners();
  }

  Future<void> _start() async {
    final generation = _bindingGeneration;
    await ensureCacheLoaded();
    if (generation != _bindingGeneration) return;
    final cached = _report;
    if (_portalBound && (cached == null || !isFetchedToday(cached.fetchedAt))) {
      await _runRefresh();
    }
  }

  /// 门户绑定变化时仅重置状态并清理换绑后的旧缓存，不主动发起教务请求。
  Future<void> onPortalBindingChanged(bool bound) async {
    final generation = ++_bindingGeneration;
    _portalBound = bound;
    _selectedProgramCode = null;
    _error = null;
    _loading = false;
    _manualRefreshing = false;
    _recalculating = false;
    _recalculateHint = null;
    _cacheLoaded = false;
    _loadingCache = null;
    _started = false;
    _starting = null;
    if (bound) {
      _report = null;
    }
    notifyListeners();
    if (bound) {
      await _refreshing;
      if (generation != _bindingGeneration) return;
      await _clearCache();
    }
  }

  /// 快路径刷新：直接拉取当前已计算的监测报告。
  Future<void> refresh({String? programCode}) {
    if (programCode != null && programCode.isNotEmpty) {
      _selectedProgramCode = programCode;
    }
    return _runRefresh(
      userInitiated: true,
      programCode: programCode ?? _selectedProgramCode,
    );
  }

  /// 切换培养方案并重新拉取对应报告。
  Future<void> switchProgram(String programCode) {
    if (programCode.isEmpty || programCode == _report?.programCode) {
      return Future.value();
    }
    _selectedProgramCode = programCode;
    return _runRefresh(userInitiated: true, programCode: programCode);
  }

  /// 触发教务后台重算并刷新最新报告。
  Future<void> recalculate() => _runRefresh(
    userInitiated: true,
    useRecalculate: true,
    programCode: _selectedProgramCode,
  );

  Future<void> _runRefresh({
    bool checkBinding = true,
    bool userInitiated = false,
    bool useRecalculate = false,
    String? programCode,
  }) {
    if (_refreshing case final current?) return SilentRefresh.join(current);
    final generation = _bindingGeneration;
    late final Future<void> task;
    task = SilentRefresh.track(
      () =>
          _refresh(
            generation,
            checkBinding: checkBinding,
            userInitiated: userInitiated,
            useRecalculate: useRecalculate,
            programCode: programCode,
          ).whenComplete(() {
            if (identical(_refreshing, task)) _refreshing = null;
          }),
    );
    _refreshing = task;
    return SilentRefresh.join(task);
  }

  Future<void> _refresh(
    int generation, {
    required bool checkBinding,
    bool userInitiated = false,
    bool useRecalculate = false,
    String? programCode,
  }) async {
    _loading = true;
    _manualRefreshing = userInitiated;
    _recalculating = useRecalculate;
    _recalculateHint = useRecalculate ? '正在提交重算任务…' : null;
    _error = null;
    notifyListeners();
    try {
      if (checkBinding) {
        final bound = await _bindingCheck();
        if (generation != _bindingGeneration) {
          SilentRefresh.skipCurrent();
          return;
        }
        _portalBound = bound;
      }
      if (!_portalBound) {
        SilentRefresh.skipCurrent(reason: 'not_bound');
        return;
      }
      final succeeded = await SilentRefresh.run(
        useRecalculate
            ? 'academic.monitor.recalculate'
            : 'academic.monitor.controller',
        action: () async {
          final report = useRecalculate
              ? await _recalculate(
                  programCode: programCode,
                  onProgress: (text) {
                    if (generation != _bindingGeneration) return;
                    _recalculateHint = text;
                    notifyListeners();
                  },
                )
              : await _fetch(programCode: programCode);
          if (generation != _bindingGeneration) {
            SilentRefresh.skipCurrent();
            return;
          }
          await _saveCache(report);
          if (generation != _bindingGeneration) {
            SilentRefresh.skipCurrent();
            return;
          }
          _report = report;
          _selectedProgramCode = report.programCode;
        },
        userInitiated: userInitiated,
        fields: {'has_cache': _report != null},
      );
      if (!succeeded && userInitiated && generation == _bindingGeneration) {
        _error = useRecalculate ? '重算失败，请稍后再试' : '刷新失败，请稍后再试';
      }
    } on PortalCredentialError catch (e) {
      SilentRefresh.failCurrent();
      if (generation == _bindingGeneration) _error = e.message;
    } catch (_) {
      SilentRefresh.failCurrent();
    } finally {
      if (generation == _bindingGeneration) {
        _loading = false;
        _manualRefreshing = false;
        _recalculating = false;
        _recalculateHint = null;
        notifyListeners();
      }
    }
  }
}
