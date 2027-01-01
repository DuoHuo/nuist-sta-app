/// 格式化监测学分：整数省略小数点，否则最多保留两位并去掉尾零。
String formatMonitorCredits(double value) {
  final fixed = value.toStringAsFixed(2);
  if (fixed.endsWith('.00')) return fixed.substring(0, fixed.length - 3);
  if (fixed.endsWith('0')) return fixed.substring(0, fixed.length - 1);
  return fixed;
}

double _toDouble(Object? raw) {
  if (raw is num) return raw.toDouble();
  return double.tryParse('${raw ?? ''}'.trim()) ?? 0;
}

double? _toNullableDouble(Object? raw) {
  if (raw == null) return null;
  if (raw is num) return raw.toDouble();
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  return double.tryParse(text);
}

String _toText(Object? raw) => (raw ?? '').toString().trim();

String? _toNullableText(Object? raw) {
  final text = _toText(raw);
  return text.isEmpty ? null : text;
}

/// 培养方案条目（来自 `queryXsjbxx.do` 的 `faArr`）。
class MonitorProgram {
  const MonitorProgram({
    required this.code,
    required this.name,
    this.studyTypeCode = '',
    this.studyTypeLabel = '',
    this.statusLabel = '',
  });

  final String code;
  final String name;
  final String studyTypeCode;
  final String studyTypeLabel;
  final String statusLabel;

  bool get isMajor => studyTypeCode == '01' || studyTypeLabel == '主修';

  factory MonitorProgram.fromRow(Map<String, dynamic> row) {
    final code = _toText(row['PYFADM'] ?? row['value']);
    final name = _toText(row['PYFAMC'] ?? row['label']);
    return MonitorProgram(
      code: code,
      name: name.isEmpty ? '未命名培养方案' : name,
      studyTypeCode: _toText(row['XDLXDM']),
      studyTypeLabel: _toText(row['XDLXDM_DISPLAY']),
      statusLabel: _toText(row['XJZTDM_DISPLAY']),
    );
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    'studyTypeCode': studyTypeCode,
    'studyTypeLabel': studyTypeLabel,
    'statusLabel': statusLabel,
  };

  factory MonitorProgram.fromJson(Map<String, dynamic> json) => MonitorProgram(
    code: _toText(json['code']),
    name: _toText(json['name']),
    studyTypeCode: _toText(json['studyTypeCode']),
    studyTypeLabel: _toText(json['studyTypeLabel']),
    statusLabel: _toText(json['statusLabel']),
  );
}

/// 课程修读状态枚举，未知状态保留原始展示文案。
enum MonitorCourseStatus { passed, selected, unstudied, other }

/// 方案模块下的课程条目（来自 `fanbx` 节点的 `data` 列表）。
class MonitorCourse {
  const MonitorCourse({
    required this.code,
    required this.name,
    required this.credit,
    required this.statusCode,
    required this.statusLabel,
    required this.passed,
    this.score,
    this.levelGrade,
    this.courseCategoryLabel,
    this.courseNatureLabel,
    this.department,
    this.examTypeLabel,
    this.obtainTypeLabel,
    this.plannedTerm,
    this.selectedTerm,
    this.scoreTerm,
    this.replacedCourseCode,
    this.replacedCourseName,
    this.replacedCourseCredit,
  });

  final String code;
  final String name;
  final double credit;
  final String statusCode;
  final String statusLabel;
  final bool passed;
  final String? score;
  final String? levelGrade;
  final String? courseCategoryLabel;
  final String? courseNatureLabel;
  final String? department;
  final String? examTypeLabel;
  final String? obtainTypeLabel;
  final String? plannedTerm;
  final String? selectedTerm;
  final String? scoreTerm;
  final String? replacedCourseCode;
  final String? replacedCourseName;
  final double? replacedCourseCredit;

  MonitorCourseStatus get status => switch (statusCode) {
    '01' => MonitorCourseStatus.passed,
    '03' => MonitorCourseStatus.selected,
    '04' => MonitorCourseStatus.unstudied,
    _ => passed ? MonitorCourseStatus.passed : MonitorCourseStatus.other,
  };

  /// 优先显示等级成绩（非空且数字成绩为空），否则显示数字成绩。
  String? get displayScore {
    if (score != null && score!.isNotEmpty) {
      final parsed = double.tryParse(score!);
      if (parsed != null) return formatMonitorCredits(parsed);
      return score;
    }
    if (levelGrade != null && levelGrade!.isNotEmpty) return levelGrade;
    return null;
  }

