/// Formats a credit value without rounding.
String formatCreditValue(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  final truncated = (value * 100 + 1e-9).truncateToDouble() / 100;
  return truncated.toStringAsFixed(2);
}

/// 教务 EMAP「学生成绩」查询结果。
///
/// 教务不同年份的字段名偶尔会有细微差别，所以模型在 [fromRow] 里兼容
/// 常见的 *_DISPLAY / 原始字段。展示层只依赖这里整理后的字段，不直接碰
/// 教务返回的 Map。
class ScoreRecord {
  const ScoreRecord({
    required this.term,
    required this.courseName,
    required this.courseCode,
    required this.score,
    required this.credit,
    required this.gradePoint,
    required this.passStatus,
    required this.examType,
    required this.usualScore,
    required this.finalScore,
    required this.retakeType,
  });

  final String term;
  final String courseName;
  final String courseCode;
  final String score;
  final String credit;
  final String gradePoint;
  final String passStatus;
  final String examType;
  final String usualScore;
  final String finalScore;
  final String retakeType;

  String get displayCourseName => courseName.isEmpty ? '未命名课程' : courseName;

  String get creditText {
    final value = double.tryParse(credit);
    return value == null ? credit : formatCreditValue(value);
  }

  double? get numericScore {
    final value = double.tryParse(score.replaceAll('分', '').trim());
    if (value != null) return value;
    return switch (score.trim()) {
      '优秀' || '优' => 95,
      '良好' || '良' => 85,
      '中等' || '中' => 75,
      '及格' || '合格' || '通过' => 60,
      '不及格' || '不合格' || '不通过' => 0,
      _ => null,
    };
  }

  bool get passed {
    final status = passStatus.trim();
    if (status.contains('不及格') ||
        status.contains('不合格') ||
        status.contains('不通过') ||
        status == '否') {
      return false;
    }
    if (status.contains('及格') ||
        status.contains('合格') ||
        status.contains('通过') ||
        status == '是') {
      return true;
    }
    final value = numericScore;
    return value != null && value >= 60;
  }

  bool get failed {
    final status = passStatus.trim();
    if (status.contains('不及格') ||
        status.contains('不合格') ||
        status.contains('不通过')) {
      return true;
    }
    final value = numericScore;
    return value != null && value < 60;
  }

  factory ScoreRecord.fromRow(Map<String, dynamic> row) {
    String text(List<String> keys) {
      for (final key in keys) {
        final value = row[key];
        if (value != null && value.toString().trim().isNotEmpty) {
          return value.toString().trim();
        }
      }
      return '';
    }

    return ScoreRecord(
      term: text(['XNXQDM_DISPLAY', 'XNXQDM', 'XNXQ']),
      courseName: text(['XSKCM', 'KCM', 'KCMC', 'KCM_DISPLAY']),
      courseCode: text(['XSKCH', 'KCH', 'KCH_DISPLAY']),
      score: text(['ZCJ_DISPLAY', 'ZCJ', 'ZCJMC']),
      credit: text(['XF_DISPLAY', 'XF']),
      gradePoint: text(['XFJD_DISPLAY', 'XFJD', 'JDF']),
      passStatus: text(['SFJG_DISPLAY', 'SFJG', 'SFJGMC']),
      examType: text(['KSLXDM_DISPLAY', 'KSXZDM_DISPLAY', 'KSLX', 'KSXZ']),
      usualScore: text(['PSCJ_DISPLAY', 'PSCJ']),
      finalScore: text(['QMCJ_DISPLAY', 'QMCJ']),
      retakeType: text(['CXCKDM_DISPLAY', 'CXCKDM']),
    );
  }

  factory ScoreRecord.fromJson(Map<String, dynamic> json) => ScoreRecord(
    term: '${json['term'] ?? ''}',
    courseName: '${json['courseName'] ?? ''}',
    courseCode: '${json['courseCode'] ?? ''}',
    score: '${json['score'] ?? ''}',
    credit: '${json['credit'] ?? ''}',
    gradePoint: '${json['gradePoint'] ?? ''}',
    passStatus: '${json['passStatus'] ?? ''}',
    examType: '${json['examType'] ?? ''}',
    usualScore: '${json['usualScore'] ?? ''}',
    finalScore: '${json['finalScore'] ?? ''}',
    retakeType: '${json['retakeType'] ?? ''}',
  );

  Map<String, dynamic> toJson() => {
    'term': term,
    'courseName': courseName,
    'courseCode': courseCode,
    'score': score,
    'credit': credit,
    'gradePoint': gradePoint,
    'passStatus': passStatus,
    'examType': examType,
    'usualScore': usualScore,
    'finalScore': finalScore,
    'retakeType': retakeType,
  };
}

/// 一个体测批次及该批次的总分记录，空分数表示教务尚未给出总分。
class FitnessScoreBatch {
  const FitnessScoreBatch({required this.title, required this.totals});

  static final _cohortAndAttempt = RegExp(
    r'(\d{4}|\d{2})\s*级[^\n]*?第\s*([\d〇零一二三四五六七八九十两百]+)\s*次',
  );

  final String title;
  final List<String?> totals;

