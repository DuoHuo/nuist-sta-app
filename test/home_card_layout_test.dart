import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/academic_mode.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/app_registry.dart';
import 'package:nuist_sta_app/core/colors.dart';
import 'package:nuist_sta_app/core/home/home_card_layout_store.dart';
import 'package:nuist_sta_app/shell/home/home_edit_widgets.dart';
import 'package:nuist_sta_app/shell/home/home_page.dart';

AppManifest _cardApp({
  required String id,
  required String label,
  HomeCardSize defaultSize = HomeCardSize.full,
  Set<HomeCardSize> supportedSizes = const {
    HomeCardSize.compact,
    HomeCardSize.full,
  },
  int defaultOrder = 100,
  bool defaultVisible = true,
  bool showInHomeGrid = false,
  Set<AcademicTrack> supportedTracks = AcademicTrack.all,
  double fullHeight = 140,
  VoidCallback? onCardTap,
}) {
  return AppManifest(
    id: id,
    label: label,
    color: const Color(0xFF0082EF),
    glyph: label.characters.first,
    showInHomeGrid: showInHomeGrid,
    supportedTracks: supportedTracks,
    entry: (_) => const SizedBox.shrink(),
    homeCardContribution: HomeCardContribution(
      builder: (_, size) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onCardTap,
          child: SizedBox(
            height: size == HomeCardSize.full ? fullHeight : null,
            child: Center(child: Text('$id:${size.name}')),
          ),
        ),
      ),
      supportedSizes: supportedSizes,
      defaultSize: defaultSize,
      defaultOrder: defaultOrder,
      defaultVisible: defaultVisible,
    ),
  );
}