  /// 展示最相关学期：成绩学期 > 选课学期 > 计划学期。
  String? get displayTerm => scoreTerm ?? selectedTerm ?? plannedTerm;

  bool get hasReplacement =>
      (replacedCourseName != null && replacedCourseName!.isNotEmpty) ||
      (replacedCourseCode != null && replacedCourseCode!.isNotEmpty);

  bool get isCreditRecognized =>
      obtainTypeLabel != null && obtainTypeLabel!.isNotEmpty;

  String get statusText {
    if (statusLabel.isNotEmpty) return statusLabel;
    return switch (status) {
      MonitorCourseStatus.passed => '通过',
      MonitorCourseStatus.selected => '已选课',
      MonitorCourseStatus.unstudied => '未修读',
      MonitorCourseStatus.other => passed ? '通过' : '未通过',
    };
  }

  factory MonitorCourse.fromRow(Map<String, dynamic> row) {
    final sfjg = _toText(row['SFJG']);
    final statusCode = _toText(row['ZT']);
    return MonitorCourse(
      code: _toText(row['KCH']),
      name: _toText(row['KCM']),
      credit: _toDouble(row['XF']),
      statusCode: statusCode,
      statusLabel: _toText(row['ZT_DISPLAY']),
      passed: sfjg == '1' || statusCode == '01',
      score: _toNullableText(row['CJ']),
      levelGrade: _toNullableText(row['DJCJ_DISPLAY'] ?? row['DJCJ']),
      courseCategoryLabel: _toNullableText(row['KCLBDM_DISPLAY']),
      courseNatureLabel: _toNullableText(row['KCXZDM_DISPLAY']),
      department: _toNullableText(row['KKDWDM_DISPLAY']),
      examTypeLabel: _toNullableText(row['KSLXDM_DISPLAY']),
      obtainTypeLabel: _toNullableText(row['HQFS_DISPLAY']),
      plannedTerm: _toNullableText(row['JHXNXQDM']),
      selectedTerm: _toNullableText(row['XKXNXQDM']),
      scoreTerm: _toNullableText(row['CJXNXQDM']),
      replacedCourseCode: _toNullableText(row['TDKCH']),
      replacedCourseName: _toNullableText(row['TDKCM']),
      replacedCourseCredit: _toNullableDouble(row['TDKCXF']),
    );
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'name': name,
    'credit': credit,
    'statusCode': statusCode,
    'statusLabel': statusLabel,
    'passed': passed,
    'score': score,
    'levelGrade': levelGrade,
    'courseCategoryLabel': courseCategoryLabel,
    'courseNatureLabel': courseNatureLabel,
    'department': department,
    'examTypeLabel': examTypeLabel,
    'obtainTypeLabel': obtainTypeLabel,
    'plannedTerm': plannedTerm,
    'selectedTerm': selectedTerm,
    'scoreTerm': scoreTerm,
    'replacedCourseCode': replacedCourseCode,
    'replacedCourseName': replacedCourseName,
    'replacedCourseCredit': replacedCourseCredit,
  };

  factory MonitorCourse.fromJson(Map<String, dynamic> json) => MonitorCourse(
    code: _toText(json['code']),
    name: _toText(json['name']),
    credit: _toDouble(json['credit']),
    statusCode: _toText(json['statusCode']),
    statusLabel: _toText(json['statusLabel']),
    passed: json['passed'] == true,
    score: _toNullableText(json['score']),
    levelGrade: _toNullableText(json['levelGrade']),
    courseCategoryLabel: _toNullableText(json['courseCategoryLabel']),
    courseNatureLabel: _toNullableText(json['courseNatureLabel']),
    department: _toNullableText(json['department']),
    examTypeLabel: _toNullableText(json['examTypeLabel']),
    obtainTypeLabel: _toNullableText(json['obtainTypeLabel']),
    plannedTerm: _toNullableText(json['plannedTerm']),
    selectedTerm: _toNullableText(json['selectedTerm']),
    scoreTerm: _toNullableText(json['scoreTerm']),
    replacedCourseCode: _toNullableText(json['replacedCourseCode']),
    replacedCourseName: _toNullableText(json['replacedCourseName']),
    replacedCourseCredit: _toNullableDouble(json['replacedCourseCredit']),
  );
}

