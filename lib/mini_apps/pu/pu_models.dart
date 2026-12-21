/// 当前账户的独立 PU 网页会话。
final class PuSession {
  const PuSession(this.token, this.schoolId);

  /// 仅接受官方页面已登录会话中的令牌与学校标识。
  static PuSession? fromWebFields(Object? data) {
    if (data is! Map) return null;
    final token = data['token'];
    final sid = data['sid']?.toString() ?? '';
    if (token is! String ||
        token.isEmpty ||
        token.contains(RegExp(r'[\s:]')) ||
        !RegExp(r'^[1-9]\d*$').hasMatch(sid)) {
      return null;
    }
    return PuSession(token, sid);
  }

  final String token;
  final String schoolId;

  /// 按网页协议组合当前登录会话的认证头。
  String get authorization => 'Bearer $token:$schoolId';
}

/// PU 全年总学时及平台核算的活动、实践分项。
class PuHours {
  PuHours.fromJson(Map<String, dynamic> data)
    : total = num.tryParse('${data['totalCredit']}'),
      activity = num.tryParse('${data['activityCredit']}'),
      practice = num.tryParse('${data['applyCredit']}');

  final num? total;
  final num? activity;
  final num? practice;

  Map<String, dynamic> toJson() => {
    'totalCredit': total,
    'activityCredit': activity,
    'applyCredit': practice,
  };
}

/// “我的活动”按报名审核结果和活动进度展示的分类。
enum PuActivityStatus {
  pending('报名待审核'),
  upcoming('未开始'),
  ongoing('进行中'),
  ended('已结束'),
  completed('已完结');

  const PuActivityStatus(this.label);
  final String label;
}

/// 本人活动列表中的展示信息。
class PuActivity {
  PuActivity.fromJson(Map<String, dynamic> json)
    : id = int.tryParse('${json['id']}'),
      name = json['name'] as String?,
      description = json['description']?.toString(),
      contact = json['contact']?.toString(),
      phone = json['contactPhone']?.toString(),
      category = categoryLabel(json['categoryName']),
      hours = num.tryParse('${json['credit']}'),
      joinStartTime = json['joinStartTime'] as String?,
      joinEndTime = json['joinEndTime'] as String?,
      address = json['address'] as String?,
      startTime = json['startTime'] as String?,
      endTime = json['endTime'] as String?;

  final int? id;
  final String? name;
  final String? description;
  final String? contact;
  final String? phone;
  final String? category;
  final num? hours;
  final String? joinStartTime;
  final String? joinEndTime;

  /// 仅展示学校的五类二课活动标签。
  static String? categoryLabel(Object? value) {
    final name = value is String ? value.trim() : null;
    return const {'思想引领', '创新创业', '文体艺术', '志愿服务', '教育管理'}.contains(name)
        ? name
        : null;
  }

  final String? address;
  final String? startTime;
  final String? endTime;

  /// 活动卡片省略重复的日期和秒数，详情仍展示原始时间。
  String get compactTimeRange {
    final start = startTime?.trim() ?? '';
    final end = endTime?.trim() ?? '';
    final a = _timestamp.firstMatch(start);
    final b = _timestamp.firstMatch(end);
    String label(String raw, RegExpMatch? match) =>
        match == null ? (raw.isEmpty ? '待定' : raw) : '${match[1]} ${match[2]}';
    if (a != null && b != null && a[1] == b[1]) {
      return '${a[1]} ${a[2]}–${b[2]}';
    }
    return '${label(start, a)} ～ ${label(end, b)}';
  }

  static final _timestamp = RegExp(
    r'^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2})(?::\d{2})?$',
  );

  /// 保存已完结活动的展示字段，重启后可跳过详情查询。
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'categoryName': category,
    'credit': hours,
    'joinStartTime': joinStartTime,
    'joinEndTime': joinEndTime,
    'address': address,
    'startTime': startTime,
    'endTime': endTime,
  };
}

/// PU 活动页的 total 表示总页数。
class PuActivityPage {
  const PuActivityPage(this.items, this.hasMore);

  factory PuActivityPage.fromJson(Map<String, dynamic> data, int page) {
    final rows = data['list'];
    final info = data['pageInfo'];
    if (rows == null && info is Map && info['count'].toString() == '0') {
      return const PuActivityPage([], false);
    }
    if (rows is! List) throw const FormatException('PU 活动列表格式异常');
    final items = <PuActivity>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('PU 活动记录格式异常');
      }
      items.add(PuActivity.fromJson(row));
    }
    final pages = info is Map ? int.tryParse('${info['total']}') : null;
    return PuActivityPage(items, items.isNotEmpty && page < (pages ?? page));
  }

  final List<PuActivity> items;
  final bool hasMore;
}

/// 实践学时分类及其下级明细。
class PuPractice {
  PuPractice.fromJson(Map row)
    : name = row['name']?.toString() ?? '实践记录',
      hours = num.tryParse('${row['credit']}'),
      auditTime = row['auditTime']?.toString(),
      ids = (row['ids'] as List? ?? const []).whereType<int>().toList(),
      children = [
        if (row['children'] case final List entries)
          for (final child in entries.whereType<Map>())
            PuPractice.fromJson(child),
      ];
  final String name;
  final num? hours;

  /// 实践明细的审核时间，保留接口提供的显示格式。
  final String? auditTime;
  final List<int> ids;
  final List<PuPractice> children;

  Map<String, dynamic> toJson() => {
    'name': name,
    'credit': hours,
    if (auditTime != null) 'auditTime': auditTime,
    'ids': ids,
    if (children.isNotEmpty)
      'children': [for (final child in children) child.toJson()],
  };
}

/// PU 接口中的校园当地时间，按 UTC+8 解释不带时区的活动日期。
DateTime puCampusTime([DateTime? now]) {
  final time = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
  return DateTime(
    time.year,
    time.month,
    time.day,
    time.hour,
    time.minute,
    time.second,
  );
}
