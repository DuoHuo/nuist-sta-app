/// 门户资料中可识别的体测性别选项。
enum StudentGender { male, female }

/// 跨小程序使用的学期、学年及性别信息，不公开姓名、学号或门户凭据。
class StudentAcademicInfo {
  const StudentAcademicInfo({
    this.portalBound = false,
    this.identityMatches = false,
    this.undergraduate = false,
    this.academicYear,
    this.currentTerm,
    this.enrollmentYear,
    this.gender,
    this.fetchedAt,
    this.fromCache = false,
    this.loading = false,
    this.error,
  });

  /// 已确认当前安全存储中存在门户绑定。
  final bool portalBound;

  /// 学生信息的账号与当前绑定账号一致，且符合本科生学号格式。
  final bool identityMatches;

  /// 门户用户类别明确包含「本科生」层级。
  final bool undergraduate;

  /// 门户校历给出的学年起始年份。
  final int? academicYear;

  /// 校历确认的当前学期代码，例如「2026-2027-1」。
  final String? currentTerm;

  /// 由现有学号规则取得的入学年。
  final int? enrollmentYear;

  /// 当前绑定账号的门户性别。无有效记录时为 null。
  final StudentGender? gender;

  /// 信息原始获取时间。
  final DateTime? fetchedAt;

  /// 信息是否来自本机缓存，而非本次运行中的成功刷新。
  final bool fromCache;

  /// 学生信息或绑定身份仍在确认中。
  final bool loading;

  /// 可直接展示的降级提示；不包含账号或原始接口正文。
  final String? error;

  /// 用门户学年与入学年计算年级；缺少可靠身份或年份时不推测。
  int? get grade {
    final academic = academicYear;
    final enrollment = enrollmentYear;
    if (!portalBound ||
        !identityMatches ||
        !undergraduate ||
        academic == null ||
        enrollment == null ||
        academic < 1990 ||
        academic > 2100 ||
        enrollment < 1990 ||
        enrollment > 2100) {
      return null;
    }
    final result = academic - enrollment + 1;
    return result > 0 ? result : null;
  }
}

/// 学生信息模块实现的本地学年来源，调用方只依赖 core 接口。
abstract interface class StudentAcademicSource {
  /// 仅读已有本地缓存并核对当前绑定，不启动模块或发起门户请求。
  Future<StudentAcademicInfo> readLocal();
}

/// 可在用户打开需要个人资料的页面时补齐缓存。
abstract interface class StudentAcademicProfileSource
    implements StudentAcademicSource {
  /// 通过学生信息模块刷新资料，并核对返回结果属于当前绑定账号。
  Future<StudentAcademicInfo> refreshProfile();
}

/// 由应用启动时登记的本地学年来源；未登记时由调用方提供离线默认行为。
abstract final class StudentAcademics {
  static StudentAcademicSource? source;
}
