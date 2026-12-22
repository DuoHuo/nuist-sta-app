import 'package:flutter/foundation.dart';

import '../../core/academic_mode.dart';
import '../../core/auth/portal_exceptions.dart';
import '../../core/auth/portal_identity.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/time_format.dart';
import 'graduate_score_api.dart';
import 'score_models.dart';
import 'score_store.dart';

/// 成绩查询的全局状态：学习页卡片与成绩详情页共用一份数据。
///
/// 后台预加载时可先 [ensureCacheLoaded] 仅读本地缓存，进入可见态或打开详情页
/// 时再 [ensureStarted]（缓存不是今天拉的才自动拉一次）。
class ScoreController extends ChangeNotifier {
  ScoreController._()
    : _readCache = ScoreStore.read,
      _saveCache = ScoreStore.save,
      _fetch = _defaultFetch,
      _fetchFitness = _defaultFetchFitness,
      _bindingCheck = PortalIdentity.isBound;

  static Future<ScoreReport> _defaultFetch() =>
      ScoreRemoteSource.current.fetch();

  static Future<List<FitnessScoreBatch>> _defaultFetchFitness() =>
      ScoreRemoteSource.current.fetchFitnessScores();

  /// 测试使用独立实例，避免请求学校接口或修改真实缓存。
  @visibleForTesting
  ScoreController.forTesting({
    required this._readCache,
    required this._saveCache,
    required this._fetch,
    required this._bindingCheck,
    Future<List<FitnessScoreBatch>> Function()? fetchFitness,
  }) : _fetchFitness =
           fetchFitness ?? (() async => const <FitnessScoreBatch>[]);

  final Future<ScoreReport?> Function() _readCache;
  final Future<void> Function(ScoreReport) _saveCache;
  final Future<ScoreReport> Function() _fetch;
  final Future<List<FitnessScoreBatch>> Function() _fetchFitness;
  final Future<bool> Function() _bindingCheck;

  static final ScoreController instance = ScoreController._();

  ScoreReport? _report;
  bool _loading = false;
  bool _manualRefreshing = false;
  String? _error;
  bool _portalBound = true;
  bool _cacheLoaded = false;
  Future<void>? _loadingCache;
  bool _started = false;
  Future<void>? _starting;
  Future<void>? _refreshing;
  int _bindingGeneration = 0;
  List<FitnessScoreBatch>? _fitnessBatches;
  Future<void>? _fitnessRefreshing;
  ({String message, bool needsBinding})? _fitnessError;

  ScoreReport? get report => _report;
  bool get loading => _loading;

  /// 是否正在做**用户手动**触发的刷新（页面用它显示按钮加载动画）。
  ///
  /// 首屏自动刷新一律不显示动画，避免进入页面就转圈。
  bool get manualRefreshing => _manualRefreshing;
  String? get error => _error;
  bool get portalBound => _portalBound;

  /// 当前绑定账号已读取的体测批次。
  List<FitnessScoreBatch>? get fitnessBatches => _fitnessBatches;

  /// 体测查询拥有独立的加载状态。
  bool get fitnessLoading => _fitnessRefreshing != null;

  /// 当前体测查询的可展示提示，以及是否需要重新绑定。
  ({String message, bool needsBinding})? get fitnessError => _fitnessError;

  /// 仅读取本地缓存并检查门户绑定状态，不发起远端网络请求；重复调用只会执行一次。
  Future<void> ensureCacheLoaded() {
    if (_cacheLoaded) return _loadingCache ?? Future.value();
    _cacheLoaded = true;
    return _loadingCache = _loadCacheAndBinding();
  }

  /// 读本地缓存，缓存过了自然天才自动刷新一次；重复调用只会执行一次。
  Future<void> ensureStarted() {
    if (_started) return _starting ?? Future.value();
    _started = true;
    return _starting = _start();
  }

  /// 测试用：重置控制器状态并使在途异步操作失效，避免测试间状态泄漏。
  @visibleForTesting
  void debugReset() {
    _bindingGeneration++;
    _report = null;
    _loading = false;
    _manualRefreshing = false;
    _error = null;
    _portalBound = true;
    _cacheLoaded = false;
    _loadingCache = null;
    _started = false;
    _starting = null;
    _refreshing = null;
    _clearFitnessScores();
  }

