// 课表纯数据模型（不依赖 Flutter）。解析教务 EMAP 行与本地 JSON。

import 'dart:convert';

import 'timetable_date_edits.dart';

/// 课程的教学类型；未显式指定时沿用教务实验标记与体育识别规则。
/// [CourseKind.exam] 仅作为表单转换入口，保存时将单次课程移为独立考试日程。
enum CourseKind { standard, lab, pe, exam }

/// 解析本地类型字段；旧数据和未知值按自动识别处理。
CourseKind? parseCourseKind(Object? value) {
  for (final kind in CourseKind.values) {
    if (kind.name == value) return kind;
  }
  return null;
}

/// 当前时段的有效类型，显式选择优先于教务自动识别；
/// 自动识别中体育课优先于教务实验标记，避免旧体育数据误判为实验课。
CourseKind courseKindOf({required Course course, required CourseSlot slot}) =>
    slot.kind ??
    course.displayKind ??
    (course.isPe
        ? CourseKind.pe
        : slot.isLab
        ? CourseKind.lab
        : CourseKind.standard);

/// 合并课程全局备注与单时段备注，互不覆盖；内容相同时去重。
String combineCourseNotes(String courseNote, String slotNote) {
  final global = courseNote.trim();
  final single = slotNote.trim();
  if (global.isEmpty) return single;
  if (single.isEmpty || single == global) return global;
  return '$global\n$single';
}

/// 当前时段的显示名称，只有体育类型展示体育项目。
String courseDisplayName({required Course course, required CourseSlot slot}) {
  final name = slot.nameOverride ?? course.name;
  final explicit = slot.kind ?? course.displayKind;
  final pe = explicit == null ? course.isPe : explicit == CourseKind.pe;
  if (!pe || course.projectName.trim().isEmpty) {
    return name;
  }
  return '${looksLikePeCourse(name) ? '体育' : name}·${course.projectName.trim()}';
}

/// 一节课的上课时段。
class CourseSlot {
  const CourseSlot({
    required this.day,
    required this.startNode,
    required this.endNode,
    required this.weeks,
    this.weeksLabel = '',
    this.teacher = '',
    this.location = '',
    this.note = '',
    this.istk = 0,
    this.isLab = false,
    this.kind,
    this.nameOverride,
    this.color,
    this.useDefaultColor = false,
    this.splitFrom,
  });

  /// 星期 1=周一 … 7=周日；0 或 null 表示无固定时间。
  final int day;
  final int startNode;
  final int endNode;

  /// 周次位串，下标 0=第1周，'1' 表示有课。
  final String weeks;
  final String weeksLabel;
  final String teacher;
  final String location;
  final String note;

  /// 教务调课标记 ISTK（样例多为 0）；用户覆盖层不参与比对。
  final int istk;

  /// 教务实验标记 SFSYK：`"1"` / `1` / `true` 为实验课时段。
  ///
  /// 实验课的实际起止时刻未必与标准作息表一致，换算见 `timetable_timing.dart`。
  /// 旧数据没有该字段 → false。
  final bool isLab;

  /// 用户显式选择的教学类型；null 表示沿用自动识别。
  final CourseKind? kind;

  /// 仅此上课时段的名称和颜色，不影响同门课的其他时段。
  final String? nameOverride;
  final int? color;

  /// 显式恢复自动色；区别于 null 颜色所表示的继承课程颜色。
  final bool useDefaultColor;

  /// 手动课拖动拆出的时段（「只改本周」/「改以后所有周」）记下它来自哪个原时段
  /// （按同一门课内的星期 + 起止节识别，见 [SlotRef]）。仅用于周视图：第 w 周本时段
  /// 有课时，原时段不再画「[非本周]」虚影。不参与配色。旧数据无此字段 → null（普通时段）。
  final SlotRef? splitFrom;

  /// 本时段的位置标识（星期 + 起止节）。
  SlotRef get ref => SlotRef(day: day, startNode: startNode, endNode: endNode);

  /// 复制并替换 [splitFrom]（[clear] 为 true 时置空）。
  CourseSlot withSplitFrom(SlotRef? value, {bool clear = false}) => CourseSlot(
    day: day,
    startNode: startNode,
    endNode: endNode,
    weeks: weeks,
    weeksLabel: weeksLabel,
    teacher: teacher,
    location: location,
    note: note,
    istk: istk,
    isLab: isLab,
    kind: kind,
    nameOverride: nameOverride,
    color: color,
    useDefaultColor: useDefaultColor,
    splitFrom: clear ? null : (value ?? splitFrom),
  );

  /// 复制时段，未传的字段和局部显示属性保持原样。
  CourseSlot copyWith({
    int? day,
    int? startNode,
    int? endNode,
    String? weeks,
    String? weeksLabel,
    String? teacher,
    String? location,
    String? note,
    CourseKind? kind,
    String? nameOverride,
    int? color,
    bool? useDefaultColor,
    bool clearColor = false,
    bool clearName = false,
    bool clearKind = false,
    SlotRef? splitFrom,
    bool clearSplitFrom = false,
  }) => CourseSlot(
    day: day ?? this.day,
    startNode: startNode ?? this.startNode,
    endNode: endNode ?? this.endNode,
    weeks: weeks ?? this.weeks,
    weeksLabel: weeksLabel ?? this.weeksLabel,
    teacher: teacher ?? this.teacher,
    location: location ?? this.location,
    note: note ?? this.note,
    istk: istk,
    isLab: isLab,
    kind: clearKind ? null : (kind ?? this.kind),
    nameOverride: clearName ? null : (nameOverride ?? this.nameOverride),
    color: clearColor ? null : (color ?? this.color),
    useDefaultColor: useDefaultColor ?? this.useDefaultColor,
    splitFrom: clearSplitFrom ? null : (splitFrom ?? this.splitFrom),
  );

  bool get hasFixedTime =>
      day >= 1 && day <= 7 && startNode >= 1 && endNode >= startNode;

  int get span => endNode - startNode + 1;

  bool occursInWeek(int week) {
    if (week < 1 || week > weeks.length) return false;
    return weeks[week - 1] == '1';
  }

  /// 第 [w] 周是否有课：SKZC 位串 weeks[w-1]（第 1 周 = 下标 0）；
  /// w < 1 或超出位串长度一律 false（教务与手动课程都存位串）。
  bool hasClassInWeek(int w) => occursInWeek(w);

  /// [afterWeek] 之后最近一次有课的教学周；之后无课返回 null。
  int? nextActiveWeek(int afterWeek) {
    final start = afterWeek < 0 ? 1 : afterWeek + 1;
    for (var w = start; w <= weeks.length; w++) {
      if (weeks.codeUnitAt(w - 1) == 0x31) return w;
    }
    return null;
  }

  /// 单周 / 双周 / 全周（仅看位串内出现的周）。
  WeekParity get parity {
    var odd = false;
    var even = false;
    for (var i = 0; i < weeks.length; i++) {
      if (weeks[i] != '1') continue;
      if ((i + 1).isOdd) {
        odd = true;
      } else {
        even = true;
      }
    }
    if (odd && even) return WeekParity.all;
    if (odd) return WeekParity.odd;
    if (even) return WeekParity.even;
    return WeekParity.all;
  }

  /// 格内单/双周胶囊用的周期判定：仅全单或全双，且呈现隔周规律
  /// （2 周时须相邻隔周如 1、3 周；≥3 周时须含至少一对步长 2 的相邻周，
  /// 兼顾法定节假日跳周，同时避免第 3、15 周这类零散周次误标为单/双周）。
  WeekParity get displayParity => displayWeekParity(weeks);

  Map<String, dynamic> toJson() => {
    'day': day,
    'startNode': startNode,
    'endNode': endNode,
    'weeks': weeks,
    'weeksLabel': weeksLabel,
    'teacher': teacher,
    'location': location,
    'note': note,
    'istk': istk,
    if (isLab) 'isLab': true,
    if (kind != null) 'courseKind': kind!.name,
    if (nameOverride != null) 'nameOverride': nameOverride,
    if (color != null) 'color': color,
    if (useDefaultColor) 'useDefaultColor': true,
    if (splitFrom != null) 'splitFrom': splitFrom!.toJson(),
  };

  factory CourseSlot.fromJson(Map<String, dynamic> json) => CourseSlot(
    day: _asInt(json['day']) ?? 0,
    startNode: _asInt(json['startNode']) ?? 0,
    endNode: _asInt(json['endNode']) ?? 0,
    weeks: '${json['weeks'] ?? ''}',
    weeksLabel: '${json['weeksLabel'] ?? ''}',
    teacher: '${json['teacher'] ?? ''}',
    location: '${json['location'] ?? ''}',
    note: '${json['note'] ?? ''}',
    istk: _asInt(json['istk']) ?? 0,
    isLab: _asFlag(json['isLab']),
    kind: parseCourseKind(json['courseKind']),
    nameOverride: json['nameOverride'] is String
        ? json['nameOverride'] as String
        : null,
    color: json['color'] is int ? (json['color'] as int) | 0xFF000000 : null,
    useDefaultColor: json['useDefaultColor'] == true,
    splitFrom: SlotRef.tryParse(json['splitFrom']),
  );
}

/// 同一门课内时段的位置标识：星期 + 起止节（手动时段没有独立 id；同一门课同一
/// 位置的时段拖回时会合并成一个，所以位置在课内唯一）。JSON：
/// `{"day":1,"startNode":3,"endNode":4}`。
class SlotRef {
  const SlotRef({
    required this.day,
    required this.startNode,
    required this.endNode,
  });

  final int day;
  final int startNode;
  final int endNode;

