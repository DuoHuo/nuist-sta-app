import 'pu_models.dart';

/// 使用当前用户已认证的 PU 会话查询个人指标和活动。
class PuApi {
  const PuApi(this._get, this._post);

  final Future<Map<String, dynamic>> Function(Uri uri) _get;

  final Future<Map<String, dynamic>> Function(Uri uri, Map<String, int> body)
  _post;

  Future<Map<String, dynamic>> _data(String path, Map<String, int> body) async {
    final response = await _post(Uri.https('apis.pocketuni.net', path), body);
    return _unwrap(response);
  }

  Map<String, dynamic> _unwrap(Map<String, dynamic> response) {
    if (response['code'] == null) throw const FormatException('PU 响应缺少状态码');
    if (response['code'].toString() != '0') {
      throw StateError('PU 查询失败（${response['code']}）');
    }
    final data = response['data'];
    if (data is! Map<String, dynamic>) throw const FormatException('PU 响应缺少数据');
    return data;
  }

  /// 查询当前账号的个人中心。
  Future<PuSummary> summary() async =>
      PuSummary.fromJson(await _data('/apis/user/pc-info', {}));

  /// 网页端全类型、全年份汇总的 PU 总学时。
  Future<PuHours> totalHours() async {
    final uri = Uri.https('apis.pocketuni.net', '/apis/credit/index', {
      'puType': '0',
      'year': '0',
    });
    return PuHours.fromJson(_unwrap(await _get(uri)));
  }

  /// 补全活动列表里缺少的报名截止时间、类别和学时。
  Future<PuActivity> activityDetail(int id) async {
    final detail = await _data('/apis/activity/info', {'id': id});
    final base = detail['baseInfo'];
    if (base is! Map<String, dynamic>) {
      throw const FormatException('PU 活动详情缺少基本信息');
    }
    return PuActivity.fromJson({...base, 'id': id});
  }

  /// 按网页默认顺序读取活动大厅。
  Future<PuActivityPage> catalog(int page) async {
    if (page < 1) throw RangeError.value(page, 'page');
    final data = await _data('/apis/activity/list', {
      'sort': 0,
      'page': page,
      'limit': 10,
    });
    return PuActivityPage.fromJson(data, page);
  }

  /// 网页 myList 的 type 表示报名审核状态。翻完所有页再返回，避免部分同步。
  Future<List<PuActivity>> _registrations(int type) async {
    final activities = <int, PuActivity>{};
    for (var page = 1; ; page++) {
      final data = await _data('/apis/activity/myList', {
        'type': type,
        'page': page,
        'limit': 8,
      });
      final batch = PuActivityPage.fromJson(data, page);
      final before = activities.length;
      for (final row in batch.items) {
        final id = row.id;
        if (id == null) throw const FormatException('PU 报名记录缺少活动编号');
        activities[id] = row;
      }
      if (!batch.hasMore) return activities.values.toList();
      if (activities.length == before) throw const FormatException('PU 活动分页重复');
    }
  }

  /// 只展开审核通过的活动，使用详情中的完结标记、状态和起止时间。
  Future<Map<PuActivityStatus, List<PuActivity>>> myActivities({
    DateTime? now,
  }) async {
    final groups = {
      for (final status in PuActivityStatus.values) status: <PuActivity>[],
    };
    groups[PuActivityStatus.pending] = await _registrations(1);
    final approved = await _registrations(2);
    final time = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
    final campusNow = DateTime(
      time.year,
      time.month,
      time.day,
      time.hour,
      time.minute,
      time.second,
    );
    for (final row in approved) {
      final detail = await _data('/apis/activity/info', {'id': row.id!});
      final base = detail['baseInfo'];
      if (base is! Map<String, dynamic>) {
        throw const FormatException('PU 活动详情缺少基本信息');
      }
      final activity = PuActivity.fromJson({...base, 'id': row.id});
      final flags = detail['userStatus'];
      if (flags is Map &&
          (flags['hasJoin'] == false || '${flags['hasJoin']}' == '0')) {
        continue;
      }
      final finish = flags is Map ? flags['hasFinish'] : null;
      final label = base['statusName'];
      if (label == '已取消' || label == '已撤销') continue;
      final PuActivityStatus status;
      if (label == '已完结' || finish == 1 || finish == true || finish == '1') {
        status = PuActivityStatus.completed;
      } else if (label == '已结束') {
        status = PuActivityStatus.ended;
      } else if (label == '进行中') {
        status = PuActivityStatus.ongoing;
      } else if (label == '未开始') {
        status = PuActivityStatus.upcoming;
      } else {
        final start = DateTime.tryParse(activity.startTime ?? '');
        final end = DateTime.tryParse(activity.endTime ?? '');
        if (start == null || end == null || !end.isAfter(start)) {
          throw const FormatException('PU 活动缺少起止时间');
        }
        status = campusNow.isBefore(start)
            ? PuActivityStatus.upcoming
            : campusNow.isBefore(end)
            ? PuActivityStatus.ongoing
            : PuActivityStatus.ended;
      }
      groups[status]!.add(activity);
    }
    return groups;
  }
}
