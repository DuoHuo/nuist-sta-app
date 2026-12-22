import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/home/home_card_layout_store.dart';
import '../../core/home/windows_layout.dart';
import '../../core/layout/app_pane_layout.dart';

/// 可移动的概览单元。学业摘要和三个查询入口作为同一个面板移动。
class BoardCard {
  const BoardCard(
    this.id,
    this.label, {
    this.home,
    this.study = const [],
    this.span = 4,
    this.height = 0,
    this.right = false,
    this.minimum = 260,
    this.quarter = false,
  });
  final String id;
  final String label;
  final AppManifest? home;
  final List<AppManifest> study;
  final int span;
  final int height;
  final bool right;
  final double minimum;
  final bool quarter;

  static const gridId = 'services';
  static const summaryId = 'summary';
  WindowsSlot get initial =>
      (id: id, right: right, span: 0, height: 0, hidden: false);

  /// 旧版隐藏信息和自定义顺序只用来生成初始值。桌面草稿可以单独覆盖它们。
  static List<BoardCard> catalog(
    AppRegistry registry,
    HomeCardLayout original,
  ) {
    final apps = registry.apps;
    final layout = original.windowsOverview(apps, wide: false);
    final sidebarIds = original
        .windowsSidebar(apps)
        .map((app) => app.id)
        .toSet();
    final cards = <BoardCard>[];
    final side = <BoardCard>[];
    final registered = {for (final app in apps) app.id: app};
    void add(String? id) {
      final app = registered[id];
      final config = app?.effectiveHomeCard;
      if (config == null || app == null) return;
      final slim = config.windowsQuarter;
      final sidebar = sidebarIds.contains(id);
      final card = BoardCard(
        'home:${app.id}',
        app.label,
        home: app,
        span: layout.visibleSizeOf(app.id) == HomeCardSize.compact ? 2 : 4,
        height: slim
            ? 150
            : config.windowsPosition == WindowsCardPosition.sidebar
            ? 180
            : 0,
        right: sidebar,
        quarter: slim,
        minimum: slim
            ? 166
            : config.windowsPosition == WindowsCardPosition.agenda
            ? 360
            : 245,
      );
      (sidebar ? side : cards).add(card);
    }

    for (final section in layout.sections) {
      switch (section) {
        case HomeFullCardSection(:final appId):
          add(appId);
        case HomeHalfRowSection(:final leftId, :final rightId):
          add(leftId);
          add(rightId);
        case HomeGridSection():
          cards.add(const BoardCard(gridId, '校园服务', minimum: 224));
        case HomeWeatherSection():
          break;
      }
    }
    for (final hidden in layout.hiddenCards) {
      add(hidden.id);
    }
    final summaries = <AppManifest>[];
    final standard = <BoardCard>[];
    for (final app in registry.studyApps) {
      final group = app.studyCard!.group;
      if (group == StudyCardGroup.academicSummary) {
        summaries.add(app);
      } else {
        final header = group == StudyCardGroup.header;
        (header ? cards : standard).add(
          BoardCard(
            'study:${app.id}',
            app.label,
            study: [app],
            right: true,
            height: 140,
            minimum: header ? 270 : 230,
          ),
        );
      }
    }
    return [
      ...cards,
      if (summaries.isNotEmpty)
        BoardCard(
          summaryId,
          '学业概览',
          study: summaries,
          right: true,
          minimum: 285,
        ),
      ...side,
      ...standard,
    ];
  }
}

/// 两个导航分支共用的编辑事务。拖动只改变草稿，保存时一次性写入。
class WindowsBoardController extends ChangeNotifier {
  WindowsBoardController(this.store) {
    split.value = store.value.windows.split;
    store.addListener(_sync);
    unawaited(store.load());
  }
  final HomeCardLayoutStore store;
  final split = ValueNotifier<double?>(null);
  HomeCardLayout? _draft;
  HomeCardLayout? _initial;
  double? _dragSplit;
  bool get editing => _draft != null;
  bool get dirty => editing && _draft != _initial;
  HomeCardLayout get current => _draft ?? store.value;
  void _sync() {
    split.value = _dragSplit ?? current.windows.split;
    notifyListeners();
  }

  @override
  void dispose() {
    store.removeListener(_sync);
    split.dispose();
    super.dispose();
  }

