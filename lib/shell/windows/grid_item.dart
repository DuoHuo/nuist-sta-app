import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';

/// 首页宫格里的一个小程序入口卡片。
class WindowsGridItem extends StatelessWidget {
  const WindowsGridItem({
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
    final color = app.windowsTile?.color ?? app.color ?? palette.accent;
    final simple =
        app.windowsTile != null || app.iconWidget == null && app.glyph == null;
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      hoverColor: palette.accent.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: simple ? color.withValues(alpha: 0.11) : color,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: simple
                      ? Icon(
                          app.windowsTile?.icon ?? app.icon,
                          size: 21,
                          color: Color.lerp(color, palette.titleText, 0.12),
                        )
                      : SizedBox.square(
                          dimension: 22,
                          child: FittedBox(
                            child: app.iconWidget == null
                                ? Text(
                                    app.glyph!,
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onPrimary,
                                    ),
                                  )
                                : Builder(builder: app.iconWidget!),
                          ),
                        ),
                ),
                if (iconBadge != null)
                  Positioned(top: -6, right: -6, child: iconBadge!),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              app.label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: palette.titleText),
            ),
          ],
        ),
      ),
    );
  }
}