  /// [slot] 是否就在这个位置。
  bool matches(CourseSlot slot) =>
      slot.day == day && slot.startNode == startNode && slot.endNode == endNode;

  Map<String, dynamic> toJson() => {
    'day': day,
    'startNode': startNode,
    'endNode': endNode,
  };

  /// 解析不了（缺键/类型不对）→ null，按普通时段处理。
  static SlotRef? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final d = raw['day'], s = raw['startNode'], e = raw['endNode'];
    if (d is! int || s is! int || e is! int) return null;
    return SlotRef(day: d, startNode: s, endNode: e);
  }

  @override
  bool operator ==(Object other) =>
      other is SlotRef &&
      other.day == day &&
      other.startNode == startNode &&
      other.endNode == endNode;

  @override
  int get hashCode => Object.hash(day, startNode, endNode);

  @override
  String toString() => 'SlotRef($day, $startNode-$endNode)';
}

enum WeekParity { all, odd, even }

/// 按周次位串判定是否应展示「单周 / 双周」标签。
WeekParity displayWeekParity(String weeks) {
  var odd = false;
  var even = false;
  var count = 0;
  int? prev;
  var hasStepTwo = false;
  for (var i = 0; i < weeks.length; i++) {
    if (weeks.codeUnitAt(i) != 0x31) continue;
    final w = i + 1;
    if (w.isOdd) {
      odd = true;
    } else {
      even = true;
    }
    if (odd && even) return WeekParity.all;
    if (prev != null && w - prev == 2) hasStepTwo = true;
    prev = w;
    count++;
  }
  if (count < 2 || !hasStepTwo) return WeekParity.all;
  return odd ? WeekParity.odd : WeekParity.even;
}

/// 一门课（可含多个时段）。
class Course {
  const Course({
    required this.id,
    required this.name,
    this.code = '',
    this.buildingDisplay = '',
    this.projectName = '',
    this.classId = '',
    this.credit,
    this.note = '',
    this.colorIndex,
    this.assignedColorIndex,
    this.occurrenceColor,
    this.useDefaultColor = false,
    this.displayKind,
    this.source = CourseSource.manual,
    this.slots = const [],
    this.hidden = false,
  });

  final String id;
  final String name;
  final String code;

  /// 教务原始场地字段 JXLDM_DISPLAY，非空时优先决定是否为体育课。
  final String buildingDisplay;

  /// 教务项目名称 KCXMMC，仅用于显示，不能用于识别体育课。
  final String projectName;

  /// 场地优先；场地为空时才按课程号与严格课名规则兜底。
  bool get isPe => buildingDisplay.trim().isNotEmpty
      ? buildingDisplay.trim() == '体育板块场地'
      : code == '20000048' || looksLikePeCourse(name);

  /// 周课表、小组件与推送共用的显示名；有体育项目时去掉体育课序号。
  String get displayName => isPe && projectName.trim().isNotEmpty
      ? '${looksLikePeCourse(name) ? '体育' : name}·${projectName.trim()}'
      : name;

  final String classId;
  final double? credit;

  /// 整门课程的全局备注，与各 [CourseSlot.note] 独立保存、互不覆盖。
  final String note;

  /// 用户自选色号；null 则按课名哈希。
  final int? colorIndex;

  /// 手动课已定的自动色号（近色顺延后的结果，持久化）。仅在教务同步 / 增删手动课 /
  /// 换配色方案时重算写入；拖动、恢复、拆分时段、编辑、解绑、重启只读不算（编辑时若既无
  /// 自选色也无此值，只给这门课补算一次）。[colorIndex] 优先。
  /// 旧文件无此字段 → null，启动时算一次并落盘。
  final int? assignedColorIndex;

  /// 当前这次课的自选 ARGB，仅用于显示；持久化在单日修改记录中，不写入课程 JSON。
  final int? occurrenceColor;

  /// 当前格子的局部自动色与类型，仅用于显示，不写入课程 JSON。
  final bool useDefaultColor;
  final CourseKind? displayKind;
  final CourseSource source;
  final List<CourseSlot> slots;
  final bool hidden;

  int get resolvedColorIndex => colorIndex ?? courseColorIndexForName(name);

  /// 用户手动添加的课程（可编辑/删除）；教务课程只读。
  bool get isManual => source == CourseSource.manual;

  /// 第 [w] 周是否有课（任一节次在该周有课）；越界 / ≤0 为 false。
  /// UI 按周次判断有没有课时统一用它，不直接读 SKZC 位串。
  bool hasClassInWeek(int w) => slots.any((s) => s.hasClassInWeek(w));

  /// 最后一个有课的周（1 起）；无有效周次返回 0。
  int get lastActiveWeek {
    var max = 0;
    for (final s in slots) {
      final i = s.weeks.lastIndexOf('1');
      if (i + 1 > max) max = i + 1;
    }
    return max;
  }

  Course copyWith({
    String? id,
    String? name,
    String? code,
    String? buildingDisplay,
    String? projectName,
    String? classId,
    double? credit,
    String? note,
    int? colorIndex,
    bool clearColor = false,
    int? assignedColorIndex,
    int? occurrenceColor,
    bool clearOccurrenceColor = false,
    bool? useDefaultColor,
    CourseKind? displayKind,
    bool clearAssignedColor = false,
    CourseSource? source,
    List<CourseSlot>? slots,
    bool? hidden,
  }) => Course(
    id: id ?? this.id,
    name: name ?? this.name,
    code: code ?? this.code,
    buildingDisplay: buildingDisplay ?? this.buildingDisplay,
    projectName: projectName ?? this.projectName,
    classId: classId ?? this.classId,
    credit: credit ?? this.credit,
    note: note ?? this.note,
    colorIndex: clearColor ? null : (colorIndex ?? this.colorIndex),
    assignedColorIndex: clearAssignedColor
        ? null
        : (assignedColorIndex ?? this.assignedColorIndex),
    occurrenceColor: clearOccurrenceColor
        ? null
        : (occurrenceColor ?? this.occurrenceColor),
    useDefaultColor: useDefaultColor ?? this.useDefaultColor,
    displayKind: displayKind ?? this.displayKind,
    source: source ?? this.source,
    slots: slots ?? this.slots,
    hidden: hidden ?? this.hidden,
  );

  /// 将时段局部名称、颜色、类型投影到显示用课程，保留课程身份。
  Course forSlot(CourseSlot slot) => copyWith(
    name: slot.nameOverride,
    occurrenceColor: slot.color,
    clearOccurrenceColor: slot.useDefaultColor,
    useDefaultColor: slot.useDefaultColor,
    displayKind: slot.kind,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'code': code,
    if (buildingDisplay.isNotEmpty) 'buildingDisplay': buildingDisplay,
    if (projectName.isNotEmpty) 'projectName': projectName,
    'classId': classId,
    if (credit != null) 'credit': credit,
    if (note.isNotEmpty) 'note': note,
    if (colorIndex != null) 'colorIndex': colorIndex,
    if (assignedColorIndex != null) 'assignedColorIndex': assignedColorIndex,
    'source': source.name,
    'slots': [for (final s in slots) s.toJson()],
    'hidden': hidden,
  };

  factory Course.fromJson(Map<String, dynamic> json) => Course(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    code: '${json['code'] ?? ''}',
    buildingDisplay: '${json['buildingDisplay'] ?? ''}',
    projectName: '${json['projectName'] ?? ''}',
    classId: '${json['classId'] ?? ''}',
    credit: (json['credit'] as num?)?.toDouble(),
    note: '${json['note'] ?? ''}',
    colorIndex: _asColorIndex(json['colorIndex']),
    assignedColorIndex: _asColorIndex(json['assignedColorIndex']),
    source: CourseSource.values.firstWhere(
      (e) => e.name == json['source'],
      orElse: () => CourseSource.manual,
    ),
    slots: [
      for (final item in (json['slots'] as List? ?? const []))
        if (item is Map<String, dynamic>) CourseSlot.fromJson(item),
    ],
    hidden: json['hidden'] == true,
  );
}

enum CourseSource { jwxt, manual }

/// 作息表一节。
class PeriodTime {
  const PeriodTime({
    required this.node,
    required this.start,
    required this.end,
  });

  final int node;

  /// "08:00"
  final String start;
  final String end;

  String get label => '$start-$end';

  Map<String, dynamic> toJson() => {'node': node, 'start': start, 'end': end};

  factory PeriodTime.fromJson(Map<String, dynamic> json) => PeriodTime(
    node: _asInt(json['node']) ?? 0,
    start: '${json['start'] ?? ''}',
    end: '${json['end'] ?? ''}',
  );
}

/// 考试默认颜色（§14.3）。
const int kDefaultExamColor = 0xFFC62828;

/// 首页最多显示数量上限（支持 1–99 自定义输入）。
const int kMaxHomeMaxItems = 99;

/// 首页今日课表最多显示条数默认值（spec-next-1020 item 4）。
const int kDefaultHomeMaxItems = 2;

/// 首页考试安排最多显示条数默认值。
const int kDefaultHomeMaxExams = 2;

/// 周视图表头文字大小默认值（spec-next-1020b：约 11sp，范围 10–14）。
const double kDefaultHeaderTextSize = 11;

/// 表头文字大小下限 / 上限。
const double kHeaderTextSizeMin = 10;
const double kHeaderTextSizeMax = 14;

/// v1 周课表格子高度范围（dp）；仅保留旧设置存取兼容。
const int kDefaultWidgetWeekCellHeight = 34;
const int kWidgetWeekCellHeightMin = 24;
const int kWidgetWeekCellHeightMax = 64;

/// v1 周课表字号范围（sp）；仅保留旧设置存取兼容。
const int kDefaultWidgetWeekFontSize = 10;
const int kWidgetWeekFontSizeMin = 9;
const int kWidgetWeekFontSizeMax = 14;

