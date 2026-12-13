import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/app_directories.dart';
import 'package:nuist_sta_app/core/colors.dart';
import 'package:nuist_sta_app/core/config/api_endpoints.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/shell/profile/about/about_page.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_api.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_avatar.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_controller.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_models.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_store.dart';

/// 1x1 全透明 RGBA PNG 字节。
final _transparentPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, //
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, //
  0x54, 0x78, 0x9C, 0x63, 0x60, 0x60, 0x60, 0x60, //
  0x00, 0x00, 0x00, 0x05, 0x00, 0x01, 0xA5, 0xF6, //
  0x45, 0x40, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, //
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

/// 原生图片解码与缩放包含多次引擎异步回调，在 FakeAsync 下需多轮 runAsync + pump 推进。
Future<void> _pumpImageCodec(
  WidgetTester tester, {
  Finder? untilFound,
  int maxRounds = 30,
}) async {
  for (var i = 0; i < maxRounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (untilFound != null && untilFound.evaluate().isNotEmpty) {
      await tester.pump();
      return;
    }
  }
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => respond(options);

  @override
  void close({bool force = false}) {}
}

class _FakeStore implements ContributorStore {
  _FakeStore([this.cache]);

  ContributorCache? cache;

  @override
  Future<ContributorCache?> read() async => cache;

  @override
  Future<void> save(ContributorCache c) async => cache = c;
}

