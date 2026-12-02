import 'package:flutter/foundation.dart';

import '../../core/logging/diagnostic_error.dart';
import 'timetable_schedule_event.dart';

/// 考试安排页专用展示元信息（仅随 `exam_meta.json` 存本机，不写入课表日程）。
/// 只存校区、楼栋、教室、座位号与清理后的考试批次名；不读不存学号（XH / XSBH）。
@immutable
class ExamDisplayMeta {
  const ExamDisplayMeta({
    this.campusName = '',
    this.buildingName = '',
    this.roomName = '',
    this.seatNumber = '',
    this.examBatchName = '',
  });

  final String campusName;
  final String buildingName;
  final String roomName;
  final String seatNumber;
  final String examBatchName;

  bool get isEmpty =>
      campusName.isEmpty &&
      buildingName.isEmpty &&
      roomName.isEmpty &&
      seatNumber.isEmpty &&
      examBatchName.isEmpty;

  Map<String, dynamic> toJson() => {
    if (campusName.isNotEmpty) 'campusName': campusName,
    if (buildingName.isNotEmpty) 'buildingName': buildingName,
    if (roomName.isNotEmpty) 'roomName': roomName,
    if (seatNumber.isNotEmpty) 'seatNumber': seatNumber,
    if (examBatchName.isNotEmpty) 'examBatchName': examBatchName,
  };

  static ExamDisplayMeta? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    String s(String key) =>
        raw[key] is String ? (raw[key] as String).trim() : '';
    final meta = ExamDisplayMeta(
      campusName: s('campusName'),
      buildingName: s('buildingName'),
      roomName: s('roomName'),
      seatNumber: s('seatNumber'),
      examBatchName: s('examBatchName'),
    );
    return meta.isEmpty ? null : meta;
  }

  @override
  bool operator ==(Object other) =>
      other is ExamDisplayMeta &&
      other.campusName == campusName &&
      other.buildingName == buildingName &&
      other.roomName == roomName &&
      other.seatNumber == seatNumber &&
      other.examBatchName == examBatchName;

  @override
  int get hashCode => Object.hash(
    campusName,
    buildingName,
    roomName,
    seatNumber,
    examBatchName,
  );
}

/// 教务「暂未安排考务」课程条目（来自 `cxyxkwapkwdkc.do`）。
@immutable
class UnscheduledExamCourse {
  const UnscheduledExamCourse({
    required this.courseCode,
    required this.courseName,
    this.teacher = '',
  });

  final String courseCode;
  final String courseName;
  final String teacher;

  Map<String, dynamic> toJson() => {
    'courseCode': courseCode,
    'courseName': courseName,
    if (teacher.isNotEmpty) 'teacher': teacher,
  };

  static UnscheduledExamCourse? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final code = raw['courseCode'] is String
        ? (raw['courseCode'] as String).trim()
        : '';
    final name = raw['courseName'] is String
        ? (raw['courseName'] as String).trim()
        : '';
    if (code.isEmpty || name.isEmpty) return null;
    final teacher = raw['teacher'] is String
        ? (raw['teacher'] as String).trim()
        : '';
    return UnscheduledExamCourse(
      courseCode: code,
      courseName: name,
      teacher: teacher,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UnscheduledExamCourse &&
      other.courseCode == courseCode &&
      other.courseName == courseName &&
      other.teacher == teacher;

  @override
  int get hashCode => Object.hash(courseCode, courseName, teacher);
}

/// 考试安排页轻量本地存储模型（按当前学期 [termCode] 作用域保存）。
@immutable
class ExamMetaData {
  const ExamMetaData({
    this.termCode = '',
    this.details = const {},
    this.unscheduledCourses = const [],
    this.markedDoneCourseCodes = const {},
  });

  final String termCode;
  final Map<String, ExamDisplayMeta> details;
  final List<UnscheduledExamCourse> unscheduledCourses;
  final Set<String> markedDoneCourseCodes;

  bool get isEmpty =>
      termCode.isEmpty &&
      details.isEmpty &&
      unscheduledCourses.isEmpty &&
      markedDoneCourseCodes.isEmpty;

  ExamMetaData copyWith({
    String? termCode,
    Map<String, ExamDisplayMeta>? details,
    List<UnscheduledExamCourse>? unscheduledCourses,
    Set<String>? markedDoneCourseCodes,
  }) => ExamMetaData(
    termCode: termCode ?? this.termCode,
    details: details ?? this.details,
    unscheduledCourses: unscheduledCourses ?? this.unscheduledCourses,
    markedDoneCourseCodes: markedDoneCourseCodes ?? this.markedDoneCourseCodes,
  );

