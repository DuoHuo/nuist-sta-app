import 'dart:math' as math;
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';

/// 根据窗口安全区域、铰链与平台交互形态计算面板矩形。
///
/// 两个正交维度独立计算：
/// - [desktopChrome]：平台/交互形态（顶栏、无底栏、弹窗详情、鼠标翻周按钮），不随窗口缩放翻转；
/// - [wide]：窗口双栏几何断点（桌面端 840dp 起双栏，支持 1920 半屏 960px；移动端/平板 656dp 起双栏）。
class AppPaneLayout {
  const AppPaneLayout({
    required this.region,
    required this.windowRegion,
    this.home,
    this.study,
    this.desktopChrome = false,
    this.separatedByHinge = false,
  });

  /// 每栏最小宽度与普通屏幕栏间距，单位为逻辑像素。
  static const minPaneWidth = 320.0;
  static const gutter = 16.0;
  static const wideMinWidth = minPaneWidth * 2 + gutter;

  /// 桌面端双栏几何断点：保证 1920 半屏（960dp）仍为双栏，缩窄后平滑切单栏但保留桌面顶栏。
  static const desktopTwoPaneMinWidth = 840.0;
  static const desktopMaxWidth = 1440.0;

  final Rect region;

  /// 完整窗口扣除系统安全区后的范围，全屏分支不按折痕分割。
  final Rect windowRegion;
  final Rect? home;
  final Rect? study;
  final bool separatedByHinge;

  /// 是否使用桌面交互形态（顶栏、无底栏、桌面控件）。
  final bool desktopChrome;

  /// 兼容别名：等价于 [desktopChrome]。
  bool get desktop => desktopChrome;

  bool get wide => home != null && study != null;

  /// 单页在有铰链时使用最大的一侧，避免内容跨过不可用区域。
  Rect get singleRegion => separatedByHinge
      ? (home!.width >= study!.width ? home! : study!)
      : region;

  /// 把贴着安全区边缘的矩形延伸到窗口边缘，让背景画到状态栏和导航栏下方。
  ///
  /// 分栏和铰链仍按安全区计算；延伸出的系统栏区域由 [mediaForRect]
  /// 换算成面板内的系统内边距，页面照常用 AppBar、SafeArea 或列表内边距避让。
  Rect toWindowEdges(Rect rect, Size size) => Rect.fromLTRB(
    rect.left <= windowRegion.left ? 0 : rect.left,
    rect.top <= windowRegion.top ? 0 : rect.top,
    rect.right >= windowRegion.right ? size.width : rect.right,
    rect.bottom >= windowRegion.bottom ? size.height : rect.bottom,
  );

  /// 先避开安全区；无法在铰链两侧展示时，选择最大连续安全区域。
  static AppPaneLayout resolve(MediaQueryData media) {
    final padding = EdgeInsets.fromLTRB(
      math.max(media.padding.left, media.viewPadding.left),
      math.max(media.padding.top, media.viewPadding.top),
      math.max(media.padding.right, media.viewPadding.right),
      math.max(media.padding.bottom, media.viewPadding.bottom),
    );
    return resolveGeometry(
      size: media.size,
      viewPadding: padding,
      displayFeatures: media.displayFeatures,
    );
  }