void main() {
  final now = DateTime(2025, 1, 2, 12);

  group('解析', () {
    test('正常解析、缺 name 跳过、avatar 缺失或空串为 null', () {
      final list = parseContributorsResponse({
        'code': 0,
        'data': [
          {'name': '张三', 'avatar': 'https://example.com/a.png'},
          {'name': '李四'},
          {'name': '王五', 'avatar': ''},
          {'avatar': 'https://example.com/b.png'},
          {'name': '  '},
          'bad',
        ],
      });
      expect(list.map((c) => c.name), ['张三', '李四', '王五']);
      expect(list[0].avatar, 'https://example.com/a.png');
      expect(list[1].avatar, isNull);
      expect(list[2].avatar, isNull);
    });

    test('code 不为 0 或 data 不是数组时抛错', () {
      expect(
        () => parseContributorsResponse({'code': 1, 'data': []}),
        throwsFormatException,
      );
      expect(
        () => parseContributorsResponse({'code': 0, 'data': {}}),
        throwsFormatException,
      );
      expect(() => parseContributorsResponse(null), throwsFormatException);
    });

    test('缓存序列化往返', () {
      final cache = ContributorCache(
        items: const [Contributor(name: '张三', avatar: 'x', crc32: '1234abcd')],
        fetchedAt: now,
        etag: '"snapshot"',
      );
      final back = ContributorCache.fromJson(cache.toJson())!;
      expect(back.fetchedAt, now);
      expect(back.items.single.name, '张三');
      expect(back.items.single.avatar, 'x');
      expect(back.items.single.crc32, '1234abcd');
      expect(back.etag, '"snapshot"');
    });
  });

  group('24h 过期', () {
    test('23h59m 未过期，24h 过期，未来时间过期', () {
      ContributorCache at(DateTime t) =>
          ContributorCache(items: const [], fetchedAt: t);
      expect(
        at(now.subtract(const Duration(hours: 23, minutes: 59))).isStale(now),
        isFalse,
      );
      expect(at(now.subtract(const Duration(hours: 24))).isStale(now), isTrue);
      expect(at(now.add(const Duration(hours: 1))).isStale(now), isTrue);
    });
  });

  group('控制器', () {
    test('有新鲜缓存不请求', () async {
      var calls = 0;
      final c = ContributorController(
        store: _FakeStore(
          ContributorCache(
            items: const [Contributor(name: '缓存')],
            fetchedAt: now.subtract(const Duration(hours: 1)),
          ),
        ),
        fetch: (_) async {
          calls++;
          return const ContributorFetchResult(items: []);
        },
        now: () => now,
      );
      await c.load();
      expect(calls, 0);
      expect(c.items!.single.name, '缓存');
    });

    test('过期缓存请求失败仍显示缓存', () async {
      final c = ContributorController(
        store: _FakeStore(
          ContributorCache(
            items: const [Contributor(name: '缓存')],
            fetchedAt: now.subtract(const Duration(days: 2)),
          ),
        ),
        fetch: (_) async => throw Exception('net'),
        now: () => now,
      );
      await c.load();
      expect(c.items!.single.name, '缓存');
      expect(c.failed, isFalse);
      expect(c.loading, isFalse);
    });

    test('过期缓存请求成功则更新并写缓存', () async {
      final store = _FakeStore(
        ContributorCache(
          items: const [Contributor(name: '旧')],
          fetchedAt: now.subtract(const Duration(days: 2)),
        ),
      );
      final c = ContributorController(
        store: store,
        fetch: (_) async =>
            const ContributorFetchResult(items: [Contributor(name: '新')]),
        now: () => now,
      );
      await c.load();
      expect(c.items!.single.name, '新');
      expect(store.cache!.fetchedAt, now);
    });

    test('无缓存失败置 failed，重试成功后恢复', () async {
      var fail = true;
      final c = ContributorController(
        store: _FakeStore(),
        fetch: (_) async {
          if (fail) throw Exception('net');
          return const ContributorFetchResult(items: [Contributor(name: '张三')]);
        },
        now: () => now,
      );
      await c.load();
      expect(c.items, isNull);
      expect(c.failed, isTrue);
      fail = false;
      await c.retry();
      expect(c.failed, isFalse);
      expect(c.items!.single.name, '张三');
    });
  });

  test('304 条件请求保留名单并更新成功校验时间', () async {
    final store = _FakeStore(
      ContributorCache(
        items: const [Contributor(name: '缓存', crc32: '1234abcd')],
        fetchedAt: now.subtract(const Duration(days: 2)),
        etag: '"snapshot"',
      ),
    );
    var calls = 0;
    final dio = Dio()
      ..httpClientAdapter = _Adapter((options) async {
        calls++;
        expect(options.headers['If-None-Match'], '"snapshot"');
        return ResponseBody.fromString(
          '',
          304,
          headers: {
            'etag': ['"snapshot"'],
          },
        );
      });
    addTearDown(dio.close);
    final api = ContributorApi(dio: dio);
    final c = ContributorController(
      store: store,
      fetch: api.fetch,
      now: () => now,
    );
    addTearDown(c.dispose);
    await c.load();
    expect(c.items!.single.name, '缓存');
    expect(c.items!.single.crc32, '1234abcd');
    expect(store.cache!.fetchedAt, now);
    expect(store.cache!.etag, '"snapshot"');
    await c.load();
    expect(calls, 1);
  });

  test('头像跨加载器持久复用，CRC32 变化和文件缺失才下载', () async {
    final directory = await Directory.systemTemp.createTemp(
      'contributor_avatar',
    );
    AppDirectories.overrideForTesting(
      applicationDocuments: () async => directory,
    );
    addTearDown(() async {
      AppDirectories.resetForTesting();
      await directory.delete(recursive: true);
    });
    const url = '$kContributorsEndpoint/avatars/persistent';
    final versions = <String?>[];
    final dio = Dio()
      ..httpClientAdapter = _Adapter((options) async {
        versions.add(options.uri.queryParameters['v']);
        return ResponseBody.fromBytes(_transparentPng, 200);
      });
    addTearDown(dio.close);
    final first = ContributorAvatarLoader(dio: dio);
    expect(
      await first.load(url, crc32: '11111111'),
      orderedEquals(_transparentPng),
    );
    first.close();
    // 模拟长期缓存：修改文件时间不影响复用。
    final files = await directory
        .list(recursive: true)
        .where((entry) => entry is File)
        .cast<File>()
        .toList();
    await files.single.setLastModified(DateTime(2020));
    final second = ContributorAvatarLoader(dio: dio);
    expect(
      await second.load(url, crc32: '11111111'),
      orderedEquals(_transparentPng),
    );
    expect(versions, ['11111111']);
    expect(
      await second.load(url, crc32: '22222222'),
      orderedEquals(_transparentPng),
    );
    expect(versions, ['11111111', '22222222']);
    second.close();
    for (final file
        in await directory
            .list(recursive: true)
            .where((entry) => entry is File)
            .cast<File>()
            .toList()) {
      await file.delete();
    }
    final third = ContributorAvatarLoader(dio: dio);
    addTearDown(third.close);
    expect(
      await third.load(url, crc32: '22222222'),
      orderedEquals(_transparentPng),
    );
    expect(versions, ['11111111', '22222222', '22222222']);
    // 驱逐磁盘版本后立刻重取，不能再次读到正在删除的旧文件。
    unawaited(third.evict(url, crc32: '22222222'));
    expect(
      await third.load(url, crc32: '22222222'),
      orderedEquals(_transparentPng),
    );
    expect(versions, ['11111111', '22222222', '22222222', '22222222']);
  });

  test('版本号格式', () {
    expect(formatAppVersion('1.2.3', '45'), 'v1.2.3 (45)');
    expect(formatAppVersion('1.2.3', ''), 'v1.2.3');
  });

  group('自适应列数', () {
    test('按可用宽度与缩放字号动态计算列数', () {
      expect(
        computeContributorColumns(maxWidth: 216, scaledLabelFontSize: 12),
        3,
      );
      expect(
        computeContributorColumns(maxWidth: 329, scaledLabelFontSize: 12),
        4,
      );
      expect(
        computeContributorColumns(maxWidth: 366, scaledLabelFontSize: 12),
        5,
      );
      expect(
        computeContributorColumns(maxWidth: 536, scaledLabelFontSize: 12),
        7,
      );
      expect(
        computeContributorColumns(maxWidth: 736, scaledLabelFontSize: 12),
        10,
      );
      expect(
        computeContributorColumns(maxWidth: 296, scaledLabelFontSize: 18),
        3,
      );
      expect(
        computeContributorColumns(maxWidth: 0, scaledLabelFontSize: 12),
        1,
      );
      expect(
        computeContributorColumns(maxWidth: -10, scaledLabelFontSize: 12),
        1,
      );
      expect(
        computeContributorColumns(
          maxWidth: double.infinity,
          scaledLabelFontSize: 12,
        ),
        1,
      );
    });
  });

  group('关于页贡献者头像与布局', () {
    testWidgets('透明头像加载前显示强调色首字母占位，解码后移除底色；失败时回退占位', (tester) async {
      final gate = Completer<void>();
      const okUrl = '$kContributorsEndpoint/avatars/transparent.png';
      const badUrl = '$kContributorsEndpoint/avatars/broken.png';
      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) async {
          if (options.uri.toString() == okUrl) {
            await gate.future;
            return ResponseBody.fromBytes(_transparentPng, 200);
          }
          return ResponseBody.fromBytes([1, 2, 3], 200);
        });
      final loader = ContributorAvatarLoader(dio: dio);
      addTearDown(loader.close);
      addTearDown(PaintingBinding.instance.imageCache.clear);

      final items = const [
        Contributor(name: '张三', avatar: okUrl),
        Contributor(name: '李四', avatar: badUrl),
      ];
      final controller = ContributorController(
        store: _FakeStore(ContributorCache(items: items, fetchedAt: now)),
        fetch: (_) async => ContributorFetchResult(items: items),
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: AboutPage(contributors: controller, avatarLoader: loader),
        ),
      );
      await tester.pump();

      // 坏图很快解码失败回退到首字母「李」；首张头像请求尚未完成，显示首字母「张」。
      await _pumpImageCodec(tester, maxRounds: 10);

      final ovals = find.byType(ClipOval);
      expect(ovals, findsNWidgets(2));
      expect(find.text('张'), findsOneWidget);
      expect(find.text('李'), findsOneWidget);

      bool hasAccentFill(Finder scope) {
        final boxes = tester.widgetList<ColoredBox>(
          find.descendant(of: scope, matching: find.byType(ColoredBox)),
        );
        return boxes.any((b) => b.color == AppPalette.light.accent);
      }

      expect(hasAccentFill(ovals.at(0)), isTrue);
      expect(hasAccentFill(ovals.at(1)), isTrue);

      // 完成透明 PNG 返回并等待原生图片解码完成。
      gate.complete();
      await tester.pump();
      await _pumpImageCodec(
        tester,
        untilFound: find.descendant(
          of: ovals.at(0),
          matching: find.byType(RawImage),
        ),
      );

      expect(find.text('张'), findsNothing);
      expect(
        find.descendant(of: ovals.at(0), matching: find.byType(RawImage)),
        findsOneWidget,
      );
      expect(hasAccentFill(ovals.at(0)), isFalse);

      // 坏图仍然回退首字母占位。
      expect(find.text('李'), findsOneWidget);
      expect(hasAccentFill(ovals.at(1)), isTrue);
    });

    testWidgets('贡献者网格在卡片内左右对称居中、末行列对齐且窄屏大字号无溢出', (tester) async {
      final items = const [
        Contributor(name: 'Alice'),
        Contributor(name: 'Bob'),
        Contributor(name: 'Charlie'),
        Contributor(name: 'David'),
        Contributor(name: 'Eve'),
        Contributor(name: 'Frank'),
      ];
      final controller = ContributorController(
        store: _FakeStore(ContributorCache(items: items, fetchedAt: now)),
        fetch: (_) async => ContributorFetchResult(items: items),
        now: () => now,
      );
      addTearDown(controller.dispose);
      await controller.load();

      tester.view.physicalSize = const Size(393 * 3, 852 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: AboutPage(contributors: controller),
        ),
      );
      await tester.pump();

      final cardFinder = find
          .ancestor(of: find.text('贡献者'), matching: find.byType(Container))
          .first;
      final cardRect = tester.getRect(cardFinder);
      final ovals = find.byType(ClipOval);
      expect(ovals, findsNWidgets(6));
      final rects = [for (var i = 0; i < 6; i++) tester.getRect(ovals.at(i))];

      // 首行 4 个头像同一水平行且左右对称居中。
      for (var i = 1; i < 4; i++) {
        expect((rects[i].center.dy - rects[0].center.dy).abs(), lessThan(0.5));
      }
      final leftGap = rects[0].left - cardRect.left;
      final rightGap = cardRect.right - rects[3].right;
      expect((leftGap - rightGap).abs(), lessThan(0.5));

      // 第二行 2 个头像与首行第 1、第 2 列水平中心对齐。
      expect((rects[4].center.dx - rects[0].center.dx).abs(), lessThan(0.5));
      expect((rects[5].center.dx - rects[1].center.dx).abs(), lessThan(0.5));

      // 窄屏 + 大字号冒烟：无溢出异常。
      tester.view.physicalSize = const Size(280 * 3, 640 * 3);
      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: AboutPage(contributors: controller),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