/// 次日提醒的天气显示范围。
enum NextDayWeatherMode {
  none('无'),
  rainSnow('仅雨雪天'),
  all('所有天气');

  const NextDayWeatherMode(this.label);

  /// 设置页选项名称。
  final String label;
}

/// 周课表日期栏天气底纹的线条粗细。
enum WeatherIconWeight {
  thick('粗', 1.35),
  standard('标准', 1.25),
  thin('细', 1.05);

  const WeatherIconWeight(this.label, this.strokeWidth);

  final String label;
  final double strokeWidth;
}

/// 外观与学期设置（本地）。
class TimetableSettings {
  const TimetableSettings({
    this.scheduleName = '我的课表',
    this.termCode = '',
    this.termStartDate,
    this.maxWeeks = 30,
    this.nodesPerDay = 11,
    this.periodHeight = 64,
    this.cellRadius = 4,
    this.showSaturday = true,
    this.showSunday = true,
    this.showNonCurrentWeek = false,
    this.showGridLines = true,
    this.weekStartsOnMonday = true,
    this.termStartFromJwxt = false,
    this.showLocation = true,
    this.showTeacher = false,
    this.fontScale = CellFontScale.standard,
    this.cellOpacity = 100,
    this.cellOpacityCustomized = false,
    this.paletteScheme = 'A',
    this.backgroundColor,
    this.showTomorrowOnHome = true,
    this.reminderEnabled = false,
    this.reminderLeadMinutes = 15,
    this.nextDayReminderEnabled = true,
    this.nextDayReminderMinute = 22 * 60,
    this.nextDayWeatherMode = NextDayWeatherMode.rainSnow,
    this.nextDayWeatherTemperature = false,
    this.showExams = true,
    this.showExamCampus = true,
    this.showExamBuilding = true,
    this.showExamBatch = true,
    this.showExamSeat = true,
    this.showExamCountdown = true,
    this.showExamWeek = true,
    this.examColor = kDefaultExamColor,
    this.cellTextColor = CellTextColorMode.auto,
    this.homeMaxItems = kDefaultHomeMaxItems,
    this.homeMaxExams = kDefaultHomeMaxExams,
    this.headerTextSize = kDefaultHeaderTextSize,
    this.showPeriodTimes = true,
    this.showWeather = true,
    this.weatherIconWeight = WeatherIconWeight.standard,
    this.widgetShowTeacher = true,
    this.widgetShowLocation = true,
    this.widgetShowClassTime = true,
    this.widgetShowCount = true,
    this.widgetShowPeriod = true,
    this.widgetCourseCount = 2,
    this.widgetWeekCellHeight = kDefaultWidgetWeekCellHeight,
    this.widgetWeekFontSize = kDefaultWidgetWeekFontSize,
    this.widgetWeekOpacity = 100,
    this.widgetWeekWidgetOpacity = 100,
    this.widgetWeekCompactRows = true,
    bool? widgetWeekShowWeekend,
  }) : _widgetWeekShowWeekendOverride = widgetWeekShowWeekend;

  final String scheduleName;
  final String termCode;
  final DateTime? termStartDate;
  final int maxWeeks;
  final int nodesPerDay;
  final double periodHeight;
  final double cellRadius;
  final bool showSaturday;
  final bool showSunday;
  final bool showNonCurrentWeek;
  final bool showGridLines;
  final bool weekStartsOnMonday;

  /// 开学日是否由教务 dqzc 推算（仅此来源的缓存值可信；旧版写入的默认值不可信）。
  final bool termStartFromJwxt;

  /// 格子里显示地点（§13.3，默认开）。
  final bool showLocation;

  /// 格子里显示老师（默认关；排在地点下面，完整换行显示）。
  final bool showTeacher;

  /// 格子文字大小（默认标准，系数见 [CellFontScale.factor]）。
  final CellFontScale fontScale;

  /// 格子底色不透明度 30–100（整数，默认 100）。
  final int cellOpacity;

  /// 用户是否手动调整过当前方案的不透明度（未调整时采用色卡预设推荐透明度，如 WakeUp 为 50）。
  final bool cellOpacityCustomized;

  /// 配色方案 `'A'` / `'wakeup'` / `'minimal'` / `'cvd'` / `'custom:<id>'`（默认 `'A'`）。
  final String paletteScheme;

  /// 用户自定义的课表背景主色（ARGB 整数，浅色基准；为空时跟随当前配色方案或默认底色）。
  final int? backgroundColor;

  /// 首页卡片显示明天的课（默认开）。
  final bool showTomorrowOnHome;

  /// 上课提醒（默认关；本版只存设置，不排提醒）。
  final bool reminderEnabled;

  /// 提前提醒分钟数：5/10/15/20/30（默认 15）。
  final int reminderLeadMinutes;

  /// 明日提醒独立于上课提醒，默认开启。
  final bool nextDayReminderEnabled;

  /// 本机时间午夜起分钟数，21:00–23:30，每 30 分钟一档。
  final int nextDayReminderMinute;

  /// 次日天气显示范围，默认只提醒雨雪天。
  final NextDayWeatherMode nextDayWeatherMode;

  /// 在天气标题中显示最低和最高温度，默认关闭。
  final bool nextDayWeatherTemperature;

  /// 读取天气显示范围；旧数据沿用仅雨雪天的默认设置。
  static NextDayWeatherMode parseNextDayWeatherMode(Object? value) {
    for (final mode in NextDayWeatherMode.values) {
      if (value == mode.name) return mode;
    }
    return NextDayWeatherMode.rainSnow;
  }

  /// 可选的明日提醒时间。
  static const nextDayReminderOptions = [1260, 1290, 1320, 1350, 1380, 1410];

  /// 非法或旧数据退回 22:00。
  static int sanitizeNextDayMinute(Object? value) =>
      value is int && nextDayReminderOptions.contains(value) ? value : 1320;

  /// 课表及首页课程预览显示考试（默认开；不影响考试安排卡片、列表及同步存储）。
  final bool showExams;

  /// 考试安排列表显示校区（默认开）。
  final bool showExamCampus;

  /// 考试安排列表显示楼栋名称（默认开）。
  final bool showExamBuilding;

  /// 考试安排列表显示考试批次（默认开）。
  final bool showExamBatch;

  /// 考试安排列表显示座位号（默认开）。
  final bool showExamSeat;

  /// 考试安排列表显示倒计时（默认开）。
  final bool showExamCountdown;

  /// 考试安排列表显示教学周数（默认开，开学日期未知时仍不显示）。
  final bool showExamWeek;

  /// 考试格子底色 ARGB（默认深红 0xFFC62828）。
  final int examColor;

  /// item 14「文字颜色」：自动（色板字色 + 深色规则）/ 白字 / 黑字。缺省自动。
  final CellTextColorMode cellTextColor;

  /// spec-next-1020 item 4：首页今日课表最多显示条数（1–99，默认 2）。
  final int homeMaxItems;

  /// 首页考试安排卡片最多显示条数（1–99，默认 2）。
  final int homeMaxExams;

  /// spec-next-1020b：周视图表头文字大小（sp，10–14，默认 11）。
  final double headerTextSize;

  /// spec-next-1020b：节数栏是否显示作息时间（默认开）。
  final bool showPeriodTimes;

  /// 日期横排是否叠加天气图标底纹并允许点按查看预报（默认开）。
  final bool showWeather;

  /// 关闭天气底纹时仍保留已选档位。
  final WeatherIconWeight weatherIconWeight;

  /// 小组件主块显示教师；默认开。
  final bool widgetShowTeacher;

  /// 4×2 / 2×2 小组件显示地点；默认开。
  final bool widgetShowLocation;

  /// 4×2 小组件显示课前上课时刻和课中下课时刻；默认开。
  final bool widgetShowClassTime;

  /// 小组件显示「还有 N 节」行 / 头部「+N」；默认开。
  final bool widgetShowCount;

  /// 小组件显示节次标签（如「第3-4节」）；关时只保留时间。默认开。
  final bool widgetShowPeriod;

  /// 小组件同时显示的课程总数（1 / 2 / 3，默认 2）：1 = 单块居中，
  /// 2 = 两个主块样式块，3 = 主块 + 2 条紧凑行。
  final int widgetCourseCount;

  /// 1–3 之外（含非整数 / 缺失）一律回落到默认 2，不就近取值。
  static int sanitizeCourseCount(Object? raw) =>
      raw is int && raw >= 1 && raw <= 3 ? raw : 2;

  /// v1 格子高度；v2 根据组件宽度计算。
  final int widgetWeekCellHeight;

  /// v1 课程字号；v2 根据组件宽度计算。
  final int widgetWeekFontSize;

  /// 4×6 当周课表的课程底色不透明度（30–100，默认 100）。
  final int widgetWeekOpacity;

  /// 4×6 当周课表的组件框架不透明度（30–100，默认 100）。
  final int widgetWeekWidgetOpacity;

  /// v1 紧凑开关；v2 只支持完整作息。
  final bool widgetWeekCompactRows;

  final bool? _widgetWeekShowWeekendOverride;

  /// 4×6 当周课表显示周六、周日两列；未单独设置时，两项外观开关都开启才显示。
  bool get widgetWeekShowWeekend =>
      _widgetWeekShowWeekendOverride ?? (showSaturday && showSunday);

  /// 格子高度：数字四舍五入后钳到 24–64；非数字/非有限值 → 34。
  static int sanitizeWeekCellHeight(Object? raw) {
    if (raw is! num || !raw.isFinite) return kDefaultWidgetWeekCellHeight;
    return raw.round().clamp(
      kWidgetWeekCellHeightMin,
      kWidgetWeekCellHeightMax,
    );
  }