/// 培养方案树节点（可递归嵌套，最多常见 4 层）。
class MonitorModuleNode {
  const MonitorModuleNode({
    required this.id,
    required this.name,
    this.categoryCode = '',
    this.categoryName = '',
    required this.creditsRequired,
    required this.creditsTaken,
    required this.creditsEarned,
    required this.creditsSelection,
    this.creditsJudgement = 0,
    this.courses = const [],
    this.children = const [],
  });

  final String id;
  final String name;
  final String categoryCode;
  final String categoryName;
  final double creditsRequired;

  /// 计入该模块要求的已修学分（与教务页面模块标题口径一致）。
  final double creditsTaken;

  /// 该模块下实际获得的全部学分（可能高于 [creditsRequired]）。
  final double creditsEarned;

  /// 已选课（修读中）学分。
  final double creditsSelection;

  final double creditsJudgement;
  final List<MonitorCourse> courses;
  final List<MonitorModuleNode> children;

  bool get isMet => creditsRequired <= 0 || creditsTaken >= creditsRequired;

  double get shortage {
    final diff = creditsRequired - creditsTaken;
    return diff > 0 ? diff : 0;
  }

  bool get hasChildren => children.isNotEmpty;
  bool get hasCourses => courses.isNotEmpty;

  int get totalCourseCount =>
      courses.length +
      children.fold<int>(0, (sum, child) => sum + child.totalCourseCount);