  WindowsLayout resolve(List<BoardCard> cards) {
    final hidden = {
      for (final entry in current.hiddenCards) 'home:${entry.id}',
    };
    return current.windows.reconcile([
      for (final card in cards)
        if (hidden.contains(card.id))
          (id: card.id, right: card.right, span: 0, height: 0, hidden: true)
        else
          card.initial,
    ]);
  }

  void begin(AppRegistry registry) {
    if (editing) return;
    final raw = store.value;
    final normalized = raw.windowsOverview(registry.apps, wide: false);
    final layout = resolve(BoardCard.catalog(registry, raw));
    _initial = _draft = raw.copyWith(
      gridOrder: normalized.gridOrder,
      hiddenGridIds: normalized.hiddenGridIds,
      windows: layout,
    );
    _sync();
  }

  void update(WindowsLayout layout) {
    if (!editing) return;
    _draft = current.copyWith(windows: layout);
    _sync();
  }

  void reset(AppRegistry registry) {
    if (!editing) return;
    _draft = const HomeCardLayout();
    final defaults = current.windowsOverview(registry.apps, wide: false);
    _draft = current.copyWith(
      gridOrder: defaults.gridOrder,
      windows: resolve(BoardCard.catalog(registry, current)),
    );
    _sync();
  }

  void finish({required bool save}) {
    final draft = _draft;
    _initial = _draft = null;
    _dragSplit = null;
    if (save && draft != null) unawaited(store.save(draft));
    _sync();
  }

  void changeGrid({required String id, String? target, bool? visible}) {
    if (!editing) return;
    final order = [...current.gridOrder];
    final hidden = {...current.hiddenGridIds};
    if (visible != null) {
      visible ? hidden.remove(id) : hidden.add(id);
    } else if (target != null && order.contains(id) && order.contains(target)) {
      final to = order.indexOf(target);
      order.remove(id);
      order.insert(to, id);
    }
    _draft = current.copyWith(gridOrder: order, hiddenGridIds: hidden);
    _sync();
  }

  void previewSplit(double value) {
    _dragSplit = value.clamp(0.25, 0.75);
    split.value = _dragSplit;
  }

  void endSplit({bool reset = false, bool cancel = false}) {
    final value = reset ? null : _dragSplit;
    _dragSplit = null;
    if (!cancel) {
      final next = WindowsLayout(slots: current.windows.slots, split: value);
      if (editing) {
        update(next);
      } else {
        unawaited(store.save(current.copyWith(windows: next)));
      }
    }
    _sync();
  }
}

/// 通过根壳共享控制器，不在小程序里保存窗口或拖动状态。
class WindowsBoardScope extends InheritedWidget {
  const WindowsBoardScope({
    super.key,
    required this.controller,
    required super.child,
  });
  final WindowsBoardController controller;
  static WindowsBoardController? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WindowsBoardScope>()
      ?.controller;
  @override
  bool updateShouldNotify(WindowsBoardScope oldWidget) =>
      oldWidget.controller != controller;
}

/// Windows 分隔条使用窗口坐标计算比例，避免拖动时手柄自身位移干扰结果。
class WindowsPaneDivider extends StatelessWidget {
  const WindowsPaneDivider({
    super.key,
    required this.controller,
    required this.layout,
  });
  final WindowsBoardController controller;
  final AppPaneLayout layout;
  @override
  Widget build(BuildContext context) {
    final available = layout.region.width - AppPaneLayout.gutter;
    return Tooltip(
      message: '拖动调整分栏，双击恢复自动比例',
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          key: const Key('windows_pane_divider'),
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () => controller.endSplit(reset: true),
          onHorizontalDragUpdate: (details) {
            final local = (context.findRenderObject()! as RenderBox)
                .globalToLocal(details.globalPosition);
            final x = layout.home!.width + local.dx - AppPaneLayout.gutter / 2;
            controller.previewSplit(
              x.clamp(
                    AppPaneLayout.minPaneWidth,
                    available - AppPaneLayout.minPaneWidth,
                  ) /
                  available,
            );
          },
          onHorizontalDragCancel: () => controller.endSplit(cancel: true),
          onHorizontalDragEnd: (_) => controller.endSplit(),
          child: Center(
            child: Container(
              width: 4,
              height: 48,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