  /// 字号：数字四舍五入后钳到 9–14；非数字/非有限值 → 10。
  static int sanitizeWeekFontSize(Object? raw) {
    if (raw is! num || !raw.isFinite) return kDefaultWidgetWeekFontSize;
    return raw.round().clamp(kWidgetWeekFontSizeMin, kWidgetWeekFontSizeMax);
  }

  /// 每周第一天是周日（设置 9；周日列展示周一前一天）。存储键仍是 `weekStartsOnMonday`。
  bool get weekStartsSunday => !weekStartsOnMonday;

  static const paletteSchemes = ['A', 'wakeup', 'minimal', 'cvd'];
  static const reminderLeadOptions = [5, 10, 15, 30];

  TimetableSettings copyWith({
    String? scheduleName,
    String? termCode,
    DateTime? termStartDate,
    int? maxWeeks,
    int? nodesPerDay,
    double? periodHeight,
    double? cellRadius,
    bool? showSaturday,
    bool? showSunday,
    bool? showNonCurrentWeek,
    bool? showGridLines,
    bool? weekStartsOnMonday,
    bool? termStartFromJwxt,
    bool clearTermStart = false,
    bool? showLocation,
    bool? showTeacher,
    CellFontScale? fontScale,
    int? cellOpacity,
    bool? cellOpacityCustomized,
    String? paletteScheme,
    int? backgroundColor,
    bool clearBackgroundColor = false,
    bool? showTomorrowOnHome,
    bool? reminderEnabled,
    int? reminderLeadMinutes,
    bool? nextDayReminderEnabled,
    int? nextDayReminderMinute,
    NextDayWeatherMode? nextDayWeatherMode,
    bool? nextDayWeatherTemperature,
    bool? showExams,
    bool? showExamCampus,
    bool? showExamBuilding,
    bool? showExamBatch,
    bool? showExamSeat,
    bool? showExamCountdown,
    bool? showExamWeek,
    int? examColor,
    CellTextColorMode? cellTextColor,
    int? homeMaxItems,
    int? homeMaxExams,
    double? headerTextSize,
    bool? showPeriodTimes,
    bool? showWeather,
    WeatherIconWeight? weatherIconWeight,
    bool? widgetShowTeacher,
    bool? widgetShowLocation,
    bool? widgetShowClassTime,
    bool? widgetShowCount,
    bool? widgetShowPeriod,
    int? widgetCourseCount,
    int? widgetWeekCellHeight,
    int? widgetWeekFontSize,
    int? widgetWeekOpacity,
    int? widgetWeekWidgetOpacity,
    bool? widgetWeekCompactRows,
    bool? widgetWeekShowWeekend,
    bool clearWidgetWeekShowWeekend = false,
  }) => TimetableSettings(
    scheduleName: scheduleName ?? this.scheduleName,
    termCode: termCode ?? this.termCode,
    termStartDate: clearTermStart
        ? null
        : (termStartDate ?? this.termStartDate),
    maxWeeks: maxWeeks ?? this.maxWeeks,
    nodesPerDay: nodesPerDay ?? this.nodesPerDay,
    periodHeight: periodHeight ?? this.periodHeight,
    cellRadius: cellRadius ?? this.cellRadius,
    showSaturday: showSaturday ?? this.showSaturday,
    showSunday: showSunday ?? this.showSunday,
    showNonCurrentWeek: showNonCurrentWeek ?? this.showNonCurrentWeek,
    showGridLines: showGridLines ?? this.showGridLines,
    weekStartsOnMonday: weekStartsOnMonday ?? this.weekStartsOnMonday,
    termStartFromJwxt: clearTermStart
        ? false
        : (termStartFromJwxt ?? this.termStartFromJwxt),
    showLocation: showLocation ?? this.showLocation,
    showTeacher: showTeacher ?? this.showTeacher,
    fontScale: fontScale ?? this.fontScale,
    cellOpacity: cellOpacity ?? this.cellOpacity,
    cellOpacityCustomized: cellOpacityCustomized ?? this.cellOpacityCustomized,
    paletteScheme: paletteScheme ?? this.paletteScheme,
    backgroundColor: clearBackgroundColor
        ? null
        : (backgroundColor ?? this.backgroundColor),
    showTomorrowOnHome: showTomorrowOnHome ?? this.showTomorrowOnHome,
    reminderEnabled: reminderEnabled ?? this.reminderEnabled,
    reminderLeadMinutes: reminderLeadMinutes ?? this.reminderLeadMinutes,
    nextDayReminderEnabled:
        nextDayReminderEnabled ?? this.nextDayReminderEnabled,
    nextDayReminderMinute: sanitizeNextDayMinute(
      nextDayReminderMinute ?? this.nextDayReminderMinute,
    ),
    nextDayWeatherMode: nextDayWeatherMode ?? this.nextDayWeatherMode,
    nextDayWeatherTemperature:
        nextDayWeatherTemperature ?? this.nextDayWeatherTemperature,
    showExams: showExams ?? this.showExams,
    showExamCampus: showExamCampus ?? this.showExamCampus,
    showExamBuilding: showExamBuilding ?? this.showExamBuilding,
    showExamBatch: showExamBatch ?? this.showExamBatch,
    showExamSeat: showExamSeat ?? this.showExamSeat,
    showExamCountdown: showExamCountdown ?? this.showExamCountdown,
    showExamWeek: showExamWeek ?? this.showExamWeek,
    examColor: examColor ?? this.examColor,
    cellTextColor: cellTextColor ?? this.cellTextColor,
    homeMaxItems: homeMaxItems ?? this.homeMaxItems,
    homeMaxExams: homeMaxExams ?? this.homeMaxExams,
    headerTextSize: headerTextSize ?? this.headerTextSize,
    showPeriodTimes: showPeriodTimes ?? this.showPeriodTimes,
    showWeather: showWeather ?? this.showWeather,
    weatherIconWeight: weatherIconWeight ?? this.weatherIconWeight,
    widgetShowTeacher: widgetShowTeacher ?? this.widgetShowTeacher,
    widgetShowLocation: widgetShowLocation ?? this.widgetShowLocation,
    widgetShowClassTime: widgetShowClassTime ?? this.widgetShowClassTime,
    widgetShowCount: widgetShowCount ?? this.widgetShowCount,
    widgetShowPeriod: widgetShowPeriod ?? this.widgetShowPeriod,
    widgetCourseCount: widgetCourseCount ?? this.widgetCourseCount,
    widgetWeekCellHeight: widgetWeekCellHeight ?? this.widgetWeekCellHeight,
    widgetWeekFontSize: widgetWeekFontSize ?? this.widgetWeekFontSize,
    widgetWeekOpacity: widgetWeekOpacity ?? this.widgetWeekOpacity,
    widgetWeekWidgetOpacity:
        widgetWeekWidgetOpacity ?? this.widgetWeekWidgetOpacity,
    widgetWeekCompactRows: widgetWeekCompactRows ?? this.widgetWeekCompactRows,
    widgetWeekShowWeekend: clearWidgetWeekShowWeekend
        ? null
        : widgetWeekShowWeekend ?? _widgetWeekShowWeekendOverride,
  );

  /// 用 [o] 的用户偏好（显示/外观/提醒/首页开关）覆盖本对象，学期字段不变。
  TimetableSettings withDisplayPrefsFrom(TimetableSettings o) => copyWith(
    periodHeight: o.periodHeight,
    cellRadius: o.cellRadius,
    showSaturday: o.showSaturday,
    showSunday: o.showSunday,
    showNonCurrentWeek: o.showNonCurrentWeek,
    showGridLines: o.showGridLines,
    weekStartsOnMonday: o.weekStartsOnMonday,
    showLocation: o.showLocation,
    showTeacher: o.showTeacher,
    fontScale: o.fontScale,
    cellOpacity: o.cellOpacity,
    cellOpacityCustomized: o.cellOpacityCustomized,
    paletteScheme: o.paletteScheme,
    backgroundColor: o.backgroundColor,
    clearBackgroundColor: o.backgroundColor == null,
    showTomorrowOnHome: o.showTomorrowOnHome,
    reminderEnabled: o.reminderEnabled,
    reminderLeadMinutes: o.reminderLeadMinutes,
    nextDayReminderEnabled: o.nextDayReminderEnabled,
    nextDayReminderMinute: o.nextDayReminderMinute,
    nextDayWeatherMode: o.nextDayWeatherMode,
    nextDayWeatherTemperature: o.nextDayWeatherTemperature,
    showExams: o.showExams,
    showExamCampus: o.showExamCampus,
    showExamBuilding: o.showExamBuilding,
    showExamBatch: o.showExamBatch,
    showExamSeat: o.showExamSeat,
    showExamCountdown: o.showExamCountdown,
    showExamWeek: o.showExamWeek,
    examColor: o.examColor,
    cellTextColor: o.cellTextColor,
    homeMaxItems: o.homeMaxItems,
    homeMaxExams: o.homeMaxExams,
    headerTextSize: o.headerTextSize,
    showPeriodTimes: o.showPeriodTimes,
    showWeather: o.showWeather,
    weatherIconWeight: o.weatherIconWeight,
    widgetShowTeacher: o.widgetShowTeacher,
    widgetShowLocation: o.widgetShowLocation,
    widgetShowClassTime: o.widgetShowClassTime,
    widgetShowCount: o.widgetShowCount,
    widgetShowPeriod: o.widgetShowPeriod,
    widgetCourseCount: o.widgetCourseCount,
    widgetWeekCellHeight: o.widgetWeekCellHeight,
    widgetWeekFontSize: o.widgetWeekFontSize,
    widgetWeekOpacity: o.widgetWeekOpacity,
    widgetWeekWidgetOpacity: o.widgetWeekWidgetOpacity,
    widgetWeekCompactRows: o.widgetWeekCompactRows,
    widgetWeekShowWeekend: o._widgetWeekShowWeekendOverride,
    clearWidgetWeekShowWeekend: o._widgetWeekShowWeekendOverride == null,
  );

