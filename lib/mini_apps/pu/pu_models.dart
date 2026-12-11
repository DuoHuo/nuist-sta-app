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

/// PU 个人中心展示的三个指标。未返回与实际为零需要分别展示。
class PuSummary {
  const PuSummary({this.hours, this.integrity, this.coins});

  factory PuSummary.fromJson(Map<String, dynamic> data) => PuSummary(
    hours: _metric(data['credit']),
    integrity: _metric(data['cx']),
    coins: _metric(data['puAmount']),
  );

  final String? hours;
  final String? integrity;
  final String? coins;

  static String? _metric(Object? value) {
    if (value is! String && value is! num) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }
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
      ids = (row['ids'] as List? ?? const []).whereType<int>().toList(),
      children = [
        if (row['children'] case final List entries)
          for (final child in entries.whereType<Map>())
            PuPractice.fromJson(child),
      ];
  final String name;
  final num? hours;
  final List<int> ids;
  final List<PuPractice> children;
}
