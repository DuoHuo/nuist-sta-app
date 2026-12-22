import '../../core/schedule/pu_calendar.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../core/academic_mode.dart';
import '../../core/auth/portal_identity.dart';
import '../../core/logging/app_log.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/weather/weather_controller.dart';
import 'graduate_timetable_api.dart';
import 'timetable_api.dart';
import 'timetable_change_format.dart';
import 'timetable_colors.dart';
import 'timetable_course_group.dart';
import 'timetable_date_edits.dart';
import 'timetable_exam_merge.dart';
import 'timetable_exam_parser.dart';
import 'timetable_import_models.dart';
import 'timetable_multi_models.dart';
import 'timetable_remaining_weeks.dart';
import 'timetable_models.dart';
import 'timetable_next_day_reminder.dart';
import 'timetable_next_day_reminder_channel.dart';
import 'timetable_overrides.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_home_row.dart';
import 'timetable_schedule_store.dart';
import 'timetable_store.dart';
import 'timetable_sync_coordinator.dart';
import 'timetable_sync_diff.dart';
import 'timetable_theme.dart';
import 'timetable_timing.dart';
import 'timetable_view_projection.dart';
import 'timetable_view_state.dart';
import 'timetable_week_format.dart';
import 'timetable_week_layout.dart';

export 'timetable_sync_coordinator.dart'
    show
        TimetableSyncFailure,
        TimetableSyncOutcome,
        TimetableSyncStatus,
        classifySyncError;
export 'timetable_view_state.dart';

/// [TimetableController.scheduleChanged] 的触发原因（提醒等后续功能订阅）。
enum ScheduleChangeReason {
  sync,
  move,
  restore,
  manualCourse,
  settings,
  unbind,
  scheduleEvent,
  courseEdit,

  /// 单日修改（第 1 条）。
  dateEdit,

  /// 整天调课（第 8 条）。
  daySwap,
}

/// 课表全局状态：首页卡片与周视图共用。
class TimetableController extends ChangeNotifier {
  TimetableController._([this._scopedId, this._manager]);

  TimetableController._forReminderCompute({
    required TimetableSnapshot snapshot,
    required List<Course> manualCourses,
    required List<SlotOverride> overrides,
    required Map<String, CourseEdit> courseEdits,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
  }) : _scopedId = null,
       _manager = null {
    _snapshot = snapshot;
    _manualCourses = manualCourses;
    _overrides = overrides;
    _courseEdits = courseEdits;
    _daySwaps = daySwaps;
    _dateEdits = dateEdits;
  }

  static final TimetableController instance = TimetableController._();
  static final _log = AppLog.logger('timetable.controller');

  final String? _scopedId;
  final TimetableController? _manager;

  /// 是否为主控制器单例（负责首页卡片、桌面小组件、通知提醒及多课表管理）。
  bool get _isPrimaryHost => _manager == null;

  /// 当前控制器读写磁盘时所处的课表作用域 id。
  String get activeStorageId =>
      _manager == null ? _primaryScheduleId : _scopedId!;

  Future<T> _inScope<T>(Future<T> Function() action) =>
      TimetableStore.withScheduleScope(activeStorageId, action);

  // ---- 多课表状态（仅主控制器维护，子控制器通过 _manager 访问）----
  SchedulesIndex _schedulesIndex = const SchedulesIndex();
  String _primaryScheduleId = kDefaultScheduleId;
  String _viewingScheduleId = kDefaultScheduleId;
  final Map<String, TimetableController> _scopedControllers = {};
  final Map<String, TimetableSnapshot> _probedHistoricalSnapshots = {};
  int _importSeq = 0;
  bool _historicalDiscoveryAttempted = false;
  Future<void>? _historicalDiscoveryInFlight;

  /// 是否已在本会话中触发过一次往年课表自动发现。
  bool get historicalDiscoveryAttempted =>
      (_manager ?? this)._historicalDiscoveryAttempted;

  SchedulesIndex get _rootIndex =>
      _manager == null ? _schedulesIndex : _manager._schedulesIndex;

  /// 全部已纳入多课表管理的课表元信息列表（始终至少包含当前默认课表）。
  List<ScheduleMetadata> get schedules {
    final idx = _rootIndex;
    if (idx.schedules.isNotEmpty) return idx.schedules;
    return [
      ScheduleMetadata(
        id: kDefaultScheduleId,
        name: _deriveDefaultScheduleName(),
        sourceKind: TimetableSourceKind.jwxt,
        termCode: _snapshot.settings.termCode,
        courseCount: _snapshot.courses.length,
      ),
    ];
  }

  /// 用户自己的教务课表（含当前学期与往年学期）。
  List<ScheduleMetadata> get ownSchedules => [
    for (final s in schedules)
      if (s.isOwnSchedule) s,
  ];

  /// 从 WakeUp 口令导入的他人课表。
  List<ScheduleMetadata> get importedSchedules => [
    for (final s in schedules)
      if (s.isImportedSchedule) s,
  ];

  /// 主课表 id（用于首页卡片、桌面小组件、上课/明日提醒与校园地图）。
  String get primaryScheduleId =>
      _manager == null ? _primaryScheduleId : _manager._primaryScheduleId;

  /// 课表页当前正在浏览的课表 id。
  String get viewingScheduleId =>
      _manager == null ? _viewingScheduleId : _manager._viewingScheduleId;

  /// 主课表是否为当前正在浏览的课表。
  bool get isViewingPrimary => viewingScheduleId == primaryScheduleId;

  /// 当前已确认的教务学期代码。
  String get currentTermCode {
    final fromIdx = _rootIndex.currentTermCode.trim();
    if (fromIdx.isNotEmpty) return fromIdx;
    final def = scheduleMetaOf(kDefaultScheduleId);
    if (def != null && def.termCode.isNotEmpty) return def.termCode;
    return settings.termCode;
  }

  ScheduleMetadata? scheduleMetaOf(String id) {
    for (final s in schedules) {
      if (s.id == id) return s;
    }
    return null;
  }

  ScheduleMetadata? get primaryScheduleMeta =>
      scheduleMetaOf(primaryScheduleId);

  ScheduleMetadata? get viewingScheduleMeta =>
      scheduleMetaOf(viewingScheduleId);

  /// 当前控制器所代表的课表元信息。
  ScheduleMetadata? get currentScheduleMeta => scheduleMetaOf(activeStorageId);

  /// 当前控制器是否为 WakeUp 导入的他人课表。
  bool get isImportedSchedule =>
      currentScheduleMeta?.isImportedSchedule == true;

  /// 判断指定课表是否属于「已过去的往年学期」（不再自动拉取更新）。
  bool isHistoricalSchedule(String id) {
    final meta = scheduleMetaOf(id);
    if (meta == null || !meta.isOwnSchedule) return false;
    if (id == kDefaultScheduleId) return false;
    final curr = currentTermCode;
    if (curr.isEmpty || meta.termCode.isEmpty) return true;
    return isHistoricalTerm(meta.termCode, currentTermCode: curr);
  }

  /// 当前课表页应绑定使用的控制器：看主课表时直接复用 [instance]，看其他课表时返回对应子控制器。
  TimetableController get viewingController {
    if (_manager != null) return _manager.viewingController;
    if (_viewingScheduleId == _primaryScheduleId) return this;
    return _scopedControllers[_viewingScheduleId] ??= TimetableController._(
      _viewingScheduleId,
      this,
    );
  }

  /// 获取指定课表对应的控制器（主课表返回主控制器，其余课表确保加载后返回子控制器）。
  Future<TimetableController> controllerForSchedule(String scheduleId) async {
    final host = _manager ?? this;
    await host.ensureStarted();
    if (scheduleId == host._primaryScheduleId) return host;
    return host._ensureScopedController(scheduleId);
  }

  String _deriveDefaultScheduleName() {
    final storedName = _snapshot.settings.scheduleName.trim();
    if (storedName.isNotEmpty && storedName != '我的课表') {
      return storedName;
    }
    final term = _snapshot.settings.termCode.trim();
    return term.isNotEmpty ? formatTermScheduleName(term) : '当前学期';
  }

  static Map<String, Object?> _savedResultFields(Object? result) => {
    'saved': result != null,
    'outcome': result == null ? 'rejected' : 'success',
  };

  bool _started = false;
  Future<void>? _starting;
  bool _initialized = false;

  /// 本地启动已成功完成，重复进入页面可直接构建现有课程。
  bool get isInitialized => _initialized;

  TimetableSnapshot _snapshot = const TimetableSnapshot();
  final _viewingWeekNotifier = _ViewingWeekNotifier(1);

  /// 上次 [followCurrentWeekIfChanged] 观察到的 [currentWeek]。
  /// 变了才把 [viewingWeek] 拉回本周；同周内手动翻周不打断。
  int? _lastSeenCurrentWeek;
  DateTime? _lastSeenDate;
  Duration? _lastSeenTimeZoneOffset;
  int _scheduleVersion = 0;
  int _scheduleContentVersion = 0;

  /// 课表内容/影响排程设置的版本号（供通知与小组件去重）。
  int get scheduleVersion => _scheduleVersion;

  /// 仅在课表内容、日程、调课、同步、主课表切换等非纯设置变更时递增的版本号
  /// （供提醒服务区分小组件纯展示设置与实际课程/日程变化）。
  int get scheduleContentVersion => _scheduleContentVersion;

  // ---- 细粒度只读状态通知切片（唯一写入者：TimetableController）----
  _LazyTodayViewNotifier? _todayViewNotifier;
  Object? _todaySnapshotBaselineKey;
  Object? _todaySnapshotKey;
  TodayViewSnapshot? _todaySnapshot;
  Object? _customNowTodaySnapshotKey;
  TodayViewSnapshot? _customNowTodaySnapshot;

  /// 测试用：记录 [TodayViewSnapshot] 实际派生重算的次数，用于断言无关状态不重算。
  @visibleForTesting
  int debugTodaySnapshotComputeCount = 0;

  _DerivedSliceNotifier<TimetableSyncState>? _syncStateNotifier;
  _DerivedSliceNotifier<TimetableAppearanceState>? _appearanceNotifier;
  _DerivedSliceNotifier<TimetableScheduleViewState>? _scheduleViewNotifier;
  _DerivedSliceNotifier<TimetableHostState>? _hostStateNotifier;

  /// 首页今日/明日卡片的细粒度派生快照通道。
  ///
  /// 仅在影响首页卡片的精确失效条件变化时通知，同步进度、浏览周次、非首页设置
  /// 与仅切换课表页浏览课表均不唤醒监听者。
  ValueListenable<TodayViewSnapshot> get todayViewListenable =>
      _todayViewNotifier ??= _LazyTodayViewNotifier(this);

  /// 同步进度、加载与登录态切片通道。
  ValueListenable<TimetableSyncState> get syncStateListenable =>
      _syncStateNotifier ??= _DerivedSliceNotifier<TimetableSyncState>(
        _buildSyncState,
      );

  /// 外观、色卡、网格视觉配置切片通道。
  ValueListenable<TimetableAppearanceState> get appearanceListenable =>
      _appearanceNotifier ??= _DerivedSliceNotifier<TimetableAppearanceState>(
        _buildAppearanceState,
      );

  /// 周课表结构与内容切片通道。
  ValueListenable<TimetableScheduleViewState> get scheduleViewListenable =>
      _scheduleViewNotifier ??=
          _DerivedSliceNotifier<TimetableScheduleViewState>(
            _buildScheduleViewState,
          );

  /// 多课表宿主选择（主课表/浏览课表/课表列表数）切片通道。
  ValueListenable<TimetableHostState> get hostStateListenable =>
      _hostStateNotifier ??= _DerivedSliceNotifier<TimetableHostState>(
        _buildHostState,
      );

  TimetableSyncState _buildSyncState() => TimetableSyncState(
    loading: _loading,
    initialized: _initialized,
    manualSyncing: manualSyncing,
    syncStatus: _syncStatus,
    lastAutoSyncFailed: _lastAutoSyncFailed,
    statusMessage: _statusMessage,
    portalBound: _portalBound,
    portalSessionExpired: _portalSessionExpired,
    hasPendingChanges: _pendingChangeAlerts.isNotEmpty,
    syncedAt: _snapshot.syncedAt,
  );

  TimetableAppearanceState _buildAppearanceState() {
    final s = settings;
    return TimetableAppearanceState(
      paletteScheme: s.paletteScheme,
      backgroundColor: s.backgroundColor,
      customPalettes: customPalettes,
      cellOpacity: s.cellOpacity,
      cellOpacityCustomized: s.cellOpacityCustomized,
      cellTextColor: s.cellTextColor,
      periodHeight: s.periodHeight,
      cellRadius: s.cellRadius,
      fontScale: s.fontScale,
      headerTextSize: s.headerTextSize,
      showGridLines: s.showGridLines,
      showPeriodTimes: s.showPeriodTimes,
      showSaturday: s.showSaturday,
      showSunday: s.showSunday,
      showNonCurrentWeek: s.showNonCurrentWeek,
      weekStartsOnMonday: s.weekStartsOnMonday,
      showLocation: s.showLocation,
      showTeacher: s.showTeacher,
      nodesPerDay: s.nodesPerDay,
      examColor: s.examColor,
      showWeather: s.showWeather,
      weatherIconWeight: s.weatherIconWeight,
    );
  }

  TimetableScheduleViewState _buildScheduleViewState() =>
      TimetableScheduleViewState(
        activeStorageId: activeStorageId,
        gridContentKey: weekGridContentKey,
        today: _today,
        weekOneStart: weekStartDate(1),
        totalWeeks: totalWeeks,
        currentWeek: currentWeek,
        currentDisplayWeek: currentDisplayWeek,
        weekPending: weekPending,
        hasCourses: hasCourses,
        hasScheduleEvents: _scheduleEvents.isNotEmpty,
        scheduleName: settings.scheduleName,
        isImportedSchedule: isImportedSchedule,
      );

  TimetableHostState _buildHostState() {
    final host = _manager ?? this;
    final meta = host.viewingScheduleMeta;
    return TimetableHostState(
      primaryScheduleId: host._primaryScheduleId,
      viewingScheduleId: host._viewingScheduleId,
      scheduleCount: host.schedules.length,
      viewingScheduleName: meta?.name,
      viewingIsImported: meta?.isImportedSchedule == true,
    );
  }

  Object _todayViewColorSignature() => (
    settings.paletteScheme,
    settings.examColor,
    customPalettes,
    courseColorMap,
    _userColors,
    _otherColors,
  );

  /// 影响 [TodayViewSnapshot] 的纯数据与配置签名（不含墙钟时刻）。
  Object _todayViewDataKey() {
    final s = settings;
    return (
      activeStorageId,
      isImportedSchedule,
      _snapshot.courses,
      _snapshot.periods,
      _manualCourses,
      _overrides,
      _courseEdits,
      _dateEdits,
      _daySwaps,
      _scheduleEvents,
      _examOverrides,
      s.termStartDate,
      s.maxWeeks,
      s.termStartFromJwxt,
      s.showTomorrowOnHome,
      s.homeMaxItems,
      s.showExams,
      _portalBound,
      _todayViewColorSignature(),
    );
  }

  /// 控制器写入触发的基线签名：包含数据、自然日与时区偏移（不含同日同分内的秒级抖动）。
  Object _todayViewStructuralKey(DateTime now) => (
    _todayViewDataKey(),
    DateTime(now.year, now.month, now.day),
    _timeZoneOffsetOf(now),
  );

  /// 包含分钟粒度的完整派生签名（用于定时分钟推进与缓存命中）。
  Object _todayViewMinuteKey(DateTime now) => (
    _todayViewDataKey(),
    DateTime(now.year, now.month, now.day),
    _timeZoneOffsetOf(now),
    now.hour * 60 + now.minute,
  );

  Object _todayViewExactKey(DateTime now) => (
    _todayViewDataKey(),
    now.year,
    now.month,
    now.day,
    now.hour,
    now.minute,
    now.second,
    _timeZoneOffsetOf(now),
  );

  /// 返回当前（或指定 [now]）的 [TodayViewSnapshot]；输入键未变时直接命中缓存、零重算。
  TodayViewSnapshot todayViewSnapshot({DateTime? now}) {
    if (now != null) {
      final exactKey = _todayViewExactKey(now);
      final cached = _customNowTodaySnapshot;
      if (cached != null && _customNowTodaySnapshotKey == exactKey) {
        return cached;
      }
      final built = _computeTodayViewSnapshot(now);
      _customNowTodaySnapshotKey = exactKey;
      _customNowTodaySnapshot = built;
      return built;
    }
    final currentNow = clock();
    final minuteKey = _todayViewMinuteKey(currentNow);
    final cached = _todaySnapshot;
    if (cached != null && _todaySnapshotKey == minuteKey) {
      return cached;
    }
    final built = _computeTodayViewSnapshot(currentNow);
    _todaySnapshotKey = minuteKey;
    if (_todayViewNotifier == null ||
        !_todayViewNotifier!.hasListeners ||
        _todaySnapshotBaselineKey == null) {
      _todaySnapshotBaselineKey = _todayViewStructuralKey(currentNow);
    }
    _todaySnapshot = built;
    return built;
  }

  /// 在仅发生时间推进（跨分钟、跨自然日或系统时区偏移变化）时检查并按需刷新
  /// [todayViewListenable]；返回本次是否触发了快照重建。
  bool refreshTodayViewIfNeeded({DateTime? now}) {
    final notifier = _todayViewNotifier;
    if (notifier == null || !notifier.hasListeners) {
      _todaySnapshotBaselineKey = null;
      return false;
    }
    final currentNow = now ?? clock();
    final minuteKey = _todayViewMinuteKey(currentNow);
    final structuralKey = _todayViewStructuralKey(currentNow);
    if (_todaySnapshot != null && _todaySnapshotKey == minuteKey) {
      _todaySnapshotBaselineKey = structuralKey;
      return false;
    }
    final built = _computeTodayViewSnapshot(currentNow);
    _todaySnapshotKey = minuteKey;
    _todaySnapshotBaselineKey = structuralKey;
    _todaySnapshot = built;
    notifier._notify();
    return true;
  }

  void _anchorTodayViewBaseline() {
    _todaySnapshotBaselineKey = _todayViewStructuralKey(clock());
  }

  void _syncTodayViewChannel() {
    final notifier = _todayViewNotifier;
    if (notifier == null || !notifier.hasListeners) {
      _todaySnapshotBaselineKey = null;
      return;
    }
    final now = clock();
    final structuralKey = _todayViewStructuralKey(now);
    if (_todaySnapshotBaselineKey == structuralKey) {
      return;
    }
    _todaySnapshotBaselineKey = structuralKey;
    _customNowTodaySnapshot = null;
    _customNowTodaySnapshotKey = null;
    final minuteKey = _todayViewMinuteKey(now);
    final built = _computeTodayViewSnapshot(now);
    _todaySnapshotKey = minuteKey;
    _todaySnapshot = built;
    notifier._notify();
  }

  TodayViewSnapshot _computeTodayViewSnapshot(DateTime now) {
    debugTodaySnapshotComputeCount++;
    final today = DateTime(now.year, now.month, now.day);
    final tzOffset = _timeZoneOffsetOf(now);
    final week = actualWeek(now);
    final items = todayCourses(now: now);
    final todayEvents = List<ScheduleEvent>.unmodifiable(
      scheduleEventsOn(today),
    );
    final entries = List<HomeEntry>.unmodifiable(
      mergeHomeEntries(this, items, todayEvents),
    );
    final pending = List<HomeEntry>.unmodifiable(
      entries.where((e) => !e.isDone(now)),
    );
    final maxItems = settings.homeMaxItems;
    final visible = List<HomeEntry>.unmodifiable(pending.take(maxItems));
    final allDone = entries.every((e) => e.isDone(now));

    final lastEnd = lastVisibleItemEndToday(now: now);
    final ended = lastEnd == null
        ? true
        : !now.isBefore(
            DateTime(
              now.year,
              now.month,
              now.day,
              lastEnd.hour,
              lastEnd.minute,
            ).add(const Duration(minutes: 1)),
          );

    final tomorrow = homeTomorrow(now: now);
    final tomorrowEvents =
        tomorrow.kind == HomeTomorrowKind.courses ||
            tomorrow.kind == HomeTomorrowKind.noClass
        ? List<ScheduleEvent>.unmodifiable(
            scheduleEventsOn(DateTime(today.year, today.month, today.day + 1)),
          )
        : const <ScheduleEvent>[];
    final hasVisibleEvents = _scheduleEvents.any(
      (e) => !e.isExam || settings.showExams,
    );
    final hasAnyCourses = hasCourses;
    final showTomorrowCard =
        (hasAnyCourses || hasVisibleEvents) &&
        ended &&
        (tomorrow.kind == HomeTomorrowKind.courses ||
            tomorrowEvents.isNotEmpty);
    final tomorrowEntries = showTomorrowCard
        ? List<HomeEntry>.unmodifiable(
            mergeHomeEntries(this, tomorrow.courses, tomorrowEvents),
          )
        : const <HomeEntry>[];
    final visibleTomorrow = showTomorrowCard
        ? List<HomeEntry>.unmodifiable(tomorrowEntries.take(maxItems))
        : const <HomeEntry>[];

    return TodayViewSnapshot(
      computedAt: now,
      today: today,
      timeZoneOffset: tzOffset,
      actualWeek: week,
      todayCourses: List<TodayCourseItem>.unmodifiable(items),
      todayEvents: todayEvents,
      todayEntries: entries,
      pendingTodayEntries: pending,
      visibleTodayEntries: visible,
      allTodayDone: allDone,
      todayEnded: ended,
      tomorrow: tomorrow,
      tomorrowEvents: tomorrowEvents,
      tomorrowEntries: tomorrowEntries,
      visibleTomorrowEntries: visibleTomorrow,
      hasCourses: hasAnyCourses,
      hasVisibleEvents: hasVisibleEvents,
      showTomorrowCard: showTomorrowCard,
      portalBound: _portalBound,
      maxItems: maxItems,
      colorSignature: _todayViewColorSignature(),
    );
  }

  void _syncFineGrainedChannels() {
    _syncTodayViewChannel();
    _syncStateNotifier?.sync();
    _appearanceNotifier?.sync();
    _scheduleViewNotifier?.sync();
    _hostStateNotifier?.sync();
  }

  @override
  void notifyListeners() {
    _syncFineGrainedChannels();
    super.notifyListeners();
  }

  Map<String, dynamic>? _preloadedCourseColorsRaw;
  Map<String, dynamic>? _preloadedSyncChangesRaw;
  bool _loading = false;
  String? _statusMessage;
  bool _portalBound = false;
  PendingCourseOpen? _pendingOpen;
  TimetableSyncStatus _syncStatus = TimetableSyncStatus.idle;
  TimetableSyncFailure _syncFailure = TimetableSyncFailure.none;
  late final TimetableSyncCoordinator _syncCoordinator =
      TimetableSyncCoordinator(clock: () => syncClock());
  Future<TimetableSyncOutcome?>? get _syncInFlight =>
      _syncCoordinator.syncInFlight;
  set _syncInFlight(Future<TimetableSyncOutcome?>? value) =>
      _syncCoordinator.syncInFlight = value;
  int get _portalBindingRevision => _syncCoordinator.portalBindingRevision;

  /// 最近一次成功同步写入的变动结果（含待弹窗列表）；失败或无 diff 为 null。
  TimetableSyncDiffResult? lastSyncDiff;

  final _pendingChangeAlerts = <String, TimetableChangeRecord>{};
  int _changeAlertRevision = 0;
  bool _jwxtExamsBaselinePending = false;

  /// 变动提醒所属的课表生命周期，防止旧弹窗确认新课表的记录。
  int get changeAlertRevision => _changeAlertRevision;

  /// 累计尚未通知的记录，按检测时间升序，包含重启恢复与多轮后台同步。
  List<TimetableChangeRecord> get pendingChangeAlerts {
    final list = _pendingChangeAlerts.values.toList()
      ..sort((a, b) => a.time.compareTo(b.time));
    return List.unmodifiable(list);
  }

  bool _matchesCurrentTerm(String recordTerm) {
    final rec = recordTerm.trim();
    final cur = settings.termCode.trim();
    if (rec.isEmpty || cur.isEmpty) return true;
    return rec == cur;
  }

  void _mergePendingChanges(Iterable<TimetableChangeRecord> records) {
    for (final record in records) {
      if (!record.notified && _matchesCurrentTerm(record.xnxqdm)) {
        _pendingChangeAlerts[record.fingerprint] = record;
      }
    }
  }

  bool get _hasStoredBaseline =>
      _snapshot.syncedAt != null ||
      _snapshot.courses.isNotEmpty ||
      _scheduleEvents.any((e) => e.isFromJwxt && e.isExam);

  Future<void> _reloadPendingChanges({
    Map<String, dynamic>? preloadedChanges,
    bool resetRevision = false,
    bool replace = false,
  }) async {
    if (resetRevision) {
      _changeAlertRevision++;
      _pendingChangeAlerts.clear();
      lastSyncDiff = null;
    } else if (replace) {
      _pendingChangeAlerts.clear();
    }
    if (!_hasStoredBaseline) return;
    if (TimetableChangeLogStore.hasDebugMemory) {
      _mergePendingChanges(TimetableChangeLogStore.readUnnotifiedDebugMemory());
    } else if (preloadedChanges != null) {
      _mergePendingChanges(
        TimetableChangeLogStore.unnotifiedFrom(
          TimetableChangeLogStore.parseRecords(preloadedChanges),
        ),
      );
    } else {
      _mergePendingChanges(
        await _inScope(() => TimetableChangeLogStore.readUnnotified()),
      );
    }
  }

  /// 读取当前课表作用域下的全部变动记录（时间倒序），供变动记录页使用。
  Future<List<TimetableChangeRecord>> readChangeHistoryNewestFirst() =>
      _inScope(() => TimetableChangeLogStore.readNewestFirst());

  /// 仅确认实际展示的记录，不清掉弹窗显示期间新到的变动。
  Future<void> acknowledgeChangeAlerts(
    Iterable<String> fingerprints, {
    required int revision,
  }) async {
    if (revision != _changeAlertRevision) return;
    final confirmed = fingerprints.toSet();
    await _inScope(() => TimetableChangeLogStore.markNotified(confirmed));
    if (revision != _changeAlertRevision) return;
    _pendingChangeAlerts.removeWhere((fp, _) => confirmed.contains(fp));
    final diff = lastSyncDiff;
    if (diff != null) {
      final remaining = [
        for (final record in diff.toNotify)
          if (!confirmed.contains(record.fingerprint)) record,
      ];
      lastSyncDiff = remaining.isEmpty
          ? null
          : TimetableSyncDiffResult(
              allWritten: diff.allWritten,
              toNotify: remaining,
            );
    }
    notifyListeners();
  }

  Future<void> _resetSyncChanges() async {
    _changeAlertRevision++;
    _pendingChangeAlerts.clear();
    lastSyncDiff = null;
    await _inScope(() => TimetableChangeLogStore.clear());
  }

  List<Course> _manualCourses = const [];
  int _manualSeq = 0;

  // ---- 调课记录（教务课）----
  List<SlotOverride> _overrides = const [];
  List<Course>? _effJwxtSrc;
  List<SlotOverride>? _effOverridesSrc;
  AppliedOverrides? _effJwxt;
  Map<String, CourseEdit>? _effEditsSrc;

  final StreamController<ScheduleChangeReason> _scheduleChanged =
      StreamController<ScheduleChangeReason>.broadcast();

  /// 课表实际内容可能变化时触发：同步成功、拖动调课/恢复原位置、手动课增删改、
  /// 设置修改、解绑。提醒（设置 11）后续订阅它重排。
  Stream<ScheduleChangeReason> get scheduleChanged => _scheduleChanged.stream;

  void _fireScheduleChanged(ScheduleChangeReason r) {
    _scheduleVersion++;
    if (r != ScheduleChangeReason.settings) {
      _scheduleContentVersion++;
    }
    _scheduleChanged.add(r);
    if (_isPrimaryHost) unawaited(updateNextDayReminder());
  }

  /// 测试开关：开启后即使在 flutter_test 中也把明日提醒计算放进真实 Isolate.run。
  @visibleForTesting
  static bool debugBuildNextDayReminderInBackground = false;

  Future<void>? _nextDayReminderWork;
  int _nextDayReminderGeneration = 0;
  Timer? _nextDayReminderYieldTimer;
  Completer<void>? _nextDayReminderYieldDone;
  Object? _nextDayReminderConfigurationInputs;
  Map<String, Object?>? _nextDayReminderConfiguration;
  Object? _sentNextDayReminderInputs;
  Object? _sendingNextDayReminderInputs;
  Map<String, Object?>? _sentNextDayReminderConfiguration;

  /// 最近一次课程缓存构建中实际重新生成文案的通知日期，仅供测试验证增量计算。
  @visibleForTesting
  List<String> get debugNextDayReminderComputedDates =>
      (_nextDayReminderConfiguration?['_computedDates'] as List<String>?) ??
      const [];

  /// 打开课表时刷新全部天气预报；原生发送提醒时读取同一份缓存。
  Future<void> refreshNextDayReminderWeather(WeatherController weather) async {
    if (!_isPrimaryHost) return;
    await weather.ensureStarted(forceRefresh: true);
    await ensureStarted();
    await updateNextDayReminder();
  }

  /// 导入的主课表没有门户绑定，也按已登录生成提醒内容。
  bool get _loggedInForReminder =>
      _portalBound || primaryScheduleMeta?.isImportedSchedule == true;

  /// 当前主课表是否有可用作课表提醒的数据源（已绑定门户，或主课表为导入课表）。
  bool get hasPuActivities =>
      _scheduleEvents.any((e) => e.source == ScheduleSource.pu);

  bool get hasReminderScheduleSource => _loggedInForReminder;

  /// 当前控制器或其宿主是否为 [TimetableController.instance]。
  bool get isAttachedToPrimaryHost =>
      identical(_manager ?? this, TimetableController.instance);

  Object _nextDayReminderInputs() => (
    _nextDayReminderCourseInputs(),
    settings.nextDayWeatherMode,
    settings.nextDayWeatherTemperature,
  );

  Object _nextDayReminderCourseInputs() {
    return (
      _snapshot.courses,
      _snapshot.periods,
      _manualCourses,
      _overrides,
      _courseEdits,
      _daySwaps,
      _dateEdits,
      _scheduleEvents,
      settings.termStartDate,
      settings.maxWeeks,
      _loggedInForReminder,
      settings.nextDayReminderEnabled,
      settings.nextDayReminderMinute,
      _snapshot.syncedAt != null,
    );
  }

  /// 将套用调课、单日修改后的课程生成通知缓存，覆盖整个学期。
  /// 只排明日提醒，不读取 reminderEnabled（课前提醒开关）。
  ///
  /// 合并并发调用；按日期输入索引只重算受影响的文案，只发送变化的日期。
  /// 天气文案由原生读取缓存后拼接；计算期间课程变化时重新取最新状态。
  Future<void> updateNextDayReminder() {
    if (!_isPrimaryHost) return Future.value();
    if (_nextDayReminderWork case final work?) return work;
    final generation = _nextDayReminderGeneration;
    return _nextDayReminderWork = _updateNextDayReminder(generation)
        .whenComplete(() {
          if (generation == _nextDayReminderGeneration) {
            _nextDayReminderWork = null;
          }
        });
  }

  Future<void> _updateNextDayReminder(int generation) async {
    // 先让同一批状态变更合并，再计算；不引入长期防抖定时器。
    await Future<void>.value();
    while (generation == _nextDayReminderGeneration) {
      final inputs = _nextDayReminderInputs();
      if ((_sentNextDayReminderInputs == inputs &&
              _sendingNextDayReminderInputs == null) ||
          _sendingNextDayReminderInputs == inputs) {
        return;
      }
      final courseInputs = _nextDayReminderCourseInputs();
      final configuration = _nextDayReminderConfigurationInputs == courseInputs
          ? _nextDayReminderConfiguration
          : await _buildNextDayReminderConfiguration(inputs, generation);
      if (generation != _nextDayReminderGeneration) return;
      if (configuration == null || inputs != _nextDayReminderInputs()) {
        continue;
      }
      // 已关闭的配置不需要持有旧课程，避免解绑后由缓存延长课程对象寿命。
      if (configuration['enabled'] == true) {
        _nextDayReminderConfigurationInputs = courseInputs;
        _nextDayReminderConfiguration = configuration;
      } else {
        _nextDayReminderConfigurationInputs = null;
        _nextDayReminderConfiguration = null;
      }
      final payloads = configuration['payloads'] as Map<String, Object?>;
      final complete = {
        'enabled': configuration['enabled'],
        'minuteOfDay': configuration['minuteOfDay'],
        'payloads': payloads,
        'weatherMode': settings.nextDayWeatherMode.name,
        'weatherTemperature': settings.nextDayWeatherTemperature,
      };
      // 原生写入尚未回执时，新状态必须覆盖在途内容（包括用户改回原值）。
      final previous = _sendingNextDayReminderInputs == null
          ? _sentNextDayReminderConfiguration
          : null;
      final previousPayloads = previous?['payloads'] as Map<String, Object?>?;
      final changed = <String, Object?>{
        for (final entry in payloads.entries)
          if (!mapEquals(
            previousPayloads?[entry.key] as Map?,
            entry.value as Map,
          ))
            entry.key: entry.value,
      };
      final dates = payloads.keys.toList();
      if (previous != null &&
          changed.isEmpty &&
          previous['enabled'] == configuration['enabled'] &&
          previous['minuteOfDay'] == configuration['minuteOfDay'] &&
          previous['weatherMode'] == complete['weatherMode'] &&
          previous['weatherTemperature'] == complete['weatherTemperature'] &&
          listEquals(previousPayloads!.keys.toList(), dates)) {
        _sentNextDayReminderInputs = inputs;
        return;
      }
      _sendingNextDayReminderInputs = inputs;
      await NextDayReminderChannel.update(
        {...complete, 'payloads': changed, 'dates': dates},
        onCompleted: (saved) {
          if (generation != _nextDayReminderGeneration) return;
          if (_sendingNextDayReminderInputs == inputs) {
            _sendingNextDayReminderInputs = null;
          }
          if (saved && inputs == _nextDayReminderInputs()) {
            _sentNextDayReminderInputs = inputs;
            _sentNextDayReminderConfiguration = complete;
          }
        },
      );
      if (inputs == _nextDayReminderInputs()) return;
    }
  }

  Future<Map<String, Object?>?> _buildNextDayReminderConfiguration(
    Object inputs,
    int generation,
  ) async {
    final courseReminders =
        _loggedInForReminder &&
        settings.termStartDate != null &&
        (_snapshot.syncedAt != null || hasCourses);
    final enabled =
        settings.nextDayReminderEnabled && (courseReminders || hasPuActivities);
    var payloads = <String, Object?>{};
    var dayInputs = <String, String>{};
    var computedDates = <String>[];
    if (enabled) {
      // 一次生成整个学期的课程文案，原生无需后台启动 Flutter 续排。
      final snapshotArg = TimetableSnapshot(
        courses: _snapshot.courses,
        periods: periods,
        settings: _snapshot.settings,
        syncedAt: _snapshot.syncedAt,
      );
      final manualArg = _manualCourses;
      final overridesArg = _overrides;
      final courseEditsArg = _courseEdits;
      final daySwapsArg = _daySwaps;
      final dateEditsArg = _dateEdits;
      final loggedIn = courseReminders;
      final activities = _scheduleEvents.where((e) => e.isPuStart).toList();
      final total = totalWeeks;
      final previous = _nextDayReminderConfiguration;
      final previousPayloads =
          previous?['payloads'] as Map<String, Object?>? ?? const {};
      final previousDayInputs =
          previous?['_dayInputs'] as Map<String, String>? ?? const {};
      ({
        Map<String, Object?> payloads,
        Map<String, String> dayInputs,
        List<String> computedDates,
      })
      compute() => _computeNextDayReminderPayloads(
        totalWeeks: total,
        loggedIn: loggedIn,
        snapshot: snapshotArg,
        manualCourses: manualArg,
        overrides: overridesArg,
        courseEdits: courseEditsArg,
        daySwaps: daySwapsArg,
        dateEdits: dateEditsArg,
        activities: activities,
        previousPayloads: previousPayloads,
        previousDayInputs: previousDayInputs,
      );
      late ({
        Map<String, Object?> payloads,
        Map<String, String> dayInputs,
        List<String> computedDates,
      })
      result;
      if (!Platform.environment.containsKey('FLUTTER_TEST') ||
          debugBuildNextDayReminderInBackground) {
        result = await Isolate.run(compute);
        if (generation != _nextDayReminderGeneration ||
            inputs != _nextDayReminderInputs()) {
          return null;
        }
      } else {
        // FakeAsync 不推进 Isolate，保持让出一帧以合并同一轮事件里的连续变更，
        // 但只在临时独立实例中计算，不拷回/不覆盖主控制器的 _dayCells 缓存。
        final done = Completer<void>();
        _nextDayReminderYieldDone = done;
        _nextDayReminderYieldTimer = Timer(Duration.zero, done.complete);
        await done.future;
        if (identical(_nextDayReminderYieldDone, done)) {
          _nextDayReminderYieldDone = null;
          _nextDayReminderYieldTimer = null;
        }
        if (generation != _nextDayReminderGeneration ||
            inputs != _nextDayReminderInputs()) {
          return null;
        }
        result = compute();
      }
      payloads = result.payloads;
      dayInputs = result.dayInputs;
      computedDates = result.computedDates;
    }
    return {
      'enabled': enabled,
      'minuteOfDay': TimetableSettings.sanitizeNextDayMinute(
        settings.nextDayReminderMinute,
      ),
      'payloads': payloads,
      '_dayInputs': dayInputs,
      '_computedDates': computedDates,
    };
  }

