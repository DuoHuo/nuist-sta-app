import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/radii.dart';

/// 绘制圆角虚线矩形边框。
class DashedRRectPainter extends CustomPainter {
  const DashedRRectPainter({
    required this.color,
    this.strokeWidth = 1.4,
    this.radius = AppRadii.cardDefault,
    this.dashLength = 5.5,
    this.gapLength = 4.5,
  });

  final Color color;
  final double strokeWidth;
  final double radius;
  final double dashLength;
  final double gapLength;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final step = dashLength + gapLength;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += step;
      }
    }
  }

  @override
  bool shouldRepaint(covariant DashedRRectPainter oldDelegate) =>
      color != oldDelegate.color ||
      strokeWidth != oldDelegate.strokeWidth ||
      radius != oldDelegate.radius ||
      dashLength != oldDelegate.dashLength ||
      gapLength != oldDelegate.gapLength;
}

/// 绘制等弧长虚线圆，中央可叠加实心加号。
class DashedCirclePainter extends CustomPainter {
  const DashedCirclePainter({
    required this.color,
    this.strokeWidth = 1.4,
    this.dashCount = 12,
  });

  final Color color;
  final double strokeWidth;
  final int dashCount;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2 - strokeWidth / 2;
    if (radius <= 0) return;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: radius,
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final segment = (2 * math.pi) / dashCount;
    final sweep = segment * 0.54;
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(rect, i * segment, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant DashedCirclePainter oldDelegate) =>
      color != oldDelegate.color ||
      strokeWidth != oldDelegate.strokeWidth ||
      dashCount != oldDelegate.dashCount;
}

/// 虚线圆 + 实心加号徽章（灰底半透明风格）。
class DashedPlusBadge extends StatelessWidget {
  const DashedPlusBadge({
    super.key,
    required this.color,
    this.diameter = 42,
    this.iconSize = 22,
  });

  final Color color;
  final double diameter;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: diameter,
      child: CustomPaint(
        painter: DashedCirclePainter(color: color),
        child: Center(
          child: Icon(Icons.add_rounded, size: iconSize, color: color),
        ),
      ),
    );
  }
}