  factory MonitorModuleNode.fromRaw(Map<String, dynamic> raw) {
    final rawData = raw['data'];
    final courses = rawData is List
        ? rawData
              .whereType<Map>()
              .map(
                (item) =>
                    MonitorCourse.fromRow(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <MonitorCourse>[];
    final rawChildren = raw['children'];
    final children = rawChildren is List
        ? rawChildren
              .whereType<Map>()
              .map(
                (item) =>
                    MonitorModuleNode.fromRaw(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <MonitorModuleNode>[];
    return MonitorModuleNode(
      id: _toText(raw['id'] ?? raw['courseGroupId']),
      name: _toText(raw['name']).isEmpty
          ? _toText(raw['courseCategoryName'])
          : _toText(raw['name']),
      categoryCode: _toText(raw['courseCategory']),
      categoryName: _toText(raw['courseCategoryName']),
      creditsRequired: _toDouble(raw['creditsRequired']),
      creditsTaken: _toDouble(raw['creditsTaken']),
      creditsEarned: _toDouble(raw['creditsEarned']),
      creditsSelection: _toDouble(raw['creditsSelection']),
      creditsJudgement: _toDouble(raw['creditsCourseGroupJudgement']),
      courses: courses,
      children: children,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'categoryCode': categoryCode,
    'categoryName': categoryName,
    'creditsRequired': creditsRequired,
    'creditsTaken': creditsTaken,
    'creditsEarned': creditsEarned,
    'creditsSelection': creditsSelection,
    'creditsJudgement': creditsJudgement,
    'courses': courses.map((e) => e.toJson()).toList(growable: false),
    'children': children.map((e) => e.toJson()).toList(growable: false),
  };

  factory MonitorModuleNode.fromJson(
    Map<String, dynamic> json,
  ) => MonitorModuleNode(
    id: _toText(json['id']),
    name: _toText(json['name']),
    categoryCode: _toText(json['categoryCode']),
    categoryName: _toText(json['categoryName']),
    creditsRequired: _toDouble(json['creditsRequired']),
    creditsTaken: _toDouble(json['creditsTaken']),
    creditsEarned: _toDouble(json['creditsEarned']),
    creditsSelection: _toDouble(json['creditsSelection']),
    creditsJudgement: _toDouble(json['creditsJudgement']),
    courses: (json['courses'] is List ? json['courses'] as List : const [])
        .whereType<Map>()
        .map((item) => MonitorCourse.fromJson(Map<String, dynamic>.from(item)))
        .toList(growable: false),
    children: (json['children'] is List ? json['children'] as List : const [])
        .whereType<Map>()
        .map(
          (item) => MonitorModuleNode.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList(growable: false),
  );
}

/// 分学期学分与绩点汇总（来自 `cxxsxqxf.do`）。
class MonitorTermCredit {
  const MonitorTermCredit({
    required this.termCode,
    required this.termLabel,
    this.gpa,
    this.cumulativeGpa,
    required this.takenCredits,
    required this.earnedCredits,
    required this.failedCredits,
    required this.ungradedCredits,
    this.majorScore,
  });

  final String termCode;
  final String termLabel;
  final double? gpa;
  final double? cumulativeGpa;
  final double takenCredits;
  final double earnedCredits;
  final double failedCredits;
  final double ungradedCredits;
  final double? majorScore;

  /// 实际不及格学分。
  ///
  /// 教务 `cxxsxqxf.do` 返回的 `BJGXF` 会把未录成绩学分 `WLCJXF` 一并计入
  /// （如 `YXXF=14.25, YHXF=0.25, WLCJXF=14, BJGXF=14`），此时两者之和超过
  /// 缺口 `YXXF - YHXF`，需扣除 `WLCJXF` 后再展示；若服务端分开统计则原样返回。
  double get actualFailedCredits {
    if (failedCredits <= 0) return 0;
    final missing = takenCredits - earnedCredits;
    if (ungradedCredits > 0 &&
        failedCredits + ungradedCredits > missing + 1e-6) {
      final adjusted = failedCredits - ungradedCredits;
      return adjusted > 0 ? adjusted : 0;
    }
    return failedCredits;
  }

  factory MonitorTermCredit.fromRow(Map<String, dynamic> row) {
    final code = _toText(row['XNXQDM']);
    final label = _toText(row['XNXQDM_DISPLAY']);
    return MonitorTermCredit(
      termCode: code,
      termLabel: label.isEmpty ? code : label,
      gpa: _toNullableDouble(row['XQGPA']),
      cumulativeGpa: _toNullableDouble(row['LJGPA']),
      takenCredits: _toDouble(row['YXXF']),
      earnedCredits: _toDouble(row['YHXF']),
      failedCredits: _toDouble(row['BJGXF']),
      ungradedCredits: _toDouble(row['WLCJXF']),
      majorScore: _toNullableDouble(row['ZYJF']),
    );
  }

  Map<String, dynamic> toJson() => {
    'termCode': termCode,
    'termLabel': termLabel,
    'gpa': gpa,
    'cumulativeGpa': cumulativeGpa,
    'takenCredits': takenCredits,
    'earnedCredits': earnedCredits,
    'failedCredits': failedCredits,
    'ungradedCredits': ungradedCredits,
    'majorScore': majorScore,
  };

  factory MonitorTermCredit.fromJson(Map<String, dynamic> json) =>
      MonitorTermCredit(
        termCode: _toText(json['termCode']),
        termLabel: _toText(json['termLabel']),
        gpa: _toNullableDouble(json['gpa']),
        cumulativeGpa: _toNullableDouble(json['cumulativeGpa']),
        takenCredits: _toDouble(json['takenCredits']),
        earnedCredits: _toDouble(json['earnedCredits']),
        failedCredits: _toDouble(json['failedCredits']),
        ungradedCredits: _toDouble(json['ungradedCredits']),
        majorScore: _toNullableDouble(json['majorScore']),
      );
}

/// 个人学业监测完整报告。不持久化姓名与学号等个人身份字段。
class AcademicMonitorReport {
  const AcademicMonitorReport({
    required this.programCode,
    required this.programName,
    this.expectedGraduationDate,
    this.checkType = '04',
    required this.requiredCredits,
    required this.programCompletedCredits,
    required this.programTakenCredits,
    required this.outOfProgramCredits,
    required this.selectedCredits,
    this.calculatedTime,
    required this.root,
    this.termCredits = const [],
    this.programs = const [],
    required this.fetchedAt,
  });

  final String programCode;
  final String programName;
  final String? expectedGraduationDate;
  final String checkType;

  /// 总要求学分（`fanbx.creditsRequired`）。
  final double requiredCredits;

  /// 已修方案内课程总学分（`educationalProgramCompletedCredits`）。
  final double programCompletedCredits;

  /// 计入各模块要求的已修学分之和（`fanbx.creditsTaken`）。
  final double programTakenCredits;

  /// 方案外学分（`outEducationalProgramCompletedCredits`）。
  final double outOfProgramCredits;

  /// 已选课学分（`fanbx.creditsSelection`）。
  final double selectedCredits;

  /// 教务服务端最新计算时间（`calculatedTime`）。
  final String? calculatedTime;

  /// 培养方案根节点（其 `children` 为一级课程模块）。
  final MonitorModuleNode root;

  /// 分学期学分与绩点汇总。
  final List<MonitorTermCredit> termCredits;

  /// 当前学生可选的培养方案列表。
  final List<MonitorProgram> programs;

  /// 本地拉取时间，用于判断是否需要跨天自动刷新。
  final DateTime fetchedAt;

  /// 总学分（方案内 + 方案外）。
  double get totalCompletedCredits =>
      programCompletedCredits + outOfProgramCredits;

  /// 主进度比例（`0..1`），基于已修方案内课程学分 / 要求学分。
  double get progress {
    if (requiredCredits <= 0) return 0;
    final ratio = programCompletedCredits / requiredCredits;
    if (ratio < 0) return 0;
    if (ratio > 1) return 1;
    return ratio;
  }

  /// 一级模块中已达标的数量。
  int get metModuleCount =>
      root.children.where((module) => module.isMet).length;

  /// 一级模块总数。
  int get totalModuleCount => root.children.length;

  /// 尚需完成的方案内总学分差额。
  double get remainingCredits {
    final diff = requiredCredits - programTakenCredits;
    return diff > 0 ? diff : 0;
  }

  factory AcademicMonitorReport.fromApi({
    required MonitorProgram program,
    required List<MonitorProgram> programs,
    required String? expectedGraduationDate,
    required Map<String, dynamic> xyzhbx,
    required List<MonitorTermCredit> termCredits,
    DateTime? fetchedAt,
  }) {
    final rawRoot = xyzhbx['fanbx'];
    if (rawRoot is! Map) {
      throw const FormatException('缺少 fanbx 方案树节点');
    }
    final root = MonitorModuleNode.fromRaw(Map<String, dynamic>.from(rawRoot));
    final sortedTerms = [...termCredits]
      ..sort((a, b) => b.termCode.compareTo(a.termCode));
    return AcademicMonitorReport(
      programCode: program.code,
      programName: program.name.isEmpty ? root.name : program.name,
      expectedGraduationDate: _toNullableText(expectedGraduationDate),
      checkType: _toText(xyzhbx['checkType']).isEmpty
          ? '04'
          : _toText(xyzhbx['checkType']),
      requiredCredits: root.creditsRequired,
      programCompletedCredits: _toDouble(
        xyzhbx['educationalProgramCompletedCredits'] ?? root.creditsEarned,
      ),
      programTakenCredits: root.creditsTaken,
      outOfProgramCredits: _toDouble(
        xyzhbx['outEducationalProgramCompletedCredits'],
      ),
      selectedCredits: root.creditsSelection,
      calculatedTime: _toNullableText(xyzhbx['calculatedTime']),
      root: root,
      termCredits: List.unmodifiable(sortedTerms),
      programs: List.unmodifiable(programs),
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
    'programCode': programCode,
    'programName': programName,
    'expectedGraduationDate': expectedGraduationDate,
    'checkType': checkType,
    'requiredCredits': requiredCredits,
    'programCompletedCredits': programCompletedCredits,
    'programTakenCredits': programTakenCredits,
    'outOfProgramCredits': outOfProgramCredits,
    'selectedCredits': selectedCredits,
    'calculatedTime': calculatedTime,
    'root': root.toJson(),
    'termCredits': termCredits.map((e) => e.toJson()).toList(growable: false),
    'programs': programs.map((e) => e.toJson()).toList(growable: false),
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  factory AcademicMonitorReport.fromJson(Map<String, dynamic> json) {
    final rawRoot = json['root'];
    if (rawRoot is! Map) {
      throw const FormatException('缓存缺少 root 节点');
    }
    return AcademicMonitorReport(
      programCode: _toText(json['programCode']),
      programName: _toText(json['programName']),
      expectedGraduationDate: _toNullableText(json['expectedGraduationDate']),
      checkType: _toText(json['checkType']).isEmpty
          ? '04'
          : _toText(json['checkType']),
      requiredCredits: _toDouble(json['requiredCredits']),
      programCompletedCredits: _toDouble(json['programCompletedCredits']),
      programTakenCredits: _toDouble(json['programTakenCredits']),
      outOfProgramCredits: _toDouble(json['outOfProgramCredits']),
      selectedCredits: _toDouble(json['selectedCredits']),
      calculatedTime: _toNullableText(json['calculatedTime']),
      root: MonitorModuleNode.fromJson(Map<String, dynamic>.from(rawRoot)),
      termCredits:
          (json['termCredits'] is List ? json['termCredits'] as List : const [])
              .whereType<Map>()
              .map(
                (item) =>
                    MonitorTermCredit.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false),
      programs: (json['programs'] is List ? json['programs'] as List : const [])
          .whereType<Map>()
          .map(
            (item) => MonitorProgram.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(growable: false),
      fetchedAt:
          DateTime.tryParse(_toText(json['fetchedAt'])) ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}