  Map<String, dynamic> toJson() => {
    'termCode': termCode,
    'details': {
      for (final entry in details.entries)
        if (!entry.value.isEmpty) entry.key: entry.value.toJson(),
    },
    'unscheduledCourses': [for (final c in unscheduledCourses) c.toJson()],
    'markedDoneCourseCodes': [
      for (final code in markedDoneCourseCodes)
        if (code.trim().isNotEmpty) code.trim(),
    ],
  };

  static ExamMetaData fromJson(Map<String, dynamic> raw) {
    final termCode = raw['termCode'] is String
        ? (raw['termCode'] as String).trim()
        : '';
    final details = <String, ExamDisplayMeta>{};
    final rawDetails = raw['details'];
    if (rawDetails is Map) {
      for (final entry in rawDetails.entries) {
        if (entry.key is! String || (entry.key as String).trim().isEmpty) {
          continue;
        }
        final parsed = ExamDisplayMeta.tryFromJson(entry.value);
        if (parsed != null) details[(entry.key as String).trim()] = parsed;
      }
    }
    final unscheduled = <UnscheduledExamCourse>[];
    final seenCodes = <String>{};
    final rawUnscheduled = raw['unscheduledCourses'];
    if (rawUnscheduled is List) {
      for (final item in rawUnscheduled) {
        final parsed = UnscheduledExamCourse.tryFromJson(item);
        if (parsed != null && seenCodes.add(parsed.courseCode)) {
          unscheduled.add(parsed);
        }
      }
    }
    final markedDone = <String>{};
    final rawMarked = raw['markedDoneCourseCodes'];
    if (rawMarked is List) {
      for (final item in rawMarked) {
        if (item is String && item.trim().isNotEmpty) {
          markedDone.add(item.trim());
        }
      }
    }
    return ExamMetaData(
      termCode: termCode,
      details: Map.unmodifiable(details),
      unscheduledCourses: List.unmodifiable(unscheduled),
      markedDoneCourseCodes: Set.unmodifiable(markedDone),
    );
  }
}

/// 教务「我的考试安排」（studentWdksapApp / cxxsksap & cxyxkwapkwdkc）响应解析。
/// 纯函数，不做 IO、不打日志。
///
/// 已排考试只取 KCH / KCM / KSRQ / KSKSSJ / KSJSSJ / JASMC / JXLMC / XXXQMC /
/// ZWH / KSMC / SFAPSJ；学号（XH / XSBH）与内部 ID 一律不读、不入库。
class ExamParser {
  ExamParser._();

  /// 解析结果：[exams] 为可入库的考试（kind=exam、source=jwxt，按 examKey 去重，
  /// 先出现的保留）；[details] 按 examKey 保存校区/楼栋/教室/座位号/批次展示元信息；
  /// [skippedCourseCodes] 为因格式不对被丢弃的行的课程号（仅供脱敏日志）。
  /// 未排时间（SFAPSJ≠1 或时间为空）属于正常跳过，不计入。
  static ({
    List<ScheduleEvent> exams,
    Map<String, ExamDisplayMeta> details,
    List<String> skippedCourseCodes,
  })
  parse(Object? decoded, {String? expectedTermCode}) {
    if (decoded is! Map) {
      throw const ExamResponseError(
        '教务考试接口未返回 JSON',
        code: 'response_invalid_json',
      );
    }
    if ('${decoded['code'] ?? ''}' != '0') {
      throw const ExamResponseError('教务考试接口返回错误', code: 'service_rejected');
    }
    final datas = decoded['datas'];
    final section = datas is Map ? datas['cxxsksap'] : null;
    final rows = section is Map ? section['rows'] : null;
    if (rows is! List) {
      throw const ExamResponseError(
        '教务考试接口缺少 rows',
        code: 'response_rows_missing',
      );
    }
    return parseRows(rows, expectedTermCode: expectedTermCode);
  }