  Map<String, dynamic> toJson() => {
    'scheduleName': scheduleName,
    'termCode': termCode,
    if (termStartDate != null) 'termStartDate': _dateKey(termStartDate!),
    'maxWeeks': maxWeeks,
    'nodesPerDay': nodesPerDay,
    'periodHeight': periodHeight,
    'cellRadius': cellRadius,
    'showSaturday': showSaturday,
    'showSunday': showSunday,
    'showNonCurrentWeek': showNonCurrentWeek,
    'showGridLines': showGridLines,
    'weekStartsOnMonday': weekStartsOnMonday,
    'termStartFromJwxt': termStartFromJwxt,
    'showLocation': showLocation,
    'showTeacher': showTeacher,
    'fontScale': fontScale.name,
    'cellOpacity': cellOpacity,
    if (cellOpacityCustomized) 'cellOpacityCustomized': true,
    'paletteScheme': paletteScheme,
    'backgroundColor': ?backgroundColor,
    'showTomorrowOnHome': showTomorrowOnHome,
    'reminderEnabled': reminderEnabled,
    'reminderLeadMinutes': reminderLeadMinutes,
    'nextDayReminderEnabled': nextDayReminderEnabled,
    'nextDayReminderMinute': nextDayReminderMinute,
    'nextDayWeatherMode': nextDayWeatherMode.name,
    'nextDayWeatherTemperature': nextDayWeatherTemperature,
    'showExams': showExams,
    'showExamCampus': showExamCampus,
    'showExamBuilding': showExamBuilding,
    'showExamBatch': showExamBatch,
    'showExamSeat': showExamSeat,
    'showExamCountdown': showExamCountdown,
    'showExamWeek': showExamWeek,
    'examColor': examColor,
    'cellTextColor': cellTextColor.name,
    'homeMaxItems': homeMaxItems,
    'homeMaxExams': homeMaxExams,
    'headerTextSize': headerTextSize,
    'showPeriodTimes': showPeriodTimes,
    'showWeather': showWeather,
    'weatherIconWeight': weatherIconWeight.name,
    'widgetShowTeacher': widgetShowTeacher,
    'widgetShowLocation': widgetShowLocation,
    'widgetShowClassTime': widgetShowClassTime,
    'widgetShowCount': widgetShowCount,
    'widgetShowPeriod': widgetShowPeriod,
    'widgetCourseCount': widgetCourseCount,
    'widgetWeekCellHeight': widgetWeekCellHeight,
    'widgetWeekFontSize': widgetWeekFontSize,
    'widgetWeekOpacity': widgetWeekOpacity,
    'widgetWeekWidgetOpacity': widgetWeekWidgetOpacity,
    'widgetWeekCompactRows': widgetWeekCompactRows,
    'widgetWeekShowWeekend': ?_widgetWeekShowWeekendOverride,
  };

  // ---- 宽松读取（只在内存纠正，不回写磁盘）----

  static bool _bool(Object? raw, bool fallback) => raw is bool ? raw : fallback;

  /// 不透明度：数字四舍五入取整后钳到 30–100；非数字/非有限值 → 100。
  static int sanitizeOpacity(Object? raw) {
    if (raw is! num || !raw.isFinite) return 100;
    return raw.round().clamp(30, 100);
  }

  /// 提前时间：只接受 5/10/15/30（整数值）；其他一律回落到默认 15。
  static int sanitizeLeadMinutes(Object? raw) {
    if (raw is num && raw.isFinite && raw == raw.roundToDouble()) {
      final v = raw.toInt();
      if (reminderLeadOptions.contains(v)) return v;
    }
    return 15;
  }

  /// 考试颜色：整数 ARGB 原样用（补满不透明）；其他 → 默认深红。
  static int parseExamColor(Object? raw) =>
      raw is int ? (raw | 0xFF000000) : kDefaultExamColor;

  /// 课表背景色：整数 ARGB 原样用（补满不透明）；缺失或无效 → null（跟随方案/默认）。
  static int? parseBackgroundColor(Object? raw) =>
      raw is int ? (raw | 0xFF000000) : null;

  /// 首页最多显示：1–99 整数；缺失 / 非整数 / 越界 → 默认 2（spec-next-1020 item 4）。
  static int sanitizeHomeMaxItems(Object? raw) {
    if (raw is! num || !raw.isFinite) return kDefaultHomeMaxItems;
    final v = raw.round();
    if (v < 1 || v > kMaxHomeMaxItems) return kDefaultHomeMaxItems;
    return v;
  }

  /// 首页考试最多显示：1–99 整数；缺失 / 非整数 / 越界 → 默认 2。
  static int sanitizeHomeMaxExams(Object? raw) => sanitizeHomeMaxItems(raw);

  /// 表头文字大小：数字钳到 10–14；非数字/非有限值 → 11。
  static double sanitizeHeaderTextSize(Object? raw) {
    if (raw is! num || !raw.isFinite) return kDefaultHeaderTextSize;
    return raw.toDouble().clamp(kHeaderTextSizeMin, kHeaderTextSizeMax);
  }

  /// 文字颜色：'auto'/'white'/'black'；缺失或其他 → 自动（旧文件无此键）。
  static CellTextColorMode parseCellTextColor(Object? raw) {
    for (final v in CellTextColorMode.values) {
      if (raw == v.name) return v;
    }
    return CellTextColorMode.auto;
  }

  /// 文字大小：'small'/'standard'/'large'；其他 → 标准。
  static CellFontScale parseFontScale(Object? raw) {
    for (final v in CellFontScale.values) {
      if (raw == v.name) return v;
    }
    return CellFontScale.standard;
  }

  /// 配色方案：内置 ID（'A'/'wakeup'/'minimal'/'cvd'）或自定义前缀 `'custom:<id>'`；
  /// 已移除的 'B'/'C' 及非法值一律回退默认 'A'。
  static String parsePaletteScheme(Object? raw) {
    if (raw is! String) return 'A';
    if (paletteSchemes.contains(raw)) return raw;
    if (raw.startsWith('custom:') && raw.length > 'custom:'.length) return raw;
    return 'A';
  }

  /// 读取时把格子高度钳到 52..90；非数字/非有限值 → 64。只影响读，不回写。
  static double _parsePeriodHeight(Object? raw) {
    final v = raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}');
    if (v == null || !v.isFinite) return 64;
    return v.clamp(52, 90).toDouble();
  }

  factory TimetableSettings.fromJson(
    Map<String, dynamic> json,
  ) => TimetableSettings(
    scheduleName: '${json['scheduleName'] ?? '我的课表'}',
    termCode: '${json['termCode'] ?? ''}',
    termStartDate: _parseDate(json['termStartDate']?.toString()),
    maxWeeks: _asInt(json['maxWeeks']) ?? 30,
    nodesPerDay: _asInt(json['nodesPerDay']) ?? 11,
    periodHeight: _parsePeriodHeight(json['periodHeight']),
    cellRadius: (json['cellRadius'] as num?)?.toDouble() ?? 4,
    showSaturday: json['showSaturday'] != false,
    showSunday: json['showSunday'] != false,
    showNonCurrentWeek: json['showNonCurrentWeek'] == true,
    showGridLines: json['showGridLines'] != false,
    weekStartsOnMonday: json['weekStartsOnMonday'] != false,
    termStartFromJwxt: json['termStartFromJwxt'] == true,
    showLocation: _bool(json['showLocation'], true),
    showTeacher: _bool(json['showTeacher'], false),
    fontScale: parseFontScale(json['fontScale']),
    cellOpacity: sanitizeOpacity(json['cellOpacity']),
    cellOpacityCustomized: json['cellOpacityCustomized'] is bool
        ? json['cellOpacityCustomized'] as bool
        : (json['cellOpacity'] is num &&
              (json['cellOpacity'] as num).isFinite &&
              json['cellOpacity'] != 100 &&
              sanitizeOpacity(json['cellOpacity']) != 100),
    paletteScheme: parsePaletteScheme(json['paletteScheme']),
    backgroundColor: parseBackgroundColor(json['backgroundColor']),
    showTomorrowOnHome: _bool(json['showTomorrowOnHome'], true),
    reminderEnabled: _bool(json['reminderEnabled'], false),
    reminderLeadMinutes: sanitizeLeadMinutes(json['reminderLeadMinutes']),
    nextDayReminderEnabled: _bool(json['nextDayReminderEnabled'], true),
    nextDayReminderMinute: sanitizeNextDayMinute(json['nextDayReminderMinute']),
    nextDayWeatherMode: parseNextDayWeatherMode(json['nextDayWeatherMode']),
    nextDayWeatherTemperature: _bool(json['nextDayWeatherTemperature'], false),
    showExams: _bool(json['showExams'], true),
    showExamCampus: _bool(json['showExamCampus'], true),
    showExamBuilding: _bool(json['showExamBuilding'], true),
    showExamBatch: _bool(json['showExamBatch'], true),
    showExamSeat: _bool(json['showExamSeat'], true),
    showExamCountdown: _bool(json['showExamCountdown'], true),
    showExamWeek: _bool(json['showExamWeek'], true),
    examColor: parseExamColor(json['examColor']),
    cellTextColor: parseCellTextColor(json['cellTextColor']),
    homeMaxItems: sanitizeHomeMaxItems(json['homeMaxItems']),
    homeMaxExams: sanitizeHomeMaxExams(json['homeMaxExams']),
    headerTextSize: sanitizeHeaderTextSize(json['headerTextSize']),
    showPeriodTimes: _bool(json['showPeriodTimes'], true),
    showWeather: _bool(json['showWeather'], true),
    weatherIconWeight: WeatherIconWeight.values.firstWhere(
      (weight) => weight.name == json['weatherIconWeight'],
      orElse: () => WeatherIconWeight.standard,
    ),
    widgetShowTeacher: _bool(json['widgetShowTeacher'], true),
    widgetShowLocation: _bool(json['widgetShowLocation'], true),
    widgetShowClassTime: _bool(
      json['widgetShowClassTime'],
      _bool(
        json['widgetShowEndTime'],
        _bool(json['widgetShowCountdown'], true),
      ),
    ),
    widgetShowCount: _bool(json['widgetShowCount'], true),
    widgetShowPeriod: _bool(json['widgetShowPeriod'], true),
    widgetCourseCount: sanitizeCourseCount(json['widgetCourseCount']),
    widgetWeekCellHeight: sanitizeWeekCellHeight(json['widgetWeekCellHeight']),
    widgetWeekFontSize: sanitizeWeekFontSize(json['widgetWeekFontSize']),
    widgetWeekOpacity: sanitizeOpacity(json['widgetWeekOpacity']),
    widgetWeekWidgetOpacity: sanitizeOpacity(json['widgetWeekWidgetOpacity']),
    widgetWeekCompactRows: _bool(json['widgetWeekCompactRows'], true),
    widgetWeekShowWeekend: switch (json['widgetWeekShowWeekend']) {
      final bool value => value,
      _ => null,
    },
  );
}

