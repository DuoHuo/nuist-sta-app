import 'timetable_colors.dart';
import 'timetable_models.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_home_row.dart';
import 'timetable_sync_coordinator.dart';
import 'timetable_week_layout.dart';

/// 首页今日/明日课表卡片的派生只读快照。
///
/// 由唯一状态写入者 `TimetableController` 按精确输入签名延迟派生并缓存。
/// 失效条件覆盖：
/// 1. 跨自然日、系统时区偏移变化、当前分钟推进（用于上课中进度与开课倒计时）；
/// 2. 学期与首页展示设置变化（开学日、总周数、显示明日课程、最多展示条数、显示考试）；
/// 3. 课程数据变化（教务同步、手动课程增删改、隐藏/覆盖、课程编辑、单日修改、整天调课、节次时间）；
/// 4. 日程与考试变化（日程增删改、教务考试同步、考试覆盖、PU 活动）；
/// 5. 多课表主课表切换（切换主课表失效；仅切换课表页浏览课表不失效）；
/// 6. 门户绑定状态及影响首页色条的配色变化（方案、自定义色卡、单课配色、日程配色、考试颜色）。
class TodayViewSnapshot {
  const TodayViewSnapshot({
    required this.computedAt,
    required this.today,
    required this.timeZoneOffset,
    required this.actualWeek,
    required this.todayCourses,
    required this.todayEvents,
    required this.todayEntries,
    required this.pendingTodayEntries,
    required this.visibleTodayEntries,
    required this.allTodayDone,
    required this.todayEnded,
    required this.tomorrow,
    required this.tomorrowEvents,
    required this.tomorrowEntries,
    required this.visibleTomorrowEntries,
    required this.hasCourses,
    required this.hasVisibleEvents,
    required this.showTomorrowCard,
    required this.portalBound,
    required this.maxItems,
    required this.colorSignature,
  });

  /// 派生时使用的当前时刻（用于「上课中剩余分钟」等实时文案）。
  final DateTime computedAt;

  /// 当天 00:00 日期。
  final DateTime today;

  /// 派生时的本地时区偏移。
  final Duration timeZoneOffset;

  /// 今天的真实教学周次（未钳制；开学前可能 < 1，无开学日为 null）。
  final int? actualWeek;

  /// 今日课程列表（含调课、单日编辑与上课状态）。
  final List<TodayCourseItem> todayCourses;

  /// 今日可见日程与考试列表（受 `showExams` 控制）。
  final List<ScheduleEvent> todayEvents;

  /// 今日课程与日程混排结果。
  final List<HomeEntry> todayEntries;

  /// 今日尚未结束的条目。
  final List<HomeEntry> pendingTodayEntries;

  /// 按 `homeMaxItems` 截断后的今日可见条目。
  final List<HomeEntry> visibleTodayEntries;

  /// 今日条目是否全部结束。
  final bool allTodayDone;

  /// 今日最后一项是否已过结束分钟（决定是否切换为明日卡片）。
  final bool todayEnded;

  /// 明日课程预览数据。
  final HomeTomorrowInfo tomorrow;

  /// 明日可见日程与考试列表。
  final List<ScheduleEvent> tomorrowEvents;

  /// 明日课程与日程混排结果。
  final List<HomeEntry> tomorrowEntries;

  /// 按 `homeMaxItems` 截断后的明日可见条目。
  final List<HomeEntry> visibleTomorrowEntries;

  /// 当前主课表是否有有效课程。
  final bool hasCourses;

  /// 当前主课表是否有可见日程/考试。
  final bool hasVisibleEvents;

  /// 是否切换到明日卡片视图。
  final bool showTomorrowCard;

  /// 门户是否已绑定（影响空态提示与登录入口）。
  final bool portalBound;

  /// 首页最大展示条数。
  final int maxItems;

  /// 影响首页色条与日程色标的配色签名（不可变值，供精准判等）。
  final Object colorSignature;
}