  /// 逐行解析；坏行只丢这一行。若传入 [expectedTermCode]，跳过明确标有其他 `XNXQDM` 的跨学期考试。
  static ({
    List<ScheduleEvent> exams,
    Map<String, ExamDisplayMeta> details,
    List<String> skippedCourseCodes,
  })
  parseRows(List<Object?> rows, {String? expectedTermCode}) {
    final exams = <ScheduleEvent>[];
    final details = <String, ExamDisplayMeta>{};
    final skipped = <String>[];
    final seen = <String>{};
    final targetTerm = expectedTermCode?.trim() ?? '';
    for (final row in rows) {
      if (row is! Map) {
        skipped.add('');
        continue;
      }
      if (targetTerm.isNotEmpty) {
        final rowTerm = _str(row['XNXQDM']);
        if (rowTerm.isNotEmpty && rowTerm != targetTerm) continue;
      }
      final ExamRowResult r;
      try {
        r = parseRow(row);
      } catch (_) {
        skipped.add(_str(row['KCH']));
        continue;
      }
      switch (r) {
        case ExamRowOk(:final exam, :final meta):
          final key = exam.jwxtKey!;
          if (seen.add(key)) {
            exams.add(exam);
            if (!meta.isEmpty) details[key] = meta;
          }
        case ExamRowUnscheduled():
          break;
        case ExamRowMalformed(:final courseCode):
          skipped.add(courseCode);
      }
    }
    return (exams: exams, details: details, skippedCourseCodes: skipped);
  }

  /// 单行映射。
  static ExamRowResult parseRow(Map<Object?, Object?> row) {
    final kch = _str(row['KCH']);
    final ksrq = _str(row['KSRQ']);
    final kssj = _str(row['KSKSSJ']);
    final jssj = _str(row['KSJSSJ']);
    // 还没排时间：正常跳过。
    if (_str(row['SFAPSJ']) != '1' ||
        ksrq.isEmpty ||
        kssj.isEmpty ||
        jssj.isEmpty) {
      return const ExamRowUnscheduled();
    }
    // 缺课程号：examKey 拼不出来，无法和覆盖记录对应。
    if (kch.isEmpty) return const ExamRowMalformed('');
    final date = parseExamDate(ksrq);
    final start = _parseTime(kssj);
    final end = _parseTime(jssj);
    if (date == null ||
        start == null ||
        end == null ||
        end.compareTo(start) < 0) {
      return ExamRowMalformed(kch);
    }
    final title = _str(row['KCM']);
    final room = _str(row['JASMC']);
    final building = _str(row['JXLMC']);
    final exam = ScheduleEvent(
      id: examEventId(kch, date, start),
      kind: ScheduleKind.exam,
      source: ScheduleSource.jwxt,
      title: title.isEmpty ? kch : title,
      date: date,
      start: start,
      end: end,
      location: room.isNotEmpty ? room : building,
      // 实测教务 BZ 为系统自动生成的无意义文案（如「考试申请审核通过生成」），
      // 不再同步到 ScheduleEvent.note，保留本地 note 供用户自行填写。
      note: '',
      courseCode: kch,
    );
    final meta = ExamDisplayMeta(
      campusName: _str(row['XXXQMC']),
      buildingName: building,
      roomName: room,
      seatNumber: _str(row['ZWH']),
      examBatchName: cleanBatchName(_str(row['KSMC'])),
    );
    return ExamRowOk(exam, meta: meta);
  }

  /// 解析「暂未安排考务」课程接口（`cxyxkwapkwdkc.do`）响应；
  /// 只取 KCH / KCM / ZJJSXM，按 KCH 去重，不读不存学号（XH / XSBH）。
  static List<UnscheduledExamCourse> parseUnscheduled(Object? decoded) {
    if (decoded is! Map) {
      throw const ExamResponseError(
        '未排考务接口未返回 JSON',
        code: 'response_invalid_json',
      );
    }
    if ('${decoded['code'] ?? ''}' != '0') {
      throw const ExamResponseError('未排考务接口返回错误', code: 'service_rejected');
    }
    final datas = decoded['datas'];
    final section = datas is Map ? datas['cxyxkwapkwdkc'] : null;
    final rows = section is Map ? section['rows'] : null;
    if (rows is! List) {
      throw const ExamResponseError(
        '未排考务接口缺少 rows',
        code: 'response_rows_missing',
      );
    }
    return parseUnscheduledRows(rows);
  }