  /// 仅根据窗口尺寸、系统安全区与显示特征计算几何，不订阅键盘或无障碍配置。
  static AppPaneLayout resolveGeometry({
    required Size size,
    required EdgeInsets viewPadding,
    required List<DisplayFeature> displayFeatures,
    bool enableDesktop = false,
    double? desktopSplit,
  }) {
    final padding = viewPadding;
    final windowRegion = Rect.fromLTRB(
      padding.left,
      padding.top,
      math.max(padding.left, size.width - padding.right),
      math.max(padding.top, size.height - padding.bottom),
    );
    var region = windowRegion;
    Rect? verticalHinge;
    for (final feature in displayFeatures) {
      // 展平的柔性屏折痕不阻挡绘制；旋转为横向后也不能截掉半屏。
      // 只有物理铰链或半开状态的折痕需要划分连续可用区域。
      if (feature.type != DisplayFeatureType.hinge &&
          (feature.type != DisplayFeatureType.fold ||
              feature.state != DisplayFeatureState.postureHalfOpened)) {
        continue;
      }
      final bounds = feature.bounds;
      if (bounds.top <= region.top &&
          bounds.bottom >= region.bottom &&
          bounds.left > region.left &&
          bounds.right < region.right) {
        final left = Rect.fromLTRB(
          region.left,
          region.top,
          bounds.left,
          region.bottom,
        );
        final right = Rect.fromLTRB(
          bounds.right,
          region.top,
          region.right,
          region.bottom,
        );
        if (left.width >= minPaneWidth && right.width >= minPaneWidth) {
          verticalHinge = bounds;
        } else {
          region = left.width >= right.width ? left : right;
        }
      } else if (bounds.left <= region.left &&
          bounds.right >= region.right &&
          bounds.top > region.top &&
          bounds.bottom < region.bottom) {
        final top = Rect.fromLTRB(
          region.left,
          region.top,
          region.right,
          bounds.top,
        );
        final bottom = Rect.fromLTRB(
          region.left,
          bounds.bottom,
          region.right,
          region.bottom,
        );
        region = top.height >= bottom.height ? top : bottom;
        verticalHinge = null;
      }
    }
    if (verticalHinge != null) {
      return AppPaneLayout(
        region: region,
        windowRegion: windowRegion,
        desktopChrome: enableDesktop,
        separatedByHinge: true,
        home: Rect.fromLTRB(
          region.left,
          region.top,
          verticalHinge.left,
          region.bottom,
        ),
        study: Rect.fromLTRB(
          verticalHinge.right,
          region.top,
          region.right,
          region.bottom,
        ),
      );
    }
    final desktopChrome = enableDesktop;
    if (desktopChrome) {
      final inset = math.max(0.0, (region.width - desktopMaxWidth) / 2);
      region = Rect.fromLTRB(
        region.left + inset,
        region.top,
        region.right - inset,
        region.bottom,
      );
    }
    final twoPaneThreshold = desktopChrome
        ? desktopTwoPaneMinWidth
        : wideMinWidth;
    if (region.width < twoPaneThreshold) {
      return AppPaneLayout(
        region: region,
        windowRegion: windowRegion,
        desktopChrome: desktopChrome,
      );
    }
    final available = region.width - gutter;
    // 半屏保留课程栏的可读宽度，随着窗口放大为学业指标和公告留出更多空间。
    final expansion = ((region.width - 1024) / 256).clamp(0.0, 1.0);
    final ratio = 1.5 - 0.15 * expansion;
    final preferred = desktopSplit ?? ratio / (1 + ratio);
    final width = desktopChrome
        ? (available * preferred)
              .clamp(minPaneWidth, available - minPaneWidth)
              .toDouble()
        : available * 0.5;
    return AppPaneLayout(
      desktopChrome: desktopChrome,
      region: region,
      windowRegion: windowRegion,
      home: Rect.fromLTWH(region.left, region.top, width, region.height),
      study: Rect.fromLTWH(
        region.left + width + gutter,
        region.top,
        available - width,
        region.height,
      ),
    );
  }

  /// 将窗口级安全区、键盘、显示特征与屏幕圆角换算成面板局部坐标。
  static MediaQueryData mediaForRect(MediaQueryData media, Rect rect) {
    final safeWidth = math.max(0.0, rect.width);
    final safeHeight = math.max(0.0, rect.height);
    EdgeInsets crop(EdgeInsets insets) => EdgeInsets.fromLTRB(
      (insets.left - rect.left).clamp(0.0, safeWidth),
      (insets.top - rect.top).clamp(0.0, safeHeight),
      (rect.right - (media.size.width - insets.right)).clamp(0.0, safeWidth),
      (rect.bottom - (media.size.height - insets.bottom)).clamp(
        0.0,
        safeHeight,
      ),
    );
    final coversWindow =
        rect.left <= 0 &&
        rect.top <= 0 &&
        rect.right >= media.size.width &&
        rect.bottom >= media.size.height;
    final cropped = media.copyWith(
      size: Size(safeWidth, safeHeight),
      padding: crop(media.padding),
      viewPadding: crop(media.viewPadding),
      viewInsets: crop(media.viewInsets),
      displayFeatures: [
        for (final feature in media.displayFeatures)
          if (feature.bounds.overlaps(rect))
            DisplayFeature(
              bounds: feature.bounds.intersect(rect).shift(-rect.topLeft),
              type: feature.type,
              state: feature.state,
            ),
      ],
    );
    // 面板未贴合窗口四边时，其顶/底角不在物理屏幕圆角处；显式设为 BorderRadius.zero
    // 可同时避免 Android API 31+ 透传物理圆角，以及设为 null 后回退到 0→32dp 圆角插值
    // 导致窄屏或宽屏分栏在手势完成前顶栏两角出现突兀圆角缺口。
    return coversWindow
        ? cropped
        : cropped.applyDisplayCornerRadii(BorderRadius.zero);
  }
}
