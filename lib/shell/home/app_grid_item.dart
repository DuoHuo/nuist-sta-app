import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/navigation/app_navigation.dart';

/// 首页宫格里的一个小程序入口卡片。
class AppGridItem extends StatelessWidget {
  const AppGridItem({
    super.key,
    required this.app,
    required this.onTap,
    this.enabled = true,
    this.iconBadge,
  });

  final AppManifest app;

  final VoidCallback onTap;

  /// 为 `false` 时屏蔽点击（例如首页编辑态）。
  final bool enabled;

  /// 叠加在图标右上角的角标（例如编辑态删除按钮）。
  final Widget? iconBadge;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (AppNavigationScope.desktopChromeOf(context)) {
      final color = app.color ?? palette.accent;
      final simple = app.iconWidget == null && app.glyph == null;
      return InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(8),
        hoverColor: palette.accent.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: simple ? color.withValues(alpha: 0.12) : color,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: simple
                    ? Icon(
                        app.icon,
                        size: 19,
                        color: Color.lerp(color, palette.titleText, 0.22),
                      )
                    : SizedBox.square(
                        dimension: 20,
                        child: FittedBox(
                          child: AppGridIconBox.buildIcon(app, 24),
                        ),
                      ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  app.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: palette.titleText),
                ),
              ),
              if (iconBadge != null) ...[const SizedBox(width: 4), iconBadge!],
            ],
          ),
        ),
      );
    }
    // 图标四周预留 7dp 透明槽位（上/左/右），让右上角 20×20 圆形角标外露约 1/3、
    // 内嵌约 2/3（与卡片右上角删除按钮位置一致），且整个角标完全落在 Stack 命中区域内。
    final iconBox = Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(7, 7, 7, 0),
          child: AppGridIconBox(app: app),
        ),
        if (iconBadge != null) Positioned(top: 0, right: 0, child: iconBadge!),
      ],
    );
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            iconBox,
            const SizedBox(height: 6),
            Text(
              app.label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.labelText,
                fontSize: 12,
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 统一的小程序方形色块图标，供首页宫格与隐藏项选择弹窗共用。
class AppGridIconBox extends StatelessWidget {
  const AppGridIconBox({
    super.key,
    required this.app,
    this.size = 46,
    this.radius = 12,
    this.iconSize = 24,
  });

  final AppManifest app;
  final double size;
  final double radius;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: app.color,
        borderRadius: BorderRadius.circular(radius),
      ),
      alignment: Alignment.center,
      child: buildIcon(app, iconSize),
    );
  }

  /// 色块里的图形：自定义图形 > 单字 glyph > Material 图标。
  static Widget buildIcon(AppManifest app, double iconSize) {
    if (app.iconWidget case final build?) {
      return SizedBox.square(
        dimension: iconSize,
        child: Builder(builder: build),
      );
    }
    if (app.glyph case final glyph?) {
      return Text(
        glyph,
        style: TextStyle(
          color: Colors.white,
          fontSize: iconSize * 0.83,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return Icon(app.icon, color: Colors.white, size: iconSize);
  }
}