  /// 提取入学届别与测试次数，完整原始名称仍用于区分批次。
  String get displayTitle {
    final match = _cohortAndAttempt.firstMatch(title);
    if (match == null) return title;
    return '${match[1]}级第${match[2]}次体测';
  }

  /// 体测总分以 60 分为及格线，未公布或无效总分没有及格状态。
  static bool? passed(String? total) {
    final number = double.tryParse(
      total?.replaceFirst(RegExp(r'分\s*$'), '') ?? '',
    );
    return number == null || !number.isFinite || number < 0
        ? null
        : number >= 60;
  }

  /// 按教务返回的批次名称归组，保留批次和成绩首次出现的顺序。
  static List<FitnessScoreBatch> fromRows(Iterable<Map<String, dynamic>> rows) {
    final grouped = <String, List<String?>>{};
    for (final row in rows) {
      final name = row['PC'];
      final batch = name is String ? name.trim() : '';
      final total = switch (row['ZCJ']) {
        final num value => value.toString(),
        final String value => value.trim(),
        _ => '',
      };
      if (batch.isEmpty && total.isEmpty) continue;
      final title = batch.isEmpty ? '未命名体测' : batch;
      (grouped[title] ??= []).add(total.isEmpty ? null : total);
    }
    return List.unmodifiable([
      for (final entry in grouped.entries)
        FitnessScoreBatch(
          title: entry.key,
          totals: List.unmodifiable(entry.value),
        ),
    ]);
  }
}

class ScoreTermSummary {
  const ScoreTermSummary({
    required this.term,
    required this.total,
    required this.passed,
    required this.failed,
    required this.credits,
    required this.averageScore,
  });

  final String term;
  final int total;
  final int passed;
  final int failed;
  final double credits;
  final double? averageScore;

  String get creditsText => formatCreditValue(credits);
}

class ScoreReport {
  const ScoreReport({required this.records, required this.fetchedAt});

  final List<ScoreRecord> records;
  final DateTime fetchedAt;

  List<String> get terms {
    final result = <String>{
      for (final record in records)
        if (record.term.isNotEmpty) record.term,
    }.toList();
    result.sort(_compareTerms);
    return result;
  }

  String? get latestTerm => terms.isEmpty ? null : terms.first;

  List<ScoreRecord> recordsFor(String? term) {
    if (term == null || term.isEmpty) return records;
    return records.where((record) => record.term == term).toList();
  }

  ScoreTermSummary summaryFor(String? term) =>
      _summarize(term ?? '', recordsFor(term));

  /// 用校历的学期代码匹配教务成绩，兼容缓存里的学期显示名称。
  ScoreTermSummary summaryForAcademicTerm(String term) {
    final code = _academicTermCode(term);
    return _summarize(term, [
      for (final record in records)
        if (record.term == term ||
            (code != null && _academicTermCode(record.term) == code))
          record,
    ]);
  }

  static final _academicTermLabel = RegExp(
    r'^(\d{4})\s*[-–—－]\s*(\d{4})(?:\s*[-–—－]\s*(\d+)\s*(?:学期)?|\s*学年\s*第([一二三\d]+)\s*学期)$',
  );

  static String? _academicTermCode(String term) {
    final match = _academicTermLabel.firstMatch(term.trim());
    if (match == null) return null;
    final semester = switch (match[3] ?? match[4]) {
      '一' => 1,
      '二' => 2,
      '三' => 3,
      final String number => int.tryParse(number),
      null => null,
    };
    return semester == null ? null : '${match[1]}-${match[2]}-$semester';
  }

  static ScoreTermSummary _summarize(String term, List<ScoreRecord> selected) {
    final numeric = <double>[];
    var credits = 0.0;
    for (final record in selected) {
      final score = record.numericScore;
      if (score != null) numeric.add(score);
      final credit = double.tryParse(record.credit);
      if (credit != null) credits += credit;
    }
    return ScoreTermSummary(
      term: term,
      total: selected.length,
      passed: selected.where((record) => record.passed).length,
      failed: selected.where((record) => record.failed).length,
      credits: credits,
      averageScore: numeric.isEmpty
          ? null
          : numeric.reduce((a, b) => a + b) / numeric.length,
    );
  }

  factory ScoreReport.fromJson(Map<String, dynamic> json) {
    final rows = json['records'];
    final fetchedAt = DateTime.tryParse('${json['fetchedAt'] ?? ''}');
    return ScoreReport(
      records: rows is List
          ? [
              for (final row in rows)
                if (row is Map<String, dynamic>) ScoreRecord.fromJson(row),
            ]
          : const [],
      fetchedAt: fetchedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
    'records': [for (final record in records) record.toJson()],
    'fetchedAt': fetchedAt.toIso8601String(),
  };

  static int _compareTerms(String a, String b) {
    final aParts = RegExp(r'^(\d{4})-(\d{4})-(\d+)$').firstMatch(a);
    final bParts = RegExp(r'^(\d{4})-(\d{4})-(\d+)$').firstMatch(b);
    if (aParts != null && bParts != null) {
      for (var i = 1; i <= 3; i++) {
        final diff = int.parse(bParts.group(i)!) - int.parse(aParts.group(i)!);
        if (diff != 0) return diff;
      }
    }
    return b.compareTo(a);
  }
}