  static ({
    Map<String, Object?> payloads,
    Map<String, String> dayInputs,
    List<String> computedDates,
  })
  _computeNextDayReminderPayloads({
    required List<ScheduleEvent> activities,
    required int totalWeeks,
    required bool loggedIn,
    required TimetableSnapshot snapshot,
    required List<Course> manualCourses,
    required List<SlotOverride> overrides,
    required Map<String, CourseEdit> courseEdits,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required Map<String, Object?> previousPayloads,
    required Map<String, String> previousDayInputs,
  }) {
    final helper = TimetableController._forReminderCompute(
      snapshot: snapshot,
      manualCourses: manualCourses,
      overrides: overrides,
      courseEdits: courseEdits,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
    );
    try {
      final payloads = <String, Object?>{};
      final dayInputs = <String, String>{};
      final computedDates = <String>[];
      final byDate = <String, List<ScheduleEvent>>{};
      for (final event in activities) {
        byDate
            .putIfAbsent(nextDayReminderDateKey(event.date), () => [])
            .add(event);
      }
      final dates = <DateTime>{};
      final start = helper.settings.termStartDate;
      if (loggedIn && start != null) {
        for (var offset = 0; offset < totalWeeks * 7; offset++) {
          dates.add(DateTime(start.year, start.month, start.day + offset - 1));
        }
      }
      for (final event in activities) {
        dates.add(
          DateTime(event.date.year, event.date.month, event.date.day - 1),
        );
      }
      // 先按实际周次给基础时段建立日期索引；不构建网格、不计算通知文案。
      // 覆盖层已由 combinedCourses 套用，单周挪动只改变原日与目标日的输入。
      final baseInputs = <String, List<Object?>>{};
      if (start != null) {
        for (final course in helper.combinedCourses) {
          final courseFields = course.toJson()..remove('slots');
          for (final slot in course.slots) {
            if (slot.day < 1 || slot.day > 7) continue;
            final slotFields = slot.toJson()
              ..remove('weeks')
              ..remove('weeksLabel')
              ..remove('splitFrom');
            // 整天调课允许从学期外日期调入，依赖索引须包含这些源时段。
            for (var week = 1; week <= slot.weeks.length; week++) {
              if (!slot.hasClassInWeek(week)) continue;
              final date = DateTime(
                start.year,
                start.month,
                start.day + (week - 1) * 7 + slot.day - 1,
              );
              baseInputs
                  .putIfAbsent(nextDayReminderDateKey(date), () => [])
                  .add([courseFields, slotFields]);
            }
          }
        }
      }
      Object? sourceInputs(DateTime date) =>
          baseInputs[nextDayReminderDateKey(
            swapPartnerIn(daySwaps, date) ?? date,
          )];
      final globalInputs = jsonEncode([
        loggedIn,
        start?.toIso8601String(),
        totalWeeks,
        helper.periods.map((p) => p.toJson()).toList(),
      ]);
      for (final eve in dates.toList()..sort()) {
        final tomorrow = DateTime(eve.year, eve.month, eve.day + 1);
        final week = helper.actualWeek(tomorrow);
        final outsideTerm = week == null || week < 1 || week > totalWeeks;
        final key = nextDayReminderDateKey(eve);
        final relevantEdits = [
          for (final edit in dateEdits)
            if ((edit.scope == DateEditScope.oneDay &&
                    (isSameDate(edit.date, tomorrow) ||
                        (!edit.isDelete &&
                            edit.movesToOtherDate &&
                            isSameDate(edit.targetDate, tomorrow)))) ||
                (edit.isWeeksScoped &&
                    edit.weeks.contains(week) &&
                    edit.date.weekday == tomorrow.weekday) ||
                (edit.isWeekdayMatch &&
                    edit.isDelete &&
                    edit.weekday == tomorrow.weekday))
              [
                edit.toJson(),
                if (edit.scope == DateEditScope.oneDay &&
                    edit.movesToOtherDate &&
                    isSameDate(edit.targetDate, tomorrow))
                  sourceInputs(edit.date),
              ],
        ];
        final signature =
            '$globalInputs${jsonEncode([outsideTerm ? null : sourceInputs(tomorrow), outsideTerm ? null : relevantEdits, byDate[nextDayReminderDateKey(tomorrow)]?.map((e) => e.toJson()).toList()])}';
        dayInputs[key] = signature;
        if (previousDayInputs[key] == signature &&
            previousPayloads.containsKey(key)) {
          payloads[key] = previousPayloads[key];
          continue;
        }
        computedDates.add(key);
        final courses = outsideTerm
            ? const <TodayCourseItem>[]
            : helper.coursesOnDate(tomorrow);
        final payload = buildNextDayReminder(
          tomorrow: tomorrow,
          courses: courses,
          periods: helper.periods,
          startTimeOf: (item) =>
              helper.timeForSlot(item.course, item.slot, date: tomorrow).start,
          loggedIn: loggedIn,
          hasCache: true,
          outsideTerm: outsideTerm,
        );
        final items = byDate[nextDayReminderDateKey(tomorrow)];
        if (items != null) {
          items.sort((a, b) => a.start.compareTo(b.start));
          final summary = items
              .map((e) => '${e.start.format()} ${e.title}')
              .join('、');
          final withCourses =
              loggedIn && !outsideTerm && courses.isNotEmpty && payload != null;
          payloads[nextDayReminderDateKey(eve)] = NextDayReminderPayload(
            withCourses ? payload.title : '明天有 PU 活动',
            withCourses ? '${payload.body}；PU 活动：$summary' : summary,
          ).toJson();
        } else if (payload != null) {
          payloads[nextDayReminderDateKey(eve)] = payload.toJson();
        }
      }
      return (
        payloads: payloads,
        dayInputs: dayInputs,
        computedDates: computedDates,
      );
    } finally {
      helper.dispose();
    }
  }

  final StreamController<TimetableSyncOutcome> _syncOutcomes =
      StreamController<TimetableSyncOutcome>.broadcast();

  /// 广播教务同步结果，供课表提醒服务重新安排通知。
  /// 手动刷新提示由发起页等 [manualSync] 返回整批结果后统一展示。
  Stream<TimetableSyncOutcome> get syncOutcomes => _syncOutcomes.stream;

  TimetableSyncOutcome? _lastSyncOutcome;

  /// 最近一次同步的结果（本次进程内；未同步过 / 解绑后为 null）。
  TimetableSyncOutcome? get lastSyncOutcome => _lastSyncOutcome;

  bool _lastAutoSyncFailed = false;

  /// 最近一次自动同步（冷启动 / 网络恢复 / 打开课表页）失败后为 true；
  /// 之后任意一次同步成功（含手动、登录）即清除。不持久化。失败原因见
  /// [syncFailure] / [lastSyncOutcome]。
  bool get lastAutoSyncFailed => _lastAutoSyncFailed;

  bool _portalSessionExpired = false;

  /// 门户 / 教务登录已过期：任意一次同步（自动或手动）因
  /// [TimetableSyncFailure.sessionExpired] 失败后为 true；登录成功
  /// （[onLoginSucceeded]）、解绑、任意一次同步成功后清除。持久化在
  /// `sync_state.json`（重启后仍在）。变化时 notifyListeners。
  bool get portalSessionExpired => _portalSessionExpired;

  Future<void> _setPortalSessionExpired(bool value) async {
    if (_portalSessionExpired == value) return;
    _portalSessionExpired = value;
    try {
      await ScheduleStore.savePortalSessionExpired(value);
    } catch (_) {
      // 写盘失败不影响内存状态与同步结果。
    }
    notifyListeners();
  }

  /// 下一次 [syncFromJwxt] 是否算自动同步（由触发入口设置，开始同步时取走）。
  bool get _nextSyncAuto => _syncCoordinator.nextSyncAuto;
  set _nextSyncAuto(bool value) => _syncCoordinator.nextSyncAuto = value;

  /// 套用调课记录后的教务课程（缓存；教务数据或记录变化时重算）。
  /// 再套编辑/删除覆盖层（[applyCourseEdits]）。
  AppliedOverrides get _applied {
    if (_effJwxt == null ||
        !identical(_effJwxtSrc, _snapshot.courses) ||
        !identical(_effOverridesSrc, _overrides) ||
        !identical(_effEditsSrc, _courseEdits)) {
      _effJwxtSrc = _snapshot.courses;
      _effOverridesSrc = _overrides;
      _effEditsSrc = _courseEdits;
      final moved = applySlotOverrides(_snapshot.courses, _overrides);
      _effJwxt = AppliedOverrides(
        applyCourseEdits(moved.courses, _snapshot.courses, _courseEdits),
        moved.orphanIds,
      );
    }
    return _effJwxt!;
  }

  /// 当前所有调课记录（只读）。
  List<SlotOverride> get slotOverrides => List.unmodifiable(_overrides);

  /// 找不到原课/原时段（或 SKZC 对不上）、暂不渲染的记录 id。解绑后保留；
  /// 下次同步成功时按 [staleOverrideIds] 删除。
  Set<String> get orphanedOverrideIds => _applied.orphanIds;

  /// 当前课表快照；导入课表的课程也保存在这里。
  TimetableSnapshot get snapshot => _snapshot;

  /// 教务同步课程（只读，不含本地导入）。
  List<Course> get jwxtCourses => isImportedSchedule
      ? const []
      : List.unmodifiable(
          _snapshot.courses.where(
            (course) => course.source == CourseSource.jwxt,
          ),
        );

  /// 用户手动课程（独立持久化，同步/退出登录不覆盖）。
  List<Course> get manualCourses => List.unmodifiable(_manualCourses);

  Map<String, int>? _colorMap;

  /// item 9：用户自选课程色（课程 id → 原始 ARGB），见 [TimetableStore.readUserCourseColors]。
  Map<String, int> _userColors = const {};
  List<CoursePaletteDefinition> _customPalettes = const [];

  /// 用户已保存的自定义色卡（由主控制器统一持有，全局共享）。
  List<CoursePaletteDefinition> get customPalettes =>
      (_manager ?? this)._customPalettes;

  /// 全部可选色卡（内置预设在前，用户自定义色卡在后）。
  List<CoursePaletteDefinition> get allPalettes => [
    ...kBuiltinCoursePalettes,
    ...customPalettes,
  ];

  /// 当前生效的课表色卡（内置预设或用户自定义色卡；缺失时回退默认晴空清透）。
  CoursePaletteDefinition get activePalette =>
      paletteForScheme(settings.paletteScheme);

  /// 按指定方案 ID 解析对应的色卡定义（供外观实时预览复用）。
  CoursePaletteDefinition paletteForScheme(String scheme) =>
      resolveCoursePalette(scheme, customPalettes);

  /// 当前课表是否存在用户手动覆盖的单门课颜色。
  bool get hasAnyUserCourseColors => _userColors.isNotEmpty;
  Future<void> _appearanceWrites = Future.value();
  TimetableSettings? _pendingSettings;
  int _settingsWriteRevision = 0;
  final _settingsWriteKeyRevisions = <String, int>{};