  Future<void> _readInitialCache(int generation) async {
    final cached = await _readCache();
    if (generation != _bindingGeneration) return;
    _report = cached;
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

  /// 绑定或更换凭据后强制刷新；解绑仅更新状态，已有缓存保留。
  Future<void> onPortalBindingChanged(bool bound) async {
    final generation = ++_bindingGeneration;
    _portalBound = bound;
    _clearFitnessScores();
    _error = null;
    _loading = bound;
    if (!_cacheLoaded) {
      _cacheLoaded = true;
      _loadingCache = _readInitialCache(generation);
    }
    if (!_started) {
      _started = true;
      _starting = _loadingCache;
    }
    notifyListeners();
    if (!bound) return;
    await _loadingCache;
    if (generation != _bindingGeneration) return;
    await _starting;
    if (generation != _bindingGeneration) return;
    // 旧请求及其写盘先结束，避免旧账号结果覆盖这次绑定后的数据。
    await _refreshing;
    if (generation != _bindingGeneration) return;
    await _runRefresh(checkBinding: false);
  }

  /// 手动刷新合并在途请求；绑定变化会等待旧请求后另行刷新。
  Future<void> refresh() => _runRefresh(userInitiated: true);

  /// 首次选择体测成绩时查询，同一次绑定内复用已取得的体测成绩。
  Future<void> ensureFitnessLoaded() =>
      _fitnessBatches == null ? _runFitnessRefresh() : Future.value();

  /// 手动重查全部体测批次，合并同一账号的在途查询。
  Future<void> refreshFitness() => _runFitnessRefresh(userInitiated: true);

  void _clearFitnessScores() {
    _fitnessBatches = null;
    _fitnessRefreshing = null;
    _fitnessError = null;
  }

  Future<void> _runFitnessRefresh({bool userInitiated = false}) {
    if (_fitnessRefreshing case final current?) {
      return SilentRefresh.join(current);
    }
    final generation = _bindingGeneration;
    _fitnessError = null;
    late final Future<void> task;
    task = SilentRefresh.track(
      () => _loadFitness(generation, userInitiated: userInitiated).whenComplete(
        () {
          if (!identical(_fitnessRefreshing, task)) return;
          _fitnessRefreshing = null;
          notifyListeners();
        },
      ),
    );
    _fitnessRefreshing = task;
    notifyListeners();
    return SilentRefresh.join(task);
  }

  Future<void> _loadFitness(
    int generation, {
    required bool userInitiated,
  }) async {
    var issue = (message: '体测成绩加载失败', needsBinding: false);
    try {
      await ensureCacheLoaded();
      if (generation != _bindingGeneration) {
        SilentRefresh.skipCurrent();
        return;
      }
      if (!_portalBound) {
        SilentRefresh.skipCurrent(reason: 'not_bound');
        return;
      }
      final succeeded = await SilentRefresh.run(
        'score.fitness',
        action: () async {
          if (generation != _bindingGeneration) {
            SilentRefresh.skipCurrent();
            return;
          }
          final batches = await _fetchFitness();
          if (generation != _bindingGeneration) {
            SilentRefresh.skipCurrent();
            return;
          }
          _fitnessBatches = batches;
        },
        userInitiated: userInitiated,
      );
      if (succeeded) return;
    } on PortalCredentialError catch (error) {
      issue = (message: error.message, needsBinding: true);
    } on AcademicTrackNotImplementedException catch (error) {
      issue = (message: error.message, needsBinding: false);
    } catch (_) {
      // 查询失败的原因由 SilentRefresh 写入诊断日志。
    }
    if (generation == _bindingGeneration) _fitnessError = issue;
  }

  Future<void> _runRefresh({
    bool checkBinding = true,
    bool userInitiated = false,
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
  }) async {
    _loading = true;
    _manualRefreshing = userInitiated;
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
        'score.controller',
        action: () async {
          final report = await _fetch();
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
        },
        userInitiated: userInitiated,
        fields: {'has_cache': _report != null},
      );
      // 手动刷新失败要给用户一个可见的错误提示，但不暴露原始异常。
      if (!succeeded && userInitiated && generation == _bindingGeneration) {
        _error = '刷新失败，请稍后再试';
      }
    } on PortalCredentialError catch (e) {
      SilentRefresh.failCurrent();
      // 凭据失效必须让用户重新绑定：这条提示不能跟着其他失败一起静默掉。
      if (generation == _bindingGeneration) _error = e.message;
    } on AcademicTrackNotImplementedException catch (e) {
      SilentRefresh.failCurrent();
      if (generation == _bindingGeneration) _error = e.message;
    } catch (_) {
      SilentRefresh.failCurrent();
      // 其余失败（网络、登录跳转、解析）已由 SilentRefresh 重试并写日志，
      // 界面上不再展示失败文案（issue #31）。
    } finally {
      if (generation == _bindingGeneration) {
        _loading = false;
        _manualRefreshing = false;
        notifyListeners();
      }
    }
  }
}
