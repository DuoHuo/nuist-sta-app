import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_info.dart';
import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/colors.dart';
import '../../core/home/home_card_layout_store.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/weather/weather_alert_banner.dart';
import '../../core/weather/weather_controller.dart';
import '../../core/weather/weather_home_banner.dart';
import '../../mini_apps/registry.dart';
import '../announcement/announcement_controller.dart';
import '../announcement/announcement_overlay.dart';
import '../deferred_while_hidden.dart';
import '../update/update_controller.dart';
import 'app_grid_item.dart';
import 'home_drag_coordinator.dart';
import 'home_edit_motion.dart';
import 'home_edit_widgets.dart';
import 'home_hidden_picker_sheet.dart';

/// 首页：校园天气 + 小程序信息卡片（支持原地排序、半宽 1:1 / 全宽切换与显隐）+ 小程序宫格。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.updates,
    this.announcements,
    this.registry,
    this.weather,
    this.cardLayoutStore,
  });

  /// 测试和宿主可注入同一更新控制器；默认使用应用单例。
  final UpdateController? updates;
  final AnnouncementController? announcements;
  final AppRegistry? registry;
  final WeatherController? weather;
  final HomeCardLayoutStore? cardLayoutStore;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static final _alwaysEnabled = ValueNotifier<bool>(true);

  HomeCardLayoutStore get _cardLayoutStore =>
      widget.cardLayoutStore ?? HomeCardLayoutStore.instance;

  AppRegistry get _registry => widget.registry ?? appRegistry;

  late final ScrollController _scrollController;
  late final HomeFlipCoordinator _flipCoordinator;
  late final HomeDragCoordinator _dragCoordinator;

  HomeCardLayoutStore? _draftStore;
  HomeCardLayout? _initialDraft;
  HomeCardLayout? _dragBaseLayout;
  bool _editing = false;
  bool _confirmingDiscard = false;
  Set<String> _frameTargetKeys = const {};

  HomeCardLayoutStore get _activeLayoutStore =>
      _editing ? _draftStore! : _cardLayoutStore;

  bool get _hasUnsavedChanges =>
      _editing && _draftStore != null && _draftStore!.value != _initialDraft;

  double get _currentScrollOffset =>
      _scrollController.hasClients ? _scrollController.offset : 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController = ScrollController();
    _flipCoordinator = HomeFlipCoordinator();
    _dragCoordinator = HomeDragCoordinator(
      vsync: this,
      scrollController: _scrollController,
      onDragBegin: _handleDragBegin,
      onApplyPreview: _handleDragApplyPreview,
      onRevertPreview: _handleDragRevertPreview,
      onDragEnd: _handleDragEnd,
    );
    _cardLayoutStore.load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppNavigation.isVisibleOf(context) && _dragCoordinator.isDragging) {
      _dragCoordinator.cancelDrag();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _dragCoordinator.isDragging) {
      _dragCoordinator.cancelDrag();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dragCoordinator.dispose();
    _flipCoordinator.clear();
    _scrollController.dispose();
    super.dispose();
  }

  /// 天气与首页卡片并行刷新，所有来源结束后再反馈一次。
  Future<RefreshBatch> _refreshAll() {
    final apps = _registry.apps;
    return SilentRefresh.runAll(
      'shell.home',
      {
        'weather': () =>
            (widget.weather ?? WeatherController.instance).refresh(force: true),
        for (final app in apps)
          app.id: ?(app.effectiveHomeCard?.onRefresh ?? app.onHomeRefresh),
      },
      labels: {'weather': '天气', for (final app in apps) app.id: app.label},
    );
  }

  HomeCardLayout _resolvedSavedLayout() =>
      _cardLayoutStore.value.reconcile(_registry.apps);

  void _enterEditMode() {
    if (_editing) return;
    final snapshot = _resolvedSavedLayout();
    setState(() {
      _initialDraft = snapshot;
      _draftStore = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: snapshot,
      );
      _editing = true;
    });
  }

  Future<void> _saveEditMode() async {
    final draft = _draftStore;
    if (draft == null) return;
    _dragCoordinator.cancelDrag();
    final reconciled = draft.value.reconcile(_registry.apps);
    await _cardLayoutStore.save(reconciled);
    if (!mounted) return;
    setState(() {
      _editing = false;
      _draftStore = null;
      _initialDraft = null;
      _dragBaseLayout = null;
    });
  }

  Future<void> _requestExitEditMode() async {
    if (!_editing || _confirmingDiscard) return;
    _dragCoordinator.cancelDrag();
    if (!_hasUnsavedChanges) {
      setState(() {
        _editing = false;
        _draftStore = null;
        _initialDraft = null;
        _dragBaseLayout = null;
      });
      return;
    }
    _confirmingDiscard = true;
    final discard = await showMiuixConfirmDialog(
      context,
      title: '放弃未保存的调整？',
      message: '退出后不会保留刚才的改动。',
      confirmLabel: '放弃',
      cancelLabel: '继续整理',
      destructive: true,
      useRootNavigator: true,
    );
    _confirmingDiscard = false;
    if (!mounted || !discard) return;
    setState(() {
      _editing = false;
      _draftStore = null;
      _initialDraft = null;
      _dragBaseLayout = null;
    });
  }

  /// 在草稿变更前捕获 FLIP 位置，变更后下一帧平滑补间。
  void _runWithFlip(VoidCallback mutate, {String? skipFlipId}) {
    _flipCoordinator.capture(_currentScrollOffset);
    mutate();
    _flipCoordinator.schedulePlay(
      readScrollOffset: () => _currentScrollOffset,
      skipId: skipFlipId,
    );
  }

  String _flipIdForPayload(HomeDragPayload payload) => switch (payload.kind) {
    HomeDragKind.weatherSection =>
      'section:${HomeDragCoordinator.weatherSectionId}',
    HomeDragKind.fullCard || HomeDragKind.compactCard => 'card:${payload.id}',
    HomeDragKind.gridSection => 'section:${HomeDragCoordinator.gridSectionId}',
    HomeDragKind.gridItem => 'grid:${payload.id}',
  };

  void _handleDragBegin(HomeDragPayload payload) {
    final draft = _draftStore;
    if (draft == null) return;
    _dragBaseLayout = draft.value.reconcile(_registry.apps);
  }

  bool _handleDragApplyPreview(HomeDragPayload payload, HomeDropTarget target) {
    final draft = _draftStore;
    final base = _dragBaseLayout;
    if (draft == null || base == null) return false;
    final apps = _registry.apps;
    final HomeCardLayout next;
    switch (target) {
      case HomeGridItemDropTarget(:final appId):
        final visible = base.visibleGridIds;
        final targetIdx = visible.indexOf(appId);
        if (targetIdx < 0) return false;
        next = base.reorderingGrid(apps, payload.id, targetIdx);
      case HomeHalfSlotDropTarget(:final sectionIndex, :final side):
        next = base.placingCardInHalfSlot(apps, payload.id, sectionIndex, side);
      case HomeSectionDropTarget(:final sectionIndex):
        if (payload.kind == HomeDragKind.weatherSection) {
          final fromIdx = base.sections.indexWhere(
            (s) => s is HomeWeatherSection,
          );
          if (fromIdx < 0) return false;
          next = base.movingSection(apps, fromIdx, sectionIndex);
        } else if (payload.kind == HomeDragKind.gridSection) {
          final fromIdx = base.sections.indexWhere((s) => s is HomeGridSection);
          if (fromIdx < 0) return false;
          next = base.movingSection(apps, fromIdx, sectionIndex);
        } else {
          next = base.movingCardToSectionIndex(apps, payload.id, sectionIndex);
        }
    }
    if (next == draft.value) return false;
    _runWithFlip(
      () => draft.save(next),
      skipFlipId: _flipIdForPayload(payload),
    );
    return true;
  }

  bool _handleDragRevertPreview(HomeDragPayload payload) {
    final draft = _draftStore;
    final base = _dragBaseLayout;
    if (draft == null || base == null || draft.value == base) return false;
    _runWithFlip(
      () => draft.save(base),
      skipFlipId: _flipIdForPayload(payload),
    );
    return true;
  }

  void _handleDragEnd(HomeDragPayload payload, {required bool cancelled}) {
    _dragBaseLayout = null;
  }

  Future<void> _openHiddenPicker(
    BuildContext context, {
    int? halfSlotSectionIndex,
    HalfSlotSide? halfSlotSide,
  }) async {
    final draft = _draftStore;
    if (draft == null) return;
    final apps = _registry.apps;
    final reconciled = draft.value.reconcile(apps);
    final cardRegistry = <String, AppManifest>{
      for (final app in apps)
        if (app.effectiveHomeCard != null) app.id: app,
    };
    final gridRegistry = <String, AppManifest>{
      for (final app in apps)
        if (app.showInHomeGrid) app.id: app,
    };
    final compactOnly = halfSlotSectionIndex != null && halfSlotSide != null;

    final result = await showHomeHiddenPickerSheet(
      context,
      layout: reconciled,
      cardRegistry: cardRegistry,
      gridRegistry: gridRegistry,
      compactCardOnly: compactOnly,
    );
    if (!mounted || result == null) return;

    switch (result) {
      case PickHiddenWeather():
        _runWithFlip(() => draft.restoreWeatherToDefault(apps));
      case PickHiddenCard(:final cardId):
        _runWithFlip(() {
          if (compactOnly) {
            draft.restoreCardToHalfSlot(
              apps,
              cardId,
              halfSlotSectionIndex,
              halfSlotSide,
            );
          } else {
            draft.restoreCardAt(apps, cardId);
          }
        });
      case PickHiddenGridApp(:final appId):
        _runWithFlip(() => draft.setGridVisible(apps, appId, true));
    }
  }

  /// 进入小程序；声明了 [AppManifest.entryNotice] 时先弹确认，点「继续」才进入。
  Future<void> _openApp(BuildContext context, AppManifest app) async {
    if (_editing) return;
    if (app.entryNotice case final notice?) {
      final shouldShow = await notice.shouldShow?.call() ?? true;
      if (!context.mounted) return;
      if (shouldShow) {
        final proceed = await showMiuixConfirmDialog(
          context,
          title: notice.title,
          message: notice.message,
          confirmLabel: '继续',
          useRootNavigator: true,
        );
        if (!proceed || !context.mounted) return;
      }
    }
    if (!context.mounted) return;
    AppNavigation.push(context, '/apps/${app.id}');
  }

  Widget _wrapEditableCardSurface(AppPalette palette, Widget child) {
    final body = IgnorePointer(ignoring: _editing, child: child);
    if (!_editing) return body;
    return Stack(
      children: [
        body,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: palette.isDark
                      ? Colors.white.withValues(alpha: 0.09)
                      : palette.divider.withValues(alpha: 0.75),
                  width: 1,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildWeatherSection({
    required BuildContext context,
    required WeatherController weatherController,
    required List<AppManifest> allApps,
    required AppPalette palette,
  }) {
    final slotKey = _dragCoordinator.slotKeyFor(
      'section:${HomeDragCoordinator.weatherSectionId}',
    );
    final rawBanner = _wrapEditableCardSurface(
      palette,
      WeatherHomeBanner(
        controller: weatherController,
        enabledListenable: _alwaysEnabled,
        bottomSpacing: 0,
        showPlaceholderWhenEmpty: _editing,
      ),
    );

    final isDragged = _dragCoordinator.isWeatherSectionDragging;
    final draggable = KeyedSubtree(
      key: slotKey,
      child: HomeDragStarter(
        coordinator: _dragCoordinator,
        payload: const HomeDragPayload(
          kind: HomeDragKind.weatherSection,
          id: HomeDragCoordinator.weatherSectionId,
        ),
        sourceKey: slotKey,
        editing: _editing,
        onEnterEdit: _enterEditMode,
        feedbackBuilder: (_, _) => IgnorePointer(
          child: WeatherHomeBanner(
            controller: weatherController,
            enabledListenable: _alwaysEnabled,
            bottomSpacing: 0,
            showPlaceholderWhenEmpty: true,
          ),
        ),
        child: isDragged ? HomeDragGhostBox(child: rawBanner) : rawBanner,
      ),
    );

    final framed = HomeCardEditFrame(
      cardId: 'weather',
      title: '校园天气',
      editing: _editing,
      showButtons: !isDragged,
      size: HomeCardSize.full,
      canToggleSize: false,
      onToggleSize: () {},
      onHide: () => _runWithFlip(() => _draftStore?.hideWeather(allApps)),
      child: draggable,
    );

    return HomeFlipBox(
      coordinator: _flipCoordinator,
      flipId: 'section:${HomeDragCoordinator.weatherSectionId}',
      child: isDragged
          ? framed
          : HomeWiggleBox(
              itemId: 'section:${HomeDragCoordinator.weatherSectionId}',
              paused: isDragged,
              fallbackWidth: 340,
              child: framed,
            ),
    );
  }

  Widget _buildCardContent(AppManifest app, HomeCardSize size, int delayIndex) {
    final contribution = app.effectiveHomeCard!;
    return DeferredWhileHidden(
      key: ValueKey('home_card_content_${app.id}'),
      delay: Duration(milliseconds: 1200 + delayIndex * 150),
      builder: (context) => contribution.builder(context, size),
    );
  }

  Widget _buildEditableCard({
    required BuildContext context,
    required AppManifest app,
    required HomeCardSize size,
    required int delayIndex,
    required List<AppManifest> allApps,
    required AppPalette palette,
    required Set<String> targetKeys,
    int? halfSectionIndex,
    HalfSlotSide? halfSide,
  }) {
    final contribution = app.effectiveHomeCard!;
    final slotKey = _dragCoordinator.slotKeyFor('card:${app.id}');
    final kind = size == HomeCardSize.compact
        ? HomeDragKind.compactCard
        : HomeDragKind.fullCard;

    if (halfSectionIndex != null && halfSide != null) {
      final halfKey = 'half:$halfSectionIndex:${halfSide.name}';
      targetKeys.add(halfKey);
      _dragCoordinator.registerTarget(
        halfKey,
        slotKey,
        HomeHalfSlotDropTarget(halfSectionIndex, halfSide),
      );
    }

    final rawCard = _wrapEditableCardSurface(
      palette,
      _buildCardContent(app, size, delayIndex),
    );

    final isDragged = _dragCoordinator.isCardDragging(app.id);
    Widget draggable = KeyedSubtree(
      key: slotKey,
      child: HomeDragStarter(
        coordinator: _dragCoordinator,
        payload: HomeDragPayload(kind: kind, id: app.id),
        sourceKey: slotKey,
        editing: _editing,
        onEnterEdit: _enterEditMode,
        feedbackBuilder: (overlayContext, _) =>
            IgnorePointer(child: contribution.builder(overlayContext, size)),
        child: isDragged ? HomeDragGhostBox(child: rawCard) : rawCard,
      ),
    );
    if (size == HomeCardSize.compact) {
      draggable = AspectRatio(aspectRatio: 1, child: draggable);
    }

    final framed = HomeCardEditFrame(
      cardId: app.id,
      title: app.label,
      editing: _editing,
      showButtons: !isDragged,
      size: size,
      canToggleSize: contribution.supportedSizes.length > 1,
      onToggleSize: () =>
          _runWithFlip(() => _draftStore?.toggleCardSize(allApps, app.id)),
      onHide: () => _runWithFlip(() => _draftStore?.hideCard(allApps, app.id)),
      child: draggable,
    );

    return HomeFlipBox(
      coordinator: _flipCoordinator,
      flipId: 'card:${app.id}',
      child: isDragged
          ? framed
          : HomeWiggleBox(
              itemId: 'card:${app.id}',
              paused: isDragged,
              fallbackWidth: size == HomeCardSize.compact ? 168 : 340,
              child: framed,
            ),
    );
  }

  Widget _buildGridItem({
    required BuildContext context,
    required AppManifest app,
    required List<AppManifest> allApps,
    required Set<String> targetKeys,
  }) {
    final slotKey = _dragCoordinator.slotKeyFor('grid:${app.id}');
    final targetKey = 'grid_target:${app.id}';
    targetKeys.add(targetKey);
    _dragCoordinator.registerTarget(
      targetKey,
      slotKey,
      HomeGridItemDropTarget(app.id),
    );

    final item = AppGridItem(
      key: Key('home_grid_item_${app.id}'),
      app: app,
      enabled: !_editing,
      onTap: () => _openApp(context, app),
      iconBadge: _editing
          ? HomeGridDeleteBadge(
              appId: app.id,
              label: app.label,
              onTap: () => _runWithFlip(
                () => _draftStore?.setGridVisible(allApps, app.id, false),
              ),
            )
          : null,
    );

    if (!_editing) {
      return KeyedSubtree(key: slotKey, child: item);
    }

    final isDragged = _dragCoordinator.isGridItemDragging(app.id);
    final visual = isDragged
        ? Opacity(opacity: 0.22, child: item)
        : HomeWiggleBox(
            itemId: 'grid:${app.id}',
            paused: isDragged,
            fallbackWidth: 72,
            edgeDisplacement: 1.0,
            child: item,
          );

    return HomeFlipBox(
      coordinator: _flipCoordinator,
      flipId: 'grid:${app.id}',
      child: KeyedSubtree(
        key: slotKey,
        child: HomeDragStarter(
          coordinator: _dragCoordinator,
          payload: HomeDragPayload(kind: HomeDragKind.gridItem, id: app.id),
          sourceKey: slotKey,
          editing: _editing,
          editDelay: const Duration(milliseconds: 100),
          onEnterEdit: _enterEditMode,
          feedbackBuilder: (_, _) => IgnorePointer(
            child: AppGridItem(app: app, enabled: false, onTap: () {}),
          ),
          child: visual,
        ),
      ),
    );
  }

  Widget _buildGridSection({
    required BuildContext context,
    required HomeCardLayout layout,
    required AppRegistry registry,
    required AppPalette palette,
    required Set<String> targetKeys,
  }) {
    final gridById = <String, AppManifest>{
      for (final app in registry.homeGridApps) app.id: app,
    };
    final visibleGridApps = <AppManifest>[
      for (final id in layout.visibleGridIds) ?gridById[id],
    ];

    Widget buildCardSurface({required bool forFeedback}) {
      final inner = Container(
        key: forFeedback ? null : const Key('home_grid_section'),
        // AppGridItem 图标上方自带 7dp 角标槽位，这里收紧顶距与行距 7dp 以保持原视觉 16dp 间距。
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 16),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(12),
          border: _editing && !forFeedback
              ? Border.all(
                  color: palette.isDark
                      ? Colors.white.withValues(alpha: 0.10)
                      : palette.divider.withValues(alpha: 0.9),
                  width: 1,
                )
              : null,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final labelSize = MediaQuery.textScalerOf(context).scale(12);
            final columns = (constraints.maxWidth / math.max(46, labelSize * 3))
                .floor()
                .clamp(1, 4);
            final rowCount = (visibleGridApps.length + columns - 1) ~/ columns;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (visibleGridApps.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      '暂无显示的小程序，点击下方 + 可重新添加',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.hint, fontSize: 13),
                    ),
                  )
                else
                  for (var row = 0; row < rowCount; row++) ...[
                    if (row > 0) const SizedBox(height: 9),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var col = 0; col < columns; col++)
                          if (row * columns + col < visibleGridApps.length)
                            Expanded(
                              child: forFeedback
                                  ? AppGridItem(
                                      app: visibleGridApps[row * columns + col],
                                      enabled: false,
                                      onTap: () {},
                                    )
                                  : _buildGridItem(
                                      context: context,
                                      app: visibleGridApps[row * columns + col],
                                      allApps: registry.apps,
                                      targetKeys: targetKeys,
                                    ),
                            )
                          else
                            const Spacer(),
                      ],
                    ),
                  ],
              ],
            );
          },
        ),
      );

      // 编辑态仅在左上角叠加拖动图标，不改变宫格内部边距与高度。
      if (!_editing || forFeedback) return inner;
      return Stack(
        children: [
          inner,
          Positioned(
            top: 6,
            left: 5,
            child: IgnorePointer(
              child: Icon(
                Icons.drag_indicator_rounded,
                key: const Key('home_grid_drag_icon'),
                size: 15,
                color: palette.hint.withValues(alpha: 0.72),
              ),
            ),
          ),
        ],
      );
    }

    final slotKey = _dragCoordinator.slotKeyFor(
      'section:${HomeDragCoordinator.gridSectionId}',
    );
    final surface = buildCardSurface(forFeedback: false);
    final isDragged = _dragCoordinator.isGridSectionDragging;
    final visual = isDragged
        ? HomeDragGhostBox(child: surface)
        : HomeWiggleBox(
            itemId: 'section:${HomeDragCoordinator.gridSectionId}',
            paused: isDragged || _dragCoordinator.isDragging,
            fallbackWidth: 340,
            edgeDisplacement: 1.0,
            child: surface,
          );

    return HomeFlipBox(
      coordinator: _flipCoordinator,
      flipId: 'section:${HomeDragCoordinator.gridSectionId}',
      child: Padding(
        padding: const EdgeInsets.only(
          top: kHomeEditBadgeBleed,
          right: kHomeEditBadgeBleed,
        ),
        child: KeyedSubtree(
          key: slotKey,
          child: HomeDragStarter(
            coordinator: _dragCoordinator,
            payload: const HomeDragPayload(
              kind: HomeDragKind.gridSection,
              id: HomeDragCoordinator.gridSectionId,
            ),
            sourceKey: slotKey,
            editing: _editing,
            editDelay: const Duration(milliseconds: 140),
            onEnterEdit: _enterEditMode,
            feedbackBuilder: (_, _) =>
                IgnorePointer(child: buildCardSurface(forFeedback: true)),
            child: visual,
          ),
        ),
      ),
    );
  }

  Widget? _buildSection({
    required BuildContext context,
    required int sectionIndex,
    required HomeSection section,
    required HomeCardLayout layout,
    required AppRegistry registry,
    required WeatherController weatherController,
    required Map<String, AppManifest> cardById,
    required bool hasHiddenCompactCards,
    required AppPalette palette,
    required int Function() nextDelayIndex,
    required Set<String> targetKeys,
  }) {
    final sectionKey = _dragCoordinator.slotKeyFor('sec_row:$sectionIndex');
    Widget content;
    switch (section) {
      case HomeWeatherSection():
        // 非编辑态下无新鲜实况数据时不占位、不留间距。
        if (!_editing && !weatherController.isRealtimeFresh) {
          return null;
        }
        content = _buildWeatherSection(
          context: context,
          weatherController: weatherController,
          allApps: registry.apps,
          palette: palette,
        );
      case HomeFullCardSection(:final appId):
        final app = cardById[appId];
        if (app == null) return null;
        content = _buildEditableCard(
          context: context,
          app: app,
          size: HomeCardSize.full,
          delayIndex: nextDelayIndex(),
          allApps: registry.apps,
          palette: palette,
          targetKeys: targetKeys,
        );
      case HomeHalfRowSection(:final leftId, :final rightId):
        Widget buildHalfSlot(String? cardId, HalfSlotSide side) {
          final app = cardId == null ? null : cardById[cardId];
          if (app != null) {
            return _buildEditableCard(
              context: context,
              app: app,
              size: HomeCardSize.compact,
              delayIndex: nextDelayIndex(),
              allApps: registry.apps,
              palette: palette,
              targetKeys: targetKeys,
              halfSectionIndex: sectionIndex,
              halfSide: side,
            );
          }
          final emptySlotKey = _dragCoordinator.slotKeyFor(
            'empty_half:$sectionIndex:${side.name}',
          );
          final halfTargetKey = 'half:$sectionIndex:${side.name}';
          targetKeys.add(halfTargetKey);
          _dragCoordinator.registerTarget(
            halfTargetKey,
            emptySlotKey,
            HomeHalfSlotDropTarget(sectionIndex, side),
          );
          final highlighted =
              _dragCoordinator.hoveredHalfSlotKey ==
              HomeDragCoordinator.halfSlotKey(sectionIndex, side);
          return Padding(
            padding: const EdgeInsets.only(
              top: kHomeEditBadgeBleed,
              right: kHomeEditBadgeBleed,
            ),
            child: KeyedSubtree(
              key: emptySlotKey,
              child: HomeHalfSlotPlaceholder(
                key: Key('home_half_empty_${sectionIndex}_${side.name}'),
                editing: _editing,
                hasHiddenCompactCards: hasHiddenCompactCards,
                highlighted: highlighted,
                onTapAdd: () => _openHiddenPicker(
                  context,
                  halfSlotSectionIndex: sectionIndex,
                  halfSlotSide: side,
                ),
              ),
            ),
          );
        }

        // 左槽自带 right: 12 透明槽位，天然形成两张 1:1 卡片之间精确 12dp 水平间距。
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: buildHalfSlot(leftId, HalfSlotSide.left)),
            Expanded(child: buildHalfSlot(rightId, HalfSlotSide.right)),
          ],
        );
      case HomeGridSection():
        content = _buildGridSection(
          context: context,
          layout: layout,
          registry: registry,
          palette: palette,
          targetKeys: targetKeys,
        );
    }

    final targetKey = 'section:$sectionIndex';
    targetKeys.add(targetKey);
    _dragCoordinator.registerTarget(
      targetKey,
      sectionKey,
      HomeSectionDropTarget(sectionIndex),
    );

    return KeyedSubtree(key: sectionKey, child: content);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final registry = _registry;
    final updateController = widget.updates ?? UpdateController.instance;
    final weatherController = widget.weather ?? WeatherController.instance;
    final wide = AppNavigationScope.maybeOf(context)?.wide ?? false;
    final desktop = AppNavigationScope.desktopOf(context);
    final homeCardApps = [
      for (final app in registry.apps)
        if (app.hasHomeCard) app,
    ];
    final hasHomeCards = homeCardApps.isNotEmpty;
    final cardById = <String, AppManifest>{
      for (final app in registry.apps)
        if (app.effectiveHomeCard != null) app.id: app,
    };

    return PopScope(
      key: const Key('home_edit_pop_scope'),
      canPop: desktop || !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !desktop && _editing) {
          _requestExitEditMode();
        }
      },
      child: Scaffold(
        appBar: desktop
            ? null
            : AppBar(
                leading: _editing
                    ? IconButton(
                        key: const Key('home_edit_cancel_button'),
                        icon: const Icon(Icons.close_rounded),
                        tooltip: '退出整理',
                        onPressed: _requestExitEditMode,
                      )
                    : null,
                title: Text(_editing ? '整理首页' : kAppName),
                actions: [
                  if (_editing && _draftStore != null)
                    ListenableBuilder(
                      listenable: _draftStore!,
                      builder: (context, _) {
                        final reconciled = _draftStore!.value.reconcile(
                          registry.apps,
                        );
                        final isDefault =
                            reconciled ==
                            HomeCardLayout.defaultFor(registry.apps);
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: TextButton(
                            key: const Key('home_edit_reset_default'),
                            onPressed: isDefault
                                ? null
                                : () => _runWithFlip(
                                    () => _draftStore?.resetToDefault(
                                      registry.apps,
                                    ),
                                  ),
                            style: TextButton.styleFrom(
                              foregroundColor: palette.accent,
                              disabledForegroundColor: palette.hint.withValues(
                                alpha: 0.55,
                              ),
                            ),
                            child: const Text(
                              '恢复默认',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        );
                      },
                    )
                  else if (!_editing && !wide)
                    AnnouncementBell(
                      updates: updateController,
                      controller: widget.announcements,
                    ),
                ],
              ),
        body: ListenableBuilder(
          listenable: weatherController,
          builder: (context, child) => AnnouncementOverlay(
            controller: widget.announcements,
            updates: updateController,
            priorityBanner: weatherController.topBannerAlert == null
                ? null
                : WeatherAlertBanner(controller: weatherController),
            child: child!,
          ),
          child: desktop
              ? _desktopHome(context, registry, homeCardApps)
              : ListenableBuilder(
                  listenable: Listenable.merge([
                    _activeLayoutStore,
                    _dragCoordinator,
                    weatherController,
                  ]),
                  builder: (context, _) {
                    final reconciled = _editing
                        ? _activeLayoutStore.value.reconcile(registry.apps)
                        : _resolvedSavedLayout();
                    final hasHiddenCompactCards = reconciled.hiddenCards.any(
                      (entry) =>
                          cardById[entry.id]?.effectiveHomeCard?.supportedSizes
                              .contains(HomeCardSize.compact) ??
                          false,
                    );
                    final hiddenCount =
                        (reconciled.weatherHidden ? 1 : 0) +
                        reconciled.hiddenCards.length +
                        reconciled.hiddenGridIds.length;
                    var delayIndex = 0;
                    final targetKeys = <String>{};

                    final sectionWidgets = <Widget>[];
                    for (var i = 0; i < reconciled.sections.length; i++) {
                      final built = _buildSection(
                        context: context,
                        sectionIndex: i,
                        section: reconciled.sections[i],
                        layout: reconciled,
                        registry: registry,
                        weatherController: weatherController,
                        cardById: cardById,
                        hasHiddenCompactCards: hasHiddenCompactCards,
                        palette: palette,
                        nextDelayIndex: () => delayIndex++,
                        targetKeys: targetKeys,
                      );
                      if (built != null) {
                        sectionWidgets.add(built);
                      }
                    }

                    // 保持单一 SingleChildScrollView + PullToRefresh 树形结构稳定，
                    // 切换编辑态时不重挂载滚动容器，彻底保持当前滚动位置。
                    // 每个区块自带 top/right 各 12dp 悬浮槽位（同时构成精确 12dp 间距），
                    // 因此外层只需 left: 16, top: 2, right: 4 即可得到视觉上 16/14/16 的标准边距。
                    final scrollView = SingleChildScrollView(
                      controller: _scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        16,
                        2,
                        16 - kHomeEditBadgeBleed,
                        (_editing ? 96 : 16) +
                            MediaQuery.paddingOf(context).bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...sectionWidgets,
                          if (_editing && hiddenCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: kHomeEditBadgeBleed,
                                right: kHomeEditBadgeBleed,
                              ),
                              child: HomeBottomAddPlaceholder(
                                hasHiddenItems: true,
                                onTap: () => _openHiddenPicker(context),
                              ),
                            )
                          else if (!_editing &&
                              (hasHomeCards || reconciled.hasWeatherSection))
                            Padding(
                              padding: const EdgeInsets.only(
                                top: kHomeEditBadgeBleed,
                                right: kHomeEditBadgeBleed,
                              ),
                              child: Center(
                                child: TextButton.icon(
                                  key: const Key('home_edit_cards_button'),
                                  onPressed: _enterEditMode,
                                  icon: Icon(
                                    Icons.tune_outlined,
                                    size: 16,
                                    color: palette.hint,
                                  ),
                                  label: Text(
                                    '整理首页',
                                    style: TextStyle(
                                      color: palette.hint,
                                      fontSize: 13,
                                    ),
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: palette.hint,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );

                    _frameTargetKeys = targetKeys;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _dragCoordinator.pruneTargets(_frameTargetKeys);
                      }
                    });

                    return HomeWiggleScope(
                      active: _editing,
                      child: Stack(
                        children: [
                          PullToRefresh.batch(
                            enabled: !_editing,
                            onRefresh: _refreshAll,
                            child: scrollView,
                          ),
                          Positioned(
                            right: 20,
                            bottom: 20 + MediaQuery.paddingOf(context).bottom,
                            child: IgnorePointer(
                              ignoring: !_editing,
                              child: AnimatedSlide(
                                offset: _editing
                                    ? Offset.zero
                                    : const Offset(0, 0.4),
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                child: AnimatedOpacity(
                                  opacity: _editing ? 1 : 0,
                                  duration: const Duration(milliseconds: 180),
                                  child: HomeEditFloatingActions(
                                    hiddenCount: hiddenCount,
                                    onOpenHidden: () =>
                                        _openHiddenPicker(context),
                                    onSave: _saveEditMode,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }

  Widget _desktopHome(
    BuildContext context,
    AppRegistry apps,
    List<AppManifest> cards,
  ) {
    final palette = AppPalette.of(context);
    const priority = [
      'free-classroom',
      'library',
      'electricity',
      'campus-map',
      'timetable',
      'exam-schedule',
      'sunshine-run',
      'bulletin',
    ];
    final services = {for (final app in apps.homeGridApps) app.id: app};
    final ordered = [
      for (final id in priority) ?services.remove(id),
      ...services.values,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 0, 0, 24),
      children: [
        for (final app in cards.where((app) => app.id == 'timetable'))
          DeferredWhileHidden(
            key: ValueKey(app.id),
            delay: const Duration(milliseconds: 1200),
            builder: (context) =>
                app.effectiveHomeCard!.builder(context, HomeCardSize.full),
          ),
        if (ordered.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Material(
              color: palette.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: BorderSide(color: palette.divider),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '校园服务',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    AdaptiveCardGrid(
                      maxColumns: 4,
                      minItemWidth:
                          56 + MediaQuery.textScalerOf(context).scale(65),
                      spacing: 4,
                      runSpacing: 5,
                      children: [
                        for (final app in ordered)
                          AppGridItem(
                            app: app,
                            onTap: () => _openApp(context, app),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        // 订阅公告放在学习栏，保留电费、近期考试和后续注册的首页卡片。
        for (final (i, app) in cards.indexed)
          if (app.id != 'timetable' && app.id != 'bulletin')
            Padding(
              key: ValueKey(app.id),
              padding: const EdgeInsets.only(top: 14),
              child: DeferredWhileHidden(
                delay: Duration(milliseconds: 1200 + i * 150),
                builder: (context) =>
                    app.effectiveHomeCard!.builder(context, HomeCardSize.full),
              ),
            ),
      ],
    );
  }
}
