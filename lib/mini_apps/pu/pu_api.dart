import 'pu_models.dart';

/// 使用当前用户已认证的 PU 会话查询个人指标和活动。
class PuApi {
  const PuApi(this._get, this._post);

  final Future<Map<String, dynamic>> Function(Uri uri) _get;

  final Future<Map<String, dynamic>> Function(
    Uri uri,
    Map<String, dynamic> body,
  )
  _post;

  Future<Map<String, dynamic>> _data(
    String path,
    Map<String, dynamic> body,
  ) async {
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

  /// 按学时账本读取全年已发放正学时的活动。
  Future<List<PuActivity>> earnedActivities() async {
    final earned = <int, PuActivity>{};
    final seen = <int>{};
    for (var page = 1; ; page++) {
      final data = await _data('/apis/credit/activityList', {
        'page': page,
        'limit': 10,
        'year': 0,
        'name': '',
        'type': 1,
        'ids': <int>[],
        'puType': 0,
      });
      final batch = PuActivityPage.fromJson(data, page);
      final before = seen.length;
      for (final row
          in (data['list'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        final item = PuActivity.fromJson(row);
        final id = item.id;
        if (id == null) throw const FormatException('PU 学时记录缺少活动编号');
        seen.add(id);
        if (row['finishStatus'] == '已完结发分' && (item.hours ?? 0) > 0) {
          earned[id] = item;
        }
      }
      if (!batch.hasMore) return earned.values.toList();
      if (before == seen.length) throw const FormatException('PU 学时记录分页重复');
    }
  }

  /// 查询实践学时分类。
  Future<List<PuPractice>> practiceHours() async {
    final data = _unwrap(
      await _get(
        Uri.https('apis.pocketuni.net', '/apis/credit/apply', {
          'puType': '0',
          'year': '0',
        }),
      ),
    );
    final list = data['list'];
    if (list is! List) throw const FormatException('PU 实践学时分类缺失');
    return list.whereType<Map>().map(PuPractice.fromJson).toList();
  }

  /// 按官网分类编号分页读取实践明细。
  Future<List<PuPractice>> practiceRecords(PuPractice category) async {
    final result = <PuPractice>[];
    for (var page = 1; ; page++) {
      final data = await _data('/apis/credit/applyList', {
        'page': page,
        'limit': 10,
        'year': 0,
        'name': '',
        'type': 1,
        'ids': category.ids,
        'puType': 0,
      });
      final info = data['pageInfo'];
      if (info is! Map) throw const FormatException('实践明细缺少分页信息');
      final rows = data['list'];
      if (rows == null && info['count'].toString() == '0') return result;
      if (rows is! List) throw const FormatException('实践明细格式异常');
      for (final row in rows.cast<Map>()) {
        final record = PuPractice.fromJson(row);
        if ((record.hours ?? 0) > 0) result.add(record);
      }
      if (page >= (int.tryParse('${info['total']}') ?? 1)) return result;
      if (rows.isEmpty) throw const FormatException('实践明细分页中断');
    }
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
    Map<int, PuActivity> completed = const {},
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
    Future<(PuActivityStatus, PuActivity)?> classify(PuActivity row) async {
      final cached = completed[row.id];
      if (cached != null) return (PuActivityStatus.completed, cached);
      final detail = await _data('/apis/activity/info', {'id': row.id!});
      final base = detail['baseInfo'];
      if (base is! Map<String, dynamic>) {
        throw const FormatException('PU 活动详情缺少基本信息');
      }
      final activity = PuActivity.fromJson({...base, 'id': row.id});
      final flags = detail['userStatus'];
      if (flags is Map &&
          (flags['hasJoin'] == false || '${flags['hasJoin']}' == '0')) {
        return null;
      }
      final finish = flags is Map ? flags['hasFinish'] : null;
      final label = base['statusName'];
      if (label == '已取消' || label == '已撤销') return null;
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
      return (status, activity);
    }

    // 两个请求一组，保持服务端顺序，并限制同时访问详情的数量。
    for (var i = 0; i < approved.length; i += 2) {
      final results = await Future.wait(approved.skip(i).take(2).map(classify));
      for (final result in results.nonNulls) {
        groups[result.$1]!.add(result.$2);
      }
    }
    return groups;
  }
}
