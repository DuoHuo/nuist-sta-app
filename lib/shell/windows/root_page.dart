part of '../root_page.dart';

/// 桌面顶栏与分栏导航。窗口缩放只重排现有分支，不重新创建路由。
class WindowsRootPage extends _Shell {
  const WindowsRootPage({
    super.key,
    required super.navigationShell,
    required super.navigation,
    required super.children,
    super.updates,
    super.announcements,
    required this.registry,
  });
  final AppRegistry registry;
  @override
  State<WindowsRootPage> createState() => _WindowsRootPageState();
}

class _WindowsRootPageState extends _ShellState<WindowsRootPage> {
  late final _board = WindowsBoardController(HomeCardLayoutStore.windows);
  @override
  void dispose() {
    _board.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BackButtonListener(
      onBackButtonPressed: widget.navigation.handleBack,
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.navigation, _board.split]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final palette = AppPalette.of(context);
            final size = constraints.biggest;

            final layout = AppPaneLayout.resolveGeometry(
              desktopSplit: _board.split.value,
              enableDesktop: true,
              size: size,
              viewPadding: MediaQuery.viewPaddingOf(context),
              displayFeatures: MediaQuery.displayFeaturesOf(context),
            );
            final navigation = widget.navigation;

            final current = navigation.updateLayout(
              wide: layout.wide,
              desktopChrome: true,
            );
            final combined =
                layout.wide &&
                navigation.isVisible(0) &&
                navigation.isVisible(1);
            final toolbarHeight = DesktopToolbar.heightOf(
              context,
              overview: combined,
            );
            final region = layout.region;
            final safeRects = <int, Rect>{
              if (combined) ...{
                0: layout.home!,
                1: layout.study!,
              } else
                current: region,
            };
            // 面板背景延伸到系统栏下方，内容避让交给面板内的系统内边距。
            final effectiveToolbarHeight = math.min(
              toolbarHeight,
              layout.windowRegion.height,
            );
            Rect paneRect(Rect rect) => Rect.fromLTRB(
              rect.left,
              math.min(rect.bottom, rect.top + effectiveToolbarHeight),
              rect.right,
              rect.bottom,
            );
            final singleRect = paneRect(region);
            final rects = <int, Rect>{
              for (final entry in safeRects.entries)
                entry.key: paneRect(entry.value),
            };
            // 桌面详情只占用当前导航器。另一栏在后台保持概览尺寸，
            // 避免卡片在被遮挡时铺满窗口，返回时又要重新换行和修正滚动位置。
            Rect branchRect(int index) {
              final visible = rects[index];
              if (visible != null) return visible;
              if (!layout.wide ||
                  index == 2 ||
                  navigation.hasVisibleDetails(index)) {
                return singleRect;
              }
              final pane = index == 0 ? layout.home! : layout.study!;
              final top =
                  pane.top + DesktopToolbar.heightOf(context, overview: true);
              return Rect.fromLTRB(
                pane.left,
                math.min(top, pane.bottom),
                pane.right,
                pane.bottom,
              );
            }

            return PopScope(
              canPop: !navigation.canHandleBack,
              child: WindowsBoardScope(
                controller: _board,
                child: Scaffold(
                  resizeToAvoidBottomInset: false,
                  backgroundColor: palette.pageBg,
                  body: Stack(
                    children: [
                      for (
                        var index = 0;
                        index < widget.children.length;
                        index++
                      )
                        _pane(
                          index,
                          branchRect(index),
                          size,
                          visible: rects.containsKey(index),
                          wide: layout.wide,
                          desktopChrome: true,
                        ),
                      if (combined && !layout.separatedByHinge)
                        Positioned(
                          left: layout.home!.right,
                          top: paneRect(layout.home!).top,
                          width: AppPaneLayout.gutter,
                          height: paneRect(layout.home!).height,
                          child: WindowsPaneDivider(
                            controller: _board,
                            layout: layout,
                          ),
                        ),
                      Positioned(
                        left: layout.windowRegion.left,
                        top: layout.windowRegion.top,
                        right: size.width - layout.windowRegion.right,
                        height: effectiveToolbarHeight,
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.topCenter,
                            minHeight: toolbarHeight,
                            maxHeight: toolbarHeight,
                            child: DesktopToolbar(
                              registry: widget.registry,
                              navigation: navigation,
                              current: current,
                              wide: layout.wide,
                              overview: combined,
                              updates:
                                  widget.updates ?? UpdateController.instance,
                              announcements: widget.announcements,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