/// 课表同步、加载与登录态切片。
///
/// 仅供顶栏同步图标、失败红点、空态加载与登录状态等局部组件订阅，
/// 避免同步进度/状态文案波动触发周课表网格或首页卡片重建。
class TimetableSyncState {
  const TimetableSyncState({
    required this.loading,
    required this.initialized,
    required this.manualSyncing,
    required this.syncStatus,
    required this.lastAutoSyncFailed,
    required this.statusMessage,
    required this.portalBound,
    required this.portalSessionExpired,
    required this.hasPendingChanges,
    required this.syncedAt,
  });

  final bool loading;
  final bool initialized;
  final bool manualSyncing;
  final TimetableSyncStatus syncStatus;
  final bool lastAutoSyncFailed;
  final String? statusMessage;
  final bool portalBound;
  final bool portalSessionExpired;
  final bool hasPendingChanges;
  final DateTime? syncedAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimetableSyncState &&
          loading == other.loading &&
          initialized == other.initialized &&
          manualSyncing == other.manualSyncing &&
          syncStatus == other.syncStatus &&
          lastAutoSyncFailed == other.lastAutoSyncFailed &&
          statusMessage == other.statusMessage &&
          portalBound == other.portalBound &&
          portalSessionExpired == other.portalSessionExpired &&
          hasPendingChanges == other.hasPendingChanges &&
          syncedAt == other.syncedAt;

  @override
  int get hashCode => Object.hash(
    loading,
    initialized,
    manualSyncing,
    syncStatus,
    lastAutoSyncFailed,
    statusMessage,
    portalBound,
    portalSessionExpired,
    hasPendingChanges,
    syncedAt,
  );
}

/// 课表外观与背景设置切片。
///
/// 供 `TimetableBackgroundScope` 及视觉壳层订阅，屏蔽同步进度、浏览周次、
/// 提醒与小组件偏好等无关变更。
class TimetableAppearanceState {
  const TimetableAppearanceState({
    required this.paletteScheme,
    required this.backgroundColor,
    required this.customPalettes,
    required this.cellOpacity,
    required this.cellOpacityCustomized,
    required this.cellTextColor,
    required this.periodHeight,
    required this.cellRadius,
    required this.fontScale,
    required this.headerTextSize,
    required this.showGridLines,
    required this.showPeriodTimes,
    required this.showSaturday,
    required this.showSunday,
    required this.showNonCurrentWeek,
    required this.weekStartsOnMonday,
    required this.showLocation,
    required this.showTeacher,
    required this.nodesPerDay,
    required this.examColor,
    required this.showWeather,
    required this.weatherIconWeight,
  });

  final String paletteScheme;
  final int? backgroundColor;
  final List<CoursePaletteDefinition> customPalettes;
  final int cellOpacity;
  final bool cellOpacityCustomized;
  final CellTextColorMode cellTextColor;
  final double periodHeight;
  final double cellRadius;
  final CellFontScale fontScale;
  final double headerTextSize;
  final bool showGridLines;
  final bool showPeriodTimes;
  final bool showSaturday;
  final bool showSunday;
  final bool showNonCurrentWeek;
  final bool weekStartsOnMonday;
  final bool showLocation;
  final bool showTeacher;
  final int nodesPerDay;
  final int examColor;
  final bool showWeather;
  final WeatherIconWeight weatherIconWeight;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimetableAppearanceState &&
          paletteScheme == other.paletteScheme &&
          backgroundColor == other.backgroundColor &&
          identical(customPalettes, other.customPalettes) &&
          cellOpacity == other.cellOpacity &&
          cellOpacityCustomized == other.cellOpacityCustomized &&
          cellTextColor == other.cellTextColor &&
          periodHeight == other.periodHeight &&
          cellRadius == other.cellRadius &&
          fontScale == other.fontScale &&
          headerTextSize == other.headerTextSize &&
          showGridLines == other.showGridLines &&
          showPeriodTimes == other.showPeriodTimes &&
          showSaturday == other.showSaturday &&
          showSunday == other.showSunday &&
          showNonCurrentWeek == other.showNonCurrentWeek &&
          weekStartsOnMonday == other.weekStartsOnMonday &&
          showLocation == other.showLocation &&
          showTeacher == other.showTeacher &&
          nodesPerDay == other.nodesPerDay &&
          examColor == other.examColor &&
          showWeather == other.showWeather &&
          weatherIconWeight == other.weatherIconWeight;