void main() {
  final apps = [
    _cardApp(
      id: 'bulletin',
      label: '信息公告',
      defaultSize: HomeCardSize.full,
      defaultOrder: 5,
      showInHomeGrid: true,
    ),
    _cardApp(
      id: 'electricity',
      label: '宿舍电费',
      defaultSize: HomeCardSize.compact,
      defaultOrder: 10,
      showInHomeGrid: true,
    ),
    _cardApp(
      id: 'exam-schedule',
      label: '考试安排',
      defaultSize: HomeCardSize.compact,
      defaultOrder: 20,
      showInHomeGrid: true,
    ),
    _cardApp(
      id: 'timetable',
      label: '课表',
      defaultSize: HomeCardSize.full,
      defaultOrder: 30,
      showInHomeGrid: true,
    ),
  ];

  group('HomeCardLayout (Schema v3 & 迁移)', () {
    test('defaultFor 默认将天气置顶、信息公告次之，再排半宽配对、全宽与末尾宫格', () {
      final layout = HomeCardLayout.defaultFor(apps);
      expect(layout.sections, const [
        HomeWeatherSection(),
        HomeFullCardSection('bulletin'),
        HomeHalfRowSection(leftId: 'electricity', rightId: 'exam-schedule'),
        HomeFullCardSection('timetable'),
        HomeGridSection(),
      ]);
      expect(layout.weatherHidden, isFalse);
      expect(layout.hiddenCards, isEmpty);
      expect(layout.gridOrder, [
        'bulletin',
        'electricity',
        'exam-schedule',
        'timetable',
      ]);
      expect(layout.hiddenGridIds, isEmpty);
    });

    test('fromJsonString 损坏或非法 JSON 降级为空布局并自动恢复默认', () {
      expect(HomeCardLayout.fromJsonString('not-json').sections, isEmpty);
      expect(
        HomeCardLayout.fromJsonString('{"sections":"bad"}').sections,
        isEmpty,
      );
      final reconciled = HomeCardLayout.fromJsonString('{{').reconcile(apps);
      expect(reconciled, HomeCardLayout.defaultFor(apps));
    });

    test('无损迁移 Schema v1/v2 存档（含 onRight、gridSectionIndex 并自动补入天气区块）', () {
      const legacyJson = '''
{
  "version": 2,
  "items": [
    {"id": "electricity", "visible": true, "size": "compact", "onRight": true},
    {"id": "timetable", "visible": true, "size": "full"},
    {"id": "exam-schedule", "visible": false, "size": "compact"},
    {"id": "bulletin", "visible": true, "size": "full"}
  ],
  "gridSectionIndex": 1,
  "gridOrder": ["timetable", "electricity"],
  "hiddenGridIds": ["electricity"]
}
''';
      final migrated = HomeCardLayout.fromJsonString(legacyJson)
          .reconcile(apps);
      expect(migrated.sections, const [
        HomeWeatherSection(),
        HomeHalfRowSection(rightId: 'electricity'),
        HomeGridSection(),
        HomeFullCardSection('timetable'),
        HomeFullCardSection('bulletin'),
      ]);
      expect(migrated.hiddenCards, const [
        HiddenHomeCard(
          id: 'exam-schedule',
          preferredSize: HomeCardSize.compact,
        ),
      ]);
      expect(migrated.gridOrder.take(2).toList(), ['timetable', 'electricity']);
      expect(migrated.hiddenGridIds, {'electricity'});
    });

    test('reconcile 剔除已下线卡片、合并新增卡片并始终保证宫格区块存在', () {
      const saved = HomeCardLayout(
        sections: [
          HomeWeatherSection(),
          HomeHalfRowSection(leftId: 'removed-app', rightId: 'electricity'),
          HomeFullCardSection('timetable'),
        ],
        hiddenCards: [
          HiddenHomeCard(id: 'bulletin', preferredSize: HomeCardSize.compact),
          HiddenHomeCard(
            id: 'removed-hidden',
            preferredSize: HomeCardSize.full,
          ),
        ],
      );
      final nextApps = [
        ...apps,
        _cardApp(
          id: 'new-card',
          label: '新卡片',
          defaultSize: HomeCardSize.compact,
          defaultOrder: 50,
        ),
      ];
      final reconciled = saved.reconcile(nextApps);
      expect(reconciled.sections, const [
        HomeWeatherSection(),
        HomeHalfRowSection(rightId: 'electricity'),
        HomeFullCardSection('timetable'),
        HomeHalfRowSection(leftId: 'exam-schedule', rightId: 'new-card'),
        HomeGridSection(),
      ]);
      expect(reconciled.hiddenCards, const [
        HiddenHomeCard(id: 'bulletin', preferredSize: HomeCardSize.compact),
      ]);
      expect(HomeCardLayout.fromJson(reconciled.toJson()), reconciled);
    });

    test('纯布局变换方法不修改原快照，便于拖拽避让与解除后回原位', () {
      final base = HomeCardLayout.defaultFor(apps);
      final moved = base.movingCardToSectionIndex(apps, 'bulletin', 3);
      expect(moved.sections[1], isNot(const HomeFullCardSection('bulletin')));
      expect(base.sections[1], const HomeFullCardSection('bulletin'));
    });
  });

  group('HomeCardLayoutStore', () {
    test('落盘保存、重新加载、天气显隐、切换尺寸、半宽左右换位、默认位置恢复与恢复默认', () async {
      final dir = await Directory.systemTemp.createTemp('home_card_layout_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/home_card_layout.json');

      final store = HomeCardLayoutStore(fileProvider: () async => file);
      await store.load();

      // 天气卡片支持隐藏并在恢复时回到顶部默认位置
      await store.hideWeather(apps);
      expect(store.value.weatherHidden, isTrue);
      expect(store.value.hasWeatherSection, isFalse);
      await store.restoreWeatherToDefault(apps);
      expect(store.value.weatherHidden, isFalse);
      expect(store.value.sections.first, const HomeWeatherSection());

      // 隐藏 exam-schedule 后，electricity 独自保留在左侧半宽槽（位于索引 2）
      await store.hideCard(apps, 'exam-schedule');
      expect(
        store.value.sections[2],
        const HomeHalfRowSection(leftId: 'electricity'),
      );

      // 不指定槽位直接恢复：自动配对回默认搭档 electricity 的右侧空槽
      await store.restoreCardAt(apps, 'exam-schedule');
      expect(
        store.value.sections[2],
        const HomeHalfRowSection(
          leftId: 'electricity',
          rightId: 'exam-schedule',
        ),
      );

      // 再次隐藏后把 electricity 移到右侧，再从左侧空槽加号直接恢复 exam-schedule 到左侧
      await store.hideCard(apps, 'exam-schedule');
      await store.placeCardInHalfSlot(
        apps,
        'electricity',
        2,
        HalfSlotSide.right,
      );
      expect(
        store.value.sections[2],
        const HomeHalfRowSection(rightId: 'electricity'),
      );
      await store.restoreCardToHalfSlot(
        apps,
        'exam-schedule',
        2,
        HalfSlotSide.left,
      );
      expect(
        store.value.sections[2],
        const HomeHalfRowSection(
          leftId: 'exam-schedule',
          rightId: 'electricity',
        ),
      );

      // 隐藏全宽 bulletin 后直接恢复，回到天气下方默认位置
      await store.hideCard(apps, 'bulletin');
      expect(store.value.visibleCardIds, isNot(contains('bulletin')));
      await store.restoreCardAt(apps, 'bulletin');
      expect(store.value.sections[1], const HomeFullCardSection('bulletin'));

      // 将全宽 timetable 缩为半宽，并将宫格区块移到最前面
      await store.toggleCardSize(apps, 'timetable');
      expect(store.value.visibleSizeOf('timetable'), HomeCardSize.compact);
      final gridIdx = store.value.sections.indexWhere(
        (s) => s is HomeGridSection,
      );
      await store.moveSection(apps, gridIdx, 0);
      expect(store.value.sections.first, const HomeGridSection());

      // 从磁盘重新加载完全一致
      final reloaded = HomeCardLayoutStore(fileProvider: () async => file);
      await reloaded.load();
      expect(reloaded.value.reconcile(apps), store.value.reconcile(apps));

      await reloaded.resetToDefault(apps);
      expect(reloaded.value, HomeCardLayout.defaultFor(apps));
    });

    test('宫格内小程序排序与显隐独立生效', () async {
      final store = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: HomeCardLayout.defaultFor(apps),
      );
      await store.setGridVisible(apps, 'bulletin', false);
      expect(store.value.hiddenGridIds, {'bulletin'});
      expect(store.value.visibleGridIds, [
        'electricity',
        'exam-schedule',
        'timetable',
      ]);

      await store.reorderGrid(apps, 'exam-schedule', 0);
      expect(store.value.visibleGridIds, [
        'exam-schedule',
        'electricity',
        'timetable',
      ]);

      await store.setGridVisible(apps, 'bulletin', true);
      expect(store.value.hiddenGridIds, isEmpty);
      expect(store.value.visibleGridIds, contains('bulletin'));
    });

    test('配对半宽行切大或拆出卡片保持搭档留原地', () async {
      final store = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: HomeCardLayout.defaultFor(apps),
      );
      await store.toggleCardSize(apps, 'exam-schedule');
      expect(store.value.sections.sublist(2, 4), const [
        HomeHalfRowSection(leftId: 'electricity'),
        HomeFullCardSection('exam-schedule'),
      ]);
    });
  });

  group('培养层次切换：自动隐藏与按来源恢复', () {
    final trackApps = [
      _cardApp(
        id: 'timetable',
        label: '课表',
        defaultSize: HomeCardSize.full,
        defaultOrder: 10,
        showInHomeGrid: true,
      ),
      _cardApp(
        id: 'undergrad-card',
        label: '本科卡片',
        defaultSize: HomeCardSize.full,
        defaultOrder: 20,
        showInHomeGrid: true,
        supportedTracks: AcademicTrack.undergraduateOnly,
      ),
      AppManifest(
        id: 'free-classroom',
        label: '空教室',
        color: const Color(0xFF0082EF),
        glyph: '空',
        supportedTracks: AcademicTrack.undergraduateOnly,
        entry: (_) => const SizedBox.shrink(),
      ),
      AppManifest(
        id: 'pu',
        label: 'PU',
        color: const Color(0xFF0082EF),
        glyph: 'P',
        supportedTracks: AcademicTrack.undergraduateOnly,
        entry: (_) => const SizedBox.shrink(),
      ),
    ];

    test('切研究生自动隐藏本科项并落盘，切回本科生自动恢复', () async {
      final dir = await Directory.systemTemp.createTemp(
        'home_card_layout_track_',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/layout.json');

      final store = HomeCardLayoutStore(
        fileProvider: () async => file,
        initialLayout: HomeCardLayout.defaultFor(trackApps),
      );
      await store.applyAcademicTrack(trackApps, AcademicTrack.graduate);

      expect(
        store.value.hiddenGridIds,
        containsAll(['undergrad-card', 'free-classroom', 'pu']),
      );
      expect(
        store.value.autoHiddenGridIds,
        containsAll(['undergrad-card', 'free-classroom', 'pu']),
      );
      expect(store.value.visibleGridIds, equals(['timetable']));
      expect(
        store.value.hiddenCards.any(
          (e) => e.id == 'undergrad-card' && e.autoHidden,
        ),
        isTrue,
      );

      // 重建 Store 验证磁盘序列化保留 autoHidden 标记
      final reloaded = HomeCardLayoutStore(fileProvider: () async => file);
      await reloaded.load();
      expect(
        reloaded.value.autoHiddenGridIds,
        containsAll(['undergrad-card', 'free-classroom', 'pu']),
      );
      expect(
        reloaded.value.hiddenCards.any(
          (e) => e.id == 'undergrad-card' && e.autoHidden,
        ),
        isTrue,
      );

      // 切回本科生：自动隐藏项全部恢复
      await reloaded.applyAcademicTrack(trackApps, AcademicTrack.undergraduate);
      expect(reloaded.value.hiddenGridIds, isEmpty);
      expect(reloaded.value.autoHiddenGridIds, isEmpty);
      expect(
        reloaded.value.visibleGridIds,
        containsAll(['timetable', 'undergrad-card', 'free-classroom', 'pu']),
      );
      expect(reloaded.value.visibleCardIds, contains('undergrad-card'));
    });

    test('本科生手动删除的项切研究生再切回本科生后仍保持删除', () async {
      final store = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: HomeCardLayout.defaultFor(trackApps),
      );
      // 本科生手动隐藏宫格 free-classroom 与首页卡片 undergrad-card
      await store.setGridVisible(trackApps, 'free-classroom', false);
      await store.hideCard(trackApps, 'undergrad-card');
      expect(store.value.hiddenGridIds, contains('free-classroom'));
      expect(store.value.autoHiddenGridIds, isNot(contains('free-classroom')));
      expect(
        store.value.hiddenCards
            .singleWhere((e) => e.id == 'undergrad-card')
            .autoHidden,
        isFalse,
      );

      // 切换至研究生：pu 自动隐藏，free-classroom 和 undergrad-card 保持手动删除标记
      await store.applyAcademicTrack(trackApps, AcademicTrack.graduate);
      expect(store.value.hiddenGridIds, containsAll(['free-classroom', 'pu']));
      expect(store.value.autoHiddenGridIds, contains('pu'));
      expect(store.value.autoHiddenGridIds, isNot(contains('free-classroom')));
      expect(
        store.value.hiddenCards
            .singleWhere((e) => e.id == 'undergrad-card')
            .autoHidden,
        isFalse,
      );

      // 切回本科生：pu 自动恢复，手动删除的 free-classroom 和 undergrad-card 不恢复
      await store.applyAcademicTrack(trackApps, AcademicTrack.undergraduate);
      expect(store.value.visibleGridIds, contains('pu'));
      expect(store.value.hiddenGridIds, contains('free-classroom'));
      expect(store.value.visibleCardIds, isNot(contains('undergrad-card')));
      expect(
        store.value.hiddenCards.any((e) => e.id == 'undergrad-card'),
        isTrue,
      );
    });

    test('研究生模式下手动加回的项可正常显示，再次手动删除后切回本科生不自动恢复', () async {
      final store = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: HomeCardLayout.defaultFor(trackApps),
      );
      await store.applyAcademicTrack(trackApps, AcademicTrack.graduate);
      expect(store.value.autoHiddenGridIds, contains('pu'));

      // 研究生模式下手动加回 pu，再手动隐藏 pu
      await store.setGridVisible(trackApps, 'pu', true);
      expect(store.value.visibleGridIds, contains('pu'));
      expect(store.value.autoHiddenGridIds, isNot(contains('pu')));

      await store.setGridVisible(trackApps, 'pu', false);
      expect(store.value.hiddenGridIds, contains('pu'));
      expect(store.value.autoHiddenGridIds, isNot(contains('pu')));

      // 切回本科生：pu 已被用户手动删除，不自动恢复；未动过的 free-classroom 自动恢复
      await store.applyAcademicTrack(trackApps, AcademicTrack.undergraduate);
      expect(store.value.hiddenGridIds, contains('pu'));
      expect(store.value.visibleGridIds, contains('free-classroom'));
    });

    test('defaultFor(track: graduate) 默认将本科生专属项记为自动隐藏', () {
      final gradDefault = HomeCardLayout.defaultFor(
        trackApps,
        track: AcademicTrack.graduate,
      );
      expect(gradDefault.visibleGridIds, equals(['timetable']));
      expect(
        gradDefault.autoHiddenGridIds,
        containsAll(['undergrad-card', 'free-classroom', 'pu']),
      );
      expect(
        gradDefault.hiddenCards.any(
          (e) => e.id == 'undergrad-card' && e.autoHidden,
        ),
        isTrue,
      );
    });
  });

  group('HomePage 原地编辑交互', () {
    Future<void> pumpAnim(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('长按进入编辑态、悬浮边缘按钮可点击、天气无伸缩钮、恢复默认在顶栏、取消确认后放弃与保存落盘', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var cardTapped = 0;
      final testApps = [
        _cardApp(
          id: 'electricity',
          label: '宿舍电费',
          defaultSize: HomeCardSize.compact,
          defaultOrder: 10,
          showInHomeGrid: true,
          onCardTap: () => cardTapped++,
        ),
        _cardApp(
          id: 'exam-schedule',
          label: '考试安排',
          defaultSize: HomeCardSize.compact,
          defaultOrder: 20,
          showInHomeGrid: true,
        ),
        _cardApp(
          id: 'timetable',
          label: '课表',
          defaultSize: HomeCardSize.full,
          defaultOrder: 30,
          showInHomeGrid: true,
        ),
      ];
      final registry = AppRegistry(testApps);
      final store = HomeCardLayoutStore(fileProvider: () async => null);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: const [AppPalette.light],
          ),
          home: HomePage(registry: registry, cardLayoutStore: store),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));

      // 50% 半宽卡片严格 1:1
      final electricSize = tester.getSize(
        find.byKey(const ValueKey('home_card_content_electricity')),
      );
      expect(electricSize.width, closeTo(electricSize.height, 0.5));

      // 长按进入编辑态
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('electricity:compact')),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await gesture.up();
      await pumpAnim(tester);

      expect(find.text('整理首页'), findsOneWidget);
      expect(find.byKey(const Key('home_edit_reset_default')), findsOneWidget);
      expect(find.byKey(const Key('home_edit_fab_save')), findsOneWidget);
      expect(find.byKey(const Key('home_edit_fab_add')), findsOneWidget);
      // 没有可添加的隐藏项时，最下方不显示整行加号占位框
      expect(
        find.byKey(const Key('home_bottom_add_placeholder')),
        findsNothing,
      );
      // 天气卡片支持删除但不提供缩放按钮
      expect(find.byKey(const Key('home_card_hide_weather')), findsOneWidget);
      expect(find.byKey(const Key('home_card_resize_weather')), findsNothing);

      // 编辑态点击卡片不触发业务跳转
      await tester.tap(find.text('electricity:compact'), warnIfMissed: false);
      await tester.pump();
      expect(cardTapped, 0);

      // 隐藏一张半宽卡片：仅影响草稿，不修改已保存 store；此时底部出现整行加号占位框
      await tester.tap(find.byKey(const Key('home_card_hide_exam-schedule')));
      await pumpAnim(tester);
      expect(find.text('exam-schedule:compact'), findsNothing);
      expect(
        find.byKey(const Key('home_bottom_add_placeholder')),
        findsOneWidget,
      );
      expect(
        store.value.reconcile(testApps).visibleCardIds,
        contains('exam-schedule'),
      );

      // 此时半宽行另一侧出现空位加号（索引 1：天气在 0，半宽行在 1），点加号直接恢复放入该槽位
      final emptySlot = find.byKey(const Key('home_half_empty_1_right'));
      expect(emptySlot, findsOneWidget);
      await tester.tap(emptySlot);
      await pumpAnim(tester);
      expect(find.text('添加到这里'), findsOneWidget);
      // 添加弹层中不再包含「恢复默认」
      expect(find.byKey(const Key('home_picker_reset_default')), findsNothing);
      await tester.tap(find.byKey(const Key('home_picker_card_exam-schedule')));
      await pumpAnim(tester);
      expect(find.text('exam-schedule:compact'), findsOneWidget);

      // 删除天气后可通过顶栏「恢复默认」一键还原
      await tester.tap(find.byKey(const Key('home_card_hide_weather')));
      await pumpAnim(tester);
      expect(find.byKey(const Key('home_card_hide_weather')), findsNothing);
      await tester.tap(find.byKey(const Key('home_edit_reset_default')));
      await pumpAnim(tester);
      expect(find.byKey(const Key('home_card_hide_weather')), findsOneWidget);

      // 再次隐藏卡片，点取消应弹出未保存确认弹窗
      await tester.tap(find.byKey(const Key('home_card_hide_exam-schedule')));
      await pumpAnim(tester);
      await tester.tap(find.byKey(const Key('home_edit_cancel_button')));
      await pumpAnim(tester);
      expect(find.text('放弃未保存的调整？'), findsOneWidget);

      // 选择「继续整理」保留草稿
      await tester.tap(find.text('继续整理'));
      await pumpAnim(tester);
      expect(find.text('整理首页'), findsOneWidget);
      expect(find.text('exam-schedule:compact'), findsNothing);

      // 点击「保存并应用」落盘生效并退出编辑态
      await tester.tap(find.byKey(const Key('home_edit_fab_save')));
      await tester.pumpAndSettle();
      expect(find.text('整理首页'), findsOneWidget);
      expect(
        store.value.reconcile(testApps).visibleCardIds,
        isNot(contains('exam-schedule')),
      );
      expect(find.byType(DashedPlusBadge), findsNothing);
    });

    testWidgets('滚动到底部后长按卡片进入编辑态，列表保持当前滚动位置不回顶', (tester) async {
      tester.view.physicalSize = const Size(1080, 1500);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tallApps = [
        for (var i = 0; i < 6; i++)
          _cardApp(
            id: 'card-$i',
            label: '卡片$i',
            defaultSize: HomeCardSize.full,
            defaultOrder: i * 10,
            fullHeight: 160,
            showInHomeGrid: true,
          ),
      ];
      final registry = AppRegistry(tallApps);
      final store = HomeCardLayoutStore(fileProvider: () async => null);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: const [AppPalette.light],
          ),
          home: HomePage(registry: registry, cardLayoutStore: store),
        ),
      );
      await tester.pump(const Duration(milliseconds: 2200));

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.text('card-5:full'),
        220,
        scrollable: scrollable,
      );
      await tester.pump();
      final scrollBefore = tester
          .state<ScrollableState>(scrollable)
          .position
          .pixels;
      expect(scrollBefore, greaterThan(150));

      // 在底部位置长按最后一张卡片进入编辑态
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('card-5:full')),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await gesture.up();
      await pumpAnim(tester);

      final scrollAfter = tester
          .state<ScrollableState>(scrollable)
          .position
          .pixels;
      expect(scrollAfter, closeTo(scrollBefore, 20));
    });

    testWidgets('拖拽避让后拖回原位，避让的卡片自动退回原位', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final twoFullApps = [
        _cardApp(
          id: 'first-card',
          label: '第一卡',
          defaultSize: HomeCardSize.full,
          defaultOrder: 10,
          fullHeight: 120,
        ),
        _cardApp(
          id: 'second-card',
          label: '第二卡',
          defaultSize: HomeCardSize.full,
          defaultOrder: 20,
          fullHeight: 120,
        ),
      ];
      final registry = AppRegistry(twoFullApps);
      final store = HomeCardLayoutStore(fileProvider: () async => null);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: const [AppPalette.light],
          ),
          home: HomePage(registry: registry, cardLayoutStore: store),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1600));

      // 先进入编辑态
      await tester.tap(find.byKey(const Key('home_edit_cards_button')));
      await pumpAnim(tester);

      final firstCenter = tester.getCenter(find.text('first-card:full'));
      final secondCenter = tester.getCenter(find.text('second-card:full'));
      final secondOriginY = secondCenter.dy;

      // 拖起第一张卡覆盖到第二张卡上触发避让
      final gesture = await tester.startGesture(firstCenter);
      await tester.pump(const Duration(milliseconds: 180));
      await gesture.moveTo(secondCenter);
      await pumpAnim(tester);
      final secondDisplacedY = tester
          .getCenter(find.text('second-card:full'))
          .dy;
      expect(secondDisplacedY, lessThan(secondOriginY - 40));

      // 拖回第一张卡的原位：解除避让，第二张卡回到原位
      await gesture.moveTo(firstCenter);
      await pumpAnim(tester);
      await gesture.up();
      await pumpAnim(tester);
      final secondRestoredY = tester
          .getCenter(find.text('second-card:full'))
          .dy;
      expect(secondRestoredY, closeTo(secondOriginY, 2));
    });

    testWidgets('系统返回在编辑态被 PopScope 拦截并在退出后恢复', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final registry = AppRegistry(apps);
      final store = HomeCardLayoutStore(fileProvider: () async => null);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: const [AppPalette.light],
          ),
          home: HomePage(registry: registry, cardLayoutStore: store),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));

      final popScopeBefore = tester.widget<PopScope<Object?>>(
        find.byKey(const Key('home_edit_pop_scope')),
      );
      expect(popScopeBefore.canPop, isTrue);

      await tester.scrollUntilVisible(
        find.byKey(const Key('home_edit_cards_button')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('home_edit_cards_button')));
      await tester.pump(const Duration(milliseconds: 250));

      final popScopeEditing = tester.widget<PopScope<Object?>>(
        find.byKey(const Key('home_edit_pop_scope')),
      );
      expect(popScopeEditing.canPop, isFalse);

      // 无改动时触发返回直接退出编辑态，不弹确认窗
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final popScopeAfter = tester.widget<PopScope<Object?>>(
        find.byKey(const Key('home_edit_pop_scope')),
      );
      expect(popScopeAfter.canPop, isTrue);
    });

    testWidgets('编辑态宫格无缩放/删除按钮与冗余文案，仅保留左上角拖动图标并支持单图标隐藏与拖拽换位', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final registry = AppRegistry([
        _cardApp(
          id: 'grid-one',
          label: '宫格一',
          defaultOrder: 1,
          showInHomeGrid: true,
        ),
        _cardApp(
          id: 'grid-two',
          label: '宫格二',
          defaultOrder: 2,
          showInHomeGrid: true,
        ),
      ]);
      final store = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: HomeCardLayout.defaultFor(registry.apps),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: const [AppPalette.light],
          ),
          home: HomePage(registry: registry, cardLayoutStore: store),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));

      await tester.scrollUntilVisible(
        find.byKey(const Key('home_edit_cards_button')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('home_edit_cards_button')));
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const Key('home_grid_section')), findsOneWidget);
      expect(find.byKey(const Key('home_grid_drag_icon')), findsOneWidget);
      expect(
        find.byKey(const Key('home_card_hide___home_grid_section__')),
        findsNothing,
      );

      // 拖动宫格内小程序换位
      final first = find.byKey(const Key('home_grid_item_grid-one'));
      final second = find.byKey(const Key('home_grid_item_grid-two'));
      await tester.scrollUntilVisible(
        first,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final gesture = await tester.startGesture(tester.getCenter(first));
      await tester.pump(const Duration(milliseconds: 180));
      await gesture.moveTo(tester.getCenter(second));
      await pumpAnim(tester);
      await gesture.up();
      await pumpAnim(tester);

      // 隐藏宫格一并保存
      await tester.tap(find.byKey(const Key('home_grid_hide_grid-one')));
      await pumpAnim(tester);
      expect(find.byKey(const Key('home_grid_item_grid-one')), findsNothing);

      await tester.tap(find.byKey(const Key('home_edit_fab_save')));
      await tester.pumpAndSettle();

      expect(store.value.gridOrder.first, 'grid-two');
      expect(store.value.hiddenGridIds, {'grid-one'});
    });

    testWidgets('320dp 窄屏放大字号编辑态无溢出（深色主题冒烟）', (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final registry = AppRegistry(apps);
      final store = HomeCardLayoutStore(fileProvider: () async => null);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 740),
            textScaler: TextScaler.linear(1.3),
          ),
          child: MaterialApp(
            theme: ThemeData.dark().copyWith(
              extensions: const [AppPalette.dark],
            ),
            home: HomePage(registry: registry, cardLayoutStore: store),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));

      await tester.scrollUntilVisible(
        find.byKey(const Key('home_edit_cards_button')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('home_edit_cards_button')));
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
    });
  });
}