/// 格子文字大小三档（§13.3）：系数乘以系统字号，最小 10sp（UI 负责）。
/// 课程格 / 考试格文字颜色（item 14）。
enum CellTextColorMode { auto, white, black }

enum CellFontScale {
  small(0.9),
  standard(1.0),
  large(1.15);

  const CellFontScale(this.factor);
  final double factor;
}

/// 本地课表快照。
class TimetableSnapshot {
  const TimetableSnapshot({
    this.courses = const [],
    this.periods = const [],
    this.settings = const TimetableSettings(),
    this.syncedAt,
    this.lastError,
  });

  final List<Course> courses;
  final List<PeriodTime> periods;
  final TimetableSettings settings;
  final DateTime? syncedAt;
  final String? lastError;

  bool get isEmpty => courses.where((c) => !c.hidden).isEmpty;

  TimetableSnapshot copyWith({
    List<Course>? courses,
    List<PeriodTime>? periods,
    TimetableSettings? settings,
    DateTime? syncedAt,
    String? lastError,
    bool clearSyncedAt = false,
    bool clearError = false,
  }) => TimetableSnapshot(
    courses: courses ?? this.courses,
    periods: periods ?? this.periods,
    settings: settings ?? this.settings,
    syncedAt: clearSyncedAt ? null : (syncedAt ?? this.syncedAt),
    lastError: clearError ? null : (lastError ?? this.lastError),
  );

  Map<String, dynamic> toJson() => {
    'schemaVersion': 1,
    'courses': [for (final c in courses) c.toJson()],
    'periods': [for (final p in periods) p.toJson()],
    'settings': settings.toJson(),
    if (syncedAt != null) 'syncedAt': syncedAt!.toIso8601String(),
    if (lastError != null) 'lastError': lastError,
  };

  factory TimetableSnapshot.fromJson(Map<String, dynamic> json) =>
      TimetableSnapshot(
        courses: [
          for (final item in (json['courses'] as List? ?? const []))
            if (item is Map<String, dynamic>) Course.fromJson(item),
        ],
        periods: [
          for (final item in (json['periods'] as List? ?? const []))
            if (item is Map<String, dynamic>) PeriodTime.fromJson(item),
        ],
        settings: json['settings'] is Map<String, dynamic>
            ? TimetableSettings.fromJson(
                json['settings'] as Map<String, dynamic>,
              )
            : const TimetableSettings(),
        syncedAt: DateTime.tryParse('${json['syncedAt'] ?? ''}'),
        lastError: json['lastError']?.toString(),
      );
}

/// 网格上可渲染的一格（已按周过滤、合并冲突计数）。
class GridCell {
  const GridCell({
    required this.course,
    required this.slot,
    required this.conflictCount,
    required this.activeThisWeek,
    this.date,
    this.dateEdit,
    this.swappedFrom,
  });

  final Course course;
  final CourseSlot slot;
  final int conflictCount;
  final bool activeThisWeek;

  /// 这一格所在列的日期（[TimetableController.cellsForDay] 填；手工构造可为 null，
  /// 此时编辑 / 拖动只能按「所有周」处理）。
  final DateTime? date;

  /// 套用在这一格上的单日修改（第 1 条；格子右上角圆点、详情「已修改·恢复」）。
  final CourseDateEdit? dateEdit;

  /// 整天调课换过来的课：原本在这一天上课的日期（第 8 条）；否则 null。
  final DateTime? swappedFrom;
}

/// 首页「今日课表」一行。
enum TodayCourseStatus { upcoming, ongoing, done }

class TodayCourseItem {
  const TodayCourseItem({
    required this.course,
    required this.slot,
    required this.status,
    this.minutesUntilStart,
    this.progress,
  });

  final Course course;
  final CourseSlot slot;
  final TodayCourseStatus status;
  final int? minutesUntilStart;
  final double? progress;
}

/// 从教务 `cxxszhxqkb.rows` / `xswpkc.rows` 解析课程。
///
/// 字段映射（抓包确认）：
/// - KCM 课名 · KCH 课号 · **KXH 课序号（如 `[02]`，不在网格显示，不用 JXBID）**
/// - JXBID 教学班 ID（过长，仅去重指纹）
/// - SKZC 周次位串 · SKXQ 星期 · KSJC/JSJC 起止节次
/// - JASMC 教室（常为 **null** → 空串；UI 无地点时不显示 `@`）
/// - SKJS 教师 · XF 学分
/// - SFSYK 实验标记（`"1"` / `1` / `true` → [CourseSlot.isLab]）
/// - SKBJ 上课班级名单（过长，不进网格/详情主列表）
class TimetableParser {
  TimetableParser._();

  static ParseResult parseKbRows(
    List<dynamic> rows, {
    int maxWeeks = 30,
    int maxNode = 20,
  }) {
    final coursesByKey = <String, Course>{};
    final skips = <ParseSkip>[];
    final seenFingerprints = <String>{};

    for (final raw in rows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final name = _text(row, ['KCM', 'KCMC', 'XSKCM']);
      final code = _text(row, ['KCH', 'XSKCH']);
      if (name.isEmpty) {
        skips.add(const ParseSkip(reason: 'empty_name'));
        continue;
      }

      final dayRaw = _asInt(row['SKXQ']);
      final startRaw = _asInt(row['KSJC']);
      final endRaw = _asInt(row['JSJC']);
      // SKZC 可能为 null（未排课行）
      final weeksRaw = row['SKZC'] == null ? '' : row['SKZC'].toString();

      // SKZC：01 位串 → 网格课；null / 中文（如「2-17周」）→ 「其他课程」，不丢弃
      final weeksBit = _normalizeWeeks(weeksRaw, maxWeeks);
      final noScheduleBits = weeksBit == null; // null、空、或非 01 串

      final noFixed =
          noScheduleBits ||
          ((dayRaw == null || dayRaw == 0) &&
              (startRaw == null || startRaw == 0) &&
              (endRaw == null || endRaw == 0));

      var day = dayRaw ?? 0;
      var start = startRaw ?? 0;
      var end = endRaw ?? 0;
      var weeks = '';
      var fixed = false;
      // 中文周次描述留给 weeksLabel（下方还会拼 ZCMC）
      var skzcLabel = noScheduleBits && weeksRaw.isNotEmpty ? weeksRaw : '';

      if (!noFixed) {
        if (day < 1 || day > 7) {
          skips.add(ParseSkip(reason: 'bad_day', courseCode: code));
          continue;
        }
        if (start < 1 || start > maxNode) {
          skips.add(ParseSkip(reason: 'bad_node', courseCode: code));
          continue;
        }
        if (end < start) {
          skips.add(ParseSkip(reason: 'bad_node', courseCode: code));
          continue;
        }
        if (end > maxNode) {
          end = maxNode;
          fixed = true;
          skips.add(
            ParseSkip(reason: 'bad_node', courseCode: code, fixed: true),
          );
        }
        weeks = weeksBit.weeks;
        if (weeksBit.fixed) {
          fixed = true;
          skips.add(
            ParseSkip(reason: 'weeks_trimmed', courseCode: code, fixed: true),
          );
        }
      } else {
        // 「其他课程」：无网格定位
        day = 0;
        start = 0;
        end = 0;
        weeks = '';
      }

      // 课序号：KXH（如 "02"），保留原始字段。不用 JXBID（超长教学班 ID）。
      final classId = _text(row, ['KXH']);
      final jxbId = _text(row, ['JXBID', 'JXBH']); // 仅指纹去重
      final teacher = _text(row, ['SKJS', 'JSXM']);
      // JASMC 常为 JSON null → ''；皆空时回退 JXLDM_DISPLAY（楼名），再 JASMC_DISPLAY
      final location = () {
        final jas = _text(row, ['JASMC']);
        if (jas.isNotEmpty) return jas;
        return _text(row, ['JXLDM_DISPLAY', 'JASMC_DISPLAY']);
      }();
      final istk = _asInt(row['ISTK']) ?? 0;
      final isLab = _asFlag(row['SFSYK']);
      final weeksLabel = () {
        final zcmc = _text(row, ['ZCMC']);
        if (zcmc.isNotEmpty) return zcmc;
        return skzcLabel;
      }();
      final credit = _asDouble(row['XF']);
      // SKBJ 故意不读入模型（过长，不进网格/详情）
      final fingerprint =
          '$code|$classId|$jxbId|$day|$start|$end|$weeks|$teacher|$location|$isLab';
      if (!seenFingerprints.add(fingerprint)) {
        skips.add(ParseSkip(reason: 'duplicate', courseCode: code));
        continue;
      }

      // 网格课：同课号+课序号合并多时段。
      // 「其他课程」（无位串/中文周次）：独立成课，不并入网格课。
      final String key;
      if (noFixed) {
        key = 'other:${code.isNotEmpty ? code : name}|$classId|$jxbId';
      } else if (code.isNotEmpty) {
        key = classId.isNotEmpty ? '$code|$classId' : code;
      } else {
        key = 'name:$name';
      }
      final slot = CourseSlot(
        day: day,
        startNode: start,
        endNode: end,
        weeks: weeks,
        weeksLabel: weeksLabel,
        teacher: teacher,
        location: location,
        istk: istk,
        isLab: isLab,
      );
      final existing = coursesByKey[key];
      if (existing == null) {
        coursesByKey[key] = Course(
          id: key,
          name: name,
          code: code,
          buildingDisplay: _text(row, ['JXLDM_DISPLAY']),
          projectName: _text(row, ['KCXMMC']),
          classId: classId,
          credit: credit,
          source: CourseSource.jwxt,
          slots: [slot],
        );
      } else {
        coursesByKey[key] = existing.copyWith(
          classId: existing.classId.isEmpty ? classId : existing.classId,
          credit: existing.credit ?? credit,
          slots: [...existing.slots, slot],
        );
      }
      if (fixed) {
        // already recorded in skips
      }
    }

    return ParseResult(courses: coursesByKey.values.toList(), skips: skips);
  }