  /// 逐行解析未排考务课程；缺课程号或课程名的行跳过，按 KCH 去重保留首次出现。
  static List<UnscheduledExamCourse> parseUnscheduledRows(List<Object?> rows) {
    final result = <UnscheduledExamCourse>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Map) continue;
      final code = _str(row['KCH']);
      final name = _str(row['KCM']);
      if (code.isEmpty || name.isEmpty) continue;
      if (!seen.add(code)) continue;
      result.add(
        UnscheduledExamCourse(
          courseCode: code,
          courseName: name,
          teacher: _str(row['ZJJSXM']),
        ),
      );
    }
    return result;
  }

  /// 清理教务考试批次名 `KSMC`：去掉前置 `(本)2026-2027-1学期 `、`（本）2026-2027-1学期 `
  /// 或 `2026-2027-1学期 ` 等冗余学期前缀。
  static String cleanBatchName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed
        .replaceFirst(_batchPrefixWithTag, '')
        .replaceFirst(_batchPrefixPlain, '')
        .trim();
  }

  static final _batchPrefixWithTag = RegExp(
    r'^[（(][^）)]+[）)]\s*\d{4}-\d{4}-\d+学期\s*',
  );
  static final _batchPrefixPlain = RegExp(r'^\d{4}-\d{4}-\d+学期\s*');

  /// 本地 id 由 examKey 决定：同一场考试再次拉到 id 不变（EX14），教务改了日期 /
  /// 开始时间则是新 id（EX15）。
  static String examEventId(
    String courseCode,
    DateTime date,
    TimeOfDayMinutes start,
  ) => 'jwxt-exam:${ScheduleEvent.examKeyOf(courseCode, date, start)}';

  /// 去掉教务自动生成的审核说明，保留其他考试提醒。
  /// [removeLegacySeat] 仅用于原始教务缓存，移除旧版拼在首行的座位号。
  static String cleanRemark(String note, {bool removeLegacySeat = false}) {
    final lines = note.split(RegExp(r'\r\n?|\n'));
    final kept = <String>[];
    var removed = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.startsWith('考试审核通过生成') ||
          line.startsWith('考试申请审核通过生成') ||
          (removeLegacySeat && i == 0 && _legacySeatLine.hasMatch(line))) {
        removed = true;
      } else {
        kept.add(lines[i]);
      }
    }
    return removed ? kept.join('\n').trim() : note;
  }

  /// 清理原始教务考试中的旧版备注；必须在叠加用户编辑前调用。
  /// 手动日程和用户覆盖备注不经过此处理。
  static ScheduleEvent cleanImportedExam(ScheduleEvent event) {
    if (!event.isFromJwxt || !event.isExam) return event;
    final note = cleanRemark(event.note, removeLegacySeat: true);
    return note == event.note ? event : event.copyWith(note: note);
  }

  static final _legacySeatLine = RegExp(r'^座位号 \S+$');

  static final _dateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final _timeRe = RegExp(r'^(\d{2}):(\d{2})$');

  /// 只认 `yyyy-MM-dd`（含合法性校验，如 2027-02-30 → null）。
  static DateTime? parseExamDate(String raw) {
    final m = _dateRe.firstMatch(raw);
    if (m == null) return null;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final date = DateTime(y, mo, d);
    if (date.year != y || date.month != mo || date.day != d) return null;
    return date;
  }

  /// 只认 `HH:mm`。
  static TimeOfDayMinutes? _parseTime(String raw) {
    if (!_timeRe.hasMatch(raw)) return null;
    return TimeOfDayMinutes.tryParse(raw);
  }

  static String _str(Object? v) => v == null ? '' : '$v'.trim();
}

/// 单行解析结果。
sealed class ExamRowResult {
  const ExamRowResult();
}

class ExamRowOk extends ExamRowResult {
  const ExamRowOk(this.exam, {this.meta = const ExamDisplayMeta()});
  final ScheduleEvent exam;
  final ExamDisplayMeta meta;
}

/// 未排时间（SFAPSJ≠1 或日期/时间为空）。
class ExamRowUnscheduled extends ExamRowResult {
  const ExamRowUnscheduled();
}

/// 格式不对或缺课程号。
class ExamRowMalformed extends ExamRowResult {
  const ExamRowMalformed(this.courseCode);
  final String courseCode;
}

/// 考试接口响应不可用（code≠0、非 JSON、结构不对）：整批视为失败，已有考试不动。
class ExamResponseError implements Exception, DiagnosticError {
  const ExamResponseError(this.message, {this.code = 'exam_response_invalid'});
  final String message;
  final String code;
  @override
  Object? get cause => null;
  @override
  StackTrace? get causeStackTrace => null;
  @override
  Map<String, Object?> get diagnosticContext => {
    'endpoint': 'timetable.exams',
    'service': 'jwxt',
    'stage': 'response.validate',
    'reason_code': code,
  };
  @override
  String toString() => message;
}