  @override
  int get hashCode => Object.hashAll([
    paletteScheme,
    backgroundColor,
    identityHashCode(customPalettes),
    cellOpacity,
    cellOpacityCustomized,
    cellTextColor,
    periodHeight,
    cellRadius,
    fontScale,
    headerTextSize,
    showGridLines,
    showPeriodTimes,
    showSaturday,
    showSunday,
    showNonCurrentWeek,
    weekStartsOnMonday,
    showLocation,
    showTeacher,
    nodesPerDay,
    examColor,
    showWeather,
    weatherIconWeight,
  ]);
}

/// 课表周视图内容与结构切片。
///
/// 供课表页内容区域（周翻页器 / 空态切换）与顶栏周次信息订阅。
class TimetableScheduleViewState {
  const TimetableScheduleViewState({
    required this.activeStorageId,
    required this.gridContentKey,
    required this.today,
    required this.weekOneStart,
    required this.totalWeeks,
    required this.currentWeek,
    required this.currentDisplayWeek,
    required this.weekPending,
    required this.hasCourses,
    required this.hasScheduleEvents,
    required this.scheduleName,
    required this.isImportedSchedule,
  });

  final String activeStorageId;
  final Object gridContentKey;
  final DateTime today;
  final DateTime? weekOneStart;
  final int totalWeeks;
  final int currentWeek;
  final int currentDisplayWeek;
  final bool weekPending;
  final bool hasCourses;
  final bool hasScheduleEvents;
  final String scheduleName;
  final bool isImportedSchedule;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimetableScheduleViewState &&
          activeStorageId == other.activeStorageId &&
          gridContentKey == other.gridContentKey &&
          today == other.today &&
          weekOneStart == other.weekOneStart &&
          totalWeeks == other.totalWeeks &&
          currentWeek == other.currentWeek &&
          currentDisplayWeek == other.currentDisplayWeek &&
          weekPending == other.weekPending &&
          hasCourses == other.hasCourses &&
          hasScheduleEvents == other.hasScheduleEvents &&
          scheduleName == other.scheduleName &&
          isImportedSchedule == other.isImportedSchedule;

  @override
  int get hashCode => Object.hash(
    activeStorageId,
    gridContentKey,
    today,
    weekOneStart,
    totalWeeks,
    currentWeek,
    currentDisplayWeek,
    weekPending,
    hasCourses,
    hasScheduleEvents,
    scheduleName,
    isImportedSchedule,
  );
}

/// 多课表宿主选择与列表元信息切片。
///
/// 供 `TimetablePage` 外层定位当前活动子控制器及顶部课表标题使用。
class TimetableHostState {
  const TimetableHostState({
    required this.primaryScheduleId,
    required this.viewingScheduleId,
    required this.scheduleCount,
    required this.viewingScheduleName,
    required this.viewingIsImported,
  });

  final String primaryScheduleId;
  final String viewingScheduleId;
  final int scheduleCount;
  final String? viewingScheduleName;
  final bool viewingIsImported;

  /// 当前是否正在浏览主课表。
  bool get isViewingPrimary => viewingScheduleId == primaryScheduleId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimetableHostState &&
          primaryScheduleId == other.primaryScheduleId &&
          viewingScheduleId == other.viewingScheduleId &&
          scheduleCount == other.scheduleCount &&
          viewingScheduleName == other.viewingScheduleName &&
          viewingIsImported == other.viewingIsImported;

  @override
  int get hashCode => Object.hash(
    primaryScheduleId,
    viewingScheduleId,
    scheduleCount,
    viewingScheduleName,
    viewingIsImported,
  );
}
