import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/navigation/app_navigation.dart';

/// 首页宫格里的一个小程序入口卡片。
class AppGridItem extends StatelessWidget {
  const AppGridItem({super.key, required this.app, required this.onTap});

  final AppManifest app;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (AppNavigationScope.desktopOf(context)) {
      final color = app.color ?? palette.accent;
      final simple = app.iconWidget == null && app.glyph == null;
      return InkWell(
        onTap: onTap,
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
                        child: FittedBox(child: _buildIcon()),
                      ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  app.label,
                  style: TextStyle(fontSize: 13, color: palette.titleText),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: app.color,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: _buildIcon(),
          ),
          const SizedBox(height: 7),
          SizedBox(
            height: MediaQuery.textScalerOf(context).scale(12) * 2.5,
            child: Text(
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
          ),
        ],
      ),
    );
  }

  /// 色块里的图形：自定义图形 > 单字 glyph > Material 图标。
  Widget _buildIcon() {
    if (app.iconWidget case final build?) {
      // 统一按 24dp 摆，图形自己铺满这个方框。
      return SizedBox.square(dimension: 24, child: Builder(builder: build));
    }
    if (app.glyph case final glyph?) {
      return Text(
        glyph,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return Icon(app.icon, color: Colors.white, size: 24);
  }
}