  /// 解析教务节次 `jc.rows` / `cxjcs.rows`。
  ///
  /// [onlyEnabled] 默认 true：跳过 `SFSY==0`（抓包第12节 SFSY=0，默认不展示）。
  static List<PeriodTime> parsePeriods(
    List<dynamic> rows, {
    bool onlyEnabled = true,
  }) {
    final list = <PeriodTime>[];
    for (final raw in rows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      if (onlyEnabled) {
        final sfsy = row['SFSY'];
        if (sfsy == 0 || sfsy == '0') continue;
      }
      final node = _asInt(row['DM'] ?? row['n'] ?? row['node']);
      if (node == null || node < 1) continue;
      final start = _hhmm(row['KSSJ'] ?? row['start']);
      final end = _hhmm(row['JSSJ'] ?? row['end']);
      if (start == null || end == null) continue;
      list.add(PeriodTime(node: node, start: start, end: end));
    }
    list.sort((a, b) => a.node.compareTo(b.node));
    return list;
  }

  /// 由 dqzc 行推算第 1 周周一（开学日）。
  ///
  /// `termStart = date(RQ) - (XQJ - 1) days - (ZC - 1) weeks`
  /// 样例：RQ=2026-10-11、XQJ=7（周日）、ZC=6 → 2026-08-31。
  static DateTime? computeTermStartDate({
    required DateTime refDate,
    required int weekday, // XQJ 1=周一 … 7=周日
    required int week, // ZC
  }) {
    if (weekday < 1 || weekday > 7 || week < 1) return null;
    final daysBack = (weekday - 1) + (week - 1) * 7;
    final d = DateTime(
      refDate.year,
      refDate.month,
      refDate.day,
    ).subtract(Duration(days: daysBack));
    return d;
  }

  /// 从课表行 SKZC 位串估总周数（取最长有效位串长度）。
  static int maxWeeksFromSkzc(List<dynamic> rows, {int fallback = 30}) {
    var maxLen = 0;
    for (final raw in rows) {
      if (raw is! Map) continue;
      final skzc = raw['SKZC'];
      if (skzc == null) continue;
      final s = skzc.toString();
      if (!RegExp(r'^[01]+$').hasMatch(s)) continue;
      if (s.length > maxLen) maxLen = s.length;
    }
    return maxLen > 0 ? maxLen : fallback;
  }

  /// 从周课表行的 KSJC/JSJC + KSSJ/JSSJ 推导作息（MVP，无需单独教历接口）。
  static List<PeriodTime> parsePeriodsFromKbRows(List<dynamic> rows) {
    final starts = <int, String>{};
    final ends = <int, String>{};
    for (final raw in rows) {
      if (raw is! Map) continue;
      final row = Map<String, dynamic>.from(raw);
      final ks = _asInt(row['KSJC']);
      final js = _asInt(row['JSJC']);
      final kssj = _hhmm(row['KSSJ']);
      final jssj = _hhmm(row['JSSJ']);
      if (ks != null && kssj != null) starts[ks] = kssj;
      if (js != null && jssj != null) ends[js] = jssj;
    }
    final nodes = {...starts.keys, ...ends.keys}.toList()..sort();
    return [
      for (final n in nodes)
        if (starts[n] != null && ends[n] != null)
          PeriodTime(node: n, start: starts[n]!, end: ends[n]!),
    ];
  }

  /// 应用 dqxnxq 学期代码（抓包仅有 DM/XNDM/XQQM，**无**开学日字段）。
  static TimetableSettings _applyTermMeta(
    TimetableSettings settings,
    Map<dynamic, dynamic> term,
  ) {
    final termRows = term['rows'] as List? ?? const [];
    Map<dynamic, dynamic>? row;
    if (termRows.isNotEmpty && termRows.first is Map) {
      row = termRows.first as Map;
    } else if (term['DM'] != null || term['XNXQDM'] != null) {
      row = term;
    }
    if (row == null) return settings;

    final code =
        (row['DM'] ?? row['XNXQDM'] ?? row['code'])?.toString().trim() ?? '';
    // 开学日由 dqzc 的 RQ/XQJ/ZC 推算，不在此读取。
    return settings.copyWith(termCode: code.isNotEmpty ? code : null);
  }

  /// 应用 dqzc 行：推算开学日（第1周周一）。
  static TimetableSettings _applyDqzcMeta(
    TimetableSettings settings,
    Map<dynamic, dynamic> dqzc,
  ) {
    final zcRows = dqzc['rows'] as List? ?? const [];
    if (zcRows.isEmpty || zcRows.first is! Map) return settings;
    final row = zcRows.first as Map;
    final zc = _asInt(row['ZC']);
    final xqj = _asInt(row['XQJ']);
    final rq = _parseDate(row['RQ']?.toString().split(' ').first);
    if (zc == null || xqj == null || rq == null) return settings;
    final start = computeTermStartDate(refDate: rq, weekday: xqj, week: zc);
    if (start == null) return settings;
    return settings.copyWith(termStartDate: start, termStartFromJwxt: true);
  }

  /// 应用 cxxljc 行：读取开学日期 XQKSRQ 与总周数 ZZC（用于往年/未来学期）。
  static TimetableSettings _applyCxxljcMeta(
    TimetableSettings settings,
    Map<dynamic, dynamic> cxxljc,
  ) {
    final rows = cxxljc['rows'] as List? ?? const [];
    if (rows.isEmpty || rows.first is! Map) return settings;
    final row = rows.first as Map;
    final start = _parseDate(row['XQKSRQ']?.toString().split(' ').first);
    final zzc = _asInt(row['ZZC']);
    return settings.copyWith(
      termStartDate: start ?? settings.termStartDate,
      termStartFromJwxt: start != null ? true : settings.termStartFromJwxt,
      maxWeeks: zzc != null && zzc > 0 ? zzc : settings.maxWeeks,
    );
  }