/// 拖拽原位置的幽灵占位槽：精确保持原卡片高度，内部透明，外围绘强调色虚线框。
class HomeDragGhostBox extends StatelessWidget {
  const HomeDragGhostBox({
    super.key,
    required this.child,
    this.radius = AppRadii.cardDefault,
  });

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Stack(
      children: [
        Visibility(
          visible: false,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: child,
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.accent.withValues(
                alpha: palette.isDark ? 0.12 : 0.06,
              ),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: CustomPaint(
              painter: DashedRRectPainter(
                color: palette.accent.withValues(alpha: 0.55),
                radius: radius,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 首页卡片边缘悬浮槽位宽度（同时也是顶部与右侧 50% 溢出按钮的半宽，恰好等于 12dp 卡片间距）。
const double kHomeEditBadgeBleed = 12;

/// 首页卡片编辑框：
///
/// - 始终预留顶部与右侧 [kHomeEditBadgeBleed]（12dp）透明槽位，作为卡片间距的一部分；
/// - 由外层 [HomeWiggleBox] 包裹，右上角删除与放大/缩小圆形按钮跟随卡片同步摇晃：
///   - 删除按钮中心位于卡片右上角圆角内侧 4dp（外露约 1/3、内嵌约 2/3，贴合 12dp 圆角弧线）；
///   - 放大/缩小按钮与删除按钮保持同一顶部基准线，水平位于卡片上边缘内侧；
/// - 按钮完整落在自身 `Stack` 命中区域内，点击区域无裁切。
class HomeCardEditFrame extends StatelessWidget {
  const HomeCardEditFrame({
    super.key,
    required this.cardId,
    required this.title,
    required this.editing,
    required this.size,
    required this.canToggleSize,
    required this.onToggleSize,
    required this.onHide,
    required this.child,
    this.showButtons = true,
  });

  final String cardId;
  final String title;
  final bool editing;
  final HomeCardSize size;
  final bool canToggleSize;
  final VoidCallback onToggleSize;
  final VoidCallback onHide;
  final Widget child;

  /// 为 `false` 时隐藏悬浮角标（如卡片正处于拖拽中）。
  final bool showButtons;

  static const double _badgeDiameter = kHomeEditBadgeBleed * 2; // 24dp
  static const double _badgeInset = 4;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final paddedCard = Padding(
      padding: const EdgeInsets.only(
        top: kHomeEditBadgeBleed,
        right: kHomeEditBadgeBleed,
      ),
      child: child,
    );
    if (!editing || !showButtons) return paddedCard;

    final resizeBg = palette.isDark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.14),
            palette.surface,
          )
        : palette.surface;
    final haloColor = palette.pageBg;
    final shadowColor = Colors.black.withValues(
      alpha: palette.isDark ? 0.42 : 0.14,
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        paddedCard,
        // 放大/缩小按钮：与删除按钮同顶边（外露约 1/3、内嵌约 2/3），紧邻其左侧。
        if (canToggleSize)
          Positioned(
            top: _badgeInset,
            right: _badgeInset + _badgeDiameter + 6,
            child: _FloatingEdgeCircleButton(
              key: Key('home_card_resize_$cardId'),
              diameter: _badgeDiameter,
              background: resizeBg,
              haloColor: haloColor,
              shadowColor: shadowColor,
              icon: size == HomeCardSize.compact
                  ? Icons.open_in_full_rounded
                  : Icons.close_fullscreen_rounded,
              iconSize: 12.5,
              iconColor: palette.titleText.withValues(alpha: 0.88),
              tooltip: size == HomeCardSize.compact ? '切换为大卡片' : '切换为小卡片',
              semanticLabel:
                  '${size == HomeCardSize.compact ? '切换为大卡片' : '切换为小卡片'} $title',
              onTap: onToggleSize,
            ),
          ),
        // 删除按钮：贴合卡片 12dp 圆角弧线微幅外悬（外露约 1/3、内嵌约 2/3）。
        Positioned(
          top: _badgeInset,
          right: _badgeInset,
          child: _FloatingEdgeCircleButton(
            key: Key('home_card_hide_$cardId'),
            diameter: _badgeDiameter,
            background: palette.danger,
            haloColor: haloColor,
            shadowColor: shadowColor,
            icon: Icons.remove_rounded,
            iconSize: 15.5,
            iconColor: Colors.white,
            tooltip: '移除',
            semanticLabel: '移除 $title 卡片',
            onTap: onHide,
          ),
        ),
      ],
    );
  }
}

/// 宫格内单个小程序图标右上角的圆形移除角标：与卡片右上角删除钮保持一致的视觉样式与边缘比例。
class HomeGridDeleteBadge extends StatefulWidget {
  const HomeGridDeleteBadge({
    super.key,
    required this.appId,
    required this.label,
    required this.onTap,
  });

  final String appId;
  final String label;
  final VoidCallback onTap;

  @override
  State<HomeGridDeleteBadge> createState() => _HomeGridDeleteBadgeState();
}

class _HomeGridDeleteBadgeState extends State<HomeGridDeleteBadge> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final shadowColor = Colors.black.withValues(
      alpha: palette.isDark ? 0.38 : 0.14,
    );

    return Semantics(
      button: true,
      label: '移除 ${widget.label}',
      child: Tooltip(
        message: '移除 ${widget.label}',
        child: GestureDetector(
          key: Key('home_grid_hide_${widget.appId}'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _pressed ? 0.85 : 1.0,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: palette.danger,
                shape: BoxShape.circle,
                border: Border.all(color: palette.surface, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: shadowColor,
                    blurRadius: 4,
                    offset: const Offset(0, 1.5),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.remove_rounded,
                size: 13.5,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 边缘悬浮圆形角标：带页面底色隔离环与柔和悬浮投影，点击轻缩反馈。
class _FloatingEdgeCircleButton extends StatefulWidget {
  const _FloatingEdgeCircleButton({
    super.key,
    required this.diameter,
    required this.background,
    required this.haloColor,
    required this.shadowColor,
    required this.icon,
    required this.iconSize,
    required this.iconColor,
    required this.tooltip,
    required this.semanticLabel,
    required this.onTap,
  });

  final double diameter;
  final Color background;
  final Color haloColor;
  final Color shadowColor;
  final IconData icon;
  final double iconSize;
  final Color iconColor;
  final String tooltip;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  State<_FloatingEdgeCircleButton> createState() =>
      _FloatingEdgeCircleButtonState();
}

class _FloatingEdgeCircleButtonState extends State<_FloatingEdgeCircleButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: Tooltip(
        message: widget.tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _pressed ? 0.88 : 1.0,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
            child: Container(
              width: widget.diameter,
              height: widget.diameter,
              decoration: BoxDecoration(
                color: widget.background,
                shape: BoxShape.circle,
                border: Border.all(color: widget.haloColor, width: 1.5),
                boxShadow: [
                  BoxShadow(
                    color: widget.shadowColor,
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Icon(
                widget.icon,
                size: widget.iconSize,
                color: widget.iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 半宽 1:1 空槽占位：
///
/// - 非编辑态：完全留空，不显示任何边框或按钮。
/// - 编辑态：灰底半透明圆角虚线框，中央始终显示虚线圆+实心加号，
///   点击后可从底栏选择卡片直接放入该位置；有卡片拖到上方时高亮边框。
class HomeHalfSlotPlaceholder extends StatelessWidget {
  const HomeHalfSlotPlaceholder({
    super.key,
    required this.editing,
    required this.hasHiddenCompactCards,
    required this.highlighted,
    required this.onTapAdd,
  });

  final bool editing;
  final bool hasHiddenCompactCards;
  final bool highlighted;
  final VoidCallback onTapAdd;

  @override
  Widget build(BuildContext context) {
    if (!editing) {
      return const AspectRatio(aspectRatio: 1, child: SizedBox.shrink());
    }
    final palette = AppPalette.of(context);
    final r = AppRadii.of(context).card;
    final baseAlpha = hasHiddenCompactCards
        ? (palette.isDark ? 0.34 : 0.36)
        : (palette.isDark ? 0.24 : 0.26);
    final baseGray = palette.isDark
        ? Colors.white.withValues(alpha: baseAlpha)
        : palette.labelText.withValues(alpha: baseAlpha);
    final strokeColor = highlighted ? palette.accent : baseGray;
    final fillColor = highlighted
        ? palette.accent.withValues(alpha: palette.isDark ? 0.14 : 0.08)
        : (palette.isDark
              ? Colors.white.withValues(alpha: 0.03)
              : palette.labelText.withValues(alpha: 0.032));

    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(r),
      ),
      child: CustomPaint(
        painter: DashedRRectPainter(color: strokeColor, radius: r),
        child: Center(child: DashedPlusBadge(color: strokeColor)),
      ),
    );

    return AspectRatio(
      aspectRatio: 1,
      child: Semantics(
        button: true,
        label: '在这里添加卡片',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(r),
            onTap: onTapAdd,
            child: box,
          ),
        ),
      ),
    );
  }
}

/// 编辑态页面底部的整行虚线占位框：虚线边框 + 虚线圆 + 实心加号（灰、半透明）。
class HomeBottomAddPlaceholder extends StatelessWidget {
  const HomeBottomAddPlaceholder({
    super.key,
    required this.hasHiddenItems,
    required this.onTap,
  });

  final bool hasHiddenItems;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = AppRadii.of(context).card;
    final baseAlpha = hasHiddenItems
        ? (palette.isDark ? 0.36 : 0.38)
        : (palette.isDark ? 0.22 : 0.24);
    final strokeColor = palette.isDark
        ? Colors.white.withValues(alpha: baseAlpha)
        : palette.labelText.withValues(alpha: baseAlpha);
    final fillColor = palette.isDark
        ? Colors.white.withValues(alpha: 0.03)
        : palette.labelText.withValues(alpha: 0.032);

    return Semantics(
      button: true,
      label: '添加更多卡片或小程序',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const Key('home_bottom_add_placeholder'),
          borderRadius: BorderRadius.circular(r),
          onTap: onTap,
          child: SizedBox(
            width: double.infinity,
            height: 84,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(r),
              ),
              child: CustomPaint(
                painter: DashedRRectPainter(color: strokeColor, radius: r),
                child: Center(
                  child: DashedPlusBadge(
                    color: strokeColor,
                    diameter: 38,
                    iconSize: 20,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 编辑态右下角双浮动圆形操作按钮：添加隐藏内容 + 保存并应用。
class HomeEditFloatingActions extends StatelessWidget {
  const HomeEditFloatingActions({
    super.key,
    required this.hiddenCount,
    required this.onOpenHidden,
    required this.onSave,
  });

  final int hiddenCount;
  final VoidCallback onOpenHidden;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final secondaryBg = palette.isDark
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: 0.11),
            palette.surface,
          )
        : palette.surface;
    final secondaryBorder = palette.isDark
        ? Colors.white.withValues(alpha: 0.15)
        : Colors.black.withValues(alpha: 0.06);
    final primaryGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: palette.isDark
          ? const [Color(0xFF5FB2FF), Color(0xFF358BE8)]
          : const [Color(0xFF1A96FF), Color(0xFF0072DC)],
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            _FloatingCircleAction(
              key: const Key('home_edit_fab_add'),
              background: secondaryBg,
              borderColor: secondaryBorder,
              foreground: palette.titleText,
              icon: Icons.add_rounded,
              tooltip: '添加',
              semanticLabel: '添加卡片或小程序',
              shadows: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: palette.isDark ? 0.42 : 0.10,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: palette.isDark ? 0.24 : 0.05,
                  ),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
              onTap: onOpenHidden,
            ),
            if (hiddenCount > 0)
              Positioned(
                top: -2,
                right: -2,
                child: IgnorePointer(
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 20,
                      minHeight: 20,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: palette.accent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: palette.pageBg, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '$hiddenCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        height: 1.05,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(width: 14),
        _FloatingCircleAction(
          key: const Key('home_edit_fab_save'),
          gradient: primaryGradient,
          borderColor: Colors.white.withValues(alpha: 0.22),
          foreground: Colors.white,
          icon: Icons.check_rounded,
          tooltip: '保存并应用',
          semanticLabel: '保存并应用',
          shadows: [
            BoxShadow(
              color: palette.accent.withValues(
                alpha: palette.isDark ? 0.36 : 0.34,
              ),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
            BoxShadow(
              color: Colors.black.withValues(
                alpha: palette.isDark ? 0.28 : 0.08,
              ),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
          onTap: onSave,
        ),
      ],
    );
  }
}

/// 真正正圆无方形边缘裁切的浮动圆形操作钮，支持纯色/渐变背景与轻弹性按压反馈。
class _FloatingCircleAction extends StatefulWidget {
  const _FloatingCircleAction({
    super.key,
    required this.foreground,
    required this.icon,
    required this.tooltip,
    required this.semanticLabel,
    required this.shadows,
    required this.onTap,
    this.background,
    this.gradient,
    this.borderColor,
  });

  final Color? background;
  final Gradient? gradient;
  final Color? borderColor;
  final Color foreground;
  final IconData icon;
  final String tooltip;
  final String semanticLabel;
  final List<BoxShadow> shadows;
  final VoidCallback onTap;

  @override
  State<_FloatingCircleAction> createState() => _FloatingCircleActionState();
}

class _FloatingCircleActionState extends State<_FloatingCircleAction> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: Tooltip(
        message: widget.tooltip,
        child: AnimatedScale(
          scale: _pressed ? 0.92 : 1.0,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.gradient == null ? widget.background : null,
              gradient: widget.gradient,
              border: widget.borderColor != null
                  ? Border.all(color: widget.borderColor!, width: 1)
                  : null,
              boxShadow: widget.shadows,
            ),
            child: ClipOval(
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTapDown: (_) => setState(() => _pressed = true),
                  onTapUp: (_) => setState(() => _pressed = false),
                  onTapCancel: () => setState(() => _pressed = false),
                  onTap: widget.onTap,
                  child: SizedBox.square(
                    dimension: 52,
                    child: Icon(
                      widget.icon,
                      color: widget.foreground,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
