import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_api.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_models.dart';

void main() {
  test('按审核结果翻页，逐条读取已通过活动并分组', () async {
    final details = <int>[];
    final api = PuApi((_) => throw UnimplementedError(), (uri, body) async {
      if (uri.path.endsWith('/myList')) {
        final ids = switch ((body['type'], body['page'])) {
          (1, 1) => [1],
          (2, 1) => [2, 3],
          (2, 2) => [4, 5, 6],
          _ => throw StateError('意外的报名筛选或分页'),
        };
        return {
          'code': 0,
          'data': {
            'list': [
              for (final id in ids) {'id': '$id'},
            ],
            'pageInfo': {'total': body['type'] == 2 ? 2 : 1},
          },
        };
      }
      expect(uri.path, '/apis/activity/info');
      final id = body['id']!;
      details.add(id);
      return {
        'code': 0,
        'data': {
          'baseInfo': {
            'startTime': id == 2
                ? '2030-01-02 00:00:00'
                : '2030-01-01 08:00:00',
            'endTime': '2030-01-03 00:00:00',
            'statusName': id == 4 ? '已结束' : '',
          },
          'userStatus': {
            'hasFinish': id == 5 ? 1 : 0,
            'hasJoin': id == 6 ? 0 : 1,
          },
        },
      };
    });
    final groups = await api.myActivities(now: DateTime.utc(2030, 1, 1));
    expect(details, [2, 3, 4, 5, 6]);
    for (final status in PuActivityStatus.values) {
      expect(groups[status]!.single.id, status.index + 1);
    }
  });

  test('活动学时为零与实践学时缺失分别处理', () {
    final hours = PuHours.fromJson({'totalCredit': '2.5', 'activityCredit': 0});
    expect(hours.total, 2.5);
    expect(hours.activity, 0);
    expect(hours.practice, isNull);
  });
}
