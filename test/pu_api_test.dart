import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_api.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_controller.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_models.dart';

void main() {
  test('活动卡片只在同日省略结束日期，保留跨日和待定信息', () {
    String range(String? start, String? end) =>
        PuActivity.fromJson({'startTime': start, 'endTime': end})
            .compactTimeRange;
    expect(
      range('2026-03-01 13:30:00', '2026-03-01 14:30:00'),
      '2026-03-01 13:30–14:30',
    );
    expect(
      range('2026-03-01 23:00', '2026-03-02 01:30'),
      '2026-03-01 23:00 ～ 2026-03-02 01:30',
    );
    expect(range(null, '另行通知'), '待定 ～ 另行通知');
  });

  test('未登录与自动刷新冷却期不产生新的课表活动快照', () async {
    final controller = PuController.instance;
    await controller.ensureStarted();
    addTearDown(() {
      controller.session.value = null;
      controller.lastActivitySync = null;
    });
    expect(await fetchPuUpcomingEntries(automatic: true), isNull);
    controller.session.value = const PuSession('test-token', '223825283317760');
    controller.lastActivitySync = DateTime.now();
    expect(await fetchPuUpcomingEntries(automatic: true), isNull);
  });

  test('学时与报名分页遇到重复页时终止，筛选掉的记录仍参与去重', () async {
    final api = PuApi(
      (_) => throw UnimplementedError(),
      (uri, body) async => {
        'code': 0,
        'data': {
          'pageInfo': {'total': 3},
          'list': [
            {'id': 7, 'credit': 0, 'finishStatus': '待发分'},
          ],
        },
      },
    );
    await expectLater(api.earnedActivities(), throwsFormatException);
    await expectLater(api.myActivities(), throwsFormatException);
  });

  test('实践分类按官方分类编号查询，零条记录允许 list 为空', () async {
    final api = PuApi((_) => throw UnimplementedError(), (uri, body) async {
      expect(uri.path, '/apis/credit/applyList');
      expect(body['ids'], [7]);
      return {
        'code': 0,
        'data': {
          'pageInfo': {'total': 0, 'count': 0},
          'list': null,
        },
      };
    });
    expect(
      await api.practiceRecords(
        PuPractice.fromJson({
          'name': '实践',
          'ids': [7],
        }),
      ),
      isEmpty,
    );
  });
  test('实践明细保留审核时间，缺失时不生成日期', () async {
    final api = PuApi((_) => throw UnimplementedError(), (uri, body) async {
      expect(uri.path, '/apis/credit/applyList');
      return {
        'code': 0,
        'data': {
          'pageInfo': {'total': 1},
          'list': [
            {'name': '示例实践记录', 'credit': 2, 'auditTime': '2026-12-01 10:30:00'},
            {'name': '未提供日期的实践记录', 'credit': 1},
          ],
        },
      };
    });
    final records = await api.practiceRecords(
      PuPractice.fromJson({
        'name': '实践分类',
        'ids': [7],
      }),
    );
    expect(records[0].auditTime, '2026-12-01 10:30:00');
    expect(records[1].auditTime, isNull);
  });

  test('学习页明细跨页只保留已发放正学时的活动', () async {
    final api = PuApi((_) => throw UnimplementedError(), (uri, body) async {
      expect(uri.path, '/apis/credit/activityList');
      return {
        'code': 0,
        'data': {
          'pageInfo': {'total': 2},
          'list': body['page'] == 1
              ? [
                  {'id': 1, 'credit': 2, 'finishStatus': '待发分'},
                  {'id': 2, 'credit': 0, 'finishStatus': '已完结发分'},
                ]
              : [
                  {'id': 3, 'credit': '1.5', 'finishStatus': '已完结发分'},
                ],
        },
      };
    });
    final entry = (await api.earnedActivities()).single;
    expect(entry.id, 3);
    expect(entry.hours, 1.5);
  });
  test('活动详情读取报名截止时间并保留零学时', () async {
    final api = PuApi((_) => throw UnimplementedError(), (uri, body) async {
      expect(uri.path, '/apis/activity/info');
      expect(body, {'id': 7});
      return {
        'code': 0,
        'data': {
          'baseInfo': {
            'joinEndTime': '2030-05-01 10:00:00',
            'endTime': '2030-05-02 17:00:00',
            'credit': '0',
          },
        },
      };
    });
    final detail = await api.activityDetail(7);
    expect(detail.joinEndTime, '2030-05-01 10:00:00');
    expect(detail.hours, 0);
  });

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
    details.clear();
    final completed = groups[PuActivityStatus.completed]!.single;
    final refreshed = await api.myActivities(
      now: DateTime.utc(2030, 1, 1),
      completed: {completed.id!: completed},
    );
    expect(details, [2, 3, 4, 6]);
    expect(refreshed[PuActivityStatus.completed], [completed]);
  });

  test('活动学时为零与实践学时缺失分别处理', () {
    final hours = PuHours.fromJson({'totalCredit': '2.5', 'activityCredit': 0});
    expect(hours.total, 2.5);
    expect(hours.activity, 0);
    expect(hours.practice, isNull);
  });
}