  Future<void> _serializeAppearance(Future<void> Function() action) {
    final result = _appearanceWrites.then((_) => action());
    _appearanceWrites = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// [c] 的用户自选色（原始 ARGB）；没选过为 null。
  int? userColorOf(Course c) {
    if (c.useDefaultColor) return null;
    if (c.occurrenceColor != null) return c.occurrenceColor;
    if (c.slots.length == 1) {
      final slot = c.slots.single;
      if (slot.useDefaultColor) return null;
      if (slot.color != null) return slot.color;
    }
    return _userColors[c.id];
  }

  /// 设 / 清（[color] 为 null，即「恢复默认」）某门课的自选色并落盘。不重算其他课的颜色。
  Future<void> setUserCourseColor(
    String courseId,
    int? color,
  ) => _serializeAppearance(() async {
    final next = Map<String, int>.of(_userColors);
    if (color == null) {
      next.remove(courseId);
    } else {
      next[courseId] = color | 0xFF000000;
    }
    List<Course>? nextManual;
    Map<String, CourseEdit>? nextCourseEdits;
    List<CourseDateEdit>? nextDateEdits;
    // 详情页选择“所有课程”颜色时，覆盖该课程各时段已有的局部颜色。
    final manual = manualCourseById(courseId);
    if (manual != null &&
        manual.slots.any((s) => s.color != null || s.useDefaultColor)) {
      nextManual = [
        for (final course in _manualCourses)
          if (course.id == courseId)
            course.copyWith(
              slots: [
                for (final slot in course.slots)
                  slot.copyWith(clearColor: true, useDefaultColor: false),
              ],
            )
          else
            course,
      ];
    }
    final courseEdit = _courseEdits[courseId];
    if (courseEdit != null &&
        (courseEdit.slotEdits.any(
              (e) => e.replacements.any(
                (p) => p.color != null || p.useDefaultColor,
              ),
            ) ||
            courseEdit.addedSlots.any(
              (p) => p.color != null || p.useDefaultColor,
            ))) {
      CourseSlotPatch clearPatchColor(CourseSlotPatch patch) =>
          CourseSlotPatch.tryParse({
            ...patch.toJson(),
            'color': null,
            'useDefaultColor': false,
          })!;
      nextCourseEdits = {
        ..._courseEdits,
        courseId: courseEdit.copyWith(
          slotEdits: [
            for (final edit in courseEdit.slotEdits)
              CourseSlotEdit(
                original: edit.original,
                originalWeeks: edit.originalWeeks,
                replacements: [
                  for (final patch in edit.replacements) clearPatchColor(patch),
                ],
              ),
          ],
          addedSlots: [
            for (final patch in courseEdit.addedSlots) clearPatchColor(patch),
          ],
        ),
      };
    }
    // 应用到全局时清除这门课的局部颜色，保留备注、调课等其他修改。
    if (_dateEdits.any(
      (e) => e.courseId == courseId && (e.color != null || e.useDefaultColor),
    )) {
      nextDateEdits = [
        for (final e in _dateEdits)
          if (e.courseId != courseId || (e.color == null && !e.useDefaultColor))
            e
          else if (!e
              .copyWith(clearColor: true, useDefaultColor: false)
              .isEmpty)
            e.copyWith(clearColor: true, useDefaultColor: false),
      ];
    }
    // 全局色与被清除的局部颜色一起保存，任一文件失败都不提前改内存。
    await _inScope(
      () => TimetableStore.writeBatch(() async {
        await TimetableStore.saveUserCourseColors(next);
        if (nextManual != null) {
          await TimetableStore.saveManualCourses(nextManual);
        }
        if (nextCourseEdits != null) {
          await ScheduleStore.saveCourseEdits(nextCourseEdits);
        }
        if (nextDateEdits != null) {
          await ScheduleStore.saveCourseDateEdits(nextDateEdits);
        }
      }),
    );
    _userColors = next;
    if (nextManual != null) _manualCourses = List.unmodifiable(nextManual);
    if (nextCourseEdits != null) {
      _courseEdits = Map.unmodifiable(nextCourseEdits);
    }
    if (nextDateEdits != null) _dateEdits = List.unmodifiable(nextDateEdits);
    _scheduleVersion++;
    notifyListeners();
    _fireScheduleChanged(ScheduleChangeReason.courseEdit);
  });

  /// 自动配色跳过用户自选色的课（不占色号）。
  bool _autoColored(Course c) => !_userColors.containsKey(c.id);
  List<Course>? _colorMapJwxt;
  String? _colorMapPaletteId;

  /// 全学期配色表（按课名，见 [assignCourseColors]），持久化在
  /// `timetable/course_colors.json`（[TimetableStore.saveCourseColors]）。
  ///
  /// 颜色稳定规则：拖动 / 恢复原位置 / 拆分时段 / 编辑手动课 / 解绑 / 重启都不改任何课的颜色。
  /// 只在教务同步（教务快照变化）、手动课增删、换配色方案时重算（[_recomputeColors]）。
  ///
  /// 启动时直接读盘上的表（方案一致时），不重建。只有表缺失/损坏/方案不符，或测试
  /// 直接注入快照时才惰性重建（[_buildFallbackColorMap]）。
  Map<String, int> get courseColorMap {
    final palette = activePalette;
    if (_colorMap == null ||
        !identical(_colorMapJwxt, _snapshot.courses) ||
        _colorMapPaletteId != palette.id) {
      _colorMapJwxt = _snapshot.courses;
      _colorMapPaletteId = palette.id;
      _colorMap = _buildFallbackColorMap(palette);
    }
    return _colorMap!;
  }

  List<Course> _userOccupiedCourses() => [
    for (final c in _snapshot.courses)
      if (!_autoColored(c)) c,
    for (final c in _manualCourses)
      if (!_autoColored(c)) c,
  ];

  /// 无可用配色表时重建一次：教务课按原始位置（忽略调课记录）；手动课已存的
  /// [Course.assignedColorIndex] 当固定色参与、不重新顺延。手动课与教务课同名时
  /// 不拿手动课的 assignedColorIndex 去固定该课名（否则改名成教务课名的手动课
  /// 会抢走教务课的颜色），只参与相邻判断。
  Map<String, int> _buildFallbackColorMap(CoursePaletteDefinition palette) {
    final jwxtNames = {
      for (final c in _snapshot.courses) normalizeCourseName(c.name),
    };
    return assignCourseColors(
      [
        ..._snapshot.courses.where(_autoColored),
        for (final c in _manualCourses.where(_autoColored))
          c.colorIndex == null &&
                  c.assignedColorIndex != null &&
                  !jwxtNames.contains(normalizeCourseName(c.name))
              ? c.copyWith(colorIndex: c.assignedColorIndex)
              : c,
      ],
      paletteColors: palette.colors,
      userColors: _userColors,
      userOccupiedCourses: _userOccupiedCourses(),
    );
  }

  /// 全量重算配色（手动课只固定用户自选色号），把结果写回手动课的
  /// [Course.assignedColorIndex]（仅内存；调用方负责落盘 manual_courses.json），
  /// 并总是写 course_colors.json。返回手动课是否有变化。
  Future<bool> _recomputeColors() async {
    final palette = activePalette;
    final map = assignCourseColors(
      [
        // 教务原始位置，不套调课记录；用户自选色的课作为占用参考，不写进 map（item 9）。
        ..._snapshot.courses.where(_autoColored),
        for (final c in _manualCourses.where(_autoColored))
          c.copyWith(clearAssignedColor: true),
      ],
      paletteColors: palette.colors,
      userColors: _userColors,
      userOccupiedCourses: _userOccupiedCourses(),
    );
    _colorMap = map;
    _colorMapJwxt = _snapshot.courses;
    _colorMapPaletteId = palette.id;
    final changed = _writeAssigned(map, onlyMissing: false);
    await _inScope(() => TimetableStore.saveCourseColors(palette.id, map));
    return changed;
  }

  bool _writeAssigned(Map<String, int> map, {required bool onlyMissing}) {
    var changed = false;
    final next = [
      for (final c in _manualCourses)
        if (c.colorIndex != null ||
            (onlyMissing && c.assignedColorIndex != null))
          c
        else
          () {
            final v =
                map[normalizeCourseName(c.name)] ??
                (onlyMissing ? _colorForOne(c) : null);
            if (v == null || v == c.assignedColorIndex) return c;
            changed = true;
            return c.copyWith(assignedColorIndex: v);
          }(),
    ];
    if (changed) _manualCourses = next;
    return changed;
  }

  /// 只给 [target] 这门手动课算一个自动色号：教务课固定在当前配色表的颜色，其他
  /// 手动课固定在 colorIndex ?? assignedColorIndex（都没有时用当前显示色），
  /// [target] 不带任何色号参与顺延。不改配色表、不改任何其他课。
  int _colorForOne(Course target) {
    final palette = activePalette;
    final map = assignCourseColors(
      [
        for (final c in _snapshot.courses)
          if (_autoColored(c)) c.copyWith(colorIndex: colorIndexOf(c)),
        for (final c in _manualCourses)
          if (c.id != target.id && _autoColored(c))
            c.copyWith(
              colorIndex:
                  c.colorIndex ?? c.assignedColorIndex ?? colorIndexOf(c),
            ),
        target.copyWith(clearColor: true, clearAssignedColor: true),
      ],
      paletteColors: palette.colors,
      userColors: _userColors,
      userOccupiedCourses: [
        for (final c in _userOccupiedCourses())
          if (c.id != target.id) c,
      ],
    );
    return map[normalizeCourseName(target.name)] ??
        (target.resolvedColorIndex % palette.length);
  }

  /// 旧数据（缺 [Course.assignedColorIndex]）：已存的当固定色，缺的从已加载的配色表
  /// 取（表里没有这门课名时只给它单独算一次）。返回是否需要落盘。
  bool _fillMissingAssignedColors() {
    if (!_manualCourses.any(
      (c) => c.colorIndex == null && c.assignedColorIndex == null,
    )) {
      return false;
    }
    return _writeAssigned(courseColorMap, onlyMissing: true);
  }

  /// 课程最终色号（0-based，与查看周无关）。
  ///
  /// 手动色号直接返回；否则查 [courseColorMap]：相邻（同天节次相接/重叠，或同节次
  /// 左右相邻两天，且周次有交集）两门课色号相同或属于当前方案近似对表
  /// （[kNearColorPairs]，A 柔和 13 对）时，课名排序靠后的那门顺延。渲染时计算，不落盘。
  int colorIndexOf(Course c) =>
      c.colorIndex ??
      (c.isManual ? c.assignedColorIndex : null) ??
      courseColorMap[normalizeCourseName(_colorNameOf(c))] ??
      c.resolvedColorIndex;

  /// 配色用课名：教务课总用教务原课名（改名 / 单日改名不换色），手动课用存储的课名。
  /// 配色用课名（教务用原课名，手动用存储名）。自动色哈希用此名。
  String colorNameOf(Course c) => _colorNameOf(c);

  String _colorNameOf(Course c) {
    if (c.isManual) return manualCourseById(c.id)?.name ?? c.name;
    return _jwxtCourseById(c.id)?.name ?? c.name;
  }

  /// 学期级冲突：与 [candidate] 同星期、节次重叠且周次相交的课程（教务+手动，跳过隐藏）。
  /// 编辑已有课程时传 [excludeId] 或 [excludeIds] 排除自身。
  List<Course> conflictsFor(
    CourseSlot candidate, {
    String? excludeId,
    Set<String>? excludeIds,
  }) => courseConflicts(
    combinedCourses,
    candidate,
    excludeId: excludeId,
    excludeIds: excludeIds,
  );

  /// 解析 [target] 所属的同课程吸附分组（按课程号或归一化课名聚合）。
  CourseGroup courseGroupOf(Course target) =>
      resolveCourseGroup(combinedCourses, target);

  /// 计算 [target] 所属课程组在本学期的总大节数与剩余大节数（按当前真实时刻计）。
  CourseGroupProgress courseProgressOf(Course target, {DateTime? now}) =>
      computeCourseGroupProgress(
        group: courseGroupOf(target),
        totalWeeks: totalWeeks,
        hasTermStart: !weekPending,
        now: now ?? clock(),
        cellsForDay: cellsForDay,
        periods: periods,
      );

  Object? _combinedCourseSources;
  List<Course> _combinedCourses = const [];

  /// 网格展示用合并列表：教务在前、手动在后；源数据变化时才重新合并。
  List<Course> get combinedCourses {
    final applied = _applied.courses;
    final sources = (applied, _manualCourses);
    if (_combinedCourseSources != sources) {
      _combinedCourseSources = sources;
      _combinedCourses = List.unmodifiable([...applied, ..._manualCourses]);
    }
    return _combinedCourses;
  }

  /// 同 [combinedCourses]（周视图/首页使用）。
  List<Course> get courses => combinedCourses;

  /// 周网格内容的变化标识，仅供界面比较，不包含临时浏览周或同步进度。
  /// 所有内容和配色集合均以新引用替换；布局尺寸、主题和系统日期由界面监听。
  Object get weekGridContentKey => (
    activeStorageId,
    _snapshot,
    _manualCourses,
    _overrides,
    _courseEdits,
    _daySwaps,
    _dateEdits,
    _scheduleEvents,
    _examOverrides,
    _userColors,
    _otherColors,
    courseColorMap,
  );

  /// 学期固定为 20 周，不随课程或考试安排变化，无课周也可浏览。
  int get totalWeeks => kDefaultTotalWeeks;

  /// 课程变动后把浏览周钳回 1..totalWeeks（页面无需自行处理）。
  void _clampViewingWeek() {
    _viewingWeekNotifier.value = _viewingWeekNotifier.value.clamp(
      1,
      totalWeeks,
    );
  }

  /// 每学期固定的总周数。
  static const kDefaultTotalWeeks = 20;

  /// 已废弃：请用 [totalWeeks]。
  @Deprecated('Use totalWeeks')
  int get maxWeeks => totalWeeks;

  /// 最近一次教务同步状态。
  TimetableSyncStatus get syncStatus => _syncStatus;

  /// 最近一次同步失败原因（同步开始/成功时为 none）。
  TimetableSyncFailure get syncFailure => _syncFailure;

  /// 最近一次同步成功。
  bool get statusIsSuccess => _syncStatus == TimetableSyncStatus.success;

  /// 是否已绑定门户凭据（测试可替换）。
  @visibleForTesting
  static Future<bool> Function() bindingCheck = PortalIdentity.isBound;

  /// 由学号前 4 位推导的入学年份（测试可替换；未绑定或解析失败返回 null）。
  @visibleForTesting
  static Future<int?> Function() enrollmentYearCheck =
      _defaultEnrollmentYearCheck;

  static Future<int?> _defaultEnrollmentYearCheck() async {
    return enrollmentYearFromStudentId(await PortalIdentity.studentId());
  }

  /// 测试用：替换教务拉取。
  @visibleForTesting
  static Future<TimetableSnapshot> Function(
    String term, {
    TimetableSettings? baseSettings,
  })
  fetchSnapshot = _defaultFetch;

  static Future<TimetableSnapshot> _defaultFetch(
    String term, {
    TimetableSettings? baseSettings,
  }) => TimetableRemoteSource.current.fetchTermSnapshot(
    term,
    baseSettings: baseSettings,
  );

  /// 测试用：替换教务考试拉取（第 11 条）。课表拉取成功后才调用；抛错 = 拉取失败
  /// （已有考试保留）；返回 null = 本次不拉（已有考试保留）。
  @visibleForTesting
  static Future<List<ScheduleEvent>?> Function(String term) fetchExams =
      _defaultFetchExams;

  /// 只在课表也走真实教务时才发考试请求：测试替换了 [fetchSnapshot] 却没替换
  /// [fetchExams] 时不发真实网络请求。
  static Future<List<ScheduleEvent>?> _defaultFetchExams(String term) async {
    if (!identical(fetchSnapshot, _defaultFetch)) return null;
    return TimetableRemoteSource.current.fetchExams(term);
  }

  /// 测试用：替换含展示元信息的教务考试拉取；设置后优先于 [fetchExams]。
  @visibleForTesting
  static Future<ExamFetchResult?> Function(String term)? fetchExamsWithMeta;

  /// 测试用：替换教务「暂未安排考务」课程拉取；失败时降级保留缓存，不影响已排考试同步。
  @visibleForTesting
  static Future<List<UnscheduledExamCourse>?> Function(String term)
  fetchUnscheduledExams = _defaultFetchUnscheduledExams;

  static Future<List<UnscheduledExamCourse>?> _defaultFetchUnscheduledExams(
    String term,
  ) async {
    if (!identical(fetchSnapshot, _defaultFetch)) return null;
    return TimetableRemoteSource.current.fetchUnscheduledExams(term);
  }

  static Future<ExamFetchResult?> _fetchExamResult(String term) async {
    final withMeta = fetchExamsWithMeta;
    if (withMeta != null) return withMeta(term);
    if (!identical(fetchExams, _defaultFetchExams)) {
      final list = await fetchExams(term);
      if (list == null) return null;
      return ExamFetchResult(exams: list);
    }
    if (!identical(fetchSnapshot, _defaultFetch)) return null;
    return TimetableRemoteSource.current.fetchExamsWithMeta(term);
  }

  /// 测试用：替换教务可选学期列表查询。
  @visibleForTesting
  static Future<List<JwxtTermOption>> Function() fetchAvailableTerms =
      _defaultFetchAvailableTerms;

  static Future<List<JwxtTermOption>> _defaultFetchAvailableTerms() async {
    if (!identical(fetchSnapshot, _defaultFetch)) return const [];
    return TimetableRemoteSource.current.fetchAvailableTerms();
  }

  /// 测试用：替换往年教务课表拉取。
  @visibleForTesting
  static Future<TimetableSnapshot> Function(
    String term, {
    TimetableSettings? baseSettings,
  })
  fetchHistoricalSnapshot = _defaultFetchHistoricalSnapshot;

  static Future<TimetableSnapshot> _defaultFetchHistoricalSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  }) => TimetableRemoteSource.current.fetchHistoricalTermSnapshot(
    term,
    baseSettings: baseSettings,
  );

  /// 作息表；快照为空时回退到校历默认作息，避免实验/体育连堂时刻算不出。
  List<PeriodTime> get periods =>
      _snapshot.periods.isEmpty ? defaultPeriods() : _snapshot.periods;
  TimetableSettings get settings => _snapshot.settings;

  /// 构造下一次设置编辑时使用的基线，包含排队中的选择。
  /// 展示、配色及提醒排程读取 [settings]，只使用已成功保存的状态。
  TimetableSettings get settingsForEditing => _pendingSettings ?? settings;

  /// 当前浏览周次的独立可监听对象；仅切换浏览周时通知，不唤醒监听整棵控制器的组件。
  ValueListenable<int> get viewingWeekListenable => _viewingWeekNotifier;

  int get viewingWeek => _viewingWeekNotifier.value;
  bool get loading => _loading;
  String? get statusMessage => _statusMessage;
  bool get portalBound => _portalBound;
  bool get hasCourses =>
      !_snapshot.isEmpty || _manualCourses.any((c) => !c.hidden);
  DateTime? get syncedAt => _snapshot.syncedAt;

  /// 「今天」（Asia/Shanghai），测试可替换。
  @visibleForTesting
  static DateTime Function() clock = TimetableApi.shanghaiNow;

  /// 测试可注入当前时区偏移（用于在 UTC 环境下稳定覆盖跨时区失效边界）。
  @visibleForTesting
  static Duration Function()? timeZoneOffsetProvider;

  static Duration _timeZoneOffsetOf(DateTime now) =>
      timeZoneOffsetProvider?.call() ?? now.timeZoneOffset;

  /// 北京时间的完整时刻，遵循测试时钟 [clock]。
  DateTime get now => clock();

  /// 当前日期（Asia/Shanghai 零点，遵循测试时钟 [clock]）。
  DateTime get today => _today;

  DateTime get _today {
    final t = clock();
    return DateTime(t.year, t.month, t.day);
  }

  /// 无可用开学日（无 dqzc、无可信缓存、无内置配置）：周次待同步，按第 1 周展示。
  bool get weekPending => settings.termStartDate == null;

  /// 按开学日推算的「本周」（教务教学周，周一开头）；无法推算时退回 1。
  int get currentWeek => _viewProjection.currentWeek(
    termStartDate: settings.termStartDate,
    today: _today,
  );

  /// [date] 所在的真实教学周（不钳制，可为 0/负数或 > totalWeeks）；
  /// 无开学日时返回 null。今日/明日课程按各自日期用它判定。
  int? actualWeek(DateTime date) =>
      _viewProjection.actualWeek(date, termStartDate: settings.termStartDate);

  /// 包含今天的周视图当前页周次；周日开头且今天为周日时落在下一教学周首列（teachingWeek + 1）。
  int get currentDisplayWeek => _viewProjection.currentDisplayWeek(
    termStartDate: settings.termStartDate,
    today: _today,
    weekStartsSunday: settings.weekStartsSunday,
  );

  /// [date] 所在的真实周视图显示页周次（不钳制）；无开学日时返回 null。
  int? actualDisplayWeek(DateTime date) => _viewProjection.actualDisplayWeek(
    date,
    termStartDate: settings.termStartDate,
    weekStartsSunday: settings.weekStartsSunday,
  );

  /// [date] 所在的周视图显示页周次（不钳制）；周次待同步时以本周为第 1 周。
  int displayWeekOfDate(DateTime date) => _viewProjection.displayWeekOf(
    date,
    termStartDate: settings.termStartDate,
    today: _today,
    weekStartsSunday: settings.weekStartsSunday,
  );

  /// 某天有课的格子：真实周 < 1 或超出位串（hasClassInWeek 为 false）即无课。
  /// 无开学日时按第 1 周（与 [weekPending] 展示一致）。
  Iterable<GridCell> _activeCellsOn(DateTime date) =>
      _viewProjection.activeCellsOn(
        date,
        courses: courses,
        daySwaps: _daySwaps,
        dateEdits: _dateEdits,
        settings: settings,
        today: _today,
      );

  /// 打开课表时默认浏览的周：包含今天的显示页周次，钳到 1..totalWeeks。
  int get _defaultViewingWeek => currentDisplayWeek.clamp(1, totalWeeks);

  bool get isViewingCurrentWeek =>
      _viewingWeekNotifier.value == currentDisplayWeek;

  /// 若 [currentDisplayWeek] 相对上次检查已变（改系统日期 / 跨周 / 切换一周起始 / App 回前台），
  /// 把 [viewingWeek] 跳到 [_defaultViewingWeek]（本周，钳到 1..totalWeeks）。
  /// 同一本周内用户手动翻周不打断。返回是否改了 viewingWeek。
  ///
  /// 打开周课表、[onAppResumed] 时调用；PageView 由页面监听
  /// [viewingWeekListenable] 对齐页码。
  bool followCurrentWeekIfChanged() {
    final week = currentDisplayWeek;
    final prev = _lastSeenCurrentWeek;
    if (prev == week) return false;
    _lastSeenCurrentWeek = week;
    final target = _defaultViewingWeek;
    if (_viewingWeekNotifier.value == target) return false;
    setViewingWeek(target);
    return true;
  }

  Future<void> ensureStarted() {
    if (_started) return _starting ?? Future.value();
    _started = true;
    final local = _localReady = Completer<void>();
    // 只有课表页等待本地阶段；其他调用方等待完整启动，失败不能成为未处理错误。
    local.future.ignore();
    return _starting = _start().catchError((Object error, StackTrace stack) {
      _started = false;
      _starting = null;
      _initialized = false;
      if (!local.isCompleted) local.completeError(error, stack);
      if (identical(_localReady, local)) _localReady = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  /// 本地课表、调课与配色已读入；门户绑定状态可能仍在读取。
  Completer<void>? _localReady;

  /// 启动并等待本地课表可展示。门户绑定读取依赖安全存储，冷启动可能需要
  /// 数百毫秒，有课时课表页不必等它；需要绑定状态的调用方仍用 [ensureStarted]。
  Future<void> ensureLocalReady() {
    final started = ensureStarted();
    final local = _localReady;
    return local == null || _initialized ? started : local.future;
  }

  /// 只读本地磁盘刷新：从 [TimetableStore] / [ScheduleStore] 重新载入快照、手动课程、
  /// 调课 / 编辑 / 日程等本地数据，并通知监听者刷新 UI。
  ///
  /// **不**调用 [fetchSnapshot]，**不**调用 [TimetableSyncDiff.applyAfterFetch]。
  /// 首页下拉、首页课表卡片刷新按钮只走这里；远程全量同步用
  /// [syncFromJwxt] / [manualSync]。
  ///
  /// 成功返回 `true`；读盘失败返回 `false`（供 UI toast「刷新失败」），不抛出。
  Future<bool> refreshLocal() async {
    try {
      await debugBeforeRefreshLocal?.call();
      await ensureStarted();
      final includeChangeLog = !TimetableChangeLogStore.hasDebugMemory;
      await _reloadFromDisk(includeChangeLog: includeChangeLog);
      final preloadedChanges = _preloadedSyncChangesRaw;
      _preloadedSyncChangesRaw = null;
      await _reloadPendingChanges(
        preloadedChanges: preloadedChanges,
        replace: true,
      );
      // 磁盘上的手动课 / 配色可能变了：清掉缓存后按当前数据重读配色表。
      _colorMap = null;
      await _loadColorMap();
      _clampViewingWeek();
      final now = clock();
      _lastSeenDate = DateTime(now.year, now.month, now.day);
      _lastSeenTimeZoneOffset = _timeZoneOffsetOf(now);
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _start() async {
    final includeChangeLog = !TimetableChangeLogStore.hasDebugMemory;
    await _reloadFromDisk(includeChangeLog: includeChangeLog);
    await _loadColorMap();
    if (_fillMissingAssignedColors()) {
      try {
        await _inScope(() => TimetableStore.saveManualCourses(_manualCourses));
      } on TimetablePersistenceException {
        // 旧数据色号可以再次推导；回填失败不阻断课表读取。
      }
    }
    // 旧数据：「其他」日程的名称还没有固定色号 → 补一次并落盘（只写 schedule_events.json）。
    if (_backfillOtherColors()) {
      try {
        await _inScope(
          () => ScheduleStore.saveEventsAndOtherColors(
            _scheduleEvents,
            _otherColors,
          ),
        );
      } on TimetablePersistenceException {
        // 保留内存中可用的固定色，下次启动仍可补写。
      }
    }
    _lastSeenCurrentWeek = currentDisplayWeek;
    final startNow = clock();
    _lastSeenDate = DateTime(startNow.year, startNow.month, startNow.day);
    _lastSeenTimeZoneOffset = _timeZoneOffsetOf(startNow);
    _viewingWeekNotifier.value = _defaultViewingWeek;
    final preloadedChanges = _preloadedSyncChangesRaw;
    _preloadedSyncChangesRaw = null;
    await _reloadPendingChanges(preloadedChanges: preloadedChanges);
    final local = _localReady;
    if (local != null && !local.isCompleted) local.complete();
    if (_isPrimaryHost) {
      _portalBound = await bindingCheck();
    } else {
      _portalBound = _manager!._portalBound;
    }
    _initialized = true;
    notifyListeners();
    // 本地数据已可展示；整学期通知排程是后台职责，不阻塞首页或小组件入口。
    unawaited(
      updateNextDayReminder().catchError((Object error, StackTrace stackTrace) {
        _log.warning(
          'next_day_reminder.startup_failed',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  /// 从磁盘重载全部本地数据（快照、手动课程、调课 / 编辑 / 日程记录、同步状态）。
  /// [_start] 与 [refreshLocal] 共用；不读门户绑定状态，也不发网络请求。
  Future<void> _reloadFromDisk({bool includeChangeLog = false}) async {
    final bundle = await TimetableStore.readScopeBundle(
      initialScheduleId: activeStorageId,
      resolvePrimaryFromIndex: _isPrimaryHost,
      readSchedulesIndex: _isPrimaryHost,
      includeChangeLog: includeChangeLog,
    );
    if (_isPrimaryHost) {
      final storedIndex = TimetableStore.parseSchedulesIndex(
        bundle.schedulesIndex,
      );
      if (storedIndex != null) {
        final sorted = _sortedSchedules(storedIndex.schedules);
        _schedulesIndex = storedIndex.copyWith(
          schedules: List.unmodifiable(sorted),
        );
        final validPrimary =
            storedIndex.primaryScheduleId == kDefaultScheduleId ||
            storedIndex.byId(storedIndex.primaryScheduleId) != null;
        _primaryScheduleId = validPrimary
            ? storedIndex.primaryScheduleId
            : kDefaultScheduleId;
        if (_viewingScheduleId != kDefaultScheduleId &&
            storedIndex.byId(_viewingScheduleId) == null) {
          _viewingScheduleId = _primaryScheduleId;
        }
        // 启动初始加载尚未切到别的课表时，默认浏览主课表。
        if (!_started) {
          _viewingScheduleId = _primaryScheduleId;
        }
      }
    }
    _manualCourses = TimetableStore.parseManualCourses(bundle.manualCourses);
    _overrides = TimetableStore.parseOverrides(bundle.overrides);
    _scheduleEvents = List.unmodifiable(
      ScheduleStore.parseEvents(bundle.scheduleEvents),
    );
    _otherColors = Map.unmodifiable(
      ScheduleStore.parseOtherColors(bundle.scheduleEvents),
    );
    _courseEdits = Map.unmodifiable(
      ScheduleStore.parseCourseEdits(bundle.courseEdits),
    );
    _dateEdits = List.unmodifiable(
      ScheduleStore.parseCourseDateEdits(bundle.courseEdits),
    );
    _daySwaps = List.unmodifiable(ScheduleStore.parseDaySwaps(bundle.daySwaps));
    _examOverrides = Map.unmodifiable(
      ScheduleStore.parseExamOverrides(bundle.examOverrides),
    );
    _examMeta = ScheduleStore.parseExamMeta(bundle.examMeta);
    _jwxtExamsBaselinePending = ScheduleStore.parseJwxtExamsBaselinePending(
      bundle.scheduleEvents,
    );
    _lastSyncSuccessAt = ScheduleStore.parseLastSyncSuccess(bundle.syncState);
    _lastAutomaticAttemptAt = ScheduleStore.parseLastAutomaticAttempt(
      bundle.syncState,
    );
    _portalSessionExpired = ScheduleStore.parsePortalSessionExpired(
      bundle.syncState,
    );
    _preloadedCourseColorsRaw = bundle.courseColors;
    _preloadedSyncChangesRaw = includeChangeLog ? bundle.syncChanges : null;

    final cached = TimetableStore.parseSnapshot(bundle.snapshot);
    final storedSettings = TimetableStore.parseSettings(bundle.settings);
    if (_manager == null) {
      _customPalettes = TimetableStore.parseCustomPalettes(
        bundle.customPalettes,
      );
    }
    if (cached != null) {
      if (isImportedSchedule) {
        // 旧版曾把导入时间存入 syncedAt，不能当作教务同步时间。
        _snapshot = cached.copyWith(
          settings: cached.settings.withDisplayPrefsFrom(storedSettings),
          clearSyncedAt: true,
        );
      } else if (activeStorageId == kDefaultScheduleId) {
        _snapshot = cached.copyWith(
          settings: cached.settings.termCode.isEmpty
              ? storedSettings
              : cached.settings
                    .withDisplayPrefsFrom(storedSettings)
                    .copyWith(
                      scheduleName: storedSettings.scheduleName != '我的课表'
                          ? storedSettings.scheduleName
                          : cached.settings.scheduleName,
                    ),
        );
      } else {
        _snapshot = cached.copyWith(
          settings: cached.settings.withDisplayPrefsFrom(storedSettings),
        );
      }
    } else {
      _snapshot = TimetableSnapshot(
        settings: activeStorageId == kDefaultScheduleId
            ? storedSettings
            : const TimetableSettings().withDisplayPrefsFrom(storedSettings),
      );
    }
    _snapshot = _snapshot.copyWith(
      settings: _withResolvedTermStart(
        !isImportedSchedule &&
                activeStorageId == kDefaultScheduleId &&
                _snapshot.settings.termCode.isEmpty
            ? _snapshot.settings.copyWith(termCode: '2026-2027-1')
            : _snapshot.settings,
      ),
    );
    if (_snapshot.periods.isEmpty) {
      _snapshot = _snapshot.copyWith(periods: defaultPeriods());
    }
    _scheduleVersion++;
    _scheduleContentVersion++;
    if (_isPrimaryHost) {
      final includeScopedChanges = !TimetableChangeLogStore.hasDebugMemory;
      for (final scoped in _scopedControllers.values.toList()) {
        if (scoped._started) {
          await scoped._reloadFromDisk(includeChangeLog: includeScopedChanges);
          final scopedChanges = scoped._preloadedSyncChangesRaw;
          scoped._preloadedSyncChangesRaw = null;
          await scoped._reloadPendingChanges(
            preloadedChanges: scopedChanges,
            replace: true,
          );
          scoped._colorMap = null;
          await scoped._loadColorMap();
          scoped._clampViewingWeek();
          scoped.notifyListeners();
        }
      }
    }
  }

  /// 启动时读 course_colors.json：方案与当前一致就直接用；缺失/损坏/方案不符/
  /// 类型不对 → 重建一次（[_buildFallbackColorMap]）并落盘。
  Future<void> _loadColorMap() async {
    final palette = activePalette;
    final preloaded = _preloadedCourseColorsRaw;
    _preloadedCourseColorsRaw = null;
    StoredCourseColors? stored;
    await _inScope(() async {
      if (preloaded != null) {
        _userColors = TimetableStore.parseUserCourseColors(preloaded);
        stored = TimetableStore.parseCourseColors(preloaded);
      } else {
        try {
          _userColors = await TimetableStore.readUserCourseColors();
        } catch (_) {
          _userColors = const {};
        }
        try {
          stored = await TimetableStore.readCourseColors();
        } catch (_) {
          stored = null;
        }
      }
      _colorMapJwxt = _snapshot.courses;
      _colorMapPaletteId = palette.id;
      if (stored case final loaded? when loaded.paletteId == palette.id) {
        _colorMap = loaded.map;
        return;
      }
      _colorMap = _buildFallbackColorMap(palette);
      try {
        await TimetableStore.saveCourseColors(palette.id, _colorMap!);
      } catch (_) {}
    });
  }

  void setViewingWeek(int week) {
    final clamped = week.clamp(1, totalWeeks);
    if (clamped == _viewingWeekNotifier.value) return;
    _viewingWeekNotifier.value = clamped;
  }

  void goToCurrentWeek() => setViewingWeek(currentDisplayWeek);

  /// 课表页退出时清除临时浏览周，下一次进入从本周开始。
  /// 不通知正在退出或销毁的页面，避免退出动画跳周及卸载时重建。
  void clearViewingWeek() {
    _viewingWeekNotifier.setSilent(_defaultViewingWeek);
    _lastSeenCurrentWeek = currentDisplayWeek;
  }

  /// 「回到本周」（同 [goToCurrentWeek]；已在本周时不通知）。
  void jumpToCurrentWeek() => goToCurrentWeek();

  /// 纯显示/外观偏好键：只写 settings.json；仅当小组件的有效周末值变化时通知刷新。
  static const _pureAppearanceSettingKeys = <String>{
    'periodHeight',
    'cellRadius',
    'showSaturday',
    'showSunday',
    'showNonCurrentWeek',
    'showGridLines',
    'showLocation',
    'showTeacher',
    'fontScale',
    'cellOpacity',
    'cellOpacityCustomized',
    'showTomorrowOnHome',
    'showExamCampus',
    'showExamBuilding',
    'showExamBatch',
    'showExamSeat',
    'showExamCountdown',
    'showExamWeek',
    'cellTextColor',
    'homeMaxItems',
    'homeMaxExams',
    'headerTextSize',
    'showPeriodTimes',
    'weatherIconWeight',
  };

  /// 影响桌面小组件的显示偏好键：只写 settings.json（不重写 snapshot.json），仍需通知小组件同步。
  static const _widgetAffectingDisplayKeys = <String>{
    'examColor',
    'backgroundColor',
    'showExams',
    'weekStartsOnMonday',
    'widgetShowTeacher',
    'widgetShowLocation',
    'widgetShowClassTime',
    'widgetShowCount',
    'widgetShowPeriod',
    'widgetCourseCount',
    'widgetWeekCellHeight',
    'widgetWeekFontSize',
    'widgetWeekOpacity',
    'widgetWeekCompactRows',
    'widgetWeekShowWeekend',
  };

  /// 保存本次真正改动的设置；失败时恢复最后成功保存的状态。
  /// 等待保存期间保留待选值，连续调整不会互相覆盖或漏掉恢复原值的操作。
  Future<void> updateSettings(TimetableSettings next) {
    final before = settingsForEditing.toJson();
    final requested = next.toJson();
    final changedKeys = {
      for (final key in {...before.keys, ...requested.keys})
        if (before.containsKey(key) != requested.containsKey(key) ||
            before[key] != requested[key])
          key,
    };
    if (changedKeys.isEmpty) return Future.value();
    final revision = ++_settingsWriteRevision;
    for (final key in changedKeys) {
      _settingsWriteKeyRevisions[key] = revision;
    }
    _pendingSettings = next;
    return _serializeAppearance(() async {
      // 保存队列只写每个键最新请求；滑杆中间值被新值替代时不再落盘。
      final activeKeys = {
        for (final key in changedKeys)
          if (_settingsWriteKeyRevisions[key] == revision) key,
      };
      if (activeKeys.isEmpty) return;
      final isPureAppearance = activeKeys.every(
        _pureAppearanceSettingKeys.contains,
      );
      final shouldWriteSnapshot = !activeKeys.every(
        (k) =>
            _pureAppearanceSettingKeys.contains(k) ||
            _widgetAffectingDisplayKeys.contains(k),
      );
      late final bool shouldFireScheduleChanged;
      try {
        final previous = _snapshot.settings;
        final raw = previous.toJson();
        // 排队期间其他开关可能已保存，仅合并这次操作涉及的字段。
        for (final key in activeKeys) {
          if (requested.containsKey(key)) {
            raw[key] = requested[key];
          } else {
            raw.remove(key);
          }
        }
        final applied = TimetableSettings.fromJson(raw);
        // 未单独设置周末或切换配色方案时，需要同步刷新桌面小组件。
        shouldFireScheduleChanged =
            !isPureAppearance ||
            previous.widgetWeekShowWeekend != applied.widgetWeekShowWeekend ||
            previous.paletteScheme != applied.paletteScheme;
        final snapshot = _snapshot.copyWith(settings: applied);
        final palette = resolveCoursePalette(
          applied.paletteScheme,
          customPalettes,
        );
        Map<String, int>? colors;
        List<Course>? manual;
        if (previous.paletteScheme != applied.paletteScheme) {
          colors = assignCourseColors(
            [
              ...snapshot.courses.where(_autoColored),
              for (final course in _manualCourses.where(_autoColored))
                course.copyWith(clearAssignedColor: true),
            ],
            paletteColors: palette.colors,
            userColors: _userColors,
            userOccupiedCourses: _userOccupiedCourses(),
          );
          manual = [
            for (final course in _manualCourses)
              if (colors[normalizeCourseName(course.name)] case final index?
                  when course.colorIndex == null)
                course.copyWith(assignedColorIndex: index)
              else
                course,
          ];
        }
        await _inScope(
          () => TimetableStore.writeBatch(() async {
            if (colors != null) {
              await TimetableStore.saveCourseColors(palette.id, colors);
            }
            if (manual != null) await TimetableStore.saveManualCourses(manual);
            // 未改动的原始值和未知键仍由 Store 保留；非默认课表只把外观偏好合入全局 settings.json。
            if (activeStorageId == kDefaultScheduleId) {
              await TimetableStore.mergeSettingsChanges(previous, applied);
            } else {
              await TimetableStore.mergeSettingsChanges(
                previous,
                previous.withDisplayPrefsFrom(applied),
              );
            }
            if (shouldWriteSnapshot) {
              await TimetableStore.saveSnapshot(snapshot);
            }
          }),
        );
        final wasViewingCurrent = isViewingCurrentWeek;
        _snapshot = snapshot;
        if (previous.weekStartsOnMonday != applied.weekStartsOnMonday &&
            wasViewingCurrent) {
          _lastSeenCurrentWeek = currentDisplayWeek;
          _viewingWeekNotifier.value = _defaultViewingWeek;
        }
        if (manual != null) _manualCourses = manual;
        if (colors != null) {
          _colorMap = colors;
          _colorMapJwxt = snapshot.courses;
          _colorMapPaletteId = palette.id;
        }
        _syncDisplayPrefsAcrossControllers(
          applied,
          fireScheduleChanged: shouldFireScheduleChanged,
        );
      } finally {
        if (revision == _settingsWriteRevision) _pendingSettings = null;
        notifyListeners();
      }
      if (shouldFireScheduleChanged) {
        _fireScheduleChanged(ScheduleChangeReason.settings);
      }
    });
  }

  void _syncDisplayPrefsAcrossControllers(
    TimetableSettings applied, {
    bool fireScheduleChanged = true,
  }) {
    final host = _manager ?? this;
    if (!identical(host, this)) {
      final weekStartChanged =
          host._snapshot.settings.weekStartsOnMonday !=
          applied.weekStartsOnMonday;
      final wasViewingCurrent = host.isViewingCurrentWeek;
      host._snapshot = host._snapshot.copyWith(
        settings: host._snapshot.settings.withDisplayPrefsFrom(applied),
      );
      if (weekStartChanged && wasViewingCurrent) {
        host._lastSeenCurrentWeek = host.currentDisplayWeek;
        host._viewingWeekNotifier.value = host._defaultViewingWeek;
      }
      if (host.settings.paletteScheme != applied.paletteScheme) {
        host._colorMap = null;
      }
      host.notifyListeners();
      if (fireScheduleChanged) {
        host._fireScheduleChanged(ScheduleChangeReason.settings);
      }
    }
    for (final scoped in host._scopedControllers.values) {
      if (identical(scoped, this)) continue;
      final weekStartChanged =
          scoped._snapshot.settings.weekStartsOnMonday !=
          applied.weekStartsOnMonday;
      final wasViewingCurrent = scoped.isViewingCurrentWeek;
      scoped._snapshot = scoped._snapshot.copyWith(
        settings: scoped._snapshot.settings.withDisplayPrefsFrom(applied),
      );
      if (weekStartChanged && wasViewingCurrent) {
        scoped._lastSeenCurrentWeek = scoped.currentDisplayWeek;
        scoped._viewingWeekNotifier.value = scoped._defaultViewingWeek;
      }
      scoped._colorMap = null;
      scoped.notifyListeners();
    }
  }

  Future<T> _runSerializedWrite<T>(Future<T> Function() action) {
    final prev = _appearanceWrites.catchError((Object _) {});
    final result = prev.then((_) => action());
    _appearanceWrites = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// 新建或更新用户自定义色卡；[activate] 为 true 时同时切换为当前方案。
  Future<CoursePaletteDefinition> saveCustomPalette(
    CoursePaletteDefinition palette, {
    bool activate = false,
  }) => _runSerializedWrite(() async {
    final trimmedName = palette.name.trim().isEmpty
        ? '自定义色卡'
        : palette.name.trim();
    if (palette.colors.length < kMinCustomPaletteSize ||
        palette.colors.length > kMaxCustomPaletteSize) {
      throw const FormatException('色卡颜色数量需在 4 到 24 个之间');
    }
    final host = _manager ?? this;
    final id = palette.id.startsWith(kCustomPaletteIdPrefix)
        ? palette.id
        : '$kCustomPaletteIdPrefix${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final normalized = CoursePaletteDefinition(
      id: id,
      name: trimmedName,
      colors: List.unmodifiable([
        for (final c in palette.colors) c | 0xFF000000,
      ]),
      isBuiltin: false,
      backgroundColor: palette.backgroundColor != null
          ? (palette.backgroundColor! | 0xFF000000)
          : null,
      backgroundGradientEndColor: palette.backgroundGradientEndColor != null
          ? (palette.backgroundGradientEndColor! | 0xFF000000)
          : null,
      darkBackgroundColor: palette.darkBackgroundColor != null
          ? (palette.darkBackgroundColor! | 0xFF000000)
          : null,
      defaultCellOpacity: palette.defaultCellOpacity,
      useWakeupStyle: palette.useWakeupStyle,
    );
    final existing = host._customPalettes;
    final idx = existing.indexWhere((p) => p.id == id);
    final nextList = List<CoursePaletteDefinition>.of(existing);
    if (idx >= 0) {
      nextList[idx] = normalized;
    } else {
      nextList.add(normalized);
    }
    final unmodifiable = List<CoursePaletteDefinition>.unmodifiable(nextList);

    final shouldRecompute = activate || settings.paletteScheme == id;
    final previous = settings;
    final applied = activate ? previous.copyWith(paletteScheme: id) : previous;
    Map<String, int>? colors;
    List<Course>? manual;
    if (shouldRecompute) {
      colors = assignCourseColors(
        [
          ..._snapshot.courses.where(_autoColored),
          for (final course in _manualCourses.where(_autoColored))
            course.copyWith(clearAssignedColor: true),
        ],
        paletteColors: normalized.colors,
        userColors: _userColors,
        userOccupiedCourses: _userOccupiedCourses(),
      );
      manual = [
        for (final course in _manualCourses)
          if (colors[normalizeCourseName(course.name)] case final i?
              when course.colorIndex == null)
            course.copyWith(assignedColorIndex: i)
          else
            course,
      ];
    }

    await _inScope(
      () => TimetableStore.writeBatch(() async {
        await TimetableStore.saveCustomPalettes(unmodifiable);
        if (colors != null) {
          await TimetableStore.saveCourseColors(normalized.id, colors);
        }
        if (manual != null) {
          await TimetableStore.saveManualCourses(manual);
        }
        if (activate && previous.paletteScheme != applied.paletteScheme) {
          await TimetableStore.mergeSettingsChanges(
            previous,
            previous.withDisplayPrefsFrom(applied),
          );
          if (activeStorageId != kDefaultScheduleId) {
            await TimetableStore.saveSnapshot(
              _snapshot.copyWith(settings: applied),
            );
          }
        }
      }),
    );

    host._customPalettes = unmodifiable;
    if (activate) {
      _snapshot = _snapshot.copyWith(settings: applied);
    }
    if (manual != null) _manualCourses = manual;
    if (colors != null) {
      _colorMap = colors;
      _colorMapJwxt = _snapshot.courses;
      _colorMapPaletteId = normalized.id;
    }
    _syncDisplayPrefsAcrossControllers(
      applied,
      fireScheduleChanged: shouldRecompute,
    );
    host.notifyListeners();
    if (!identical(host, this)) notifyListeners();
    if (shouldRecompute) {
      _fireScheduleChanged(ScheduleChangeReason.settings);
    }
    return normalized;
  });

  /// 删除指定自定义色卡；若当前正在使用，则在同一事务内自动回退默认晴空清透并重算配色。
  Future<void> deleteCustomPalette(String paletteId) => _runSerializedWrite(
    () async {
      final host = _manager ?? this;
      final nextList = List<CoursePaletteDefinition>.unmodifiable([
        for (final p in host._customPalettes)
          if (p.id != paletteId) p,
      ]);
      if (nextList.length == host._customPalettes.length) return;

      final wasActive = settings.paletteScheme == paletteId;
      final previous = settings;
      final applied = wasActive
          ? previous.copyWith(paletteScheme: kDefaultCoursePaletteId)
          : previous;
      Map<String, int>? colors;
      List<Course>? manual;
      if (wasActive) {
        colors = assignCourseColors(
          [
            ..._snapshot.courses.where(_autoColored),
            for (final course in _manualCourses.where(_autoColored))
              course.copyWith(clearAssignedColor: true),
          ],
          paletteColors: kDefaultCoursePalette.colors,
          userColors: _userColors,
          userOccupiedCourses: _userOccupiedCourses(),
        );
        manual = [
          for (final course in _manualCourses)
            if (colors[normalizeCourseName(course.name)] case final i?
                when course.colorIndex == null)
              course.copyWith(assignedColorIndex: i)
            else
              course,
        ];
      }

      await _inScope(
        () => TimetableStore.writeBatch(() async {
          await TimetableStore.saveCustomPalettes(nextList);
          if (colors != null) {
            await TimetableStore.saveCourseColors(
              kDefaultCoursePaletteId,
              colors,
            );
          }
          if (manual != null) {
            await TimetableStore.saveManualCourses(manual);
          }
          if (wasActive) {
            await TimetableStore.mergeSettingsChanges(
              previous,
              previous.withDisplayPrefsFrom(applied),
            );
            if (activeStorageId != kDefaultScheduleId) {
              await TimetableStore.saveSnapshot(
                _snapshot.copyWith(settings: applied),
              );
            }
          }
        }),
      );

      host._customPalettes = nextList;
      if (wasActive) {
        _snapshot = _snapshot.copyWith(settings: applied);
        if (manual != null) _manualCourses = manual;
        if (colors != null) {
          _colorMap = colors;
          _colorMapJwxt = _snapshot.courses;
          _colorMapPaletteId = kDefaultCoursePaletteId;
        }
        _syncDisplayPrefsAcrossControllers(applied, fireScheduleChanged: true);
      }
      host.notifyListeners();
      if (!identical(host, this)) notifyListeners();
      if (wasActive) {
        _fireScheduleChanged(ScheduleChangeReason.settings);
      }
    },
  );

  /// 清空当前课表所有单门课手动自定义颜色，恢复全局自动色卡分配。
  Future<void> clearAllUserCourseColors() => _runSerializedWrite(() async {
    if (_userColors.isEmpty) return;
    final palette = activePalette;
    final nextMap = assignCourseColors([
      ..._snapshot.courses,
      for (final c in _manualCourses) c.copyWith(clearAssignedColor: true),
    ], paletteColors: palette.colors);
    final nextManual = [
      for (final c in _manualCourses)
        if (nextMap[normalizeCourseName(c.name)] case final idx?
            when c.colorIndex == null)
          c.copyWith(assignedColorIndex: idx)
        else
          c,
    ];
    await _inScope(
      () => TimetableStore.writeBatch(() async {
        await TimetableStore.saveUserCourseColors(const {});
        await TimetableStore.saveCourseColors(palette.id, nextMap);
        if (nextManual.isNotEmpty) {
          await TimetableStore.saveManualCourses(nextManual);
        }
      }),
    );
    _userColors = const {};
    _colorMap = nextMap;
    _colorMapJwxt = _snapshot.courses;
    _colorMapPaletteId = palette.id;
    _manualCourses = nextManual;
    _scheduleVersion++;
    notifyListeners();
    _fireScheduleChanged(ScheduleChangeReason.courseEdit);
  });

  /// 缓存为空、尚未建立教务考试基线或非今日同步 → 需要同步。
  bool get needsSync {
    if (!hasCourses) return true;
    if (_jwxtExamsBaselinePending) return true;
    final at = _snapshot.syncedAt;
    if (at == null) return true;
    final now = DateTime.now();
    return at.year != now.year || at.month != now.month || at.day != now.day;
  }

  /// 刷新门户登录状态。
  Future<bool> refreshPortalBound() async {
    _portalBound = await bindingCheck();
    notifyListeners();
    // 明日提醒重排不挡同步/SnackBar；未 mock 的 MethodChannel 在测试里会挂起。
    unawaited(updateNextDayReminder());
    return _portalBound;
  }

  /// 课表页打开时：已登录且缓存为空/过期则自动从教务全量同步。
  /// 同样受 90 分钟节流（距上次成功不足则不同步）。仍走远程。
  /// 往年学期与导入的他人课表不再主动拉取更新。
  Future<void> autoSyncIfNeeded() async {
    if (_isPrimaryHost && isHistoricalSchedule(_primaryScheduleId)) return;
    if (_isPrimaryHost && primaryScheduleMeta?.isImportedSchedule == true) {
      return;
    }
    if (_loading || !needsSync) return;
    if (!_elapsedSinceSuccess(autoSyncInterval)) return;
    if (!_syncCoordinator.automaticAttemptDue()) return;
    if (!await refreshPortalBound()) return;
    if (_loading || _syncInFlight != null) return;
    final bindingRevision = _portalBindingRevision;
    await _recordAutomaticAttempt();
    if (_loading ||
        _syncInFlight != null ||
        !_portalBound ||
        bindingRevision != _portalBindingRevision) {
      return;
    }
    _nextSyncAuto = true;
    await syncFromJwxt();
  }

  /// 远程手动「立即同步」入口（周课表顶栏用）：未绑定门户时不发请求、不报失败，
  /// 返回 false 由页面跳转登录；已绑定则从教务全量同步并返回 true。
  Future<bool> syncIfBound() async {
    if (isImportedSchedule) return true;
    if (!await refreshPortalBound()) return false;
    await syncFromJwxt();
    return true;
  }

  /// 从教务 wdkb 同步课表（复用门户会话）。失败保留缓存并在同步条提示。
  /// 进行中再次调用返回同一个 Future（不重复请求）。
  Future<TimetableSyncOutcome?> syncFromJwxt() {
    if (_manager != null && activeStorageId != kDefaultScheduleId) {
      if (isImportedSchedule) {
        _statusMessage = '导入的课表不支持从教务同步';
        notifyListeners();
        return Future.value();
      }
      return _syncHistoricalScoped();
    }
    if (_isPrimaryHost && _primaryScheduleId != kDefaultScheduleId) {
      return _syncDefaultFromHost();
    }
    final inFlight = _syncInFlight;
    if (inFlight != null) return SilentRefresh.join(inFlight);
    if (_loading) {
      SilentRefresh.skipCurrent(reason: 'already_refreshing');
      return Future.value();
    }
    final automatic = _nextSyncAuto;
    _nextSyncAuto = false;
    late final Future<TimetableSyncOutcome?> f;
    f = SilentRefresh.track(
      () => _doSync(automatic: automatic).whenComplete(() {
        if (identical(_syncInFlight, f)) _syncInFlight = null;
      }),
    );
    _syncInFlight = f;
    return SilentRefresh.join(f);
  }

  Future<TimetableSyncOutcome?> _syncDefaultFromHost() async {
    final automatic = _nextSyncAuto;
    _nextSyncAuto = false;
    final scoped = await _ensureScopedController(kDefaultScheduleId);
    scoped._portalBound = _portalBound;
    scoped._nextSyncAuto = automatic;
    final outcome = await scoped.syncFromJwxt();
    if (outcome == null) return null;
    _syncStatus = scoped._syncStatus;
    _syncFailure = scoped._syncFailure;
    _lastAutoSyncFailed = scoped._lastAutoSyncFailed;
    _lastSyncOutcome = outcome;
    _portalSessionExpired = scoped._portalSessionExpired;
    if (_primaryScheduleId == kDefaultScheduleId) {
      await _reloadPendingChanges(replace: true);
    }
    notifyListeners();
    _syncOutcomes.add(outcome);
    return outcome;
  }

  Future<TimetableSyncOutcome?> _syncHistoricalScoped() {
    final inFlight = _syncInFlight;
    if (inFlight != null) return SilentRefresh.join(inFlight);
    if (_loading) return Future.value();
    final term = settings.termCode.trim();
    if (term.isEmpty) return Future.value();
    late final Future<TimetableSyncOutcome?> f;
    f = _doSyncHistorical(term).whenComplete(() {
      if (identical(_syncInFlight, f)) _syncInFlight = null;
    });
    _syncInFlight = f;
    return f;
  }

  Future<TimetableSyncOutcome?> _doSyncHistorical(String term) async {
    final host = _manager ?? this;
    final bindingRevision = host._portalBindingRevision;
    TimetableSyncOutcome? outcome;
    _loading = true;
    _statusMessage = '正在同步往年课表…';
    _syncStatus = TimetableSyncStatus.syncing;
    _syncFailure = TimetableSyncFailure.none;
    notifyListeners();
    try {
      final previous = settings;
      final previousJwxt = _snapshot.courses;
      final hadBaseline =
          _snapshot.syncedAt != null ||
          previousJwxt.isNotEmpty ||
          _scheduleEvents.any((e) => e.isFromJwxt && e.isExam);
      var snapshot = await fetchHistoricalSnapshot(
        term,
        baseSettings: previous.copyWith(clearTermStart: true),
      );
      if (bindingRevision != host._portalBindingRevision) return null;
      if (snapshot.periods.isEmpty) {
        snapshot = snapshot.copyWith(
          periods: _snapshot.periods.isEmpty
              ? defaultPeriods()
              : _snapshot.periods,
        );
      }
      final existingMeta = scheduleMetaOf(activeStorageId);
      final resolvedName = existingMeta?.customName == true
          ? existingMeta!.name
          : formatTermScheduleName(term);
      snapshot = snapshot.copyWith(
        courses: [
          for (final c in snapshot.courses)
            if (c.source == CourseSource.jwxt) c,
        ],
        settings: snapshot.settings
            .withDisplayPrefsFrom(settings)
            .copyWith(termCode: term, scheduleName: resolvedName),
        syncedAt: DateTime.now(),
        clearError: true,
      );
      await _inScope(
        () => TimetableStore.writeBatch(
          () => TimetableStore.saveSnapshot(snapshot),
        ),
      );
      _snapshot = snapshot;
      lastSyncDiff = null;
      if (hadBaseline) {
        try {
          final courseDiff = await _inScope(
            () => TimetableSyncDiff.applyAfterFetch(
              previousJwxtCourses: previousJwxt,
              newJwxtCourses: snapshot.courses,
              allowWhenOldEmpty: true,
              termStartDate: snapshot.settings.termStartDate,
              xnxqdm: term,
              detectedAt: snapshot.syncedAt,
            ),
          );
          if (bindingRevision != host._portalBindingRevision) return null;
          if (courseDiff.allWritten.isNotEmpty ||
              courseDiff.toNotify.isNotEmpty) {
            lastSyncDiff = courseDiff;
            _mergePendingChanges(courseDiff.toNotify);
          }
        } catch (error, stackTrace) {
          AppLog.reportOutcome(
            'degraded',
            reason: 'change_history_unavailable',
          );
          _log.warning(
            'changes.update_failed',
            fields: {'stage': 'sync.change_detection', 'outcome': 'degraded'},
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      await _serializeAppearance(() async {
        final colorsChanged = await _recomputeColors();
        if (colorsChanged) {
          await _inScope(
            () => TimetableStore.saveManualCourses(_manualCourses),
          );
        }
      });
      final hadExamBaseline = hadBaseline && !_jwxtExamsBaselinePending;
      final previousJwxtExams = [
        for (final e in _scheduleEvents)
          if (e.isFromJwxt && e.isExam) e,
      ];
      final (syncedExams, examStatus) = await _syncExams(
        term,
        bindingRevision: bindingRevision,
      );
      if (bindingRevision != host._portalBindingRevision) return null;
      if (syncedExams != null) {
        try {
          final examDiff = await _inScope(
            () => TimetableSyncDiff.applyExamsAfterFetch(
              previousJwxtExams: hadExamBaseline ? previousJwxtExams : const [],
              newJwxtExams: syncedExams,
              allowWhenOldEmpty: hadExamBaseline,
              xnxqdm: term,
              detectedAt: snapshot.syncedAt,
            ),
          );
          if (bindingRevision != host._portalBindingRevision) return null;
          if (examDiff.allWritten.isNotEmpty || examDiff.toNotify.isNotEmpty) {
            lastSyncDiff = _mergeSyncDiff(lastSyncDiff, examDiff);
            _mergePendingChanges(examDiff.toNotify);
          }
        } catch (error, stackTrace) {
          AppLog.reportOutcome(
            'degraded',
            reason: 'change_history_unavailable',
          );
          _log.warning(
            'changes.exam_update_failed',
            fields: {
              'stage': 'sync.exam_change_detection',
              'outcome': 'degraded',
            },
            error: error,
            stackTrace: stackTrace,
          );
        }
      } else if (!hadExamBaseline) {
        await _markJwxtExamsBaselinePending();
      }
      await host._upsertScheduleMetadata(
        ScheduleMetadata(
          id: activeStorageId,
          name: resolvedName,
          customName: existingMeta?.customName ?? false,
          sourceKind: TimetableSourceKind.jwxt,
          termCode: term,
          createdAt: existingMeta?.createdAt ?? DateTime.now(),
          syncedAt: snapshot.syncedAt,
          courseCount: snapshot.courses.length,
        ),
        persist: true,
      );
      _clampViewingWeek();
      _statusMessage = '已同步 ${_snapshot.courses.length} 门课程';
      _syncStatus = TimetableSyncStatus.success;
      _syncFailure = TimetableSyncFailure.none;
      outcome = TimetableSyncOutcome.success(
        automatic: false,
        exams: examStatus,
      );
      _fireScheduleChanged(ScheduleChangeReason.sync);
    } catch (e) {
      if (bindingRevision != host._portalBindingRevision) return null;
      _syncFailure = classifySyncError(e);
      outcome = TimetableSyncOutcome.failure(
        automatic: false,
        failure: _syncFailure,
        offline: TimetableSyncCoordinator.isOffline(e),
      );
      _statusMessage = e is AcademicTrackNotImplementedException
          ? e.message
          : '同步失败：$e';
      _syncStatus = TimetableSyncStatus.failure;
      if (_syncFailure == TimetableSyncFailure.sessionExpired) {
        await host._setPortalSessionExpired(true);
      }
    } finally {
      _loading = false;
      if (outcome != null) _lastSyncOutcome = outcome;
      notifyListeners();
      if (outcome case final completed?) _syncOutcomes.add(completed);
    }
    return outcome;
  }

  /// [syncFromJwxt] 的别名：从教务远程拉取全量课表，行为与 [syncFromJwxt] 完全等同。
  Future<void> syncFromRemote() => syncFromJwxt();

  Future<TimetableSyncOutcome?> _doSync({bool automatic = false}) async {
    final bindingRevision = _portalBindingRevision;
    TimetableSyncOutcome? outcome;
    _loading = true;
    _statusMessage = '正在同步教务课表…';
    _syncStatus = TimetableSyncStatus.syncing;
    _syncFailure = TimetableSyncFailure.none;
    notifyListeners();
    try {
      await _log.operation<void>(
        'sync',
        () async {
          final term = settings.termCode.isNotEmpty
              ? settings.termCode
              : '2026-2027-1';
          final previous = settings;
          // SW01：记下同步前浏览周与是否在看本周。
          final viewingWeekBeforeSync = viewingWeek;
          final wasOnCurrentWeek = isViewingCurrentWeek;
          var snapshot = await fetchSnapshot(
            term,
            // 清空开学日，以便区分「本次 dqzc 推算」与「缓存/默认值」。
            baseSettings: previous.copyWith(clearTermStart: true),
          );
          // 绑定已变更，旧请求不能继续套用或保存课程。
          if (bindingRevision != _portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          if (snapshot.periods.isEmpty) {
            snapshot = snapshot.copyWith(
              periods: _snapshot.periods.isEmpty
                  ? defaultPeriods()
                  : _snapshot.periods,
            );
          }
          snapshot = snapshot.copyWith(
            settings: _withResolvedTermStart(
              snapshot.settings,
              cached: previous,
            ),
          );
          snapshot = snapshot.copyWith(
            // 快照只存教务课程；手动课程在独立文件，不受同步影响。
            courses: [
              for (final c in snapshot.courses)
                if (c.source == CourseSource.jwxt) c,
            ],
            syncedAt: DateTime.now(),
            clearError: true,
          );
          late final List<Course> previousJwxt;
          late final bool hasCourseSyncBaseline;
          late final bool hasExamSyncBaseline;
          late final String effectiveTerm;
          final host = _manager ?? this;
          // 与设置保存共用队列：落盘后立即发布快照，后续设置不能再写回旧课表。
          await _serializeAppearance(() async {
            if (bindingRevision != host._portalBindingRevision) {
              AppLog.reportOutcome('skipped', reason: 'superseded');
              return;
            }
            previousJwxt = _snapshot.courses;
            final hadJwxtExams = _scheduleEvents.any(
              (e) => e.isFromJwxt && e.isExam,
            );
            final prevTerm = _snapshot.settings.termCode.trim();
            final nextTerm = snapshot.settings.termCode.trim();
            effectiveTerm = nextTerm.isNotEmpty ? nextTerm : term;
            final sameTerm =
                (prevTerm.isEmpty && nextTerm.isEmpty) ||
                prevTerm == nextTerm ||
                (prevTerm.isEmpty &&
                    (previousJwxt.isNotEmpty || hadJwxtExams)) ||
                nextTerm.isEmpty;
            hasCourseSyncBaseline =
                sameTerm &&
                (previousJwxt.isNotEmpty ||
                    (_snapshot.syncedAt != null && prevTerm.isNotEmpty));
            hasExamSyncBaseline =
                sameTerm &&
                !_jwxtExamsBaselinePending &&
                (hadJwxtExams ||
                    previousJwxt.isNotEmpty ||
                    (_snapshot.syncedAt != null && prevTerm.isNotEmpty));
            final termRolledOver =
                previous.termCode.isNotEmpty &&
                previous.termCode != effectiveTerm &&
                isHistoricalTerm(
                  previous.termCode,
                  currentTermCode: effectiveTerm,
                ) &&
                previousJwxt.isNotEmpty;
            if (termRolledOver && activeStorageId == kDefaultScheduleId) {
              final archiveId = 'jwxt_${sanitizeScheduleId(previous.termCode)}';
              await TimetableStore.archiveDefaultToSchedule(archiveId);
              final prevMeta = host.scheduleMetaOf(kDefaultScheduleId);
              await host._upsertScheduleMetadata(
                ScheduleMetadata(
                  id: archiveId,
                  name: prevMeta?.customName == true
                      ? prevMeta!.name
                      : formatTermScheduleName(previous.termCode),
                  customName: prevMeta?.customName ?? false,
                  sourceKind: TimetableSourceKind.jwxt,
                  termCode: previous.termCode,
                  createdAt: prevMeta?.createdAt ?? DateTime.now(),
                  syncedAt: _snapshot.syncedAt,
                  courseCount: previousJwxt.length,
                ),
                persist: true,
              );
            }
            snapshot = snapshot.copyWith(
              settings: snapshot.settings
                  .withDisplayPrefsFrom(settings)
                  .copyWith(scheduleName: settings.scheduleName),
            );
            // 快照与学期设置一起落盘，失败时保留原有内存和磁盘数据。
            await _inScope(
              () => TimetableStore.writeBatch(() async {
                await TimetableStore.saveSnapshot(snapshot);
                // 只合并学期四键，保留展示设置的原始值与未知键。
                await TimetableStore.mergeTermSettings(snapshot.settings);
                // 绑定变更时取消尚未提交的旧批次；外层按 revision 忽略本次同步。
                if (bindingRevision != host._portalBindingRevision) {
                  throw const TimetablePersistenceException();
                }
              }),
            );
            if (bindingRevision != host._portalBindingRevision) {
              AppLog.reportOutcome('skipped', reason: 'superseded');
              return;
            }
            _snapshot = snapshot;
          });
          if (bindingRevision != host._portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          // 变更日志沿用已捕获的旧教务源；I/O 等待不占设置队列，也不再次覆盖快照。
          if (!hasCourseSyncBaseline && !hasExamSyncBaseline) {
            await _resetSyncChanges();
            if (bindingRevision != host._portalBindingRevision) return;
          }
          TimetableSyncDiffResult? syncDiff;
          try {
            syncDiff = await _inScope(
              () => TimetableSyncDiff.applyAfterFetch(
                previousJwxtCourses: hasCourseSyncBaseline
                    ? previousJwxt
                    : const [],
                newJwxtCourses: snapshot.courses,
                allowWhenOldEmpty: hasCourseSyncBaseline,
                termStartDate: snapshot.settings.termStartDate,
                xnxqdm: effectiveTerm,
                detectedAt: snapshot.syncedAt,
              ),
            );
          } catch (error, stackTrace) {
            AppLog.reportOutcome(
              'degraded',
              reason: 'change_history_unavailable',
            );
            _log.warning(
              'changes.update_failed',
              fields: {'stage': 'sync.change_detection', 'outcome': 'degraded'},
              error: error,
              stackTrace: stackTrace,
            );
          }
          if (bindingRevision != host._portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          lastSyncDiff = syncDiff;
          if (syncDiff != null) _mergePendingChanges(syncDiff.toNotify);
          // SW01（§13.10）：同步成功后停留在正在看的周（只钳到 1..totalWeeks）。
          // 同步期间未手动切周，且（同步前就在看本周 / 之前无开学日 / 从已知旧学期切到新学期）
          // 时才跟到新的本周；不再调用 followCurrentWeekIfChanged，避免把非当前周拉回本周。
          final switchedDuringSync = viewingWeek != viewingWeekBeforeSync;
          final termChanged =
              previous.termCode.isNotEmpty &&
              previous.termCode != _snapshot.settings.termCode;
          _lastSeenCurrentWeek = currentDisplayWeek;
          if (!switchedDuringSync &&
              (wasOnCurrentWeek ||
                  previous.termStartDate == null ||
                  termChanged)) {
            _viewingWeekNotifier.value =
                _defaultViewingWeek; // 已钳到 1..totalWeeks
          } else {
            _clampViewingWeek();
          }
          // 教务优先（jwxt §3.2）：原课被删、SKZC 与 origWeeks 不同（含缺 origWeeks
          // 的旧记录）、或原时段星期/节次变了 → 删掉记录，显示教务数据。其余保留。
          // 只在同步成功这里比较；解绑不删。
          final stale = staleOverrideIds(_snapshot.courses, _overrides);
          if (stale.isNotEmpty) {
            _overrides = List.unmodifiable([
              for (final o in _overrides)
                if (!stale.contains(o.id)) o,
            ]);
            await _inScope(() => TimetableStore.saveOverrides(_overrides));
            if (bindingRevision != host._portalBindingRevision) {
              AppLog.reportOutcome('skipped', reason: 'superseded');
              return;
            }
          }
          // 编辑/删除记录同理：原课没了、SKZC 或时段变了 → 删除（解绑/失败不删）。
          final staleEdits = staleCourseEditIds(
            _snapshot.courses,
            _courseEdits,
          );
          if (staleEdits.isNotEmpty) {
            _courseEdits = Map.unmodifiable(
              {..._courseEdits}..removeWhere((k, _) => staleEdits.contains(k)),
            );
            await _inScope(() => ScheduleStore.saveCourseEdits(_courseEdits));
            if (bindingRevision != host._portalBindingRevision) {
              AppLog.reportOutcome('skipped', reason: 'superseded');
              return;
            }
          }
          await _serializeAppearance(() async {
            if (bindingRevision != host._portalBindingRevision) {
              AppLog.reportOutcome('skipped', reason: 'superseded');
              return;
            }
            final colorsChanged = await _recomputeColors();
            if (bindingRevision != host._portalBindingRevision) {
              AppLog.reportOutcome('skipped', reason: 'superseded');
              return;
            }
            if (colorsChanged) {
              await _inScope(
                () => TimetableStore.saveManualCourses(_manualCourses),
              );
            }
          });
          if (bindingRevision != host._portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          // 第 11 条：课表成功后拉考试（不受 showExams 影响）。考试失败不影响本次课表
          // 同步结果、成功时间与离线补同步逻辑，已有考试保留。
          if (termChanged && !_examMeta.isEmpty) {
            _examMeta = ExamMetaData(termCode: effectiveTerm);
            try {
              await _inScope(() => ScheduleStore.saveExamMeta(_examMeta));
            } on TimetablePersistenceException {
              // 存储不可用时保留内存状态。
            }
          }
          final previousJwxtExams = [
            for (final e in _scheduleEvents)
              if (e.isFromJwxt && e.isExam) e,
          ];
          final (syncedExams, examStatus) = await _syncExams(
            effectiveTerm,
            bindingRevision: bindingRevision,
          );
          if (bindingRevision != host._portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          if (syncedExams != null) {
            try {
              final examDiff = await _inScope(
                () => TimetableSyncDiff.applyExamsAfterFetch(
                  previousJwxtExams: hasExamSyncBaseline
                      ? previousJwxtExams
                      : const [],
                  newJwxtExams: syncedExams,
                  allowWhenOldEmpty: hasExamSyncBaseline,
                  xnxqdm: effectiveTerm,
                  detectedAt: snapshot.syncedAt,
                ),
              );
              if (bindingRevision != host._portalBindingRevision) {
                AppLog.reportOutcome('skipped', reason: 'superseded');
                return;
              }
              if (examDiff.allWritten.isNotEmpty ||
                  examDiff.toNotify.isNotEmpty) {
                lastSyncDiff = _mergeSyncDiff(lastSyncDiff, examDiff);
                _mergePendingChanges(examDiff.toNotify);
              }
            } catch (error, stackTrace) {
              AppLog.reportOutcome(
                'degraded',
                reason: 'change_history_unavailable',
              );
              _log.warning(
                'changes.exam_update_failed',
                fields: {
                  'stage': 'sync.exam_change_detection',
                  'outcome': 'degraded',
                },
                error: error,
                stackTrace: stackTrace,
              );
            }
          } else if (!hasExamSyncBaseline) {
            await _markJwxtExamsBaselinePending();
          }
          final existingDefault = host.scheduleMetaOf(kDefaultScheduleId);
          final defaultMetaName = existingDefault?.customName == true
              ? existingDefault!.name
              : (settings.scheduleName != '我的课表' &&
                        previous.termCode == effectiveTerm
                    ? settings.scheduleName
                    : formatTermScheduleName(effectiveTerm));
          await host._upsertScheduleMetadata(
            ScheduleMetadata(
              id: kDefaultScheduleId,
              name: defaultMetaName,
              customName: existingDefault?.customName ?? false,
              sourceKind: TimetableSourceKind.jwxt,
              termCode: effectiveTerm,
              createdAt: existingDefault?.createdAt ?? DateTime.now(),
              syncedAt: _snapshot.syncedAt,
              courseCount: _snapshot.courses.length,
            ),
            currentTermCode: effectiveTerm,
            persist:
                host._schedulesIndex.schedules.length > 1 ||
                await TimetableStore.readSchedulesIndex() != null,
          );
          // 只有成功才重置自动同步计时。
          final succeededAt = syncClock();
          await ScheduleStore.saveLastSyncSuccess(succeededAt);
          if (bindingRevision != host._portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          await host._setPortalSessionExpired(false);
          if (bindingRevision != host._portalBindingRevision) {
            AppLog.reportOutcome('skipped', reason: 'superseded');
            return;
          }
          _lastSyncSuccessAt = succeededAt;
          _lastFailureOffline = false;
          _statusMessage = '已同步 ${_snapshot.courses.length} 门教务课程';
          _syncStatus = TimetableSyncStatus.success;
          _syncFailure = TimetableSyncFailure.none;
          _lastAutoSyncFailed = false;
          outcome = TimetableSyncOutcome.success(
            automatic: automatic,
            exams: examStatus,
          );
          _fireScheduleChanged(ScheduleChangeReason.sync);
          if (_isPrimaryHost) {
            unawaited(
              _autoDiscoverHistoricalTerms(bindingRevision: bindingRevision),
            );
          }
        },
        fields: {'automatic': automatic, 'has_cache': hasCourses},
        resultFields: (_) => {'course_count': _snapshot.courses.length},
        errorFields: (error) => {
          'failure_kind': classifySyncError(error).name,
          'offline': TimetableSyncCoordinator.isOffline(error),
        },
      );
    } catch (e) {
      final host = _manager ?? this;
      if (bindingRevision != host._portalBindingRevision) return null;
      SilentRefresh.failCurrent();
      _lastFailureOffline = TimetableSyncCoordinator.isOffline(e);
      _syncFailure = classifySyncError(e);
      if (automatic) _lastAutoSyncFailed = true;
      outcome = TimetableSyncOutcome.failure(
        automatic: automatic,
        failure: _syncFailure,
        offline: _lastFailureOffline,
      );
      final errorText = e is AcademicTrackNotImplementedException
          ? e.message
          : '$e';
      _statusMessage = e is AcademicTrackNotImplementedException
          ? e.message
          : '同步失败：$e';
      _syncStatus = TimetableSyncStatus.failure;
      _snapshot = _snapshot.copyWith(lastError: errorText);
      if (_syncFailure == TimetableSyncFailure.sessionExpired) {
        await host._setPortalSessionExpired(true);
      }
    } finally {
      final host = _manager ?? this;
      _loading = false;
      // 等待存储期间也可能换绑，过时同步不能再发布成功或失败提示。
      if (bindingRevision != host._portalBindingRevision) outcome = null;
      if (outcome != null) _lastSyncOutcome = outcome;
      notifyListeners();
      if (outcome case final completed?) _syncOutcomes.add(completed);
    }
    return outcome;
  }

  /// 测试用：跳过磁盘，直接注入快照（[manualCourses] 不传则保持不变）。
  @visibleForTesting
  void debugSetSnapshot(
    TimetableSnapshot snapshot, {
    int? viewingWeek,
    List<Course>? manualCourses,
  }) {
    _snapshot = snapshot;
    if (manualCourses != null) _manualCourses = List.of(manualCourses);
    _colorMap = null;
    _started = true;
    _initialized = true;
    _lastSeenCurrentWeek = currentDisplayWeek;
    final snapNow = clock();
    _lastSeenDate = DateTime(snapNow.year, snapNow.month, snapNow.day);
    _lastSeenTimeZoneOffset = _timeZoneOffsetOf(snapNow);
    _scheduleVersion++;
    _scheduleContentVersion++;
    _viewingWeekNotifier.value = viewingWeek ?? _defaultViewingWeek;
    notifyListeners();
  }

  /// 测试用：重置单例状态（下次 [ensureStarted] 重新读盘）。
  @visibleForTesting
  void debugReset() {
    lastSyncDiff = null;
    _pendingChangeAlerts.clear();
    _changeAlertRevision++;
    _jwxtExamsBaselinePending = false;
    _viewingWeekNotifier.setSilent(1);
    _lastSeenCurrentWeek = null;
    _lastSeenDate = null;
    _lastSeenTimeZoneOffset = null;
    _scheduleVersion++;
    _scheduleContentVersion++;
    _todaySnapshotBaselineKey = null;
    _todaySnapshotKey = null;
    _todaySnapshot = null;
    _customNowTodaySnapshotKey = null;
    _customNowTodaySnapshot = null;
    debugTodaySnapshotComputeCount = 0;
    _syncStateNotifier?.resetSilent();
    _appearanceNotifier?.resetSilent();
    _scheduleViewNotifier?.resetSilent();
    _hostStateNotifier?.resetSilent();
    _preloadedCourseColorsRaw = null;
    _preloadedSyncChangesRaw = null;
    _started = false;
    _starting = null;
    _localReady = null;
    _initialized = false;
    _snapshot = const TimetableSnapshot();
    _manualCourses = const [];
    _overrides = const [];
    _effJwxt = null;
    _combinedCourseSources = null;
    _combinedCourses = const [];
    _viewProjection.clearCache();
    _effectiveEventSources = null;
    _effectiveEventCache = const [];
    _eventsByDate.clear();
    _scheduleEvents = const [];
    _otherColors = const {};
    _userColors = const {};
    _customPalettes = const [];
    _colorMapPaletteId = null;
    _courseEdits = const {};
    _dateEdits = const [];
    _daySwaps = const [];
    _examOverrides = const {};
    _examMeta = const ExamMetaData();
    debugBeforeRefreshLocal = null;
    _lastAutoSyncFailed = false;
    _lastSyncOutcome = null;
    _portalSessionExpired = false;
    _colorMap = null;
    _colorMapJwxt = null;
    _colorMapPaletteId = null;
    _appearanceWrites = Future.value();
    _pendingSettings = null;
    _settingsWriteRevision = 0;
    _settingsWriteKeyRevisions.clear();
    _loading = false;
    _statusMessage = null;
    _syncStatus = TimetableSyncStatus.idle;
    _syncFailure = TimetableSyncFailure.none;
    _syncCoordinator.reset();
    _portalBound = false;
    _pendingOpen = null;
    _schedulesIndex = const SchedulesIndex();
    _primaryScheduleId = kDefaultScheduleId;
    _viewingScheduleId = kDefaultScheduleId;
    _scopedControllers.clear();
    _probedHistoricalSnapshots.clear();
    _importSeq = 0;
    _historicalDiscoveryAttempted = false;
    _historicalDiscoveryInFlight = null;
    _nextDayReminderConfigurationInputs = null;
    _nextDayReminderConfiguration = null;
    _sentNextDayReminderInputs = null;
    _sentNextDayReminderConfiguration = null;
    _sendingNextDayReminderInputs = null;
    _nextDayReminderGeneration++;
    _nextDayReminderYieldTimer?.cancel();
    _nextDayReminderYieldTimer = null;
    final reminderYield = _nextDayReminderYieldDone;
    if (reminderYield != null && !reminderYield.isCompleted) {
      reminderYield.complete();
    }
    _nextDayReminderYieldDone = null;
    _nextDayReminderWork = null;
  }

  /// 清空教务课程与 snapshot 磁盘缓存，并清除教务写入的学期元数据；
  /// 手动课程与展示设置（周末/非本周/格子高度等）保留。
  Future<void> clearJwxtCourses() async {
    await _resetSyncChanges();
    // 只重置学期相关字段；展示设置（周末/非本周/格子高度/网格线等）保留在内存。
    final clearedSettings = _snapshot.settings.copyWith(
      termCode: const TimetableSettings().termCode,
      maxWeeks: const TimetableSettings().maxWeeks,
      clearTermStart: true, // termStartDate=null, termStartFromJwxt=false
    );
    _snapshot = TimetableSnapshot(
      periods: _snapshot.periods.isEmpty ? defaultPeriods() : _snapshot.periods,
      settings: clearedSettings,
    );
    // 解绑不改颜色：配色表原样保留（手动课用已存的 assignedColorIndex），不惰性重建。
    _colorMapJwxt = _snapshot.courses;
    // 教务考试一并清掉；手动日程、考试覆盖、课程编辑、调课记录、配色表都保留。
    final hadJwxtExams = _scheduleEvents.any((e) => e.isFromJwxt);
    if (hadJwxtExams) {
      _scheduleEvents = List.unmodifiable([
        for (final e in _scheduleEvents)
          if (!e.isFromJwxt) e,
      ]);
    }
    final hadExamMeta = !_examMeta.isEmpty;
    _examMeta = const ExamMetaData();
    TimetablePersistenceException? firstFailure;
    Future<void> attemptCleanup(Future<void> Function() action) async {
      try {
        await action();
      } on TimetablePersistenceException catch (error) {
        firstFailure ??= error;
      }
    }

    try {
      // 每项清理独立尝试，磁盘失败不能让后面的数据继续残留。
      await attemptCleanup(() => _inScope(TimetableStore.clearJwxtSnapshot));
      if (hadJwxtExams) {
        await attemptCleanup(
          () => _inScope(
            () => ScheduleStore.saveEventsAndOtherColors(
              _scheduleEvents,
              _otherColors,
              clearJwxtExamsBaselinePending: _jwxtExamsBaselinePending,
            ),
          ),
        );
      } else if (_jwxtExamsBaselinePending) {
        await attemptCleanup(
          () =>
              _inScope(() => ScheduleStore.saveJwxtExamsBaselinePending(false)),
        );
      }
      if (hadExamMeta) {
        await attemptCleanup(
          () =>
              _inScope(() => ScheduleStore.saveExamMeta(const ExamMetaData())),
        );
      }
      _jwxtExamsBaselinePending = false;
      // 不序列化内存设置：只从原始 settings.json 中删除学期键。
      if (activeStorageId == kDefaultScheduleId) {
        await attemptCleanup(TimetableStore.removeTermSettingKeys);
      }
    } finally {
      _clampViewingWeek();
      try {
        await updateNextDayReminder();
      } finally {
        notifyListeners();
      }
    }
    if (firstFailure case final error?) throw error;
  }

  /// 兼容旧调用（页面 DEBUG 菜单）：仅清教务课程，手动课程保留。
  Future<void> clearCourses() => clearJwxtCourses();

  /// 退出登录/解绑门户：默认清掉教务课程、snapshot 磁盘缓存与教务学期元数据，
  /// 手动课程与展示设置保留；从 WakeUp 导入的他人课表保留。
  /// [clearJwxt] 为 false 时仅更新登录态，教务缓存与手动课程都保留。
  Future<void> handleLogout({bool clearJwxt = true}) async {
    _portalBound = false;
    // 解绑后不再残留上次同步失败的状态，免得打开课表又弹失败提示。
    _statusMessage = null;
    _syncStatus = TimetableSyncStatus.idle;
    _syncFailure = TimetableSyncFailure.none;
    _lastAutoSyncFailed = false;
    _lastSyncOutcome = null;
    try {
      await _setPortalSessionExpired(false);
      // 调课记录保留（jwxt §3.2 第 7 条），重新绑定同步后重新套用。
      if (clearJwxt) {
        if (activeStorageId == kDefaultScheduleId) {
          await clearJwxtCourses();
        } else {
          if (primaryScheduleMeta?.isOwnSchedule == true) {
            await clearJwxtCourses();
          }
          if (_isPrimaryHost) {
            final defScoped = _scopedControllers.remove(kDefaultScheduleId);
            if (defScoped != null) {
              await defScoped.clearJwxtCourses();
            } else {
              await TimetableStore.withScheduleScope(
                kDefaultScheduleId,
                () async {
                  await TimetableChangeLogStore.clear();
                  await TimetableStore.clearJwxtSnapshot();
                  final existingEvents = await ScheduleStore.readEvents();
                  final otherColors = await ScheduleStore.readOtherColors();
                  final keptEvents = [
                    for (final e in existingEvents)
                      if (!e.isFromJwxt) e,
                  ];
                  if (keptEvents.length != existingEvents.length) {
                    await ScheduleStore.saveEventsAndOtherColors(
                      keptEvents,
                      otherColors,
                      clearJwxtExamsBaselinePending: true,
                    );
                  } else {
                    await ScheduleStore.saveJwxtExamsBaselinePending(false);
                  }
                  await ScheduleStore.saveExamMeta(const ExamMetaData());
                  await TimetableStore.removeTermSettingKeys();
                },
              );
            }
          }
        }
        if (_isPrimaryHost) {
          await _clearHistoricalJwxtOnLogout();
        }
      }
    } finally {
      notifyListeners();
      _fireScheduleChanged(ScheduleChangeReason.unbind);
    }
  }

  Future<void> _clearHistoricalJwxtOnLogout() async {
    _historicalDiscoveryAttempted = false;
    final historicalIds = [
      for (final s in _schedulesIndex.schedules)
        if (s.isOwnSchedule && s.id != kDefaultScheduleId) s.id,
    ];
    if (historicalIds.isEmpty &&
        _schedulesIndex.checkedEmptyTerms.isEmpty &&
        _schedulesIndex.currentTermCode.isEmpty) {
      return;
    }
    for (final id in historicalIds) {
      _scopedControllers.remove(id);
      try {
        await TimetableStore.deleteScheduleDirectory(id);
      } catch (_) {}
    }
    final primaryWasCleared = historicalIds.contains(_primaryScheduleId);
    if (primaryWasCleared) {
      _primaryScheduleId = kDefaultScheduleId;
    }
    if (historicalIds.contains(_viewingScheduleId)) {
      _viewingScheduleId = _primaryScheduleId;
    }
    final remaining = [
      for (final s in _schedulesIndex.schedules)
        if (!historicalIds.contains(s.id))
          if (s.id == kDefaultScheduleId)
            s.copyWith(
              termCode: '',
              name: s.customName ? s.name : '当前学期',
              clearSyncedAt: true,
              courseCount: 0,
            )
          else
            s,
    ];
    _schedulesIndex = SchedulesIndex(
      primaryScheduleId: _primaryScheduleId,
      currentTermCode: '',
      schedules: List.unmodifiable(remaining),
    );
    if (await TimetableStore.readSchedulesIndex() != null ||
        remaining.any((s) => s.isImportedSchedule)) {
      await TimetableStore.saveSchedulesIndex(_schedulesIndex);
    }
    if (primaryWasCleared) {
      await _reloadFromDisk();
      await _reloadPendingChanges(resetRevision: true);
      _colorMap = null;
      await _loadColorMap();
    }
  }

  // ---- 多课表管理：切换 / 主课表 / 命名 / 删除 / WakeUp 导入 / 往年学期 ----

  Future<TimetableController> _ensureScopedController(String id) async {
    final host = _manager ?? this;
    final ctrl = host._scopedControllers[id] ??= TimetableController._(
      id,
      host,
    );
    await ctrl.ensureStarted();
    return ctrl;
  }

  Future<void> _ensureIndexSeeded() async {
    if (_schedulesIndex.schedules.isNotEmpty) return;
    _schedulesIndex = SchedulesIndex(
      primaryScheduleId: _primaryScheduleId,
      currentTermCode: _snapshot.settings.termCode,
      schedules: [
        ScheduleMetadata(
          id: kDefaultScheduleId,
          name: _deriveDefaultScheduleName(),
          customName:
              _snapshot.settings.scheduleName.trim().isNotEmpty &&
              _snapshot.settings.scheduleName.trim() != '我的课表' &&
              _snapshot.settings.scheduleName.trim() !=
                  formatTermScheduleName(_snapshot.settings.termCode),
          sourceKind: TimetableSourceKind.jwxt,
          termCode: _snapshot.settings.termCode,
          createdAt: DateTime.now(),
          syncedAt: _snapshot.syncedAt,
          courseCount: _snapshot.courses.length,
        ),
      ],
    );
  }

  List<ScheduleMetadata> _sortedSchedules(List<ScheduleMetadata> raw) {
    final own = <ScheduleMetadata>[];
    final imported = <ScheduleMetadata>[];
    for (final s in raw) {
      if (s.isOwnSchedule) {
        own.add(s);
      } else {
        imported.add(s);
      }
    }
    own.sort((a, b) {
      final ta = a.termCode.trim();
      final tb = b.termCode.trim();
      if (ta.isNotEmpty && tb.isNotEmpty) {
        final byTerm = compareTermCodes(tb, ta);
        if (byTerm != 0) return byTerm;
      } else if (ta.isNotEmpty || tb.isNotEmpty) {
        return tb.isNotEmpty ? 1 : -1;
      }
      if (a.id == kDefaultScheduleId && b.id != kDefaultScheduleId) return -1;
      if (b.id == kDefaultScheduleId && a.id != kDefaultScheduleId) return 1;
      final ca = a.createdAt;
      final cb = b.createdAt;
      if (ca != null && cb != null) return cb.compareTo(ca);
      return a.id.compareTo(b.id);
    });
    return [...own, ...imported];
  }

  /// 按当前学期同步后或用户打开切换面板时，在后台静默自动发现并拉取往年有课学期（幂等且不阻断当前流程）。
  Future<void> triggerHistoricalDiscoveryIfNeeded() {
    final host = _manager ?? this;
    return host._autoDiscoverHistoricalTerms(
      bindingRevision: host._portalBindingRevision,
    );
  }

  Future<void> _autoDiscoverHistoricalTerms({
    required int bindingRevision,
  }) async {
    if (!_isPrimaryHost) return;
    if (_historicalDiscoveryInFlight != null) {
      return _historicalDiscoveryInFlight!;
    }
    if (_historicalDiscoveryAttempted) return;
    if (!_portalBound || currentTermCode.trim().isEmpty) return;
    late final Future<void> task;
    task = () async {
      _historicalDiscoveryAttempted = true;
      try {
        final added = await _discoverHistoricalTermsImpl();
        if (bindingRevision != _portalBindingRevision) return;
        if (added.isNotEmpty) notifyListeners();
      } catch (_) {
        // 自动发现失败时重置标记，以便下次同步或打开切换器时可再次尝试。
        if (bindingRevision == _portalBindingRevision) {
          _historicalDiscoveryAttempted = false;
        }
      } finally {
        if (identical(_historicalDiscoveryInFlight, task)) {
          _historicalDiscoveryInFlight = null;
        }
      }
    }();
    _historicalDiscoveryInFlight = task;
    return task;
  }

  Future<void> _upsertScheduleMetadata(
    ScheduleMetadata meta, {
    String? currentTermCode,
    bool persist = true,
  }) async {
    await _ensureIndexSeeded();
    final list = [..._schedulesIndex.schedules];
    final idx = list.indexWhere((s) => s.id == meta.id);
    if (idx >= 0) {
      list[idx] = meta;
    } else {
      list.add(meta);
    }
    final sorted = _sortedSchedules(list);
    _schedulesIndex = _schedulesIndex.copyWith(
      primaryScheduleId: _primaryScheduleId,
      currentTermCode: currentTermCode ?? _schedulesIndex.currentTermCode,
      schedules: List.unmodifiable(sorted),
    );
    if (persist) {
      await TimetableStore.saveSchedulesIndex(_schedulesIndex);
    }
    notifyListeners();
  }

  /// 切换课表页当前浏览的课表（不影响首页/小组件/提醒绑定的主课表）。
  Future<void> switchViewingSchedule(String scheduleId) async {
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    if (scheduleId != kDefaultScheduleId &&
        host.scheduleMetaOf(scheduleId) == null) {
      return;
    }
    if (scheduleId != host._primaryScheduleId) {
      await host._ensureScopedController(scheduleId);
    }
    host._viewingScheduleId = scheduleId;
    host.notifyListeners();
  }

  /// 将指定课表设为主课表（驱动首页卡片、桌面小组件、上课提醒与校园地图），并切过去查看。
  Future<void> setPrimarySchedule(String scheduleId) async {
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    if (scheduleId != kDefaultScheduleId &&
        host.scheduleMetaOf(scheduleId) == null) {
      return;
    }
    final primaryChanged = host._primaryScheduleId != scheduleId;
    if (primaryChanged) {
      host._primaryScheduleId = scheduleId;
      host._schedulesIndex = host._schedulesIndex.copyWith(
        primaryScheduleId: scheduleId,
      );
      await TimetableStore.saveSchedulesIndex(host._schedulesIndex);
      // 原主课表如果刚好被缓存为子控制器，释放后按新主课表重新加载 host。
      host._scopedControllers.remove(scheduleId);
      final includeChangeLog = !TimetableChangeLogStore.hasDebugMemory;
      await host._reloadFromDisk(includeChangeLog: includeChangeLog);
      final preloadedChanges = host._preloadedSyncChangesRaw;
      host._preloadedSyncChangesRaw = null;
      await host._reloadPendingChanges(
        preloadedChanges: preloadedChanges,
        resetRevision: true,
      );
      host._colorMap = null;
      await host._loadColorMap();
      host._lastSeenCurrentWeek = host.currentDisplayWeek;
    }
    host._viewingScheduleId = scheduleId;
    if (primaryChanged) {
      host._viewingWeekNotifier.value = host._defaultViewingWeek;
    }
    host.notifyListeners();
    host._fireScheduleChanged(ScheduleChangeReason.settings);
  }

  /// 重命名任意课表（自己的教务课表或导入课表），之后同步不覆盖自定义名称。
  Future<void> renameSchedule(String scheduleId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    final existing = host.scheduleMetaOf(scheduleId);
    if (existing == null) return;
    final updated = existing.copyWith(name: trimmed, customName: true);
    await host._upsertScheduleMetadata(updated, persist: true);

    if (scheduleId == host._primaryScheduleId) {
      final snap = host._snapshot.copyWith(
        settings: host._snapshot.settings.copyWith(scheduleName: trimmed),
      );
      await host._inScope(() => TimetableStore.saveSnapshot(snap));
      if (scheduleId == kDefaultScheduleId) {
        await TimetableStore.mergeSettingsChanges(
          host._snapshot.settings,
          snap.settings,
        );
      }
      host._snapshot = snap;
      host.notifyListeners();
    } else if (host._scopedControllers[scheduleId] case final scoped?) {
      final snap = scoped._snapshot.copyWith(
        settings: scoped._snapshot.settings.copyWith(scheduleName: trimmed),
      );
      await scoped._inScope(() => TimetableStore.saveSnapshot(snap));
      if (scheduleId == kDefaultScheduleId) {
        await TimetableStore.mergeSettingsChanges(
          scoped._snapshot.settings,
          snap.settings,
        );
      }
      scoped._snapshot = snap;
      scoped.notifyListeners();
    } else {
      await TimetableStore.withScheduleScope(scheduleId, () async {
        final snap = await TimetableStore.readSnapshot();
        if (snap != null) {
          final next = snap.copyWith(
            settings: snap.settings.copyWith(scheduleName: trimmed),
          );
          await TimetableStore.saveSnapshot(next);
        }
      });
    }
  }

  /// 删除非默认课表（如导入的他人课表或往年学期缓存）。
  /// 若删除的刚好是主课表或当前浏览课表，则回退到默认课表。
  Future<bool> deleteSchedule(String scheduleId) async {
    if (scheduleId == kDefaultScheduleId) return false;
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    if (host.scheduleMetaOf(scheduleId) == null) return false;

    final wasPrimary = host._primaryScheduleId == scheduleId;
    final wasViewing = host._viewingScheduleId == scheduleId;

    host._scopedControllers.remove(scheduleId);
    await TimetableStore.deleteScheduleDirectory(scheduleId);
    final nextList = [
      for (final s in host._schedulesIndex.schedules)
        if (s.id != scheduleId) s,
    ];
    if (wasPrimary) {
      host._primaryScheduleId = kDefaultScheduleId;
    }
    if (wasViewing) {
      host._viewingScheduleId = host._primaryScheduleId;
    }
    host._schedulesIndex = host._schedulesIndex.copyWith(
      primaryScheduleId: host._primaryScheduleId,
      schedules: List.unmodifiable(nextList),
    );
    await TimetableStore.saveSchedulesIndex(host._schedulesIndex);
    if (wasPrimary) {
      host._scopedControllers.remove(kDefaultScheduleId);
      final includeChangeLog = !TimetableChangeLogStore.hasDebugMemory;
      await host._reloadFromDisk(includeChangeLog: includeChangeLog);
      final preloadedChanges = host._preloadedSyncChangesRaw;
      host._preloadedSyncChangesRaw = null;
      await host._reloadPendingChanges(
        preloadedChanges: preloadedChanges,
        resetRevision: true,
      );
      host._colorMap = null;
      await host._loadColorMap();
      host._lastSeenCurrentWeek = host.currentDisplayWeek;
      host._viewingWeekNotifier.value = host._defaultViewingWeek;
      host._fireScheduleChanged(ScheduleChangeReason.settings);
    }
    host.notifyListeners();
    return true;
  }

  /// 将解析后的 WakeUp 课表保存为独立的「导入课表」，并切换到该课表查看。
  Future<ScheduleMetadata> importWakeupSchedule(
    WakeupImportResult result, {
    required String name,
    bool setAsPrimary = false,
  }) async {
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    final trimmedName = name.trim().isEmpty ? result.defaultName : name.trim();
    String id;
    do {
      id = sanitizeScheduleId(
        'wakeup_${DateTime.now().millisecondsSinceEpoch}_${host._importSeq++}',
      );
    } while (host.scheduleMetaOf(id) != null);

    final periods = result.snapshot.periods.isEmpty
        ? defaultPeriods()
        : result.snapshot.periods;
    final snapSettings = result.snapshot.settings
        .withDisplayPrefsFrom(host.settings)
        .copyWith(scheduleName: trimmedName);
    final snapshot = result.snapshot.copyWith(
      periods: periods,
      settings: snapSettings,
      clearSyncedAt: true,
    );
    final palette = host.activePalette;
    final adaptedCourses = <Course>[
      for (final c in snapshot.courses)
        if (result.userColors[c.id] case final rawArgb?)
          c.copyWith(
            colorIndex: adaptedPaletteIndexForArgb(
              rawArgb,
              paletteColors: palette.colors,
            ),
          )
        else
          c,
    ];
    final adaptedSnapshot = snapshot.copyWith(
      courses: List.unmodifiable(adaptedCourses),
    );
    final colorMap = assignCourseColors(
      adaptedCourses,
      paletteColors: palette.colors,
    );

    await TimetableStore.withScheduleScope(id, () async {
      await TimetableStore.writeBatch(() async {
        await TimetableStore.saveSnapshot(adaptedSnapshot);
        await TimetableStore.saveCourseColors(palette.id, colorMap);
        if (result.exams.isNotEmpty) {
          await ScheduleStore.saveEvents(result.exams);
        }
      });
    });

    final meta = ScheduleMetadata(
      id: id,
      name: trimmedName,
      customName: true,
      sourceKind: TimetableSourceKind.wakeupImport,
      createdAt: DateTime.now(),
      courseCount: snapshot.courses.length,
    );
    await host._upsertScheduleMetadata(meta, persist: true);
    if (setAsPrimary) {
      await host.setPrimarySchedule(id);
    } else {
      await host.switchViewingSchedule(id);
    }
    return meta;
  }

  /// 将考试裁剪到目标学期的合理日期窗内（仅在已知开学日且用于历史学期时启用，防止无 XNXQDM 的跨学期数据污染）。
  List<ScheduleEvent> _filterExamsToTermWindow(
    List<ScheduleEvent> exams,
    TimetableSettings termSettings,
  ) {
    final start = termSettings.termStartDate;
    if (start == null) return exams;
    final weeks = termSettings.maxWeeks > 0 ? termSettings.maxWeeks : 20;
    final minDate = start.subtract(const Duration(days: 30));
    final maxDate = start.add(Duration(days: (weeks + 8) * 7));
    return [
      for (final e in exams)
        if (!e.date.isBefore(minDate) && !e.date.isAfter(maxDate)) e,
    ];
  }

  /// 查询并筛选教务可选学年学期列表（按学号推导的入学年份过滤，且剔除拉取不到或无课的学期）。
  Future<List<JwxtTermOption>> fetchAvailableJwxtTerms({
    bool refresh = false,
  }) async {
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    final rawOptions = await fetchAvailableTerms();
    final enrollmentYear = await enrollmentYearCheck();
    final curr = host.currentTermCode.trim();
    final candidates = [
      for (final opt in rawOptions)
        if (opt.termCode.trim().isNotEmpty &&
            isTermAtOrAfterEnrollment(
              opt.termCode,
              enrollmentYear: enrollmentYear,
            ) &&
            (curr.isEmpty || compareTermCodes(opt.termCode, curr) <= 0))
          opt,
    ]..sort((a, b) => compareTermCodes(b.termCode, a.termCode));

    final emptyTerms = refresh
        ? <String>[]
        : List<String>.of(host._schedulesIndex.checkedEmptyTerms);
    final available = <JwxtTermOption>[];
    for (final opt in candidates) {
      final term = opt.termCode.trim();
      if (curr.isNotEmpty && term == curr) {
        available.add(opt);
        continue;
      }
      final id = sanitizeScheduleId('jwxt_$term');
      final existing = host.scheduleMetaOf(id);
      if (existing != null && (existing.courseCount ?? 0) > 0) {
        available.add(opt);
        continue;
      }
      if (!refresh && emptyTerms.contains(term)) {
        continue;
      }
      try {
        final snap = await fetchHistoricalSnapshot(
          term,
          baseSettings: host.settings.copyWith(clearTermStart: true),
        );
        final jwxtCourses = [
          for (final c in snap.courses)
            if (c.source == CourseSource.jwxt) c,
        ];
        if (jwxtCourses.isEmpty) {
          if (!emptyTerms.contains(term)) emptyTerms.add(term);
          continue;
        }
        emptyTerms.remove(term);
        host._probedHistoricalSnapshots[term] = snap;
        available.add(opt);
      } catch (e) {
        final failure = classifySyncError(e);
        if (failure == TimetableSyncFailure.sessionExpired ||
            (failure == TimetableSyncFailure.network &&
                TimetableSyncCoordinator.isOffline(e))) {
          rethrow;
        }
        if (!emptyTerms.contains(term)) emptyTerms.add(term);
      }
    }
    if (!listEquals(emptyTerms, host._schedulesIndex.checkedEmptyTerms)) {
      host._schedulesIndex = host._schedulesIndex.copyWith(
        checkedEmptyTerms: List.unmodifiable(emptyTerms),
      );
      if (host._schedulesIndex.schedules.length > 1 ||
          emptyTerms.isNotEmpty ||
          await TimetableStore.readSchedulesIndex() != null) {
        await TimetableStore.saveSchedulesIndex(host._schedulesIndex);
      }
    }
    return available;
  }

  /// 手动拉取并保存指定往年学期课表（不会设为自动更新目标，也不覆盖当前学期）。
  Future<ScheduleMetadata> syncHistoricalTerm(String termCode) async {
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    final trimmed = termCode.trim();
    final curr = host.currentTermCode;
    if (trimmed == curr && curr.isNotEmpty) {
      await host.syncFromJwxt();
      return host.scheduleMetaOf(kDefaultScheduleId)!;
    }
    final id = sanitizeScheduleId('jwxt_$trimmed');
    final existing = host.scheduleMetaOf(id);
    List<Course> prevHistCourses = const [];
    List<ScheduleEvent> prevHistExams = const [];
    var prevHistHasCourseBaseline = false;
    var prevHistHasExamBaseline = false;
    if (existing != null) {
      await TimetableStore.withScheduleScope(id, () async {
        final snap = await TimetableStore.readSnapshot();
        final eventsFile = await TimetableStore.fileFor(
          ScheduleStore.scheduleEventsFile,
        );
        final eventsRaw = eventsFile != null
            ? TimetableStore.readJsonFile(eventsFile)
            : const <String, dynamic>{};
        final events = ScheduleStore.parseEvents(eventsRaw);
        final examPending = ScheduleStore.parseJwxtExamsBaselinePending(
          eventsRaw,
        );
        prevHistCourses = [
          for (final c in snap?.courses ?? const <Course>[])
            if (c.source == CourseSource.jwxt) c,
        ];
        prevHistExams = [
          for (final e in events)
            if (e.isFromJwxt && e.isExam) e,
        ];
        final hadBaseline =
            snap?.syncedAt != null ||
            prevHistCourses.isNotEmpty ||
            prevHistExams.isNotEmpty;
        prevHistHasCourseBaseline = hadBaseline;
        prevHistHasExamBaseline = hadBaseline && !examPending;
      });
    }
    final name = existing?.customName == true
        ? existing!.name
        : formatTermScheduleName(trimmed);
    final cachedProbe = existing == null
        ? host._probedHistoricalSnapshots.remove(trimmed)
        : null;
    var snapshot =
        cachedProbe ??
        await fetchHistoricalSnapshot(
          trimmed,
          baseSettings: host.settings.copyWith(clearTermStart: true),
        );
    if (snapshot.periods.isEmpty) {
      snapshot = snapshot.copyWith(periods: defaultPeriods());
    }
    snapshot = snapshot.copyWith(
      courses: [
        for (final c in snapshot.courses)
          if (c.source == CourseSource.jwxt) c,
      ],
      settings: snapshot.settings
          .withDisplayPrefsFrom(host.settings)
          .copyWith(termCode: trimmed, scheduleName: name),
      syncedAt: DateTime.now(),
      clearError: true,
    );
    final palette = host.activePalette;
    final colorMap = assignCourseColors(
      snapshot.courses,
      paletteColors: palette.colors,
    );
    await TimetableStore.withScheduleScope(id, () async {
      await TimetableStore.writeBatch(() async {
        await TimetableStore.saveSnapshot(snapshot);
        await TimetableStore.saveCourseColors(palette.id, colorMap);
      });
    });
    if (prevHistHasCourseBaseline) {
      try {
        await TimetableStore.withScheduleScope(
          id,
          () => TimetableSyncDiff.applyAfterFetch(
            previousJwxtCourses: prevHistCourses,
            newJwxtCourses: snapshot.courses,
            allowWhenOldEmpty: true,
            termStartDate: snapshot.settings.termStartDate,
            xnxqdm: trimmed,
            detectedAt: snapshot.syncedAt,
          ),
        );
      } catch (_) {}
    }
    // 尽力拉取该学期考试，按学期与时间窗过滤后保存（保留该课表内的非教务日程），失败记录考试基线待补。
    var histExamsSucceeded = false;
    List<ScheduleEvent> cleanedHistExams = const [];
    try {
      final fetched = await _fetchExamResult(trimmed);
      if (fetched != null) {
        cleanedHistExams = _filterExamsToTermWindow([
          for (final e in fetched.exams)
            ExamParser.cleanImportedExam(
              e.copyWith(source: ScheduleSource.jwxt, kind: ScheduleKind.exam),
            ),
        ], snapshot.settings);
        final histKeys = {for (final e in cleanedHistExams) ?e.jwxtKey};
        final histDetails = {
          for (final entry in fetched.details.entries)
            if (histKeys.contains(entry.key) && !entry.value.isEmpty)
              entry.key: entry.value,
        };
        await TimetableStore.withScheduleScope(id, () async {
          final existingEvents = await ScheduleStore.readEvents();
          final otherColors = await ScheduleStore.readOtherColors();
          final merged = [
            for (final e in existingEvents)
              if (!e.isFromJwxt) e,
            ...cleanedHistExams,
          ];
          await ScheduleStore.saveEventsAndOtherColors(
            merged,
            otherColors,
            clearJwxtExamsBaselinePending: true,
          );
          final existingExamMeta = await ScheduleStore.readExamMeta();
          final sameTerm =
              existingExamMeta.termCode.isEmpty ||
              existingExamMeta.termCode == trimmed;
          final nextHistMeta = ExamMetaData(
            termCode: trimmed,
            details: Map.unmodifiable(histDetails),
            unscheduledCourses: sameTerm
                ? existingExamMeta.unscheduledCourses
                : const [],
            markedDoneCourseCodes: sameTerm
                ? existingExamMeta.markedDoneCourseCodes
                : const {},
          );
          if (!nextHistMeta.isEmpty || !existingExamMeta.isEmpty) {
            await ScheduleStore.saveExamMeta(nextHistMeta);
          }
        });
        histExamsSucceeded = true;
      }
    } catch (_) {}
    if (histExamsSucceeded) {
      if (prevHistHasExamBaseline) {
        try {
          await TimetableStore.withScheduleScope(
            id,
            () => TimetableSyncDiff.applyExamsAfterFetch(
              previousJwxtExams: prevHistExams,
              newJwxtExams: cleanedHistExams,
              allowWhenOldEmpty: true,
              xnxqdm: trimmed,
              detectedAt: snapshot.syncedAt,
            ),
          );
        } catch (_) {}
      }
    } else if (!prevHistHasExamBaseline) {
      try {
        await TimetableStore.withScheduleScope(
          id,
          () => ScheduleStore.saveJwxtExamsBaselinePending(true),
        );
      } catch (_) {}
    }

    final meta = ScheduleMetadata(
      id: id,
      name: name,
      customName: existing?.customName ?? false,
      sourceKind: TimetableSourceKind.jwxt,
      termCode: trimmed,
      createdAt: existing?.createdAt ?? DateTime.now(),
      syncedAt: snapshot.syncedAt,
      courseCount: snapshot.courses.length,
    );
    await host._upsertScheduleMetadata(meta, persist: true);
    if (id == host._primaryScheduleId) {
      await host.refreshLocal();
    } else if (host._scopedControllers[id] case final scoped?) {
      await scoped.refreshLocal();
    }
    return meta;
  }

  /// 发现并自动纳入近几个有课的往年教务学期（[forceRescan] 为 true 时重新拉取并探测全部候选学期）。
  Future<List<ScheduleMetadata>> discoverHistoricalTerms({
    int maxAcademicYears = 4,
    bool forceRescan = false,
  }) async {
    final host = _manager ?? this;
    final inFlight = host._historicalDiscoveryInFlight;
    if (inFlight != null) await inFlight;
    return host._discoverHistoricalTermsImpl(
      maxAcademicYears: maxAcademicYears,
      forceRescan: forceRescan,
    );
  }

  Future<List<ScheduleMetadata>> _discoverHistoricalTermsImpl({
    int maxAcademicYears = 4,
    bool forceRescan = false,
  }) async {
    final host = _manager ?? this;
    await host._ensureIndexSeeded();
    final curr = host.currentTermCode;
    if (curr.isEmpty) return const [];
    final options = await fetchAvailableTerms();
    final enrollmentYear = await enrollmentYearCheck();
    final candidates = [
      for (final opt in options)
        if (opt.termCode.isNotEmpty &&
            isTermAtOrAfterEnrollment(
              opt.termCode,
              enrollmentYear: enrollmentYear,
            ) &&
            isHistoricalTerm(opt.termCode, currentTermCode: curr))
          opt.termCode,
    ]..sort((a, b) => compareTermCodes(b, a));

    final added = <ScheduleMetadata>[];
    final emptyTerms = forceRescan
        ? <String>[]
        : List<String>.of(host._schedulesIndex.checkedEmptyTerms);
    var consecutiveEmpty = 0;
    final limit = maxAcademicYears * 3;
    for (final term in candidates.take(limit)) {
      final id = sanitizeScheduleId('jwxt_$term');
      final existing = host.scheduleMetaOf(id);
      if (!forceRescan && (existing != null || emptyTerms.contains(term))) {
        continue;
      }
      if (forceRescan && existing != null) {
        try {
          await host.syncHistoricalTerm(term);
        } catch (_) {}
        continue;
      }
      try {
        final snap = await fetchHistoricalSnapshot(
          term,
          baseSettings: host.settings.copyWith(clearTermStart: true),
        );
        final jwxtCourses = [
          for (final c in snap.courses)
            if (c.source == CourseSource.jwxt) c,
        ];
        if (jwxtCourses.isEmpty) {
          if (!emptyTerms.contains(term)) emptyTerms.add(term);
          consecutiveEmpty++;
          if (consecutiveEmpty >= 3) break;
          continue;
        }
        consecutiveEmpty = 0;
        final name = formatTermScheduleName(term);
        final prepared = snap.copyWith(
          courses: jwxtCourses,
          periods: snap.periods.isEmpty ? defaultPeriods() : snap.periods,
          settings: snap.settings
              .withDisplayPrefsFrom(host.settings)
              .copyWith(termCode: term, scheduleName: name),
          syncedAt: DateTime.now(),
          clearError: true,
        );
        final palette = host.activePalette;
        final colorMap = assignCourseColors(
          prepared.courses,
          paletteColors: palette.colors,
        );
        await TimetableStore.withScheduleScope(id, () async {
          await TimetableStore.writeBatch(() async {
            await TimetableStore.saveSnapshot(prepared);
            await TimetableStore.saveCourseColors(palette.id, colorMap);
            await ScheduleStore.saveJwxtExamsBaselinePending(true);
          });
        });
        final meta = ScheduleMetadata(
          id: id,
          name: name,
          sourceKind: TimetableSourceKind.jwxt,
          termCode: term,
          createdAt: DateTime.now(),
          syncedAt: prepared.syncedAt,
          courseCount: prepared.courses.length,
        );
        await host._upsertScheduleMetadata(meta, persist: true);
        added.add(meta);
      } catch (_) {
        // 单个历史学期失败不影响继续发现或当前课表使用。
      }
    }
    if (!listEquals(emptyTerms, host._schedulesIndex.checkedEmptyTerms)) {
      host._schedulesIndex = host._schedulesIndex.copyWith(
        checkedEmptyTerms: List.unmodifiable(emptyTerms),
      );
      await TimetableStore.saveSchedulesIndex(host._schedulesIndex);
    }
    return added;
  }

  // ---- 手动课程 CRUD（只作用于 isManual 课程）----

  Future<T> _mutateManual<T>(Future<T> Function() action) async {
    final previous = _manualCourses;
    try {
      return await action();
    } on TimetablePersistenceException {
      _manualCourses = previous;
      _colorMap = null;
      _colorMapJwxt = null;
      _colorMapPaletteId = null;
      notifyListeners();
      rethrow;
    }
  }

  /// 新增手动课程；id 为空时自动生成。强制 source=manual。返回保存后的课程。
  Future<Course> addManualCourse(Course course) => _mutateManual(() async {
    final id = course.id.isEmpty || _idTaken(course.id)
        ? _newManualId()
        : course.id;
    final saved = course.copyWith(id: id, source: CourseSource.manual);
    _manualCourses = [..._manualCourses, saved];
    await _recomputeColors();
    await _persistManual();
    return manualCourseById(saved.id) ?? saved;
  });

  /// 按 id 更新手动课程；id 不存在或指向教务课程时抛 [StateError]。
  ///
  /// 编辑不重算配色，谁的颜色都不变：
  /// - 有自选色 → 用自选色。
  /// - 无自选色：assignedColorIndex 取 `course.assignedColorIndex ??` 原值。
  /// - 刚清掉自选色（原来有 colorIndex、这次没有），或清完后既无自选色也无
  ///   assignedColorIndex → 只给这门课按当前邻居单独算一个（[_colorForOne]），
  ///   不沿用选自选色之前留下的旧 assignedColorIndex（可能已和邻居撞色）。
  /// - 时段：表单重建的时段不带 [CourseSlot.splitFrom]；星期/节次没变的时段沿用原
  ///   splitFrom，改了星期/节次的清掉。
  Future<Course> updateManualCourse(Course course) => _mutateManual(() async {
    final index = _manualCourses.indexWhere((c) => c.id == course.id);
    if (index < 0) {
      throw StateError('只能修改手动课程：${course.id}');
    }
    final old = _manualCourses[index];
    var saved = course.copyWith(
      source: CourseSource.manual,
      slots: _carrySplitFrom(old.slots, course.slots),
    );
    if (saved.colorIndex == null) {
      final cleared = old.colorIndex != null;
      final keep = cleared
          ? null
          : (course.assignedColorIndex ?? old.assignedColorIndex);
      saved = keep != null
          ? saved.copyWith(assignedColorIndex: keep)
          : saved.copyWith(assignedColorIndex: _colorForOne(saved));
    }
    _manualCourses = [..._manualCourses]..[index] = saved;
    await _persistManual();
    return manualCourseById(saved.id) ?? saved;
  });

  /// 删除手动课程；返回是否删除。教务课程 id 不会被删除（返回 false）。
  Future<bool> deleteManualCourse(String id) => _mutateManual(() async {
    final next = [
      for (final c in _manualCourses)
        if (c.id != id) c,
    ];
    if (next.length == _manualCourses.length) return false;
    _manualCourses = next;
    await _recomputeColors();
    if (_dateEdits.any((e) => e.courseId == id)) {
      _dateEdits = List.unmodifiable([
        for (final e in _dateEdits)
          if (e.courseId != id) e,
      ]);
      await _inScope(() => ScheduleStore.saveCourseDateEdits(_dateEdits));
    }
    await _persistManual();
    return true;
  });

  /// 新时段没带 splitFrom 时，从同下标（或同位置）的原时段沿用；位置变了不沿用。
  static List<CourseSlot> _carrySplitFrom(
    List<CourseSlot> before,
    List<CourseSlot> after,
  ) => [
    for (var i = 0; i < after.length; i++)
      if (after[i].splitFrom != null)
        after[i]
      else
        () {
          final s = after[i];
          CourseSlot? src;
          if (i < before.length && before[i].ref == s.ref) {
            src = before[i];
          } else {
            for (final b in before) {
              if (b.ref == s.ref && b.splitFrom != null) src ??= b;
            }
          }
          final from = src?.splitFrom;
          return from == null ? s : s.withSplitFrom(from);
        }(),
  ];

  Course? manualCourseById(String id) {
    for (final c in _manualCourses) {
      if (c.id == id) return c;
    }
    return null;
  }

  bool _idTaken(String id) =>
      _manualCourses.any((c) => c.id == id) ||
      _snapshot.courses.any((c) => c.id == id);

  String _newManualId() {
    String id;
    do {
      id = 'manual-${DateTime.now().microsecondsSinceEpoch}-${_manualSeq++}';
    } while (_idTaken(id));
    return id;
  }

  Future<void> _persistManual([
    ScheduleChangeReason reason = ScheduleChangeReason.manualCourse,
  ]) async {
    try {
      await _inScope(() => TimetableStore.saveManualCourses(_manualCourses));
    } on TimetablePersistenceException {
      _manualCourses = await _inScope(TimetableStore.readManualCourses);
      _colorMap = null;
      notifyListeners();
      rethrow;
    }
    _clampViewingWeek();
    notifyListeners();
    _fireScheduleChanged(reason);
  }

  /// 统一保存课程表单；仅传播相对打开表单时真正改变的字段。
  ///
  /// [applyWeeks] 为 null 时编辑当前上课时段的全部安排，并用 [courseWeeks]
  /// 替换重复周次；非 null 时只修改选中周的这次课。名称、类型、颜色遵循同一范围，
  /// 同门课的其他时段不受影响。[colorChanged] 区分不改颜色与显式恢复默认色。
  Future<Course?> saveCourseForm({
    Course? initial,
    CourseSlot? initialSlot,
    GridCell? cell,
    required String name,
    required String teacher,
    required String location,
    required String note,
    required CourseKind kind,
    required int day,
    required int startNode,
    required int endNode,
    required List<int> courseWeeks,
    List<int>? applyWeeks,
    int? userArgb,
    bool colorChanged = false,
  }) => _log.operation<Course?>('course.save', () async {
    final weeks = courseWeeks.where((w) => w >= 1 && w <= 104).toSet();
    if (kind == CourseKind.exam ||
        name.trim().isEmpty ||
        weeks.isEmpty ||
        day < 1 ||
        day > 7 ||
        startNode < 1 ||
        endNode < startNode ||
        endNode > lastPeriod ||
        (applyWeeks != null && applyWeeks.isEmpty)) {
      return null;
    }
    name = name.trim();
    teacher = teacher.trim();
    location = location.trim();
    note = note.trim();
    final openingCourse = cell?.course ?? initial;
    final openingSlot = cell?.slot ?? initialSlot ?? initial?.slots.firstOrNull;
    if (openingCourse == null) {
      return addManualCourse(
        Course(
          id: '',
          name: name,
          slots: [
            CourseSlot(
              day: day,
              startNode: startNode,
              endNode: endNode,
              weeks: weeksToBits(weeks, totalWeeks),
              teacher: teacher,
              location: location,
              note: note,
              kind: kind,
              color: userArgb == null ? null : userArgb | 0xFF000000,
            ),
          ],
        ),
      );
    }
    if (openingSlot == null) return null;
    final base = cell == null ? null : baseOccurrenceOf(cell);
    final current =
        base?.course ??
        courses.where((course) => course.id == openingCourse.id).firstOrNull;
    if (current == null) return null;
    final index =
        base?.slotIndex ?? _indexOfEqualSlot(current.slots, openingSlot, -1);
    if (index < 0 || index >= current.slots.length) return null;
    final original = current.slots[index];
    final nameChanged =
        name != (openingSlot.nameOverride ?? openingCourse.name).trim();
    final teacherChanged = teacher != openingSlot.teacher.trim();
    final locationChanged = location != openingSlot.location.trim();
    final noteChanged = note != openingSlot.note.trim();
    final kindChanged =
        kind != courseKindOf(course: openingCourse, slot: openingSlot);
    final dayChanged = day != openingSlot.day;
    final startChanged = startNode != openingSlot.startNode;
    final endChanged = endNode != openingSlot.endNode;
    final timeChanged = dayChanged || startChanged || endChanged;
    final repeatChanged = !setEquals(weeks, weeksOf(original).toSet());
    // 改名时将进入表单时确认的类型固定下来，避免“体育”等名称触发自动识别改变。
    final selectedKind = kindChanged || nameChanged ? kind : null;
    if (!nameChanged &&
        !teacherChanged &&
        !locationChanged &&
        !noteChanged &&
        !kindChanged &&
        !timeChanged &&
        !colorChanged &&
        !(applyWeeks == null && repeatChanged)) {
      return current.forSlot(original);
    }
    if (applyWeeks != null) {
      if (cell?.date == null || !cell!.activeThisWeek) return null;
      final selected = applyWeeks.where(original.hasClassInWeek).toSet();
      if (selected.isEmpty) return null;
      final next = [..._dateEdits];
      for (final week in selected) {
        final sourceDate = dateOfTeachingDay(week, original.day);
        final date = swapPartnerIn(_daySwaps, sourceDate) ?? sourceDate;
        final displayWeek = _weekOfDate(date);
        CourseDateEdit? old;
        CourseDateEdit? inherited;
        for (final edit in next) {
          if (edit.scope == DateEditScope.oneDay &&
              edit.matches(
                current.id,
                date,
                original.startNode,
                original.endNode,
              )) {
            old = edit;
          } else if (edit.matchesWeek(
            current.id,
            displayWeek,
            date.weekday,
            original.startNode,
            original.endNode,
          )) {
            inherited = edit;
          }
        }
        final previous = old ?? inherited;
        if (previous?.isDelete == true) continue;
        var record =
            old ??
            CourseDateEdit(
              id: 'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
              courseId: current.id,
              date: date,
              origStart: original.startNode,
              origEnd: original.endNode,
              name: inherited?.name,
              teacher: inherited?.teacher,
              location: inherited?.location,
              note: inherited?.note,
              courseKind: inherited?.courseKind,
              color: inherited?.color,
              useDefaultColor: inherited?.useDefaultColor ?? false,
              toDate: inherited?.toDate == null
                  ? null
                  : mondayOfWeek(date)
                        .add(Duration(days: inherited!.toDate!.weekday - 1)),
              toStart: inherited?.toStart,
              toEnd: inherited?.toEnd,
              createdAt: DateTime.now().toIso8601String(),
            );
        record = record.copyWith(
          name: nameChanged ? name : null,
          teacher: teacherChanged ? teacher : null,
          location: locationChanged ? location : null,
          note: noteChanged ? note : null,
          courseKind: selectedKind,
          color: colorChanged && userArgb != null
              ? userArgb | 0xFF000000
              : null,
          clearColor: colorChanged && userArgb == null,
          useDefaultColor: colorChanged ? userArgb == null : null,
        );
        if (timeChanged) {
          final targetDate = dayChanged
              ? mondayOfWeek(date).add(Duration(days: day - 1))
              : record.toDate ?? date;
          final targetStart = startChanged
              ? startNode
              : record.toStart ?? original.startNode;
          final targetEnd = endChanged
              ? endNode
              : record.toEnd ?? original.endNode;
          if (targetStart > targetEnd) return null;
          record = record.copyWith(
            toDate: targetDate,
            toStart: targetStart,
            toEnd: targetEnd,
          );
          if (!record.movesTime) record = record.copyWith(clearMove: true);
        }
        if (old != null) next.removeWhere((edit) => edit.id == old!.id);
        if (!record.isEmpty) next.add(record);
      }
      await _setDateEdits(next);
      return current.forSlot(original);
    }
    final replacement = original.copyWith(
      day: dayChanged ? day : null,
      startNode: startChanged ? startNode : null,
      endNode: endChanged ? endNode : null,
      weeks: repeatChanged ? weeksToBits(weeks, original.weeks.length) : null,
      weeksLabel: repeatChanged ? '' : null,
      nameOverride: nameChanged ? name : null,
      teacher: teacherChanged ? teacher : null,
      location: locationChanged ? location : null,
      note: noteChanged ? note : null,
      kind: selectedKind,
      color: colorChanged && userArgb != null ? userArgb | 0xFF000000 : null,
      clearColor: colorChanged && userArgb == null,
      useDefaultColor: colorChanged ? userArgb == null : null,
      clearSplitFrom: timeChanged,
    );
    if (replacement.endNode < replacement.startNode) return null;
    final saved = await _replaceFormSlot(current, index, replacement);
    if (saved == null) return null;
    // 全部周的字段编辑只让同一时段内对应局部字段让位；其他备注、颜色和调课保留。
    final next = <CourseDateEdit>[];
    var touched = false;
    for (final edit in _dateEdits) {
      if (edit.courseId != current.id ||
          edit.isWeekdayMatch ||
          edit.origStart != original.startNode ||
          edit.origEnd != original.endNode) {
        next.add(edit);
        continue;
      }
      final sourceDate = swapPartnerIn(_daySwaps, edit.date) ?? edit.date;
      final matchingDay = edit.isWeeksScoped
          ? edit.date.weekday == original.day
          : sourceDate.weekday == original.day &&
                original.hasClassInWeek(_weekOfDate(sourceDate));
      if (!matchingDay) {
        next.add(edit);
        continue;
      }
      var scopedEdit = edit;
      if (edit.isWeeksScoped) {
        final affected = edit.weeks.where(original.hasClassInWeek).toList();
        if (affected.isEmpty) {
          next.add(edit);
          continue;
        }
        final untouched = edit.weeks
            .where((week) => !original.hasClassInWeek(week))
            .toList();
        if (untouched.isNotEmpty) {
          next.add(edit.copyWith(weeks: untouched));
          scopedEdit = CourseDateEdit.tryParse({
            ...edit.toJson(),
            'id':
                'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
            'weeks': affected,
          })!;
        }
      }
      touched = true;
      var updated = scopedEdit.copyWith(
        clearName: nameChanged,
        clearTeacher: teacherChanged,
        clearLocation: locationChanged,
        clearNote: noteChanged,
        clearCourseKind: selectedKind != null,
        clearColor: colorChanged,
        useDefaultColor: colorChanged ? false : null,
        clearMove: timeChanged,
      );
      if (repeatChanged) {
        if (edit.isWeeksScoped) {
          final remaining = scopedEdit.weeks.where(weeks.contains).toList();
          if (remaining.isEmpty) continue;
          updated = updated.copyWith(weeks: remaining);
        } else if (!weeks.contains(_weekOfDate(sourceDate))) {
          continue;
        }
      }
      if (timeChanged) {
        final newSource = dateOfTeachingDay(
          _weekOfDate(sourceDate),
          replacement.day,
        );
        final newDate = swapPartnerIn(_daySwaps, newSource) ?? newSource;
        updated = CourseDateEdit.tryParse({
          ...updated.toJson(),
          'date': dateKeyOf(newDate),
          'origStart': replacement.startNode,
          'origEnd': replacement.endNode,
        })!;
      }
      if (!updated.isEmpty) next.add(updated);
    }
    if (touched) await _setDateEdits(next);
    return saved.forSlot(replacement);
  }, resultFields: _savedResultFields);

  /// 新建手动课程（支持一次添加多个上课时段、全局备注与自选颜色）。
  Future<Course?> addManualCourseWithDrafts({
    required String name,
    required String teacher,
    required String globalNote,
    required List<CourseSlotDraft> slots,
    int? userArgb,
  }) => _log.operation<Course?>('course.add_manual_multi', () async {
    final trimmedName = name.trim();
    final trimmedTeacher = teacher.trim();
    final trimmedGlobalNote = globalNote.trim();
    if (trimmedName.isEmpty || slots.isEmpty) return null;
    final builtSlots = <CourseSlot>[];
    for (final draft in slots) {
      final weeks = draft.weeks.where((w) => w >= 1 && w <= 104).toSet();
      if (weeks.isEmpty ||
          draft.day < 1 ||
          draft.day > 7 ||
          draft.startNode < 1 ||
          draft.endNode < draft.startNode ||
          draft.endNode > lastPeriod) {
        return null;
      }
      builtSlots.add(
        CourseSlot(
          day: draft.day,
          startNode: draft.startNode,
          endNode: draft.endNode,
          weeks: weeksToBits(weeks, totalWeeks),
          teacher: trimmedTeacher,
          location: draft.location.trim(),
          note: draft.note.trim(),
          kind: draft.kind,
        ),
      );
    }
    final created = await addManualCourse(
      Course(
        id: '',
        name: trimmedName,
        note: trimmedGlobalNote,
        slots: _mergeFormSlots(builtSlots),
      ),
    );
    if (userArgb != null) {
      await setUserCourseColor(created.id, userArgb | 0xFF000000);
    }
    return manualCourseById(created.id) ?? created;
  }, resultFields: _savedResultFields);

  /// 统一保存按同课吸附后的多时段课程表单。
  ///
  /// - 教务课（含同课号吸附的多门教务课）：通过 [CourseEdit] 写全局名称/教师/备注、
  ///   原时段差异覆盖（[CourseEdit.slotEdits]）及本地新增时段（[CourseEdit.addedSlots]），
  ///   不修改教务原快照；恢复原课程时一并清除。
  /// - 手动课：合并同组历史同名手动课到主课，迁移关联单日修改与配色。
  /// - 全部文件在单次 [TimetableStore.writeBatch] 内落盘，失败不污染内存。
  Future<Course?> saveCourseGroupForm({
    required CourseGroup group,
    required String name,
    required String teacher,
    required bool teacherChanged,
    required String globalNote,
    required List<CourseSlotDraft> slots,
    int? userArgb,
    bool colorChanged = false,
  }) => _log.operation<Course?>('course.save_group', () async {
    final trimmedName = name.trim();
    final trimmedTeacher = teacher.trim();
    final trimmedGlobalNote = globalNote.trim();
    if (trimmedName.isEmpty || slots.isEmpty) return null;
    for (final draft in slots) {
      final validWeeks = draft.weeks.where((w) => w >= 1 && w <= 104).toSet();
      if (validWeeks.isEmpty ||
          draft.day < 1 ||
          draft.day > 7 ||
          draft.startNode < 1 ||
          draft.endNode < draft.startNode ||
          draft.endNode > lastPeriod) {
        return null;
      }
    }

    final nowIso = DateTime.now().toIso8601String();
    final primary = group.primary;
    final jwxtMembers = [
      for (final c in group.courses)
        if (!c.isManual) c,
    ];
    final manualMembers = [
      for (final c in group.courses)
        if (c.isManual) c,
    ];

    Map<String, CourseEdit>? nextCourseEdits;
    List<Course>? nextManual;
    List<CourseDateEdit>? nextDateEdits;
    Map<String, int>? nextUserColors;
    var manualChanged = false;
    var courseEditsChanged = false;
    var dateEditsChanged = false;
    var userColorsChanged = false;

    final workingCourseEdits = Map<String, CourseEdit>.of(_courseEdits);
    final workingManual = List<Course>.of(_manualCourses);
    final workingDateEdits = List<CourseDateEdit>.of(_dateEdits);
    final workingUserColors = Map<String, int>.of(_userColors);

    // 统一按草稿构造目标 CourseSlot。
    CourseSlot slotFromDraft(CourseSlotDraft draft, {int minWeeksLen = 0}) {
      final weeks = draft.weeks.where((w) => w >= 1 && w <= 104).toSet();
      final len = minWeeksLen > totalWeeks ? minWeeksLen : totalWeeks;
      final effectiveTeacher = teacherChanged ? trimmedTeacher : draft.teacher;
      return CourseSlot(
        day: draft.day,
        startNode: draft.startNode,
        endNode: draft.endNode,
        weeks: weeksToBits(weeks, len),
        teacher: effectiveTeacher,
        location: draft.location.trim(),
        note: draft.note.trim(),
        isLab: draft.sourceSlot?.isLab ?? false,
        kind: draft.kind,
        color: colorChanged ? null : draft.color,
        useDefaultColor: colorChanged ? false : draft.useDefaultColor,
      );
    }

    final survivingIds = <String>{};

    if (jwxtMembers.isNotEmpty) {
      final primaryJwxt = jwxtMembers.first;
      // 按归属分拣草稿：教务原时段、教务新增时段、原有手动课时段。
      final jwxtOrigGroups = <String, Map<int, List<CourseSlot>>>{};
      final jwxtAddedDrafts = <CourseSlotDraft>[];
      final manualSlotsByCourse = <String, List<CourseSlot>>{
        for (final m in manualMembers) m.id: <CourseSlot>[],
      };

      for (final j in jwxtMembers) {
        final rawCourse = _jwxtCourseById(j.id);
        if (rawCourse == null) continue;
        jwxtOrigGroups[j.id] = {
          for (var i = 0; i < rawCourse.slots.length; i++) i: <CourseSlot>[],
        };
      }

      // 被合并进同一张时段卡的其余教务/手动原时段不再单独输出，其周次已并入主草稿。
      for (final draft in slots) {
        final srcCourse = draft.sourceCourse;
        final srcSlot = draft.sourceSlot;
        if (srcCourse == null || srcSlot == null) {
          jwxtAddedDrafts.add(draft);
          continue;
        }
        if (srcCourse.isManual &&
            manualSlotsByCourse.containsKey(srcCourse.id)) {
          manualSlotsByCourse[srcCourse.id]!.add(
            slotFromDraft(draft, minWeeksLen: srcSlot.weeks.length),
          );
          continue;
        }
        final originTag = slotOriginOf(srcSlot);
        if (originTag != null && originTag.added) {
          jwxtAddedDrafts.add(draft);
          continue;
        }
        final rawCourse = _jwxtCourseById(srcCourse.id);
        final rawSlot = rawCourse == null
            ? null
            : _jwxtOriginal(srcCourse.id, srcSlot, draft.sourceSlotIndex ?? -1);
        final rawIndex = rawCourse == null || rawSlot == null
            ? -1
            : _indexOfEqualSlot(rawCourse.slots, rawSlot, -1);
        if (rawCourse != null &&
            rawIndex >= 0 &&
            jwxtOrigGroups[srcCourse.id] != null) {
          var minLen = rawCourse.slots[rawIndex].weeks.length;
          for (final extra in draft.extraSources) {
            if (extra.slot.weeks.length > minLen) {
              minLen = extra.slot.weeks.length;
            }
          }
          jwxtOrigGroups[srcCourse.id]![rawIndex]!.add(
            slotFromDraft(draft, minWeeksLen: minLen),
          );
        } else {
          jwxtAddedDrafts.add(draft);
        }
      }

      for (final j in jwxtMembers) {
        final rawCourse = _jwxtCourseById(j.id);
        final baseEdit = _editBase(j.id);
        if (rawCourse == null || baseEdit == null) continue;
        survivingIds.add(j.id);

        final nameVal = trimmedName == rawCourse.name ? null : trimmedName;
        final clearName = nameVal == null;
        final noteVal = trimmedGlobalNote.isEmpty ? null : trimmedGlobalNote;
        final clearNote = noteVal == null;
        final teacherVal = teacherChanged ? trimmedTeacher : baseEdit.teacher;
        final clearTeacher = !teacherChanged && baseEdit.teacher == null;

        final perOrig = jwxtOrigGroups[j.id] ?? const {};
        final slotEdits = <CourseSlotEdit>[];
        for (var i = 0; i < rawCourse.slots.length; i++) {
          final rawSlot = rawCourse.slots[i];
          final reps = _mergeFormSlots(perOrig[i] ?? const []);
          // nextEdit 清空顶层 location / courseKind，各时段差异均按最终 base 计算。
          final base = rawSlot.copyWith(teacher: teacherVal);
          // 仅当与教务原时段不完全相同时才记录 slotEdit。
          final unchanged =
              reps.length == 1 &&
              reps.single.ref == base.ref &&
              reps.single.weeks == base.weeks &&
              reps.single.teacher == base.teacher &&
              reps.single.location == base.location &&
              reps.single.note == base.note &&
              reps.single.kind == base.kind &&
              reps.single.nameOverride == base.nameOverride &&
              reps.single.color == base.color &&
              reps.single.useDefaultColor == base.useDefaultColor;
          if (!unchanged) {
            slotEdits.add(
              CourseSlotEdit(
                original: rawSlot.ref,
                originalWeeks: rawSlot.weeks,
                replacements: [
                  for (final value in reps)
                    CourseSlotPatch.between(base, value),
                ],
              ),
            );
          }
        }

        final addedPatches = <CourseSlotPatch>[
          if (j.id == primaryJwxt.id)
            for (final draft in jwxtAddedDrafts)
              () {
                final built = slotFromDraft(draft);
                final blank = CourseSlot(
                  day: built.day,
                  startNode: built.startNode,
                  endNode: built.endNode,
                  weeks: built.weeks,
                  teacher: teacherVal ?? '',
                );
                return CourseSlotPatch.between(blank, built);
              }(),
        ];

        final nextEdit = baseEdit.copyWith(
          name: nameVal,
          clearName: clearName,
          teacher: teacherVal,
          clearTeacher: clearTeacher,
          clearLocation: true,
          note: noteVal,
          clearNote: clearNote,
          clearCourseKind: true,
          slotEdits: slotEdits,
          addedSlots: addedPatches,
          deleted: false,
          updatedAt: nowIso,
        );
        if (nextEdit.isEmpty) {
          if (workingCourseEdits.remove(j.id) != null) {
            courseEditsChanged = true;
          }
        } else {
          workingCourseEdits[j.id] = nextEdit;
          courseEditsChanged = true;
        }
      }

      // 同步同组吸附的已有手动课（空时段则移除）。
      for (final m in manualMembers) {
        final idx = workingManual.indexWhere((c) => c.id == m.id);
        if (idx < 0) continue;
        final mergedSlots = _mergeFormSlots(
          manualSlotsByCourse[m.id] ?? const [],
        );
        if (mergedSlots.isEmpty) {
          workingManual.removeAt(idx);
          workingUserColors.remove(m.id);
          final beforeLen = workingDateEdits.length;
          workingDateEdits.removeWhere((e) => e.courseId == m.id);
          if (workingDateEdits.length != beforeLen) dateEditsChanged = true;
          manualChanged = true;
          userColorsChanged = true;
        } else {
          survivingIds.add(m.id);
          workingManual[idx] = workingManual[idx].copyWith(
            name: trimmedName,
            note: trimmedGlobalNote,
            slots: _carrySplitFrom(workingManual[idx].slots, mergedSlots),
          );
          manualChanged = true;
        }
      }
    } else {
      // 全为手动课：规整到主手动课，合并历史同名分裂记录。
      final idx = workingManual.indexWhere((c) => c.id == primary.id);
      if (idx < 0) return null;
      survivingIds.add(primary.id);
      final rebuiltSlots = _mergeFormSlots([
        for (final draft in slots)
          slotFromDraft(
            draft,
            minWeeksLen: draft.sourceSlot?.weeks.length ?? totalWeeks,
          ),
      ]);
      final oldPrimary = workingManual[idx];
      var updatedPrimary = oldPrimary.copyWith(
        name: trimmedName,
        note: trimmedGlobalNote,
        slots: _carrySplitFrom(oldPrimary.slots, rebuiltSlots),
      );
      if (updatedPrimary.colorIndex == null &&
          updatedPrimary.assignedColorIndex == null) {
        updatedPrimary = updatedPrimary.copyWith(
          assignedColorIndex: _colorForOne(updatedPrimary),
        );
      }
      workingManual[idx] = updatedPrimary;
      manualChanged = true;

      final mergedIds = {
        for (final m in manualMembers)
          if (m.id != primary.id) m.id,
      };
      if (mergedIds.isNotEmpty) {
        workingManual.removeWhere((c) => mergedIds.contains(c.id));
        for (final mid in mergedIds) {
          if (workingUserColors.remove(mid) != null) {
            userColorsChanged = true;
          }
        }
        // 将副手动课上的单日修改迁移到主手动课 ID。
        for (var i = 0; i < workingDateEdits.length; i++) {
          final e = workingDateEdits[i];
          if (mergedIds.contains(e.courseId)) {
            workingDateEdits[i] = CourseDateEdit.tryParse({
              ...e.toJson(),
              'courseId': primary.id,
            })!;
            dateEditsChanged = true;
          }
        }
      }
    }

    if (colorChanged) {
      for (final id in survivingIds) {
        if (userArgb == null) {
          workingUserColors.remove(id);
        } else {
          workingUserColors[id] = userArgb | 0xFF000000;
        }
      }
      userColorsChanged = true;
      // 清除组内单日局部颜色，保持与 setUserCourseColor 一致。
      final nextDates = <CourseDateEdit>[];
      for (final e in workingDateEdits) {
        if (!survivingIds.contains(e.courseId) ||
            (e.color == null && !e.useDefaultColor)) {
          nextDates.add(e);
        } else {
          dateEditsChanged = true;
          final cleaned = e.copyWith(clearColor: true, useDefaultColor: false);
          if (!cleaned.isEmpty) nextDates.add(cleaned);
        }
      }
      if (dateEditsChanged) {
        workingDateEdits
          ..clear()
          ..addAll(nextDates);
      }
    }

    // 清理被全量改名/改教师覆盖的组内单日局部字段。
    final originalName = primary.name.trim();
    final globalNameChanged = trimmedName != originalName;
    if (globalNameChanged || teacherChanged) {
      final cleaned = <CourseDateEdit>[];
      for (final e in workingDateEdits) {
        if (!survivingIds.contains(e.courseId) || e.isDelete) {
          cleaned.add(e);
          continue;
        }
        final updated = e.copyWith(
          clearName: globalNameChanged,
          clearTeacher: teacherChanged,
        );
        if (updated.name != e.name || updated.teacher != e.teacher) {
          dateEditsChanged = true;
        }
        if (!updated.isEmpty) cleaned.add(updated);
      }
      if (dateEditsChanged) {
        workingDateEdits
          ..clear()
          ..addAll(cleaned);
      }
    }

    if (courseEditsChanged) {
      nextCourseEdits = Map.unmodifiable(workingCourseEdits);
    }
    if (manualChanged) {
      nextManual = List.unmodifiable(workingManual);
    }
    if (dateEditsChanged) {
      nextDateEdits = List.unmodifiable(workingDateEdits);
    }
    if (userColorsChanged) {
      nextUserColors = Map.of(workingUserColors);
    }

    await _inScope(
      () => TimetableStore.writeBatch(() async {
        if (nextManual != null) {
          await TimetableStore.saveManualCourses(nextManual);
        }
        if (nextCourseEdits != null) {
          await ScheduleStore.saveCourseEdits(nextCourseEdits);
        }
        if (nextDateEdits != null) {
          await ScheduleStore.saveCourseDateEdits(nextDateEdits);
        }
        if (nextUserColors != null) {
          await TimetableStore.saveUserCourseColors(nextUserColors);
        }
      }),
    );

    if (nextManual != null) _manualCourses = nextManual;
    if (nextCourseEdits != null) _courseEdits = nextCourseEdits;
    if (nextDateEdits != null) _dateEdits = nextDateEdits;
    if (nextUserColors != null) _userColors = nextUserColors;
    _clampViewingWeek();
    _scheduleVersion++;
    notifyListeners();
    _fireScheduleChanged(ScheduleChangeReason.courseEdit);
    return courses.where((c) => c.id == primary.id).firstOrNull;
  }, resultFields: _savedResultFields);

  /// 将当前单周的一次课程安排移为独立考试，连续节次仍算同一次安排。
  /// 原课程仅删除这一次；考试之后的编辑、删除不再关联原课程。
  /// 从底层时段移除这一周，撤销整天调课也不会重新出现原课程。
  /// 全部相关文件批量保存成功后才发布内存变更；保存失败时保留原课程与日程。
  Future<ScheduleEvent?> convertCourseOccurrenceToExam({
    required GridCell cell,
    required String title,
    required String location,
    required String note,
    required int day,
    required int startNode,
    required int endNode,
  }) => _log.operation<ScheduleEvent?>('course.convert_to_exam', () async {
    final key = _occurrenceKey(cell);
    final base = baseOccurrenceOf(cell);
    if (key == null ||
        base == null ||
        title.trim().isEmpty ||
        day < 1 ||
        day > 7 ||
        startNode < 1 ||
        endNode < startNode ||
        endNode > lastPeriod) {
      return null;
    }
    // 表单保存前该次课可能已经删除或挪走，不能用旧格子重复生成考试。
    final stillPresent =
        cellsForDay(_weekOfDate(cell.date!), cell.date!.weekday).any(
          (current) => current.activeThisWeek && _occurrenceKey(current) == key,
        );
    final start = TimeOfDayMinutes.tryParse(periodStart(startNode));
    final end = TimeOfDayMinutes.tryParse(periodEnd(endNode));
    if (!stillPresent ||
        start == null ||
        end == null ||
        end.compareTo(start) <= 0) {
      return null;
    }
    final original = base.course.slots[base.slotIndex];
    final replacement = original.copyWith(
      weeks: weeksToBits(
        weeksOf(original).where((week) => week != base.week),
        original.weeks.length,
      ),
      weeksLabel: '',
    );
    List<Course>? nextManual;
    Map<String, CourseEdit>? nextCourseEdits;
    if (base.course.isManual) {
      final stored = manualCourseById(base.course.id);
      if (stored == null) return null;
      final index = _indexOfEqualSlot(stored.slots, original, base.slotIndex);
      if (index < 0) return null;
      final slots = [...stored.slots]..[index] = replacement;
      nextManual = List.unmodifiable([
        for (final course in _manualCourses)
          if (course.id == stored.id) stored.copyWith(slots: slots) else course,
      ]);
    } else {
      final originTag = slotOriginOf(original);
      final edit = _editBase(base.course.id);
      if (edit == null) return null;
      if (originTag != null &&
          originTag.added &&
          originTag.addedIndex != null) {
        final idx = originTag.addedIndex!;
        if (idx < 0 || idx >= edit.addedSlots.length) return null;
        final nextAdded = [...edit.addedSlots];
        if (weeksOf(replacement).isEmpty) {
          nextAdded.removeAt(idx);
        } else {
          final blank = CourseSlot(
            day: replacement.day,
            startNode: replacement.startNode,
            endNode: replacement.endNode,
            weeks: replacement.weeks,
            teacher: edit.teacher ?? '',
            location: edit.location ?? '',
            kind: edit.courseKind,
          );
          nextAdded[idx] = CourseSlotPatch.between(blank, replacement);
        }
        nextCourseEdits = Map.unmodifiable({
          ..._courseEdits,
          base.course.id: edit.copyWith(
            addedSlots: nextAdded,
            updatedAt: DateTime.now().toIso8601String(),
          ),
        });
      } else {
        final raw = _jwxtOriginal(base.course.id, original, base.slotIndex);
        if (raw == null) return null;
        final replacements = <CourseSlot>[];
        for (var index = 0; index < base.course.slots.length; index++) {
          final slot = base.course.slots[index];
          if (slotOriginOf(slot)?.added ?? false) continue;
          final origin = _jwxtOriginal(base.course.id, slot, index);
          if (origin == null || !_sameSlot(origin, raw)) continue;
          replacements.add(index == base.slotIndex ? replacement : slot);
        }
        nextCourseEdits = Map.unmodifiable({
          ..._courseEdits,
          base.course.id: _withJwxtSlotReplacements(raw, replacements, edit),
        });
      }
    }
    final exam = ScheduleEvent(
      id: 'event-${DateTime.now().microsecondsSinceEpoch}-${_eventSeq++}',
      kind: ScheduleKind.exam,
      source: ScheduleSource.manual,
      title: title.trim(),
      date: mondayOfWeek(cell.date!).add(Duration(days: day - 1)),
      start: start,
      end: end,
      location: location.trim(),
      note: note.trim(),
      courseCode: cell.course.code.isEmpty ? null : cell.course.code,
    );
    final previousDateEdits = _dateEdits;
    final previousEvents = _scheduleEvents;
    final previousManual = _manualCourses;
    final previousCourseEdits = _courseEdits;
    final previousSnapshot = _snapshot;
    final previousOverrides = _overrides;
    final previousDaySwaps = _daySwaps;
    final nextDateEdits = List<CourseDateEdit>.unmodifiable([
      for (final edit in previousDateEdits)
        if (edit.scope != DateEditScope.oneDay ||
            !edit.matches(key.courseId, key.date, key.start, key.end))
          edit,
    ]);
    final nextEvents = List<ScheduleEvent>.unmodifiable([
      ...previousEvents,
      exam,
    ]);
    await _inScope(
      () => TimetableStore.writeBatch(() async {
        if (nextManual != null) {
          await TimetableStore.saveManualCourses(nextManual);
        }
        if (nextCourseEdits != null) {
          await ScheduleStore.saveCourseEdits(nextCourseEdits);
        }
        if (nextDateEdits.length != previousDateEdits.length) {
          await ScheduleStore.saveCourseDateEdits(nextDateEdits);
        }
        await ScheduleStore.saveEvents(nextEvents);
        if (!identical(_dateEdits, previousDateEdits) ||
            !identical(_scheduleEvents, previousEvents) ||
            !identical(_manualCourses, previousManual) ||
            !identical(_courseEdits, previousCourseEdits) ||
            !identical(_snapshot, previousSnapshot) ||
            !identical(_overrides, previousOverrides) ||
            !identical(_daySwaps, previousDaySwaps)) {
          throw const TimetablePersistenceException();
        }
      }),
    );
    if (nextManual != null) _manualCourses = nextManual;
    if (nextCourseEdits != null) _courseEdits = nextCourseEdits;
    _dateEdits = nextDateEdits;
    _scheduleEvents = nextEvents;
    _clampViewingWeek();
    _notifyEvents();
    return exam;
  }, resultFields: _savedResultFields);

  /// 替换一个显示时段，手动课更新本地课程，教务课保存原时段的差异覆盖。
  Future<Course?> _replaceFormSlot(
    Course course,
    int index,
    CourseSlot replacement,
  ) async {
    final original = course.slots[index];
    if (course.isManual) {
      final stored = manualCourseById(course.id);
      if (stored == null) return null;
      final target = _indexOfEqualSlot(stored.slots, original, index);
      if (target < 0) return null;
      final slots = [...stored.slots]..[target] = replacement;
      return updateManualCourse(stored.copyWith(slots: _mergeFormSlots(slots)));
    }
    final originTag = slotOriginOf(original);
    if (originTag != null && originTag.added && originTag.addedIndex != null) {
      final edit = _editBase(course.id);
      final idx = originTag.addedIndex!;
      if (edit == null || idx < 0 || idx >= edit.addedSlots.length) return null;
      final nextAdded = [...edit.addedSlots];
      final blank = CourseSlot(
        day: replacement.day,
        startNode: replacement.startNode,
        endNode: replacement.endNode,
        weeks: replacement.weeks,
        teacher: edit.teacher ?? '',
        location: edit.location ?? '',
        kind: edit.courseKind,
      );
      nextAdded[idx] = CourseSlotPatch.between(blank, replacement);
      await _setCourseEdit(
        edit.copyWith(
          addedSlots: nextAdded,
          updatedAt: DateTime.now().toIso8601String(),
        ),
      );
      return courses.where((value) => value.id == course.id).firstOrNull;
    }
    final raw = _jwxtOriginal(course.id, original, index);
    final edit = _editBase(course.id);
    if (raw == null || edit == null) return null;
    final replacements = <CourseSlot>[];
    for (var i = 0; i < course.slots.length; i++) {
      final slot = course.slots[i];
      if (slotOriginOf(slot)?.added ?? false) continue;
      final origin = _jwxtOriginal(course.id, slot, i);
      if (origin == null || !_sameSlot(origin, raw)) continue;
      replacements.add(i == index ? replacement : slot);
    }
    await _saveJwxtSlotReplacements(course.id, raw, replacements, edit);
    return courses.where((value) => value.id == course.id).firstOrNull;
  }

  Future<void> _saveJwxtSlotReplacements(
    String courseId,
    CourseSlot raw,
    List<CourseSlot> replacements,
    CourseEdit edit,
  ) => _setCourseEdit(_withJwxtSlotReplacements(raw, replacements, edit));

  /// 仅构造时段覆盖，供普通编辑与课程转考试的批量保存复用。
  static CourseEdit _withJwxtSlotReplacements(
    CourseSlot raw,
    List<CourseSlot> replacements,
    CourseEdit edit,
  ) {
    final base = raw.copyWith(
      teacher: edit.teacher,
      location: edit.location,
      kind: edit.courseKind,
    );
    final record = CourseSlotEdit(
      original: raw.ref,
      originalWeeks: raw.weeks,
      replacements: [
        for (final value in _mergeFormSlots(replacements))
          CourseSlotPatch.between(base, value),
      ],
    );
    return edit.copyWith(
      slotEdits: [
        for (final previous in edit.slotEdits)
          if (!previous.matches(raw)) previous,
        record,
      ],
      updatedAt: DateTime.now().toIso8601String(),
    );
  }

  /// 恢复位置或合并安排时，仅合并位置和字段完全相同的时段。
  static List<CourseSlot> _mergeFormSlots(List<CourseSlot> slots) {
    final result = <CourseSlot>[];
    for (final slot in slots) {
      final index = result.indexWhere(
        (other) =>
            other.ref == slot.ref &&
            other.teacher == slot.teacher &&
            other.location == slot.location &&
            other.note == slot.note &&
            other.kind == slot.kind &&
            other.isLab == slot.isLab &&
            other.nameOverride == slot.nameOverride &&
            other.color == slot.color &&
            other.useDefaultColor == slot.useDefaultColor &&
            other.splitFrom == slot.splitFrom,
      );
      if (index < 0) {
        result.add(slot);
      } else {
        final old = result[index];
        result[index] = old.copyWith(
          weeks: weeksToBits(
            {...weeksOf(old), ...weeksOf(slot)},
            old.weeks.length > slot.weeks.length
                ? old.weeks.length
                : slot.weeks.length,
          ),
          weeksLabel: '',
        );
      }
    }
    return result;
  }

  // ---- 拖动调课（spec §13.2，jwxt §3.2）----

  /// 最后一节（作息表最大节次；没有作息时用 nodesPerDay）。
  int get lastPeriod {
    var max = 0;
    for (final p in periods) {
      if (p.node > max) max = p.node;
    }
    return max > 0 ? max : settings.nodesPerDay;
  }

  /// 把 [course] 的第 [slotIndex] 个时段（[course] 取自 [cellsForDay]/[courses]，
  /// 即套用调课后的课程）在第 [week] 周拖到 [toDay] 的 [toStartPeriod] 起，时长不变。
  ///
  /// - [MoveScope.thisWeek]：只移第 [week] 周；[MoveScope.fromThisWeek]：移该时段
  ///   第 [week] 周及以后实际有课的周，之前的周不动。
  /// - 落回原位 → [MoveStatus.noChange]，不写任何东西。
  /// - 手动课直接改时段；教务课写调课记录（同一原时段的已有记录会合并）。
  /// - 冲突不拦，结果里给出按课名排序的冲突课名。
  Future<MoveResult> moveSlot(
    Course course,
    int slotIndex, {
    required int toDay,
    required int toStartPeriod,
    required int week,
    required MoveScope scope,
  }) async {
    if (slotIndex < 0 || slotIndex >= course.slots.length) {
      return const MoveResult.error(MoveError.invalidSlot);
    }
    final slot = course.slots[slotIndex];
    if (!slot.hasFixedTime) {
      return const MoveResult.error(MoveError.invalidSlot);
    }
    if (toDay < 1 || toDay > 7 || toStartPeriod < 1) {
      return const MoveResult.error(MoveError.invalidTarget);
    }
    final toEnd = toStartPeriod + slot.span - 1;
    if (toEnd > lastPeriod) {
      return const MoveResult.error(MoveError.pastLastPeriod);
    }
    if (!slot.hasClassInWeek(week)) {
      return const MoveResult.error(MoveError.notInWeek);
    }
    if (toDay == slot.day && toStartPeriod == slot.startNode) {
      return const MoveResult.noChange();
    }
    final affected = switch (scope) {
      MoveScope.thisWeek => [week],
      MoveScope.fromThisWeek => [
        for (final w in weeksOf(slot))
          if (w >= week) w,
      ],
      MoveScope.allWeeks => weeksOf(slot),
    };

    if (course.isManual) {
      final index = _manualCourses.indexWhere((c) => c.id == course.id);
      if (index < 0) return const MoveResult.error(MoveError.invalidSlot);
      final stored = _manualCourses[index];
      final si = _indexOfEqualSlot(stored.slots, slot, slotIndex);
      if (si < 0) return const MoveResult.error(MoveError.invalidSlot);
      final next = stored.copyWith(
        slots: moveManualSlots(
          stored.slots,
          si,
          affected,
          toDay: toDay,
          toStart: toStartPeriod,
          toEnd: toEnd,
        ),
      );
      _manualCourses = [..._manualCourses]..[index] = next;
      await _persistManual(ScheduleChangeReason.move);
    } else {
      final originTag = slotOriginOf(slot);
      if (originTag != null &&
          originTag.added &&
          originTag.addedIndex != null) {
        final edit = _editBase(course.id);
        final idx = originTag.addedIndex!;
        if (edit == null || idx < 0 || idx >= edit.addedSlots.length) {
          return const MoveResult.error(MoveError.invalidSlot);
        }
        final currentAdded = [
          for (var i = 0; i < edit.addedSlots.length; i++)
            edit.addedSlots[i].apply(
              CourseSlot(
                day: edit.addedSlots[i].day,
                startNode: edit.addedSlots[i].startNode,
                endNode: edit.addedSlots[i].endNode,
                weeks: edit.addedSlots[i].weeks,
                teacher: edit.teacher ?? '',
                location: edit.location ?? '',
                kind: edit.courseKind,
              ),
            ),
        ];
        final movedAdded = moveManualSlots(
          currentAdded,
          idx,
          affected,
          toDay: toDay,
          toStart: toStartPeriod,
          toEnd: toEnd,
        );
        final nextPatches = [
          for (final item in movedAdded)
            CourseSlotPatch.between(
              CourseSlot(
                day: item.day,
                startNode: item.startNode,
                endNode: item.endNode,
                weeks: item.weeks,
                teacher: edit.teacher ?? '',
                location: edit.location ?? '',
                kind: edit.courseKind,
              ),
              item,
            ),
        ];
        await _setCourseEdit(
          edit.copyWith(
            addedSlots: nextPatches,
            updatedAt: DateTime.now().toIso8601String(),
          ),
        );
        return MoveResult.moved(
          affectedWeeks: affected,
          conflictNames: _conflictNames(
            course.id,
            toDay,
            toStartPeriod,
            toEnd,
            affected,
          ),
        );
      }
      final origin = _jwxtOriginal(course.id, slot, slotIndex);
      if (origin == null) return const MoveResult.error(MoveError.invalidSlot);
      final edit = _courseEdits[course.id];
      if (edit != null &&
          edit.slotEdits.any((value) => value.matches(origin))) {
        final peers = <CourseSlot>[];
        var movingIndex = -1;
        for (var i = 0; i < course.slots.length; i++) {
          final candidate = course.slots[i];
          if (slotOriginOf(candidate)?.added ?? false) continue;
          final raw = _jwxtOriginal(course.id, candidate, i);
          if (raw == null || !_sameSlot(raw, origin)) continue;
          if (i == slotIndex) movingIndex = peers.length;
          peers.add(candidate);
        }
        if (movingIndex < 0) {
          return const MoveResult.error(MoveError.invalidSlot);
        }
        await _saveJwxtSlotReplacements(
          course.id,
          origin,
          moveManualSlots(
            peers,
            movingIndex,
            affected,
            toDay: toDay,
            toStart: toStartPeriod,
            toEnd: toEnd,
          ),
          edit,
        );
        return MoveResult.moved(
          affectedWeeks: affected,
          conflictNames: _conflictNames(
            course.id,
            toDay,
            toStartPeriod,
            toEnd,
            affected,
          ),
        );
      }
      bool same(SlotOverride o) =>
          o.matchesKey(course.id, origin) && o.origWeeks == origin.weeks;
      var next = subtractOverrideWeeks(_overrides, same, affected);
      final backHome =
          toDay == origin.day &&
          toStartPeriod == origin.startNode &&
          toEnd == origin.endNode;
      if (!backHome) {
        next = [
          ...next,
          SlotOverride(
            id: 'ovr-${DateTime.now().microsecondsSinceEpoch}-${_manualSeq++}',
            courseId: course.id,
            origDay: origin.day,
            origStart: origin.startNode,
            origEnd: origin.endNode,
            origWeeks: origin.weeks,
            weeks: affected,
            scope: scope,
            fromWeek: week,
            toDay: toDay,
            toStart: toStartPeriod,
            toEnd: toEnd,
            createdAt: DateTime.now().toIso8601String(),
          ),
        ];
      }
      await _setOverrides(next, ScheduleChangeReason.move);
    }
    return MoveResult.moved(
      affectedWeeks: affected,
      conflictNames: _conflictNames(
        course.id,
        toDay,
        toStartPeriod,
        toEnd,
        affected,
      ),
    );
  }

  /// 详情页「恢复原位置」：删掉该时段对应教务原时段的全部调课记录。
  /// 手动课或没有调课记录时返回 false。
  Future<bool> restoreOverride(Course course, int slotIndex) async {
    if (course.isManual) return false;
    if (slotIndex < 0 || slotIndex >= course.slots.length) return false;
    final origin = _jwxtOriginal(course.id, course.slots[slotIndex], slotIndex);
    if (origin == null) return false;
    final edit = _courseEdits[course.id];
    var restoredSlots = false;
    if (edit != null && edit.slotEdits.any((value) => value.matches(origin))) {
      final replacements = <CourseSlot>[];
      for (var i = 0; i < course.slots.length; i++) {
        final slot = course.slots[i];
        final raw = _jwxtOriginal(course.id, slot, i);
        if (raw == null || !_sameSlot(raw, origin)) continue;
        if (slot.ref != origin.ref) restoredSlots = true;
        replacements.add(
          slot.copyWith(
            day: origin.day,
            startNode: origin.startNode,
            endNode: origin.endNode,
            clearSplitFrom: true,
          ),
        );
      }
      if (restoredSlots) {
        await _saveJwxtSlotReplacements(course.id, origin, replacements, edit);
      }
    }
    final next = [
      for (final o in _overrides)
        if (!(o.matchesKey(course.id, origin) && o.origWeeks == origin.weeks))
          o,
    ];
    if (next.length == _overrides.length) return restoredSlots;
    await _setOverrides(next, ScheduleChangeReason.restore);
    return true;
  }

  /// 该时段是调过的教务课时段时返回原时间（详情页「已调课：原 周X 第 a–b 节」）；
  /// 否则 null。
  SlotOverrideInfo? overrideInfoFor(Course course, int slotIndex) {
    if (course.isManual) return null;
    if (slotIndex < 0 || slotIndex >= course.slots.length) return null;
    final o = slotOriginOf(course.slots[slotIndex]);
    if (o == null || !o.moved || o.courseId != course.id) return null;
    return SlotOverrideInfo(
      originalDay: o.original.day,
      originalStart: o.original.startNode,
      originalEnd: o.original.endNode,
    );
  }

  /// 该时段是否有调课记录（调过去的时段）。
  bool hasOverride(Course course, int slotIndex) =>
      overrideInfoFor(course, slotIndex) != null;

  // ===== 第 4/10 条：日程、教务课编辑/删除、教务考试覆盖 =====

  /// 盘上的原始日程：手动日程 + 教务考试原样（覆盖层另存，不改这里的教务条目）。
  List<ScheduleEvent> _scheduleEvents = const [];

  /// 教务课编辑 / 删除记录（按 courseId），`course_edits.json`。
  Map<String, CourseEdit> _courseEdits = const {};

  /// 远程日程覆盖（教务按原始 examKey，PU 按稳定 id），`exam_overrides.json`。
  Map<String, ExamOverride> _examOverrides = const {};

  /// 考试安排页轻量本地存储（展示元信息、暂未安排考务课程、本地已考标注），`exam_meta.json`。
  ExamMetaData _examMeta = const ExamMetaData();

  /// 当前学期有效的考试安排页元信息（缓存属于其他学期时按空处理）。
  ExamMetaData get examMeta {
    final currentTerm = settings.termCode.trim();
    if (_examMeta.termCode.isNotEmpty &&
        currentTerm.isNotEmpty &&
        _examMeta.termCode != currentTerm) {
      return const ExamMetaData();
    }
    return _examMeta;
  }

  /// 查询某场教务考试的展示元信息（校区/楼栋/教室/座位号/批次）；手动考试返回 null。
  ExamDisplayMeta? examDisplayMetaOf(ScheduleEvent event) {
    if (!event.isFromJwxt || !event.isExam) return null;
    final rawKey = jwxtExamKeyOf(event.id) ?? event.jwxtKey;
    if (rawKey == null) return null;
    return examMeta.details[rawKey];
  }

  /// 该教务考试的考场地点是否已被用户在本地覆盖。
  bool isJwxtExamLocationOverridden(ScheduleEvent event) {
    if (!event.isFromJwxt || !event.isExam) return false;
    final rawKey = jwxtExamKeyOf(event.id) ?? event.jwxtKey;
    if (rawKey == null) return false;
    return _examOverrides[rawKey]?.location != null;
  }

  Object? _unscheduledCacheKey;
  List<UnscheduledExamCourse> _unscheduledCoursesCache = const [];
  List<UnscheduledExamCourse> _markedDoneUnscheduledCache = const [];

  void _ensureUnscheduledCache() {
    final meta = examMeta;
    final events = _effectiveEvents;
    final cacheKey = (events, meta);
    if (_unscheduledCacheKey == cacheKey) return;
    _unscheduledCacheKey = cacheKey;
    if (meta.unscheduledCourses.isEmpty) {
      _unscheduledCoursesCache = const [];
      _markedDoneUnscheduledCache = const [];
      return;
    }
    final scheduled = <String>{
      for (final e in events)
        if (e.isExam && (e.courseCode ?? '').trim().isNotEmpty)
          e.courseCode!.trim(),
    };
    final pending = <UnscheduledExamCourse>[];
    final marked = <UnscheduledExamCourse>[];
    for (final c in meta.unscheduledCourses) {
      if (scheduled.contains(c.courseCode)) continue;
      if (meta.markedDoneCourseCodes.contains(c.courseCode)) {
        marked.add(c);
      } else {
        pending.add(c);
      }
    }
    _unscheduledCoursesCache = List.unmodifiable(pending);
    _markedDoneUnscheduledCache = List.unmodifiable(marked);
  }

  /// 仍显示在「暂未安排考务」中的课程（自动隐藏已有考试安排或已标注「已考试」的课程）。
  List<UnscheduledExamCourse> get unscheduledExamCourses {
    _ensureUnscheduledCache();
    return _unscheduledCoursesCache;
  }

  /// 已由用户本地标注为「已考试」的未排考务课程（展示在「已结束」分组内）。
  List<UnscheduledExamCourse> get markedDoneUnscheduledExams {
    _ensureUnscheduledCache();
    return _markedDoneUnscheduledCache;
  }

  /// 保存考试安排页元信息到 `exam_meta.json`。
  Future<void> saveExamMeta(ExamMetaData meta) async {
    await _inScope(() => ScheduleStore.saveExamMeta(meta));
    _examMeta = meta;
    notifyListeners();
  }

  /// 将暂未安排考务的课程本地标注为「已考试」。
  Future<void> markUnscheduledExamDone(String courseCode) async {
    final code = courseCode.trim();
    if (code.isEmpty) return;
    final base = examMeta;
    if (base.markedDoneCourseCodes.contains(code)) return;
    final next = base.copyWith(
      termCode: base.termCode.isNotEmpty
          ? base.termCode
          : settings.termCode.trim(),
      markedDoneCourseCodes: Set.unmodifiable({
        ...base.markedDoneCourseCodes,
        code,
      }),
    );
    await saveExamMeta(next);
  }

  /// 取消暂未安排考务课程的本地「已考试」标注。
  Future<void> unmarkUnscheduledExamDone(String courseCode) async {
    final code = courseCode.trim();
    if (code.isEmpty) return;
    final base = examMeta;
    if (!base.markedDoneCourseCodes.contains(code)) return;
    final nextCodes = {...base.markedDoneCourseCodes}..remove(code);
    final next = base.copyWith(
      markedDoneCourseCodes: Set.unmodifiable(nextCodes),
    );
    await saveExamMeta(next);
  }

  /// 「其他」日程按名称固定的色号（`schedule_events.json` 顶层 `otherColors`）。
  /// 一经分配不再重算；删掉某名称的最后一条日程也保留（无害）。
  Map<String, int> _otherColors = const {};

  /// 「其他」日程配色表（名称 → 色号，名称按 [normalizeCourseName]）。
  Map<String, int> get otherColors => Map.unmodifiable(_otherColors);

  static String _otherKey(String name) => normalizeCourseName(name);

  /// 「其他」日程色号（0-based，同课程色板）。按名称查固定表；表里没有（理论上
  /// 不会出现）时退回名称哈希，不写盘。考试不用色号（用 settings.examColor）。
  int otherColorIndexOf(ScheduleEvent e) =>
      _otherColors[_otherKey(e.title)] ?? courseColorIndexForName(e.title);

  /// 给新名称挑色号：优先「没有任何课程使用、也没有其他名称使用」的，再退到
  /// 「没有课程使用」的，都没有（课程占满色板）→ 名称哈希。从名称哈希位起顺序找，
  /// 结果确定。只读课程颜色（[colorIndexOf]），不写 course_colors.json、不触发重算。
  int _pickOtherColor(String name) {
    final size = activePalette.length;
    final hash = courseColorIndexForName(name) % size;
    final byCourses = <int>{
      for (final c in combinedCourses) colorIndexOf(c) % size,
    };
    final byNames = {for (final v in _otherColors.values) v % size};
    for (final avoidNames in [true, false]) {
      for (var i = 0; i < size; i++) {
        final idx = (hash + i) % size;
        if (byCourses.contains(idx)) continue;
        if (avoidNames && byNames.contains(idx)) continue;
        return idx;
      }
    }
    return hash;
  }

  /// 确保 [name] 有固定色号；[inherit] 非空且名称未登记时直接用它（改名不变色）。
  /// 返回是否新增了条目。
  bool _ensureOtherColor(String name, {int? inherit}) {
    final key = _otherKey(name);
    if (_otherColors.containsKey(key)) return false;
    _otherColors = Map.unmodifiable({
      ..._otherColors,
      key: inherit ?? _pickOtherColor(name),
    });
    return true;
  }

  /// 启动时补齐：「其他」日程名称缺色号的各分配一次。返回是否有变化。
  bool _backfillOtherColors() {
    var changed = false;
    for (final e in _scheduleEvents) {
      if (e.kind == ScheduleKind.other && _ensureOtherColor(e.title)) {
        changed = true;
      }
    }
    return changed;
  }

  static TimetableSyncDiffResult _mergeSyncDiff(
    TimetableSyncDiffResult? a,
    TimetableSyncDiffResult b,
  ) {
    if (a == null) return b;
    return TimetableSyncDiffResult(
      allWritten: [...a.allWritten, ...b.allWritten],
      toNotify: [...a.toNotify, ...b.toNotify],
    );
  }

  /// 课表同步成功后拉教务考试并整批替换（覆盖层由 [replaceJwxtExams] 按 examKey
  /// 保留 / 清理），同时顺序拉取暂未安排考务的课程列表（失败时降级保留本地缓存）。
  /// 单独返回考试更新状态。拉取失败时保留对应缓存，不改变课程同步结果。
  Future<(List<ScheduleEvent>?, RefreshStatus)> _syncExams(
    String term, {
    required int bindingRevision,
  }) async {
    final host = _manager ?? this;
    final ExamFetchResult? fetched;
    try {
      fetched = await _fetchExamResult(term);
    } catch (error, stackTrace) {
      if (bindingRevision != host._portalBindingRevision) {
        return (null, RefreshStatus.skipped);
      }
      AppLog.reportOutcome('degraded', reason: 'exams_fetch_failed');
      _log.warning(
        'exams.fetch_failed_using_existing',
        fields: {'stage': 'sync.exams.fetch', 'outcome': 'cache_fallback'},
        error: error,
        stackTrace: stackTrace,
      );
      return (null, RefreshStatus.failure);
    }
    if (bindingRevision != host._portalBindingRevision || fetched == null) {
      return (null, RefreshStatus.skipped);
    }
    final exams = fetched.exams;
    final scopedExams =
        activeStorageId != kDefaultScheduleId &&
            isHistoricalSchedule(activeStorageId)
        ? _filterExamsToTermWindow(exams, settings)
        : exams;
    try {
      await replaceJwxtExams(scopedExams);
    } catch (error, stackTrace) {
      if (bindingRevision != host._portalBindingRevision) {
        return (null, RefreshStatus.skipped);
      }
      AppLog.reportOutcome('degraded', reason: 'exams_save_failed');
      _log.warning(
        'exams.save_failed_using_existing',
        fields: {'stage': 'sync.exams.save', 'outcome': 'cache_fallback'},
        error: error,
        stackTrace: stackTrace,
      );
      return (null, RefreshStatus.failure);
    }
    if (bindingRevision != host._portalBindingRevision) {
      return (null, RefreshStatus.skipped);
    }

    // 顺序拉取暂未安排考务课程（复用 _examApp 会话）；失败时降级保留缓存。
    var status = RefreshStatus.success;
    List<UnscheduledExamCourse>? fetchedUnscheduled;
    try {
      fetchedUnscheduled = await fetchUnscheduledExams(term);
    } catch (error, stackTrace) {
      if (bindingRevision != host._portalBindingRevision) {
        return (null, RefreshStatus.skipped);
      }
      status = RefreshStatus.failure;
      AppLog.reportOutcome(
        'degraded',
        reason: 'unscheduled_exams_fetch_failed',
      );
      _log.warning(
        'exams.unscheduled_fetch_failed_using_existing',
        fields: {
          'stage': 'sync.exams.unscheduled',
          'outcome': 'cache_fallback',
        },
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (bindingRevision != host._portalBindingRevision) {
      return (null, RefreshStatus.skipped);
    }

    final scopedKeys = {for (final e in scopedExams) ?e.jwxtKey};
    final scopedDetails = <String, ExamDisplayMeta>{
      for (final entry in fetched.details.entries)
        if (scopedKeys.contains(entry.key) && !entry.value.isEmpty)
          entry.key: entry.value,
    };
    final sameTerm = _examMeta.termCode.isEmpty || _examMeta.termCode == term;
    final nextMeta = ExamMetaData(
      termCode: term,
      details: Map.unmodifiable(scopedDetails),
      unscheduledCourses: List.unmodifiable(
        fetchedUnscheduled ??
            (sameTerm ? _examMeta.unscheduledCourses : const []),
      ),
      markedDoneCourseCodes: Set.unmodifiable(
        sameTerm ? _examMeta.markedDoneCourseCodes : const {},
      ),
    );
    final hasMeaningfulMeta =
        nextMeta.details.isNotEmpty ||
        nextMeta.unscheduledCourses.isNotEmpty ||
        nextMeta.markedDoneCourseCodes.isNotEmpty;
    if (hasMeaningfulMeta || !_examMeta.isEmpty) {
      try {
        await _inScope(() => ScheduleStore.saveExamMeta(nextMeta));
        _examMeta = nextMeta;
        notifyListeners();
      } catch (error, stackTrace) {
        if (bindingRevision != host._portalBindingRevision) {
          return (null, RefreshStatus.skipped);
        }
        status = RefreshStatus.failure;
        AppLog.reportOutcome('degraded', reason: 'exam_meta_save_failed');
        _log.warning(
          'exams.meta_save_failed',
          fields: {'stage': 'sync.exams.meta_save', 'outcome': 'degraded'},
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    return (
      [
        for (final e in _scheduleEvents)
          if (e.isFromJwxt && e.isExam) e,
      ],
      status,
    );
  }

  /// 跨日活动分日投影在周视图中，不写入用户手动日程。
  Iterable<ScheduleEvent> _calendarEvents(PuCalendarEntry activity) sync* {
    final start = activity.start, end = activity.end;
    for (
      var day = DateTime(start.year, start.month, start.day);
      day.isBefore(end);
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      final tomorrow = DateTime(day.year, day.month, day.day + 1);
      yield ScheduleEvent(
        id: 'pu-${activity.id}-${DateTime.utc(day.year, day.month, day.day).difference(DateTime.utc(start.year, start.month, start.day)).inDays}',
        kind: ScheduleKind.other,
        source: ScheduleSource.pu,
        title: activity.title,
        location: activity.address,
        date: day,
        note: '来自第二课堂 PU',
        start: start.isBefore(day)
            ? const TimeOfDayMinutes(0, 0)
            : TimeOfDayMinutes(start.hour, start.minute),
        end: !end.isBefore(tomorrow)
            ? const TimeOfDayMinutes(23, 59)
            : TimeOfDayMinutes(end.hour, end.minute),
      );
    }
  }

  /// 从 `pu-<activityId>` 或 `pu-<activityId>-<dayIndex>` 提取活动级覆盖键 `pu-<activityId>`。
  String? _puActivityKeyFromOverrideKey(String key) {
    if (!key.startsWith('pu-')) return null;
    final rest = key.substring(3);
    final dash = rest.indexOf('-');
    final activityId = dash < 0 ? rest : rest.substring(0, dash);
    return activityId.isEmpty ? null : 'pu-$activityId';
  }

  bool _isPuEventHidden(ScheduleEvent event) {
    if (!event.isFromPu) return false;
    final key = event.remoteKey;
    if (key == null) return false;
    final activityKey = _puActivityKeyFromOverrideKey(key);
    if (activityKey != null && _examOverrides[activityKey]?.deleted == true) {
      return true;
    }
    return _examOverrides[key]?.deleted == true;
  }

  /// 将 PU 活动列表分日展开并替换本课表的 PU 日程，保留所有 `pu-*` 用户覆盖记录。
  ///
  /// 仅在退出账号等明确场景通过 [clearPuEvents] 传入 `clearOverrides: true` 清理覆盖。
  Future<void> replacePuEvents(List<PuCalendarEntry> entries) async {
    await ensureLocalReady();
    final fresh = [for (final entry in entries) ..._calendarEvents(entry)];
    _scheduleEvents = List.unmodifiable([
      for (final event in _scheduleEvents)
        if (!event.isFromPu) event,
      ...fresh,
    ]);
    await _inScope(
      () =>
          ScheduleStore.saveEventsAndOtherColors(_scheduleEvents, _otherColors),
    );
    _notifyEvents(ScheduleChangeReason.sync);
  }

  /// 清空课表中的 PU 活动；[clearOverrides] 为 true（如退出 PU 账号）时一并清除 `pu-*` 覆盖记录。
  Future<void> clearPuEvents({bool clearOverrides = false}) async {
    await ensureLocalReady();
    if (clearOverrides) {
      final keptOverrides = {
        for (final override in _examOverrides.values)
          if (!override.key.startsWith('pu-')) override.key: override,
      };
      if (keptOverrides.length != _examOverrides.length) {
        await _inScope(() => ScheduleStore.saveExamOverrides(keptOverrides));
        _examOverrides = Map.unmodifiable(keptOverrides);
      }
    }
    _scheduleEvents = List.unmodifiable([
      for (final event in _scheduleEvents)
        if (!event.isFromPu) event,
    ]);
    await _inScope(
      () =>
          ScheduleStore.saveEventsAndOtherColors(_scheduleEvents, _otherColors),
    );
    _notifyEvents(ScheduleChangeReason.sync);
  }

  /// 当前已隐藏的 PU 活动数量（按活动编号去重）。
  int get hiddenPuEventCount {
    final ids = <String>{};
    for (final override in _examOverrides.values) {
      if (!override.deleted) continue;
      final activityKey = _puActivityKeyFromOverrideKey(override.key);
      if (activityKey != null) ids.add(activityKey);
    }
    return ids.length;
  }

  /// 恢复所有已隐藏的 PU 活动（清除 `pu-*` 的删除覆盖记录，保留其他来源与非删除编辑）。
  Future<int> restoreHiddenPuEvents() async {
    await ensureLocalReady();
    final removedCount = hiddenPuEventCount;
    final next = {
      for (final entry in _examOverrides.entries)
        if (!(entry.key.startsWith('pu-') && entry.value.deleted))
          entry.key: entry.value,
    };
    if (next.length == _examOverrides.length) return 0;
    await _inScope(() => ScheduleStore.saveExamOverrides(next));
    _examOverrides = Map.unmodifiable(next);
    _notifyEvents(ScheduleChangeReason.restore);
    return removedCount;
  }

  Object? _effectiveEventSources;
  List<ScheduleEvent> _effectiveEventCache = const [];
  Map<String, ScheduleEvent> _effectiveEventById = const {};
  final _eventsByDate = <DateTime, List<ScheduleEvent>>{};

  List<ScheduleEvent>? _rawEventIndexSource;
  Map<String, ScheduleEvent> _rawEventById = const {};

  List<ScheduleEvent>? _mergedExamsSource;
  List<ScheduleEvent> _mergedExamsCache = const [];
  Map<String, ScheduleEvent> _mergedExamById = const {};

  Object? _partitionedExamsKey;
  List<ScheduleEvent> _upcomingExamsCache = const [];
  List<ScheduleEvent> _pastExamsCache = const [];

  /// 套用远程覆盖后的日程（已删除的远程日程不在其中），id 不变。
  /// 日程与覆盖记录都按新集合替换，翻周等界面通知不重复套用和排序。
  List<ScheduleEvent> get _effectiveEvents {
    final sources = (_scheduleEvents, _examOverrides);
    if (_effectiveEventSources != sources) {
      _effectiveEventSources = sources;
      _effectiveEventCache = List.unmodifiable([
        for (final e in _scheduleEvents)
          if (e.remoteKey == null)
            e
          else if (_isPuEventHidden(e))
            ...const <ScheduleEvent>[]
          else if (_examOverrides[e.remoteKey] case final o?)
            ?o.applyTo(e)
          else
            e,
      ]);
      _effectiveEventById = {for (final e in _effectiveEventCache) e.id: e};
      _eventsByDate.clear();
      for (final event in _effectiveEventCache) {
        final date = event.date;
        (_eventsByDate[DateTime(date.year, date.month, date.day)] ??= []).add(
          event,
        );
      }
      for (final events in _eventsByDate.values) {
        events.sort((a, b) => a.start.compareTo(b.start));
      }
    }
    return _effectiveEventCache;
  }

  /// 全部日程（考试 + 其他，含教务与手动；已套用教务考试的编辑/删除），
  /// 未按 showExams 开关过滤。
  List<ScheduleEvent> get scheduleEvents => _effectiveEvents;

  /// 按 id O(1) 查找套用覆盖后的日程（未做教务/手动合并）。
  ScheduleEvent? scheduleEventById(String id) {
    _effectiveEvents;
    return _effectiveEventById[id];
  }

  void _ensureMergedExams() {
    final events = _effectiveEvents;
    if (identical(_mergedExamsSource, events)) return;
    _mergedExamsSource = events;
    _mergedExamsCache = List.unmodifiable(
      mergeExams([
        for (final e in events)
          if (e.isExam) e,
      ]),
    );
    _mergedExamById = {for (final e in _mergedExamsCache) e.id: e};
  }

  /// 按 id O(1) 查找合并去重后的考试（与列表卡片展示一致）。
  ScheduleEvent? mergedExamById(String id) {
    _ensureMergedExams();
    return _mergedExamById[id];
  }

  void _ensurePartitionedExams(DateTime today) {
    _ensureMergedExams();
    final minute = DateTime(
      today.year,
      today.month,
      today.day,
      today.hour,
      today.minute,
    );
    final key = (_mergedExamsCache, minute);
    if (_partitionedExamsKey == key) return;
    _partitionedExamsKey = key;
    final upcoming = <ScheduleEvent>[];
    final past = <ScheduleEvent>[];
    for (final e in _mergedExamsCache) {
      if (!e.endAt.isAfter(today)) {
        past.add(e);
      } else {
        upcoming.add(e);
      }
    }
    upcoming.sort((a, b) {
      final d = DateTime(
        a.date.year,
        a.date.month,
        a.date.day,
      ).compareTo(DateTime(b.date.year, b.date.month, b.date.day));
      if (d != 0) return d;
      return a.start.compareTo(b.start);
    });
    past.sort((a, b) {
      final d = DateTime(
        b.date.year,
        b.date.month,
        b.date.day,
      ).compareTo(DateTime(a.date.year, a.date.month, a.date.day));
      if (d != 0) return d;
      return b.start.compareTo(a.start);
    });
    _upcomingExamsCache = List.unmodifiable(upcoming);
    _pastExamsCache = List.unmodifiable(past);
  }

  /// [today] 时刻尚未结束的合并后考试，按日期与开始时间升序（按分钟缓存）。
  List<ScheduleEvent> upcomingExamsOn(DateTime today) {
    _ensurePartitionedExams(today);
    return _upcomingExamsCache;
  }

  /// 在 [today] 时刻已结束的合并后考试，按日期与开始时间倒序（按分钟缓存）。
  List<ScheduleEvent> pastExamsOn(DateTime today) {
    _ensurePartitionedExams(today);
    return _pastExamsCache;
  }

  /// 某天要显示的日程：考试受 [TimetableSettings.showExams] 控制，「其他」不受。
  /// 按开始时间排序。
  List<ScheduleEvent> scheduleEventsOn(DateTime date) {
    _effectiveEvents;
    return [
      for (final e
          in _eventsByDate[DateTime(date.year, date.month, date.day)] ??
              const <ScheduleEvent>[])
        if (!e.isExam || settings.showExams) e,
    ];
  }

  /// 首页卡片用：今天（[now] 默认 [clock]）最后一个可见项目的结束时间。
  /// 计入当天的课（已套用调课/编辑/删除）+ 可见日程（showExams 关时不计考试，
  /// 「其他」总计入）。今天什么都没有 → null。
  TimeOfDayMinutes? lastVisibleItemEndToday({DateTime? now}) {
    final n = now ?? clock();
    final today = DateTime(n.year, n.month, n.day);
    TimeOfDayMinutes? last;
    void take(TimeOfDayMinutes? t) {
      if (t != null && (last == null || t.compareTo(last!) > 0)) last = t;
    }

    if (settings.termStartDate != null) {
      for (final cell in _activeCellsOn(today)) {
        take(
          TimeOfDayMinutes.tryParse(
            timeForSlot(cell.course, cell.slot, date: today).end,
          ),
        );
      }
    }
    for (final e in scheduleEventsOn(today)) {
      take(e.end);
    }
    return last;
  }

  ScheduleEvent? _rawEvent(String id) {
    if (!identical(_rawEventIndexSource, _scheduleEvents)) {
      _rawEventIndexSource = _scheduleEvents;
      _rawEventById = {for (final e in _scheduleEvents) e.id: e};
    }
    return _rawEventById[id];
  }

  /// 教务考试的原始 examKey（课程号 + 原日期 + 原开始时间），供
  /// [isJwxtOverridden] / [restoreJwxtExam] 使用；编辑后展示的日期/时间可能已变，
  /// 不要用展示事件的 [ScheduleEvent.jwxtKey]。手动日程或 id 不存在 → null。
  String? jwxtExamKeyOf(String eventId) => _rawEvent(eventId)?.jwxtKey;

  int _eventSeq = 0;

  /// 新增手动日程（考试 / 其他）。强制 source=manual；id 为空或重复时自动生成。
  Future<ScheduleEvent> addScheduleEvent(ScheduleEvent event) async {
    final id = event.id.isEmpty || _rawEvent(event.id) != null
        ? 'event-${DateTime.now().microsecondsSinceEpoch}-${_eventSeq++}'
        : event.id;
    final saved = event.copyWith(id: id, source: ScheduleSource.manual);
    if (saved.kind == ScheduleKind.other) _ensureOtherColor(saved.title);
    _scheduleEvents = List.unmodifiable([..._scheduleEvents, saved]);
    await _persistEvents();
    return saved;
  }

  /// 编辑日程（按 [event].id 找）：手动的直接改；远程日程写覆盖层（按 remoteKey，
  /// 只记与教务原值不同的字段；若改回与教务原值完全一致，则移除覆盖记录）。id 不存在返回 false。
  Future<bool> updateScheduleEvent(ScheduleEvent event) async {
    final raw = _rawEvent(event.id);
    if (raw == null) return false;
    if (raw.isFromJwxt || raw.isFromPu) {
      final key = raw.remoteKey!;
      final diff = ExamOverride.diff(raw, event);
      if (diff.isNoOp) {
        if (!_examOverrides.containsKey(key)) return true;
        final next = Map<String, ExamOverride>.from(_examOverrides)
          ..remove(key);
        final unmodifiable = Map<String, ExamOverride>.unmodifiable(next);
        await _inScope(() => ScheduleStore.saveExamOverrides(unmodifiable));
        _examOverrides = unmodifiable;
        _notifyEvents();
        return true;
      }
      final next = Map<String, ExamOverride>.unmodifiable({
        ..._examOverrides,
        key: diff,
      });
      await _inScope(() => ScheduleStore.saveExamOverrides(next));
      _examOverrides = next;
      _notifyEvents();
      return true;
    }
    if (event.kind == ScheduleKind.other) {
      // 改名到已登记的名称 → 用该名称的颜色；改成新名称 → 沿用这条日程当前的颜色。
      _ensureOtherColor(
        event.title,
        inherit: raw.kind == ScheduleKind.other ? otherColorIndexOf(raw) : null,
      );
    }
    _scheduleEvents = List.unmodifiable([
      for (final e in _scheduleEvents)
        if (e.id == event.id)
          event.copyWith(source: ScheduleSource.manual)
        else
          e,
    ]);
    await _persistEvents();
    return true;
  }

  /// 删除日程：手动直接删；远程写删除覆盖，跨日 PU 整场隐藏。id 不存在返回 false。
  Future<bool> deleteScheduleEvent(String id) async {
    final raw = _rawEvent(id);
    if (raw == null) return false;
    if (raw.isFromJwxt || raw.isFromPu) {
      final puActivityKey = raw.isFromPu
          ? _puActivityKeyFromOverrideKey(id)
          : null;
      final next = Map<String, ExamOverride>.unmodifiable({
        ..._examOverrides,
        ?puActivityKey: ExamOverride(key: puActivityKey, deleted: true),
        for (final event in _scheduleEvents)
          if (raw.isFromPu
              ? event.isFromPu &&
                    _puActivityKeyFromOverrideKey(event.id) == puActivityKey
              : event.id == id)
            event.remoteKey!: ExamOverride(
              key: event.remoteKey!,
              deleted: true,
            ),
      });
      await _inScope(() => ScheduleStore.saveExamOverrides(next));
      _examOverrides = next;
      _notifyEvents();
      return true;
    }
    _scheduleEvents = List.unmodifiable([
      for (final e in _scheduleEvents)
        if (e.id != id) e,
    ]);
    await _persistEvents();
    return true;
  }

  /// 教务考试同步步骤（[_syncExams] 拉取成功后调用）：批量替换 source=jwxt 的日程，手动日程不动。
  /// 新列表里不再出现的 examKey 的覆盖记录删除。只应在拉取成功后调用。
  Future<void> replaceJwxtExams(List<ScheduleEvent> exams) async {
    final fresh = [
      for (final e in exams)
        ExamParser.cleanImportedExam(
          e.copyWith(source: ScheduleSource.jwxt, kind: ScheduleKind.exam),
        ),
    ];
    final keys = {for (final e in fresh) e.jwxtKey};
    _scheduleEvents = List.unmodifiable([
      for (final e in _scheduleEvents)
        if (!e.isFromJwxt) e,
      ...fresh,
    ]);
    final keptOverrides = {
      for (final o in _examOverrides.values)
        if (o.key.startsWith('pu-') || keys.contains(o.key)) o.key: o,
    };
    if (keptOverrides.length != _examOverrides.length) {
      await _inScope(() => ScheduleStore.saveExamOverrides(keptOverrides));
      _examOverrides = Map.unmodifiable(keptOverrides);
    }
    await _inScope(
      () => ScheduleStore.saveEventsAndOtherColors(
        _scheduleEvents,
        _otherColors,
        clearJwxtExamsBaselinePending: _jwxtExamsBaselinePending,
      ),
    );
    _jwxtExamsBaselinePending = false;
    _notifyEvents(ScheduleChangeReason.sync);
  }

  Future<void> _markJwxtExamsBaselinePending() async {
    _jwxtExamsBaselinePending = true;
    try {
      await _inScope(() => ScheduleStore.saveJwxtExamsBaselinePending(true));
    } on TimetablePersistenceException {
      // 存储不可用时保留内存标记即可。
    }
  }

  Future<void> _persistEvents() async {
    try {
      await _inScope(
        () => ScheduleStore.saveEventsAndOtherColors(
          _scheduleEvents,
          _otherColors,
        ),
      );
    } on TimetablePersistenceException {
      await _inScope(() async {
        _scheduleEvents = List.unmodifiable(await ScheduleStore.readEvents());
        _otherColors = Map.unmodifiable(await ScheduleStore.readOtherColors());
      });
      notifyListeners();
      rethrow;
    }
    _notifyEvents();
  }

  void _notifyEvents([
    ScheduleChangeReason reason = ScheduleChangeReason.scheduleEvent,
  ]) {
    notifyListeners();
    _fireScheduleChanged(reason);
  }

  Course? _jwxtCourseById(String id) {
    for (final c in _snapshot.courses) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// 编辑教务课的课名 / 老师 / 地点 / 备注（只写本地覆盖层 `course_edits.json`，
  /// 不重新配色：颜色仍按教务原课名）。传 null 的项保持之前的编辑（或教务原值）。
  /// 老师/地点/备注作用于该课全部时段。课程不存在返回 false。
  Future<bool> editJwxtCourse(
    String courseId, {
    String? name,
    String? teacher,
    String? location,
    String? note,
  }) async {
    final base = _editBase(courseId);
    if (base == null) return false;
    await _setCourseEdit(
      base.copyWith(
        name: name,
        teacher: teacher,
        location: location,
        note: note,
        updatedAt: DateTime.now().toIso8601String(),
      ),
    );
    return true;
  }

  /// 删除教务课（本地覆盖层记「已删除」，周视图/首页隐藏）。课程不存在返回 false。
  Future<bool> deleteJwxtCourse(String courseId) async {
    final base = _editBase(courseId);
    if (base == null) return false;
    await _setCourseEdit(
      base.copyWith(deleted: true, updatedAt: DateTime.now().toIso8601String()),
    );
    return true;
  }

  /// 现有记录（指纹仍对得上时）或新记录（记下当前教务原课指纹）。
  CourseEdit? _editBase(String courseId) {
    final c = _jwxtCourseById(courseId);
    if (c == null) return null;
    final fp = courseFingerprint(c);
    final old = _courseEdits[courseId];
    if (old != null && old.origFingerprint == fp) return old;
    return CourseEdit(
      courseId: courseId,
      origFingerprint: fp,
      origName: c.name,
    );
  }

  Future<void> _setCourseEdit(CourseEdit e) async {
    await _setCourseEdits({..._courseEdits, e.courseId: e});
    _fireScheduleChanged(ScheduleChangeReason.courseEdit);
  }

  Future<void> _setCourseEdits(Map<String, CourseEdit> next) async {
    await _inScope(() => ScheduleStore.saveCourseEdits(next));
    _courseEdits = Map.unmodifiable(next);
    _clampViewingWeek();
    notifyListeners();
  }

  /// 这门教务课当前的编辑/删除记录（没有返回 null）。编辑页预填用。
  CourseEdit? courseEditOf(String courseId) => _courseEdits[courseId];

  /// 按恢复范围生成课程详情的本地差异；只读取当前状态，不写入修改记录。
  List<CourseDetailChangeGroup> courseDetailChanges(GridCell cell) {
    final groups = <CourseDetailChangeGroup>[];
    final base = baseOccurrenceOf(cell);
    final dateEdit = cell.dateEdit;
    if (dateEdit != null && base != null) {
      final beforeDate = dateEdit.isWeeksScoped && cell.date != null
          ? mondayOfWeek(cell.date!)
                .add(Duration(days: dateEdit.date.weekday - 1))
          : dateEdit.date;
      var beforeSlot = base.course.slots[base.slotIndex].copyWith(
        day: beforeDate.weekday,
      );
      var beforeCourse = base.course;
      // 恢复单日记录后，匹配的按周记录仍会生效；从真实候选中排除当前记录
      // 预览恢复值，避免将继承字段误当成本次修改，也不临时改动控制器状态。
      for (final candidate in _viewProjection.previewDateEditCandidates(
        beforeDate,
        courses: courses,
        daySwaps: _daySwaps,
        dateEdits: _dateEdits,
        settings: settings,
        today: _today,
        excludedEditId: dateEdit.id,
      )) {
        if (!candidate.active || candidate.course.id != dateEdit.courseId) {
          continue;
        }
        final edit = candidate.dateEdit;
        final matches = edit == null
            ? candidate.slot.startNode == dateEdit.origStart &&
                  candidate.slot.endNode == dateEdit.origEnd
            : edit.matches(
                    dateEdit.courseId,
                    beforeDate,
                    dateEdit.origStart,
                    dateEdit.origEnd,
                  ) ||
                  edit.matchesWeek(
                    dateEdit.courseId,
                    _weekOfDate(beforeDate),
                    beforeDate.weekday,
                    dateEdit.origStart,
                    dateEdit.origEnd,
                  );
        if (!matches) continue;
        beforeCourse = candidate.course;
        beforeSlot = candidate.slot;
        break;
      }
      groups.add(
        CourseDetailChangeGroup(
          scope: CourseDetailChangeScope.occurrence,
          title: dateEdit.isWeeksScoped ? '已按周修改' : '这一天已单独修改',
          affectedScope: _detailDateScope(dateEdit),
          changes: _detailSlotChanges(
            beforeCourse,
            beforeSlot,
            cell.course,
            cell.slot,
            beforeDate: dateEdit.isWeeksScoped ? null : beforeDate,
            afterDate: dateEdit.isWeeksScoped ? null : cell.date,
          ),
        ),
      );
    }
    if (base != null) {
      final slot = base.course.slots[base.slotIndex];
      final info = overrideInfoFor(base.course, base.slotIndex);
      if (info != null) {
        final origin = slotOriginOf(slot)!.original;
        final moved = [
          for (final peer in base.course.slots)
            if (_sameSlot(slotOriginOf(peer)?.original ?? peer, origin) &&
                peer.ref != origin.ref)
              peer,
        ];
        final range = info.originalStart == info.originalEnd
            ? '第 ${info.originalStart} 节'
            : '第 ${info.originalStart}–${info.originalEnd} 节';
        groups.add(
          CourseDetailChangeGroup(
            scope: CourseDetailChangeScope.position,
            title: '已调课：原 ${_detailWeekday(info.originalDay)} $range',
            affectedScope: formatWeeks(
              moved.expand(weeksOf),
              maxSegments: null,
            ),
            changes: [
              for (final peer in moved)
                CourseDetailChange(
                  field: moved.length == 1
                      ? '上课时间'
                      : '上课时间（${formatWeeks(weeksOf(peer), maxSegments: null)}）',
                  before: _detailTime(
                    info.originalDay,
                    info.originalStart,
                    info.originalEnd,
                  ),
                  after: _detailTime(peer.day, peer.startNode, peer.endNode),
                ),
            ],
          ),
        );
      }
    }
    final original = _jwxtCourseById(cell.course.id);
    if (original != null && isJwxtOverridden(courseId: original.id)) {
      Course? current;
      for (final course in courses) {
        if (course.id == original.id) current = course;
      }
      final changes = <CourseDetailChange>[];
      if (current != null && original.note != current.note) {
        changes.add(
          CourseDetailChange(
            field: '课程备注',
            before: original.note.isEmpty ? '未填写' : original.note,
            after: current.note.isEmpty ? '未填写' : current.note,
          ),
        );
      }
      for (final raw in original.slots) {
        final replacements = <CourseSlot>[
          if (current != null)
            for (final slot in current.slots)
              if (!(slotOriginOf(slot)?.added ?? false) &&
                  _sameSlot(slotOriginOf(slot)?.original ?? slot, raw))
                slot,
        ];
        final retained = <int>{};
        for (final slot in replacements) {
          retained.addAll(weeksOf(slot));
          final added = weeksOf(slot).toSet().difference(weeksOf(raw).toSet());
          if (added.isNotEmpty) {
            changes.add(
              CourseDetailChange(
                field: '上课安排',
                before: '未安排',
                after:
                    '${formatWeeks(added, maxSegments: null)} · '
                    '${_detailTime(slot.day, slot.startNode, slot.endNode)}',
              ),
            );
          }
          final context =
              '${formatWeeks(weeksOf(slot), maxSegments: null)} · '
              '${_detailTime(raw.day, raw.startNode, raw.endNode)}';
          changes.addAll(
            _detailSlotChanges(
              original,
              raw.copyWith(weeks: slot.weeks),
              current!,
              slot,
              context: context,
            ),
          );
        }
        final removed = weeksOf(raw).toSet().difference(retained);
        if (removed.isNotEmpty) {
          changes.add(
            CourseDetailChange(
              field: '上课安排',
              before:
                  '${formatWeeks(removed, maxSegments: null)} · '
                  '${_detailTime(raw.day, raw.startNode, raw.endNode)}',
              after: '已删除',
            ),
          );
        }
      }
      if (current != null) {
        for (final slot in current.slots) {
          if (!(slotOriginOf(slot)?.added ?? false)) continue;
          changes.add(
            CourseDetailChange(
              field: '上课安排',
              before: '未安排',
              after:
                  '${formatWeeks(weeksOf(slot), maxSegments: null)} · '
                  '${_detailTime(slot.day, slot.startNode, slot.endNode)}',
            ),
          );
        }
      }
      // 整门恢复也清除单日记录，因此其他日期的修改同样需要可见。
      for (final edit in dateEditsOf(original.id)) {
        final candidate = _viewProjection.activeCandidateFor(
          edit,
          courses: courses,
          daySwaps: _daySwaps,
          settings: settings,
          today: _today,
        );
        if (candidate == null) continue;
        final context = _detailDateScope(edit);
        if (edit.isDelete) {
          changes.add(
            CourseDetailChange(
              field: '上课安排（$context）',
              before: _detailTime(
                candidate.slot.day,
                candidate.slot.startNode,
                candidate.slot.endNode,
              ),
              after: '已删除',
            ),
          );
        } else {
          final after = _viewProjection.applyDateEdit(
            candidate,
            edit,
            edit.targetDate.weekday,
          );
          changes.addAll(
            _detailSlotChanges(
              candidate.course,
              candidate.slot,
              after.course,
              after.slot,
              beforeDate: edit.isWeeksScoped ? null : edit.date,
              afterDate: edit.isWeeksScoped ? null : edit.targetDate,
              context: context,
            ),
          );
        }
      }
      groups.add(
        CourseDetailChangeGroup(
          scope: CourseDetailChangeScope.course,
          title: '课程已修改',
          affectedScope: '整门课程的编辑、调课和单日修改',
          changes: changes,
        ),
      );
    }
    return groups;
  }

  List<CourseDetailChange> _detailSlotChanges(
    Course beforeCourse,
    CourseSlot beforeSlot,
    Course afterCourse,
    CourseSlot afterSlot, {
    DateTime? beforeDate,
    DateTime? afterDate,
    String context = '',
  }) {
    final changes = <CourseDetailChange>[];
    String field(String value) => context.isEmpty ? value : '$value（$context）';
    void add(String label, String before, String after) {
      if (before == after) return;
      changes.add(
        CourseDetailChange(
          field: field(label),
          before: before.isEmpty ? '未填写' : before,
          after: after.isEmpty ? '未填写' : after,
        ),
      );
    }

    add(
      '课程名称',
      courseDisplayName(course: beforeCourse, slot: beforeSlot),
      courseDisplayName(course: afterCourse, slot: afterSlot),
    );
    add(
      '上课时间',
      _detailTime(
        beforeSlot.day,
        beforeSlot.startNode,
        beforeSlot.endNode,
        date: beforeDate,
      ),
      _detailTime(
        afterSlot.day,
        afterSlot.startNode,
        afterSlot.endNode,
        date: afterDate,
      ),
    );
    add('教师', beforeSlot.teacher, afterSlot.teacher);
    add('地点', beforeSlot.location, afterSlot.location);
    add('备注', beforeSlot.note, afterSlot.note);
    add(
      '课程类型',
      _detailKind(courseKindOf(course: beforeCourse, slot: beforeSlot)),
      _detailKind(courseKindOf(course: afterCourse, slot: afterSlot)),
    );
    final beforeColor = userColorOf(beforeCourse.forSlot(beforeSlot));
    final afterColor = userColorOf(afterCourse.forSlot(afterSlot));
    if (beforeColor != afterColor) {
      changes.add(
        CourseDetailChange(
          field: field('颜色'),
          before: beforeColor == null ? '默认配色' : '自选颜色',
          after: afterColor == null ? '默认配色' : '自选颜色',
          beforeColor: beforeColor,
          afterColor: afterColor,
        ),
      );
    }
    return changes;
  }

  static String _detailWeekday(int day) => day >= 1 && day <= 7
      ? '周${const ['一', '二', '三', '四', '五', '六', '日'][day - 1]}'
      : '时间未填写';

  static String _detailTime(int day, int start, int end, {DateTime? date}) {
    final prefix = date == null ? '' : '${date.month}月${date.day}日 ';
    final range = start == end ? '第 $start 节' : '第 $start–$end 节';
    return '$prefix${_detailWeekday(day)} $range';
  }

  static String _detailKind(CourseKind kind) => switch (kind) {
    CourseKind.standard => '普通课',
    CourseKind.lab => '实验课',
    CourseKind.pe => '体育课',
    CourseKind.exam => '考试',
  };

  static String _detailDateScope(CourseDateEdit edit) => edit.isWeeksScoped
      ? '${formatWeeks(edit.weeks, maxSegments: null)} · ${_detailWeekday(edit.date.weekday)}'
      : edit.isWeekdayMatch
      ? '全部${_detailWeekday(edit.weekday ?? edit.date.weekday)}的匹配课程'
      : '${edit.date.month}月${edit.date.day}日 ${_detailWeekday(edit.date.weekday)}';

  /// 被删除的教务课（原始数据，供「已删除课程」列表/恢复用）。
  List<Course> get deletedJwxtCourses => [
    for (final c in _snapshot.courses)
      if (_courseEdits[c.id] case final e?
          when e.deleted && e.origFingerprint == courseFingerprint(c))
        c,
  ];

  /// 详情页「已修改」：这门教务课有调课、编辑或删除记录 / 这场教务考试有
  /// 编辑或删除记录。传 [courseId] 或 [examKey]（原始 key，见 [jwxtExamKeyOf]）之一。
  bool isJwxtOverridden({String? courseId, String? examKey}) {
    if (courseId != null) {
      return _overrides.any((o) => o.courseId == courseId) ||
          _courseEdits.containsKey(courseId);
    }
    if (examKey != null) return _examOverrides.containsKey(examKey);
    return false;
  }

  /// 详情页「恢复原课程」：清掉这门教务课的编辑、删除和全部调课记录。
  /// 这门课的单日修改（第 1 条）一并清掉；整天调课记录不动。
  Future<bool> restoreJwxtCourse(String courseId) async {
    var hadEdit = _courseEdits.containsKey(courseId);
    if (hadEdit) {
      await _setCourseEdits({..._courseEdits}..remove(courseId));
    }
    if (_dateEdits.any((e) => e.courseId == courseId)) {
      hadEdit = true;
      await _setDateEdits([
        for (final e in _dateEdits)
          if (e.courseId != courseId) e,
      ], fire: false);
    }
    final next = [
      for (final o in _overrides)
        if (o.courseId != courseId) o,
    ];
    if (next.length != _overrides.length) {
      await _setOverrides(next, ScheduleChangeReason.restore);
      return true;
    }
    if (hadEdit) _fireScheduleChanged(ScheduleChangeReason.restore);
    return hadEdit;
  }

  /// 详情页恢复单场教务考试（[examKey] 为原始 key）。没有覆盖返回 false。
  Future<bool> restoreJwxtExam(String examKey) async {
    if (!_examOverrides.containsKey(examKey)) return false;
    final next = Map<String, ExamOverride>.unmodifiable(
      {..._examOverrides}..remove(examKey),
    );
    await _inScope(() => ScheduleStore.saveExamOverrides(next));
    _examOverrides = next;
    _notifyEvents(ScheduleChangeReason.restore);
    return true;
  }

  /// 设置「恢复教务课程」：清掉全部调课记录、教务课编辑/删除和教务考试覆盖。
  /// 什么都没有时返回 false。
  /// 教务课的单日修改（第 1 条）一并清掉；手动课的单日修改与整天调课记录不动。
  Future<bool> restoreAllJwxt() async {
    final puOverrides = {
      for (final entry in _examOverrides.entries)
        if (entry.key.startsWith('pu-')) entry.key: entry.value,
    };
    final jwxtDateEdits = _dateEdits.where(
      (e) => manualCourseById(e.courseId) == null,
    );
    if (_overrides.isEmpty &&
        _courseEdits.isEmpty &&
        _examOverrides.length == puOverrides.length &&
        jwxtDateEdits.isEmpty) {
      return false;
    }
    if (jwxtDateEdits.isNotEmpty) {
      await _setDateEdits([
        for (final e in _dateEdits)
          if (manualCourseById(e.courseId) != null) e,
      ], fire: false);
    }
    if (_examOverrides.length != puOverrides.length) {
      await _inScope(() => ScheduleStore.saveExamOverrides(puOverrides));
      _examOverrides = Map.unmodifiable(puOverrides);
    }
    if (_courseEdits.isNotEmpty) await _setCourseEdits(const {});
    await _setOverrides(const [], ScheduleChangeReason.restore);
    return true;
  }

  // ===== 第 7 条：自动同步与节流 =====

  /// 自动同步最短间隔（成功或失败尝试后均限流）。冷启动 / 打开课表共用；
  /// 手动同步、重新绑定和一次离线恢复重试绕过限制。
  static const autoSyncInterval = TimetableSyncCoordinator.autoSyncInterval;

  /// 回前台静默补拉教务的阈值：距上次**成功**远程同步超过此时长才补一次。
  /// 首页切回 / 下拉仍只走 [refreshLocal]，不受此常量影响。
  static const resumeRemoteSyncInterval =
      TimetableSyncCoordinator.resumeRemoteSyncInterval;

  /// 节流用的「现在」（带时分秒），测试可替换。
  @visibleForTesting
  static DateTime Function() syncClock = DateTime.now;

  /// 测试用：在 [refreshLocal] 读盘前调用；抛错则 [refreshLocal] 返回 false。
  @visibleForTesting
  static Future<void> Function()? debugBeforeRefreshLocal;

  DateTime? get _lastSyncSuccessAt => _syncCoordinator.lastSyncSuccessAt;
  set _lastSyncSuccessAt(DateTime? value) =>
      _syncCoordinator.lastSyncSuccessAt = value;

  set _lastAutomaticAttemptAt(DateTime? value) =>
      _syncCoordinator.lastAutomaticAttemptAt = value;

  bool get _lastFailureOffline => _syncCoordinator.lastFailureOffline;
  set _lastFailureOffline(bool value) =>
      _syncCoordinator.lastFailureOffline = value;

  /// 最近一次同步成功时间（持久化在 `sync_state.json`，重启后仍在）。
  DateTime? get lastSyncSuccessAt => _lastSyncSuccessAt;

  bool _elapsedSinceSuccess(Duration d) =>
      _syncCoordinator.elapsedSinceSuccess(d);

  Future<void> _recordAutomaticAttempt() =>
      _syncCoordinator.recordAutomaticAttempt((at) async {
        try {
          await ScheduleStore.saveLastAutomaticAttempt(at);
        } on TimetablePersistenceException catch (error, stackTrace) {
          // 本机记录失败仍允许拉取，本进程中的间隔继续有效。
          _log.warning(
            'sync.attempt_timestamp_save_failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
      });

  /// 统一入口。同步进行中（或另一触发尚在判断中）时忽略并返回 false。
  /// [due] 不满足、未绑定门户时也返回 false。返回 true 表示发起了同步（成败看 syncStatus）。
  Future<bool> _trigger({
    bool Function()? due,
    bool armOfflineRetry = true,
    bool automatic = false,
    bool automaticBackoff = true,
    void Function(TimetableSyncOutcome?)? onResult,
  }) => _syncCoordinator.trigger(
    ensureStarted: ensureStarted,
    isLoading: () => _loading,
    refreshPortalBound: refreshPortalBound,
    isPortalBound: () => _portalBound,
    recordAttempt: _recordAutomaticAttempt,
    syncFromJwxt: () async {
      final outcome = await syncFromJwxt();
      onResult?.call(outcome);
    },
    getSyncStatus: () => _syncStatus,
    due: due,
    armOfflineRetry: armOfflineRetry,
    automatic: automatic,
    automaticBackoff: automaticBackoff,
  );

  /// App 冷启动：距上次成功 ≥90 分钟（或从未成功，即首次安装）才同步。
  Future<bool> onAppStart() {
    final fetch = fetchPuCalendarEntries;
    if (_isPrimaryHost &&
        fetch != null &&
        !AppAcademicTrack.instance.isGraduate) {
      unawaited(
        SilentRefresh.run(
          'pu.timetable',
          action: () async {
            final entries = await fetch(automatic: true);
            if (entries != null) await replacePuEvents(entries);
          },
          rethrowNonNetwork: false,
        ),
      );
    }
    return _trigger(
      due: () => _elapsedSinceSuccess(autoSyncInterval),
      automatic: true,
    );
  }

  /// 登录成功后立即同步（不受节流限制）。
  /// 同时清除 [portalSessionExpired]（登录已成功，会话已更新；若随后的同步仍报
  /// 会话失效会重新置位）。
  Future<bool> onLoginSucceeded() async {
    _syncCoordinator.offlineRetryPending = false;
    await ensureStarted();
    await _setPortalSessionExpired(false);
    return _trigger(armOfflineRetry: false);
  }

  /// 注册表分发的绑定变更：等待旧同步收尾，再立即同步或清理教务数据。
  /// 连续变更只处理最新状态；考试卡片共享本次处理结果。
  Future<void> onPortalBindingChanged(bool bound) =>
      _syncCoordinator.enqueueBindingChange(
        bound,
        setPortalBoundImmediate: (value) {
          _portalBound = value;
          notifyListeners();
        },
        ensureStarted: ensureStarted,
        clearSessionExpired: () => _setPortalSessionExpired(false),
        bindingCheck: bindingCheck,
        applyVerifiedBound: (stillBound) {
          _portalBound = stillBound;
          notifyListeners();
          unawaited(updateNextDayReminder());
        },
        syncFromJwxt: syncFromJwxt,
        handleLogout: () => handleLogout(clearJwxt: true),
      );

  /// App 回到前台：仅检查初始化、跨天/跨周（[followCurrentWeekIfChanged]）
  /// 与 6 小时远端同步冷却，不再无条件全量重读本地磁盘。
  /// 切回首页 tab、首页下拉仍走显式 [refreshLocal]。
  Future<bool> onAppResumed() async {
    try {
      await ensureStarted();
    } catch (_) {
      return false;
    }
    final now = clock();
    final today = DateTime(now.year, now.month, now.day);
    final tzOffset = _timeZoneOffsetOf(now);
    final dateChanged = _lastSeenDate != null && _lastSeenDate != today;
    final tzChanged =
        _lastSeenTimeZoneOffset != null && _lastSeenTimeZoneOffset != tzOffset;
    _lastSeenDate = today;
    _lastSeenTimeZoneOffset = tzOffset;
    final weekChanged = followCurrentWeekIfChanged();
    if (dateChanged || tzChanged) {
      notifyListeners();
    } else {
      refreshTodayViewIfNeeded(now: now);
    }
    if (dateChanged || tzChanged || weekChanged) {
      unawaited(updateNextDayReminder());
    }
    if (_elapsedSinceSuccess(resumeRemoteSyncInterval)) {
      // 与冷启动一样走 _trigger（90 分钟节流不再套用；此处用 6h due）。
      // 不 await：本地刷新结果立刻返回，远程在后台跑。
      unawaited(
        _trigger(
          due: () => _elapsedSinceSuccess(resumeRemoteSyncInterval),
          automatic: true,
        ).catchError((Object _) => false),
      );
    }
    return true;
  }

  /// 网络恢复（由 App 层的连接监听调用）：只有上一次自动同步因断网失败时，
  /// 立即重试一次（不等 90 分钟）；重试失败不再自动重试。其他情况忽略。
  Future<bool> onNetworkRestored() => _syncCoordinator.onNetworkRestored(
    () => _trigger(
      armOfflineRetry: false,
      automatic: true,
      automaticBackoff: false,
    ),
  );

  bool _manualSyncing = false;

  /// 覆盖课程、考试、PU 的整个手动刷新周期。
  bool get manualSyncing => _manualSyncing;

  /// 课程和考试保持串行，PU 并行。只返回本次结果，失效任务不复用上次状态。
  Future<({RefreshBatch batch, TimetableSyncOutcome? jwxt})>
  manualSync() async {
    if (_manualSyncing) return (batch: RefreshBatch({}), jwxt: null);
    _manualSyncing = true;
    notifyListeners();
    try {
      TimetableSyncOutcome? jwxt;
      final (_, pu) = await (
        isImportedSchedule
            ? Future.value(false)
            : _trigger(
                armOfflineRetry: false,
                onResult: (result) => jwxt = result,
              ),
        _refreshPu(),
      ).wait;
      final batch = RefreshBatch({
        if (jwxt case final result?) ...{
          '课表': result.success ? RefreshStatus.success : RefreshStatus.failure,
          '考试安排': result.exams,
        },
        'PU': pu,
      });
      return (batch: batch, jwxt: jwxt);
    } finally {
      _manualSyncing = false;
      notifyListeners();
    }
  }

  Future<RefreshStatus> _refreshPu() async {
    final fetch = fetchPuCalendarEntries;
    if (!_isPrimaryHost ||
        fetch == null ||
        AppAcademicTrack.instance.isGraduate) {
      return RefreshStatus.skipped;
    }
    var status = RefreshStatus.failure;
    await SilentRefresh.run(
      'pu.timetable',
      action: () async {
        final entries = await fetch(automatic: false);
        if (entries == null) {
          status = RefreshStatus.skipped;
          return;
        }
        await replacePuEvents(entries);
        status = RefreshStatus.success;
      },
      userInitiated: true,
      rethrowNonNetwork: false,
    );
    return status;
  }

  Future<void> _setOverrides(
    List<SlotOverride> next,
    ScheduleChangeReason reason,
  ) async {
    await _inScope(() => TimetableStore.saveOverrides(next));
    _overrides = List.unmodifiable(next);
    _clampViewingWeek();
    notifyListeners();
    _fireScheduleChanged(reason);
  }

  /// 展示用时段 → 教务原时段。
  CourseSlot? _jwxtOriginal(String courseId, CourseSlot slot, int slotIndex) {
    final tagged = slotOriginOf(slot);
    if (tagged != null) {
      return tagged.courseId == courseId ? tagged.original : null;
    }
    for (final c in _snapshot.courses) {
      if (c.id != courseId) continue;
      final i = _indexOfEqualSlot(c.slots, slot, slotIndex);
      return i < 0 ? null : c.slots[i];
    }
    return null;
  }

  static bool _sameSlot(CourseSlot a, CourseSlot b) =>
      a.day == b.day &&
      a.startNode == b.startNode &&
      a.endNode == b.endNode &&
      a.weeks == b.weeks;

  static int _indexOfEqualSlot(List<CourseSlot> slots, CourseSlot s, int hint) {
    if (hint >= 0 && hint < slots.length && _sameSlot(slots[hint], s)) {
      return hint;
    }
    return slots.indexWhere((x) => _sameSlot(x, s));
  }

  /// 落点在 [weeks] 内与其他课程（不含自身、跳过隐藏）重叠的课名，去重排序。
  List<String> _conflictNames(
    String selfId,
    int day,
    int start,
    int end,
    List<int> weeks,
  ) {
    final names = <String>{};
    for (final c in combinedCourses) {
      if (c.hidden || c.id == selfId) continue;
      for (final s in c.slots) {
        if (!s.hasFixedTime || s.day != day) continue;
        if (s.startNode > end || start > s.endNode) continue;
        if (weeks.any(s.hasClassInWeek)) {
          names.add(c.name);
          break;
        }
      }
    }
    return names.toList()..sort();
  }

  // ---- 周视图列（设置 9）与首页明天（设置 13）----

  final TimetableViewProjection _viewProjection = TimetableViewProjection();

  /// 第 [week] 周要显示的星期（显示顺序）。周日开头时周日（本教学周周日）放第一列；
  /// 周末列关闭但当周该天有课或可见日程时自动显示。
  List<int> visibleDays(int week) => _viewProjection.visibleDays(
    week,
    settings: settings,
    courses: courses,
    daySwaps: _daySwaps,
    dateEdits: _dateEdits,
    today: _today,
    scheduleEventsOn: scheduleEventsOn,
  );

  /// 教务第 [week] 周星期 [day] 的日期（始终按周一开头：周一 + (day - 1)）。
  DateTime dateOfTeachingDay(int week, int day) =>
      _viewProjection.dateOfTeachingDay(
        week,
        day,
        termStartDate: settings.termStartDate,
        today: _today,
      );

  /// 显示页第 [week] 周第 [day] 列的日期：
  /// 周一开头时为周一 + (day - 1)；周日开头时周日列为周一 - 1（上一教学周周日）。
  DateTime dateOfColumn(int week, int day) => _viewProjection.dateOfColumn(
    week,
    day,
    termStartDate: settings.termStartDate,
    today: _today,
    weekStartsSunday: settings.weekStartsSunday,
  );

  /// 显示页第 [week] 周第 [day] 列对应的真实教务教学周：
  /// 周日开头时，周日列（day == 7）映射为 [week] - 1。
  int columnTeachingWeek(int week, int day) => weekColumnTeachingWeek(
    week,
    day,
    weekStartsSunday: settings.weekStartsSunday,
  );

  /// 显示页第 [week] 周第 [day] 列的课程格。
  List<GridCell> cellsForColumn(int week, int day) =>
      _viewProjection.cellsForColumn(
        week,
        day,
        courses: combinedCourses,
        daySwaps: _daySwaps,
        dateEdits: _dateEdits,
        settings: settings,
        today: _today,
      );

  /// 月份列：显示页第 [week] 周首列所在月份。
  int monthLabelOf(int week, {int? firstVisibleDay}) =>
      _viewProjection.monthLabelOf(
        week,
        termStartDate: settings.termStartDate,
        today: _today,
        firstVisibleDay: firstVisibleDay ?? visibleDays(week).first,
        weekStartsSunday: settings.weekStartsSunday,
      );

  /// 首页「明天」区域数据（spec §13.4，用 actualWeek，不钳制；已套用调课）。
  HomeTomorrowInfo homeTomorrow({DateTime? now}) =>
      _viewProjection.homeTomorrow(
        now: now,
        clockToday: clock(),
        courses: courses,
        daySwaps: _daySwaps,
        dateEdits: _dateEdits,
        settings: settings,
        periods: periods,
        totalWeeks: totalWeeks,
      );

  /// 指定周、指定星期几的课程格（跨节已是完整 slot）。
  ///
  /// 展示优先级（第 1/8 条）：单日修改 > 整天调课 > 拖动调课 > 教务原始。
  /// - 整天调课：这一天本周有课的格子换成对调日期那天本周有课的格子（时段改成本列
  ///   星期，[GridCell.swappedFrom] = 对调日期）；非本周灰格仍按本列自己的。
  /// - 单日修改：按「课程 + 本列日期 + 显示节次」匹配（已套用整天调课后的显示）；
  ///   对不上的记录忽略（不删）。挪到别的日期的记录在目标日期显示。
  /// 每格带 [GridCell.date]（本列日期）。
  List<GridCell> cellsForDay(int week, int day) => _viewProjection.cellsForDay(
    week,
    day,
    courses: combinedCourses,
    daySwaps: _daySwaps,
    dateEdits: _dateEdits,
    settings: settings,
    today: _today,
  );

  /// [date] 所在的教学周（周次待同步时以本周为第 1 周，与 [weekStartDate] 一致）。
  int _weekOfDate(DateTime date) => _viewProjection.weekOfDate(
    date,
    termStartDate: settings.termStartDate,
    today: _today,
  );

  /// [date] 所在教学周（不钳制）；周次待同步时以本周为第 1 周。
  int weekOfDate(DateTime date) => _weekOfDate(date);

  // ===== 第 8 条：整天调课 =====

  List<DaySwap> _daySwaps = const [];
  int _swapSeq = 0;

  /// 全部整天调课记录（设置「调课记录」列表；按添加顺序）。
  List<DaySwap> get daySwaps => List.unmodifiable(_daySwaps);

  /// [date] 是否参与了整天调课（表头「调」胶囊）。
  bool isSwappedDate(DateTime date) => _daySwaps.any((s) => s.involves(date));

  /// [date] 的对调日期；没调返回 null。
  DateTime? swapPartnerOf(DateTime date) => swapPartnerIn(_daySwaps, date);

  /// [date] 所在的调课记录；没有返回 null。
  DaySwap? daySwapOn(DateTime date) {
    for (final s in _daySwaps) {
      if (s.involves(date)) return s;
    }
    return null;
  }

  /// 两天课程互换（考试 / 日程留在原日期）。同一天、或任一天已在别的调课记录里
  /// → 返回 null 不写（请先恢复那条）。单日修改记录不受影响：调课前在这两天做的
  /// 单日修改，这门课不在那天显示时暂不生效，恢复调课后自动重新生效。
  Future<DaySwap?> addDaySwap(DateTime a, DateTime b) async {
    if (isSameDate(a, b) || isSwappedDate(a) || isSwappedDate(b)) return null;
    final swap = DaySwap(
      id: 'swap-${DateTime.now().microsecondsSinceEpoch}-${_swapSeq++}',
      dateA: DateTime(a.year, a.month, a.day),
      dateB: DateTime(b.year, b.month, b.day),
      createdAt: DateTime.now().toIso8601String(),
    );
    await _setDaySwaps([..._daySwaps, swap]);
    return swap;
  }

  /// 恢复一条整天调课记录。id 不存在返回 false。不删任何单日修改。
  Future<bool> removeDaySwap(String id) async {
    final next = [
      for (final s in _daySwaps)
        if (s.id != id) s,
    ];
    if (next.length == _daySwaps.length) return false;
    await _setDaySwaps(next);
    return true;
  }

  Future<void> _setDaySwaps(List<DaySwap> next) async {
    await _inScope(() => ScheduleStore.saveDaySwaps(next));
    _daySwaps = List.unmodifiable(next);
    notifyListeners();
    _fireScheduleChanged(ScheduleChangeReason.daySwap);
  }

  // ===== 第 1 条：单日修改（只改这一天）=====

  List<CourseDateEdit> _dateEdits = const [];
  int _dateEditSeq = 0;

  /// 全部单日修改记录（含暂不生效的）。
  List<CourseDateEdit> get courseDateEdits => List.unmodifiable(_dateEdits);

  /// 某门课的单日修改记录。
  List<CourseDateEdit> dateEditsOf(String courseId) => [
    for (final e in _dateEdits)
      if (e.courseId == courseId) e,
  ];

  /// 第 15 条：非本周格 / 考试是否在 [viewedWeek] 之后还有安排。
  bool hasRemainingWeeks(Object item, int viewedWeek) => switch (item) {
    Course c => courseHasRemainingWeeks(c, viewedWeek),
    CourseSlot s => slotHasRemainingWeeks(s, viewedWeek),
    GridCell g => slotHasRemainingWeeks(g.slot, viewedWeek),
    ScheduleEvent e => examHasRemainingWeeks(_weekOfDate(e.date), viewedWeek),
    _ => false,
  };

  /// 一格对应「这次课」的识别键（单日修改按它存）。非本周格 / 没有日期 → null。
  ({String courseId, DateTime date, int start, int end})? _occurrenceKey(
    GridCell cell,
  ) {
    final d = cell.date;
    if (d == null || !cell.activeThisWeek) return null;
    final e = cell.dateEdit;
    if (e != null) {
      return (
        courseId: e.courseId,
        date: e.isWeeksScoped
            ? mondayOfWeek(d).add(Duration(days: e.date.weekday - 1))
            : e.date,
        start: e.origStart,
        end: e.origEnd,
      );
    }
    return (
      courseId: cell.course.id,
      date: DateTime(d.year, d.month, d.day),
      start: cell.slot.startNode,
      end: cell.slot.endNode,
    );
  }

  /// [cell] 底层的课程（[courses] 里的那门，未套单日修改）、时段下标与所在周：
  /// 「所有周」保存 / 拖动用它改课程本身。整天调课换来的格子指回原日期那次课。
  /// 手工构造、没有 [GridCell.date] 的格子按时段原样找，周取 [week]（默认浏览周）。
  ({Course course, int slotIndex, int week})? baseOccurrenceOf(
    GridCell cell, {
    int? week,
  }) {
    final key = _occurrenceKey(cell);
    final id = key?.courseId ?? cell.course.id;
    Course? course;
    for (final c in courses) {
      if (c.id == id) course = c;
    }
    if (course == null) return null;
    if (key == null) {
      final i = _indexOfEqualSlot(course.slots, cell.slot, -1);
      return i < 0
          ? null
          : (course: course, slotIndex: i, week: week ?? viewingWeek);
    }
    final baseDate = swapPartnerIn(_daySwaps, key.date) ?? key.date;
    final w = _weekOfDate(baseDate);
    for (var i = 0; i < course.slots.length; i++) {
      final s = course.slots[i];
      if (s.hasFixedTime &&
          s.day == baseDate.weekday &&
          s.startNode == key.start &&
          s.endNode == key.end &&
          s.hasClassInWeek(w)) {
        return (course: course, slotIndex: i, week: w);
      }
    }
    return null;
  }

  CourseDateEdit? _findDateEdit(
    ({String courseId, DateTime date, int start, int end}) k,
  ) {
    CourseDateEdit? hit;
    for (final e in _dateEdits) {
      if (e.scope == DateEditScope.oneDay &&
          e.matches(k.courseId, k.date, k.start, k.end)) {
        hit = e;
      }
    }
    return hit;
  }

  /// 设置这周这一节的颜色；null 恢复为课程全局颜色，不影响同门课的其他时段。
  /// 已有按周修改时为当前周建立独立记录，保留这次课的其他修改。
  Future<bool> setOccurrenceColor(
    GridCell cell,
    int? color, {
    bool useDefaultColor = false,
  }) async {
    final key = _occurrenceKey(cell);
    if (key == null || baseOccurrenceOf(cell) == null) return false;
    final inherited = cell.dateEdit;
    final date = inherited?.isWeeksScoped == true
        ? mondayOfWeek(cell.date!)
              .add(Duration(days: inherited!.date.weekday - 1))
        : key.date;
    CourseDateEdit? old;
    for (final e in _dateEdits) {
      if (e.scope == DateEditScope.oneDay &&
          e.matches(key.courseId, date, key.start, key.end)) {
        old = e;
      }
    }
    if (old == null && color == null && !useDefaultColor) return true;
    final rec =
        (old ??
                CourseDateEdit(
                  id: 'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
                  courseId: key.courseId,
                  date: date,
                  origStart: key.start,
                  origEnd: key.end,
                  name: inherited?.name,
                  teacher: inherited?.teacher,
                  location: inherited?.location,
                  note: inherited?.note,
                  courseKind: inherited?.courseKind,
                  useDefaultColor: inherited?.useDefaultColor ?? false,
                  toDate: inherited?.movesTime == true ? cell.date : null,
                  toStart: inherited?.toStart,
                  toEnd: inherited?.toEnd,
                  createdAt: DateTime.now().toIso8601String(),
                ))
            .copyWith(
              color: color == null ? null : color | 0xFF000000,
              clearColor: color == null,
              useDefaultColor: useDefaultColor && color == null,
            );
    await _upsertDateEdit(old, rec);
    return true;
  }

  /// 只改这一天：改这次课的课名 / 老师 / 地点 / 备注，或挪到同一周的 [toDay]
  /// 第 [toStart]–[toEnd] 节（只给 [toStart] 时保持时长）。传 null 的项保持之前的单日
  /// 修改（或课程原值）。手动课与教务课规则相同；同步不清这些记录。
  /// 格子没有日期 / 不是本周有课的格 / 找不到底层课程 → null（不写）。
  Future<CourseDateEdit?> editOccurrence(
    GridCell cell, {
    String? name,
    String? teacher,
    String? location,
    String? note,
    int? toDay,
    DateTime? toDate,
    int? toStart,
    int? toEnd,
  }) async {
    final key = _occurrenceKey(cell);
    if (key == null || baseOccurrenceOf(cell) == null) return null;
    if (toDay != null && (toDay < 1 || toDay > 7)) return null;
    final old = _findDateEdit(key);
    final inherited = cell.dateEdit?.isWeeksScoped == true
        ? cell.dateEdit
        : null;
    var rec =
        old ??
        CourseDateEdit(
          id: 'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
          courseId: key.courseId,
          date: key.date,
          origStart: key.start,
          origEnd: key.end,
          name: inherited?.name,
          teacher: inherited?.teacher,
          location: inherited?.location,
          note: inherited?.note,
          courseKind: inherited?.courseKind,
          color: inherited?.color,
          useDefaultColor: inherited?.useDefaultColor ?? false,
          toDate: inherited?.toDate == null
              ? null
              : mondayOfWeek(key.date)
                    .add(Duration(days: inherited!.toDate!.weekday - 1)),
          toStart: inherited?.toStart,
          toEnd: inherited?.toEnd,
          createdAt: DateTime.now().toIso8601String(),
        );
    rec = rec.copyWith(
      kind: DateEditKind.edit,
      scope: DateEditScope.oneDay,
      clearWeeks: true,
      name: name,
      teacher: teacher,
      location: location,
      note: note,
    );
    if (toDate != null || toDay != null || toStart != null || toEnd != null) {
      final monday = mondayOfWeek(cell.date!);
      final targetDate = toDate != null
          ? DateTime(toDate.year, toDate.month, toDate.day)
          : toDay == null
          ? rec.toDate ?? key.date
          : DateTime(monday.year, monday.month, monday.day + toDay - 1);
      final curStart = rec.toStart ?? key.start;
      final curEnd = rec.toEnd ?? key.end;
      final s = toStart ?? curStart;
      final e = toEnd ?? (toStart == null ? curEnd : s + (curEnd - curStart));
      if (s < 1 || e < s || e > lastPeriod) return null;
      rec = rec.copyWith(toDate: targetDate, toStart: s, toEnd: e);
      if (!rec.movesTime) rec = rec.copyWith(clearMove: true);
    }
    await _upsertDateEdit(old, rec);
    return rec.isEmpty ? null : rec;
  }

  /// 只删这一天的这次课（其他周 / 其他天不变）。scope=oneDay。
  Future<CourseDateEdit?> deleteOccurrence(GridCell cell) async {
    final key = _occurrenceKey(cell);
    if (key == null || baseOccurrenceOf(cell) == null) return null;
    final old = _findDateEdit(key);
    final rec =
        (old ??
                CourseDateEdit(
                  id: 'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
                  courseId: key.courseId,
                  date: key.date,
                  origStart: key.start,
                  origEnd: key.end,
                  createdAt: DateTime.now().toIso8601String(),
                ))
            .copyWith(
              kind: DateEditKind.delete,
              scope: DateEditScope.oneDay,
              clearWeeks: true,
            );
    await _upsertDateEdit(old, rec);
    return rec;
  }

  /// 编辑页「应用周数」：对勾选周写入一条 scope=weeks 的修改。
  /// [weeks] 空 → null（调用方应拦截）。单周且等于格子所在周 → 退回 [editOccurrence]
  /// （oneDay，不写 weeks）。
  Future<CourseDateEdit?> editOccurrenceWeeks(
    GridCell cell, {
    required List<int> weeks,
    String? name,
    String? teacher,
    String? location,
    String? note,
    int? toDay,
    int? toStart,
    int? toEnd,
  }) async {
    final sorted = {...weeks}.where((w) => w >= 1).toList()..sort();
    if (sorted.isEmpty) return null;
    final key = _occurrenceKey(cell);
    if (key == null || baseOccurrenceOf(cell) == null) return null;
    final cellWeek = _weekOfDate(key.date);
    if (sorted.length == 1 && sorted.single == cellWeek) {
      return editOccurrence(
        cell,
        name: name,
        teacher: teacher,
        location: location,
        note: note,
        toDay: toDay,
        toStart: toStart,
        toEnd: toEnd,
      );
    }
    // 替换同课程同节次的旧 weeks 记录。
    CourseDateEdit? old;
    for (final e in _dateEdits) {
      if (e.isWeeksScoped &&
          e.courseId == key.courseId &&
          e.date.weekday == key.date.weekday &&
          e.origStart == key.start &&
          e.origEnd == key.end) {
        old = e;
      }
    }
    var rec =
        old ??
        CourseDateEdit(
          id: 'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
          courseId: key.courseId,
          date: key.date,
          origStart: key.start,
          origEnd: key.end,
          createdAt: DateTime.now().toIso8601String(),
        );
    rec = rec.copyWith(
      kind: DateEditKind.edit,
      scope: DateEditScope.weeks,
      weeks: sorted,
      name: name,
      teacher: teacher,
      location: location,
      note: note,
    );
    if (toDay != null || toStart != null || toEnd != null) {
      final monday = mondayOfWeek(cell.date!);
      final toDate = toDay == null
          ? rec.toDate ?? key.date
          : DateTime(monday.year, monday.month, monday.day + toDay - 1);
      final curStart = rec.toStart ?? key.start;
      final curEnd = rec.toEnd ?? key.end;
      final s = toStart ?? curStart;
      final e = toEnd ?? (toStart == null ? curEnd : s + (curEnd - curStart));
      if (s < 1 || e < s || e > lastPeriod) return null;
      rec = rec.copyWith(toDate: toDate, toStart: s, toEnd: e);
      if (!rec.movesTime) rec = rec.copyWith(clearMove: true);
    }
    await _upsertDateEdit(old, rec);
    return rec.isEmpty ? null : rec;
  }

  /// 删除菜单第 2 档：全部同星期 + 同老师同地点（空则同名课）。
  Future<CourseDateEdit?> deleteWeekdayMatch(GridCell cell) async {
    final key = _occurrenceKey(cell);
    if (key == null || baseOccurrenceOf(cell) == null) return null;
    final teacher = cell.slot.teacher;
    final location = cell.slot.location;
    final empty = teacher.isEmpty || location.isEmpty;
    // 替换同课程同 weekday 的旧 weekdayMatch 删除。
    CourseDateEdit? old;
    for (final e in _dateEdits) {
      if (e.isWeekdayMatch &&
          e.isDelete &&
          e.courseId == key.courseId &&
          e.weekday == key.date.weekday) {
        old = e;
      }
    }
    final rec = CourseDateEdit(
      id:
          old?.id ??
          'dedit-${DateTime.now().microsecondsSinceEpoch}-${_dateEditSeq++}',
      courseId: key.courseId,
      date: key.date,
      origStart: key.start,
      origEnd: key.end,
      kind: DateEditKind.delete,
      scope: DateEditScope.weekdayMatch,
      weekday: key.date.weekday,
      matchEmptyTeacherLocation: empty,
      // 空放宽时 name 存课名快照；否则 teacher/location 为匹配快照。
      name: empty ? cell.course.name : null,
      teacher: empty ? null : teacher,
      location: empty ? null : location,
      createdAt: old?.createdAt ?? DateTime.now().toIso8601String(),
    );
    await _upsertDateEdit(old, rec);
    return rec;
  }

  /// 详情「已修改·恢复」：删掉一条单日修改。id 不存在返回 false。
  Future<bool> restoreDateEdit(String id) async {
    final next = [
      for (final e in _dateEdits)
        if (e.id != id) e,
    ];
    if (next.length == _dateEdits.length) return false;
    await _setDateEdits(next);
    return true;
  }

  /// 「所有周」保存后去掉这条单日修改里同名的字段（让课程本身的新值在这天也生效）；
  /// 变空就删。id 不存在返回 false。
  Future<bool> clearDateEditFields(
    String id, {
    bool name = false,
    bool teacher = false,
    bool location = false,
    bool note = false,
    bool courseKind = false,
    bool color = false,
    bool move = false,
  }) async {
    final i = _dateEdits.indexWhere((e) => e.id == id);
    if (i < 0) return false;
    final rec = _dateEdits[i].copyWith(
      clearName: name,
      clearTeacher: teacher,
      clearLocation: location,
      clearNote: note,
      clearCourseKind: courseKind,
      clearColor: color,
      useDefaultColor: color ? false : null,
      clearMove: move,
    );
    await _upsertDateEdit(_dateEdits[i], rec);
    return true;
  }

  Future<void> _upsertDateEdit(CourseDateEdit? old, CourseDateEdit rec) async {
    final next = [
      for (final e in _dateEdits)
        if (old == null || e.id != old.id) e,
      if (!rec.isEmpty) rec,
    ];
    await _setDateEdits(next);
  }

  Future<void> _setDateEdits(
    List<CourseDateEdit> next, {
    bool fire = true,
  }) async {
    await _inScope(() => ScheduleStore.saveCourseDateEdits(next));
    _dateEdits = List.unmodifiable(next);
    notifyListeners();
    if (fire) _fireScheduleChanged(ScheduleChangeReason.dateEdit);
  }

  /// 拖动保存「只改这一天」：普通格走拖动调课（[moveSlot] 只改本周，与以前一致）；
  /// 整天调课换来的格、已有单日修改的格、或落到调课日期时写单日修改记录。
  Future<MoveResult> moveOccurrenceThisDay(
    GridCell cell, {
    required int toDay,
    required int toStartPeriod,
    int? week,
    DateTime? toDate,
  }) async {
    final base = baseOccurrenceOf(cell, week: week);
    if (base == null) return const MoveResult.error(MoveError.invalidSlot);
    if (toDay < 1 || toDay > 7 || toStartPeriod < 1) {
      return const MoveResult.error(MoveError.invalidTarget);
    }
    final key = _occurrenceKey(cell);
    final d = cell.date;
    if (key == null || d == null) {
      return moveSlot(
        base.course,
        base.slotIndex,
        toDay: toDay,
        toStartPeriod: toStartPeriod,
        week: base.week,
        scope: MoveScope.thisWeek,
      );
    }
    final monday = mondayOfWeek(d);
    final targetDate = toDate != null
        ? DateTime(toDate.year, toDate.month, toDate.day)
        : DateTime(monday.year, monday.month, monday.day + toDay - 1);
    final targetWeek = _weekOfDate(targetDate);
    final perDate =
        cell.swappedFrom != null ||
        cell.dateEdit != null ||
        targetWeek != base.week ||
        isSwappedDate(targetDate) ||
        isSwappedDate(key.date);
    if (!perDate) {
      return moveSlot(
        base.course,
        base.slotIndex,
        toDay: toDay,
        toStartPeriod: toStartPeriod,
        week: base.week,
        scope: MoveScope.thisWeek,
      );
    }
    final span = cell.slot.span;
    final toEnd = toStartPeriod + span - 1;
    if (toEnd > lastPeriod) {
      return const MoveResult.error(MoveError.pastLastPeriod);
    }
    if (isSameDate(targetDate, d) && toStartPeriod == cell.slot.startNode) {
      return const MoveResult.noChange();
    }
    // 拖回这次课的原位置时记录里的挪动被清掉（记录变空就删）。
    await editOccurrence(
      cell,
      toDay: targetDate.weekday,
      toDate: targetDate,
      toStart: toStartPeriod,
      toEnd: toEnd,
    );
    return MoveResult.moved(
      affectedWeeks: [targetWeek],
      conflictNames: _conflictNames(
        key.courseId,
        targetDate.weekday,
        toStartPeriod,
        toEnd,
        [targetWeek],
      ),
    );
  }

  /// 拖动保存「所有周」：改课程本身（该时段所有有课的周，[MoveScope.allWeeks]）。
  /// 整天调课换来的格指回原日期那次课的时段。
  Future<MoveResult> moveOccurrenceAllWeeks(
    GridCell cell, {
    required int toDay,
    required int toStartPeriod,
    int? week,
  }) async {
    final base = baseOccurrenceOf(cell, week: week);
    if (base == null) return const MoveResult.error(MoveError.invalidSlot);
    return moveSlot(
      base.course,
      base.slotIndex,
      toDay: toDay,
      toStartPeriod: toStartPeriod,
      week: base.week,
      scope: MoveScope.allWeeks,
    );
  }

  /// 无固定时间的「其他课程」。
  List<Course> otherCourses() => [
    for (final c in courses)
      if (!c.hidden && c.slots.every((s) => !s.hasFixedTime)) c,
  ];

  /// 首页点某一行：进周课表后弹出该课详情。
  void requestOpenCourse({
    required String courseId,
    required int day,
    required int startNode,
    required int endNode,
  }) {
    _pendingOpen = PendingCourseOpen(
      courseId: courseId,
      day: day,
      startNode: startNode,
      endNode: endNode,
    );
  }

  PendingCourseOpen? consumePendingOpen() {
    final pending = _pendingOpen;
    _pendingOpen = null;
    return pending;
  }

  GridCell? findCell({
    required String courseId,
    required int day,
    required int startNode,
    required int endNode,
    int? week,
  }) {
    final w = week ?? currentWeek;
    for (final cell in cellsForDay(w, day)) {
      if (cell.course.id == courseId &&
          cell.slot.day == day &&
          cell.slot.startNode <= startNode &&
          cell.slot.endNode >= startNode) {
        return cell;
      }
    }
    return null;
  }

  /// 指定日期的课程（用于明天预告）。
  /// [allowPendingWeek] 允许开学日未设定时沿用网格的第 1 周。
  List<TodayCourseItem> coursesOnDate(
    DateTime date, {
    bool allowPendingWeek = false,
  }) => _viewProjection.coursesOnDate(
    date,
    courses: courses,
    daySwaps: _daySwaps,
    dateEdits: _dateEdits,
    settings: settings,
    periods: periods,
    today: _today,
    allowPendingWeek: allowPendingWeek,
  );

  /// 明天第一节课，供小组件「之后」行等调用；先调用 [ensureStarted] 载入本机课表。
  ///
  /// 按本机自然日计算，使用套用改课、调课后的实际课程与节次，不受首页明天开关影响。
  /// 无课、无开学日或不在学期内返回 null。显示名统一读取返回值的 `course.displayName`，
  /// 实际起止时刻可交给 [effectiveSlotTime] 换算（含实验/体育课时刻规则）。
  TodayCourseItem? firstCourseTomorrow({DateTime? now}) =>
      _viewProjection.firstCourseTomorrow(
        now: now,
        courses: courses,
        daySwaps: _daySwaps,
        dateEdits: _dateEdits,
        settings: settings,
        periods: periods,
        today: _today,
        totalWeeks: totalWeeks,
      );

  /// 今日课程（按节次排序，最多取完）。
  List<TodayCourseItem> todayCourses({DateTime? now}) =>
      _viewProjection.todayCourses(
        now: now,
        courses: courses,
        daySwaps: _daySwaps,
        dateEdits: _dateEdits,
        settings: settings,
        periods: periods,
        today: _today,
      );

  String? periodStart(int node) => _viewProjection.periodStart(periods, node);

  String? periodEnd(int node) => _viewProjection.periodEnd(periods, node);

  PeriodTime? periodAt(int node) => _viewProjection.periodAt(periods, node);

  /// 时段在给定课程类型下的实际起止（实验/体育会取消小课间）。
  ///
  /// 见 `timetable_timing.dart` 的 [effectiveSlotBounds] / [resolveTimingSegments]。
  ({String? start, String? end}) effectiveSlotTime(
    int startNode,
    int endNode, {
    CourseTimingKind kind = CourseTimingKind.standard,
  }) => _viewProjection.effectiveSlotTime(
    periods,
    startNode,
    endNode,
    kind: kind,
  );

  /// 课程各显示面共用的实际时刻入口；逐条记录先按当日连堂合并再取本记录的边界。
  ({String? start, String? end}) timeForSlot(
    Course course,
    CourseSlot slot, {
    DateTime? date,
  }) => _viewProjection.timeForSlot(
    course,
    slot,
    periods: periods,
    courses: courses,
    daySwaps: _daySwaps,
    dateEdits: _dateEdits,
    settings: settings,
    today: _today,
    date: date,
  );

  /// 查看周的周一日期。周次待同步时以本周周一作为第 1 周。
  DateTime weekStartDate(int week) => _viewProjection.weekStartDate(
    week,
    termStartDate: settings.termStartDate,
    today: _today,
  );

  /// 按优先级决议开学日：本次 dqzc > 可信缓存 > 内置配置 > 待同步(null)。
  static TimetableSettings _withResolvedTermStart(
    TimetableSettings s, {
    TimetableSettings? cached,
  }) {
    final r = resolveTermStart(
      termCode: s.termCode,
      fromDqzc: s.termStartFromJwxt ? s.termStartDate : null,
      cached: cached ?? s,
    );
    if (r.start == null) return s.copyWith(clearTermStart: true);
    return s.copyWith(
      termStartDate: r.start,
      termStartFromJwxt:
          r.source == TermStartSource.jwxt || r.source == TermStartSource.cache,
    );
  }

  List<DateTime> datesOfWeek(int week) => _viewProjection.datesOfWeek(
    week,
    termStartDate: settings.termStartDate,
    today: _today,
  );

  static List<PeriodTime> defaultPeriods() => const [
    PeriodTime(node: 1, start: '08:00', end: '08:45'),
    PeriodTime(node: 2, start: '08:55', end: '09:40'),
    PeriodTime(node: 3, start: '10:10', end: '10:55'),
    PeriodTime(node: 4, start: '11:05', end: '11:50'),
    PeriodTime(node: 5, start: '13:45', end: '14:30'),
    PeriodTime(node: 6, start: '14:40', end: '15:25'),
    PeriodTime(node: 7, start: '15:55', end: '16:40'),
    PeriodTime(node: 8, start: '16:50', end: '17:35'),
    PeriodTime(node: 9, start: '18:45', end: '19:30'),
    PeriodTime(node: 10, start: '19:40', end: '20:25'),
    PeriodTime(node: 11, start: '20:35', end: '21:20'),
  ];

  @override
  void dispose() {
    _viewingWeekNotifier.dispose();
    _todayViewNotifier?.dispose();
    _syncStateNotifier?.dispose();
    _appearanceNotifier?.dispose();
    _scheduleViewNotifier?.dispose();
    _hostStateNotifier?.dispose();
    super.dispose();
  }
}

/// 首页 [TodayViewSnapshot] 懒派生通知器：无监听者时零计算，添加首个监听者时锚定基线，
/// 仅精确失效条件命中时才重新派生并通知。
class _LazyTodayViewNotifier extends ChangeNotifier
    implements ValueListenable<TodayViewSnapshot> {
  _LazyTodayViewNotifier(this._owner);

  final TimetableController _owner;

  @override
  TodayViewSnapshot get value => _owner.todayViewSnapshot();

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      _owner._anchorTodayViewBaseline();
    }
    super.addListener(listener);
  }

  void _notify() {
    if (hasListeners) notifyListeners();
  }
}

/// 通用派生状态切片通知器：无监听者时不分配切片对象，添加首个监听者时锚定基线，
/// 仅在切片值按 `==` 实际变化时触发通知。
class _DerivedSliceNotifier<T> extends ChangeNotifier
    implements ValueListenable<T> {
  _DerivedSliceNotifier(this._compute);

  final T Function() _compute;
  T? _lastNotified;
  bool _hasLastNotified = false;

  @override
  T get value {
    final current = _compute();
    if (!_hasLastNotified) {
      _lastNotified = current;
      _hasLastNotified = true;
    }
    return current;
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners && !_hasLastNotified) {
      _lastNotified = _compute();
      _hasLastNotified = true;
    }
    super.addListener(listener);
  }

  void sync() {
    if (!hasListeners) {
      _hasLastNotified = false;
      _lastNotified = null;
      return;
    }
    final next = _compute();
    if (!_hasLastNotified || _lastNotified != next) {
      _lastNotified = next;
      _hasLastNotified = true;
      notifyListeners();
    }
  }

  void resetSilent() {
    _hasLastNotified = false;
    _lastNotified = null;
  }
}

/// 浏览周次独立通知器：写入 [value] 仅通知周次监听方，[setSilent] 供退出清理与测试重置静默写回。
class _ViewingWeekNotifier extends ValueNotifier<int> {
  _ViewingWeekNotifier(super.value) : _current = value;

  int _current;

  @override
  int get value => _current;

  @override
  set value(int newValue) {
    if (_current == newValue) return;
    _current = newValue;
    notifyListeners();
  }

  void setSilent(int newValue) {
    _current = newValue;
  }
}

class PendingCourseOpen {
  const PendingCourseOpen({
    required this.courseId,
    required this.day,
    required this.startNode,
    required this.endNode,
  });

  final String courseId;
  final int day;
  final int startNode;
  final int endNode;
}

/// 暴露色板长度给测试。
int get kTimetablePaletteLength => TimetableTheme.coursePalette.length;