  /// 解析本地/debug JSON：既支持教务原始结构，也支持 [TimetableSnapshot]。
  static TimetableSnapshot parseImportJson(
    Map<String, dynamic> json, {
    TimetableSettings? baseSettings,
  }) {
    if (json.containsKey('courses') && json['courses'] is List) {
      return TimetableSnapshot.fromJson(json);
    }

    final datas = json['datas'];
    if (datas is Map<String, dynamic>) {
      final kb = datas['cxxszhxqkb'];
      final weekRows = kb is Map ? (kb['rows'] as List? ?? const []) : const [];
      // 未排课（抓包 xswpkc.do）
      final wp = datas['xswpkc'];
      final unschedRows = wp is Map
          ? (wp['rows'] as List? ?? const [])
          : const [];
      final mergedRows = [...weekRows, ...unschedRows];
      final parsed = parseKbRows(
        mergedRows,
        maxWeeks: (baseSettings ?? const TimetableSettings()).maxWeeks,
      );
      // 节次：优先 cxjcs/jc；否则从课表行 KSSJ/JSSJ 推导（MVP 不依赖单独教历）
      var periods = const <PeriodTime>[];
      final jcs = datas['cxjcs'] ?? datas['jc'];
      if (jcs is Map) {
        periods = parsePeriods(jcs['rows'] as List? ?? const []);
      }
      if (periods.isEmpty) {
        periods = parsePeriodsFromKbRows(weekRows);
      }
      var settings = baseSettings ?? const TimetableSettings();
      // 学期代码：dqxnxq（仅 DM/XNDM/XQQM，无开学日）
      final term = datas['dqxnxq'] ?? datas['dqxnxq'];
      if (term is Map) {
        settings = _applyTermMeta(settings, term);
      }
      // 开学日：由 dqzc RQ/XQJ/ZC 推算
      final dqzc = datas['dqzc'];
      if (dqzc is Map) {
        settings = _applyDqzcMeta(settings, dqzc);
      }
      // 往年/教历学期元数据：cxxljc XQKSRQ/ZZC（仅在未由 dqzc 拿到时补充开学日）
      final cxxljc = datas['cxxljc'];
      if (cxxljc is Map) {
        settings = _applyCxxljcMeta(settings, cxxljc);
      }
      // 总周：配置 maxWeeks 与最长 SKZC 位串取较大值（无单独教历）
      final fromSkzc = maxWeeksFromSkzc(weekRows, fallback: settings.maxWeeks);
      if (fromSkzc > settings.maxWeeks) {
        settings = settings.copyWith(maxWeeks: fromSkzc);
      }
      // 若刚抬高了 maxWeeks，用新长度重解析周次位串
      final reparsed =
          fromSkzc > (baseSettings ?? const TimetableSettings()).maxWeeks
          ? parseKbRows(mergedRows, maxWeeks: settings.maxWeeks)
          : parsed;
      return TimetableSnapshot(
        courses: reparsed.courses,
        periods: periods,
        settings: settings,
        syncedAt: DateTime.now(),
      );
    }

    // 配置草案：含 timetables.nodes
    if (json['timetables'] is List) {
      final tables = json['timetables'] as List;
      final periods = <PeriodTime>[];
      if (tables.isNotEmpty && tables.first is Map) {
        final nodes = (tables.first as Map)['nodes'] as List? ?? const [];
        for (final n in nodes) {
          if (n is! Map) continue;
          final node = _asInt(n['n']);
          final start = n['start']?.toString();
          final end = n['end']?.toString();
          if (node == null || start == null || end == null) continue;
          periods.add(PeriodTime(node: node, start: start, end: end));
        }
      }
      var settings = baseSettings ?? const TimetableSettings();
      final defaults = json['defaults'];
      if (defaults is Map) {
        settings = settings.copyWith(
          nodesPerDay: _asInt(defaults['nodesPerDay']) ?? settings.nodesPerDay,
          maxWeeks: _asInt(defaults['maxWeeks']) ?? settings.maxWeeks,
          showSaturday: defaults['showWeekend'] != false,
          showSunday: defaults['showWeekend'] != false,
          showNonCurrentWeek: defaults['showNonCurrentWeek'] == true,
        );
      }
      final terms = json['terms'];
      if (terms is List && terms.isNotEmpty && terms.first is Map) {
        final t = terms.first as Map;
        settings = settings.copyWith(
          termCode: t['code']?.toString() ?? settings.termCode,
          termStartDate:
              _parseDate(t['startDate']?.toString()) ?? settings.termStartDate,
          maxWeeks: _asInt(t['weeks']) ?? settings.maxWeeks,
        );
      }
      return TimetableSnapshot(periods: periods, settings: settings);
    }

    throw const FormatException('无法识别的课表 JSON 结构');
  }
}

class ParseResult {
  const ParseResult({required this.courses, required this.skips});
  final List<Course> courses;
  final List<ParseSkip> skips;
}

class ParseSkip {
  const ParseSkip({
    required this.reason,
    this.courseCode = '',
    this.fixed = false,
  });
  final String reason;
  final String courseCode;
  final bool fixed;
}

class _WeeksNorm {
  const _WeeksNorm(this.weeks, {this.fixed = false});
  final String weeks;
  final bool fixed;
}

/// 将 SKZC 规范到 [maxWeeks] 长度：过长截断、过短右侧补 0。
/// 非 `01` 位串（含中文「2-17周」、空）返回 null，由调用方归入「其他课程」。
_WeeksNorm? _normalizeWeeks(String raw, int maxWeeks) {
  if (raw.isEmpty) return null;
  if (!RegExp(r'^[01]+$').hasMatch(raw)) return null;
  if (maxWeeks < 1) maxWeeks = 30;
  if (raw.length > maxWeeks) {
    return _WeeksNorm(raw.substring(0, maxWeeks), fixed: true);
  }
  if (raw.length < maxWeeks) {
    return _WeeksNorm(raw.padRight(maxWeeks, '0'));
  }
  return _WeeksNorm(raw);
}

/// 课程色板大小（[Course.colorIndex] / A/B/C 方案取值 0..15）。
const int kCoursePaletteSize = 16;

/// 自动色板预设个数（[TimetableTheme.coursePresetColors]；id 优先、否则课名哈希取模）。
const int kCoursePresetCount = 12;

/// 课名归一化（仅用于配色哈希）：去首尾空白，半角括号转全角。
String normalizeCourseName(String name) =>
    name.trim().replaceAll('(', '（').replaceAll(')', '）');

/// FNV-1a 32 位（UTF-8）；不用 String.hashCode（跨版本/平台不稳）。
int _fnv1a32CourseName(String name) {
  var hash = 0x811c9dc5;
  for (final b in utf8.encode(normalizeCourseName(name))) {
    hash ^= b;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash;
}

/// 课名 → A/B/C / 旧 16 色号：FNV-1a 对 [kCoursePaletteSize] 取模。
///
/// 教务课与手动课同名同色。先经 [normalizeCourseName]。
int courseColorIndexForName(String name) =>
    _fnv1a32CourseName(name) % kCoursePaletteSize;

/// 课名 → 自动色板下标（0..11）：FNV-1a 对 [kCoursePresetCount] 取模。
///
/// 无 id 时的回退；有 [Course.id] 时请用 [coursePresetIndexForCourse]。
/// 用户自选色仍按课程 id 存在 userColors，见 [TimetableController.userColorOf]。
int coursePresetIndexForName(String name) =>
    _fnv1a32CourseName(name) % kCoursePresetCount;

/// 自动色板下标：优先非空 [Course.id]（稳定、改名不换色），否则 [colorName] / 课名。
int coursePresetIndexForCourse(Course course, {String? colorName}) {
  final id = course.id.trim();
  if (id.isNotEmpty) return _fnv1a32CourseName(id) % kCoursePresetCount;
  return coursePresetIndexForName(colorName ?? course.name);
}

int? _asColorIndex(Object? v) {
  final i = _asInt(v);
  return i != null && i >= 0 && i < 24 ? i : null;
}

String _text(Map<String, dynamic> row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString().trim();
    }
  }
  return '';
}

int? _asInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString().trim());
}

/// SFSYK / isLab 一类的布尔标记：`"1"` / `1` / `true` 为 true，其余（含
/// 缺省 / null / `"0"` / `0` / `false`）为 false。
bool _asFlag(Object? value) {
  if (value is bool) return value;
  if (value is num) return value == 1;
  final s = value?.toString().trim().toLowerCase();
  return s == '1' || s == 'true';
}

double? _asDouble(Object? value) {
  if (value == null) return null;
  if (value is double) return value;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().trim());
}

String? _hhmm(Object? value) {
  if (value == null) return null;
  final s = value.toString().trim();
  if (s.contains(':')) return s;
  if (RegExp(r'^\d{3,4}$').hasMatch(s)) {
    final padded = s.padLeft(4, '0');
    return '${padded.substring(0, 2)}:${padded.substring(2)}';
  }
  return null;
}

DateTime? _parseDate(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

String _dateKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// 内置学期配置：教务 dqzc 不可用且无可信缓存时的开学日（第 1 周周一）。
const Map<String, String> kBuiltinTermStartDates = {
  '2026-2027-1': '2026-08-31',
};

/// 开学日来源。
enum TermStartSource { jwxt, cache, builtin, none }

/// 开学日决议结果；[weekPending] 为 true 时周次未知（按第 1 周展示）。
class TermStartResolution {
  const TermStartResolution(this.start, this.source);
  final DateTime? start;
  final TermStartSource source;
  bool get weekPending => start == null;
}

/// 开学日优先级：本次 dqzc 推算 > 缓存（仅限 dqzc 来源）> 内置配置 > 待同步。
TermStartResolution resolveTermStart({
  required String termCode,
  DateTime? fromDqzc,
  TimetableSettings? cached,
  Map<String, String> builtin = kBuiltinTermStartDates,
}) {
  if (fromDqzc != null) {
    return TermStartResolution(_dayOnly(fromDqzc), TermStartSource.jwxt);
  }
  final c = cached;
  if (c != null &&
      c.termStartFromJwxt &&
      c.termStartDate != null &&
      (c.termCode.isEmpty || c.termCode == termCode)) {
    return TermStartResolution(
      _dayOnly(c.termStartDate!),
      TermStartSource.cache,
    );
  }
  final b = _parseDate(builtin[termCode]);
  if (b != null) return TermStartResolution(b, TermStartSource.builtin);
  return const TermStartResolution(null, TermStartSource.none);
}

/// 某日期所在周的周一（周日属于其前一个周一开始的那周）。
DateTime mondayOfWeek(DateTime d) {
  final date = _dayOnly(d);
  return date.subtract(Duration(days: date.weekday - DateTime.monday));
}

/// [today] 相对 [termStart] 的教学周次（未 clamp，可能 <1）。
int teachingWeekOf(DateTime termStart, DateTime today) {
  DateTime utc(DateTime d) => DateTime.utc(d.year, d.month, d.day);
  final days = utc(mondayOfWeek(today))
      .difference(utc(mondayOfWeek(termStart)))
      .inDays;
  return (days / 7).floor() + 1;
}

DateTime _dayOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// 体育课名兜底：只允许「体育」及其后的数字、括号或序号。
bool looksLikePeCourse(String name) =>
    RegExp(r'^体育[0-9０-９一二三四五六七八九十百零〇两Ⅰ-Ⅻⅰ-ⅻ①-⑳⑴-⒇()（）]*$')
        .hasMatch(name.trim());
