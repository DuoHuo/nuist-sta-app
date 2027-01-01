import 'package:flutter/material.dart';

import '../colors.dart';
import '../radii.dart';

/// 通用弱提醒提示条：供应用公告、版本更新与气象预警等共用。
///
/// 遵循当前 [AppPalette] 明暗配色；长文案自动单行截断，右侧提供明确的收起按钮。
class AppNoticeBanner extends StatelessWidget {
  const AppNoticeBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.onTap,
    required this.onClose,
    this.iconColor,
    this.backgroundColor,
    this.borderColor,
    this.elevation = 3,
    this.closeTooltip = '收起',
    this.closeKey,
  });

  /// 左侧语义图标。
  final IconData icon;

  /// 主文案，超出宽度单行省略。
  final String text;

  /// 点击整条提示条的回调。
  final VoidCallback onTap;

  /// 点击右侧关闭按钮的回调。
  final VoidCallback onClose;

  /// 左侧图标颜色；为空时使用 [AppPalette.accent]。
  final Color? iconColor;

  /// 背景色；为空时使用 [AppPalette.surface]。
  final Color? backgroundColor;

  /// 可选边框色，用于需要轻量强调的场景（如高等级气象预警）。
  final Color? borderColor;

  /// 阴影高度，默认与公告悬浮条一致为 3。
  final double elevation;

  /// 关闭按钮的无障碍提示文案。
  final String closeTooltip;

  /// 可选的关闭按钮 Key，便于定向交互与测试。
  final Key? closeKey;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      side: borderColor == null
          ? BorderSide.none
          : BorderSide(color: borderColor!),
    );
    return Material(
      color: backgroundColor ?? palette.surface,
      elevation: elevation,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: iconColor ?? palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.titleText),
                ),
              ),
              IconButton(
                key: closeKey,
                tooltip: closeTooltip,
                icon: Icon(Icons.close, size: 18, color: palette.hint),
                onPressed: onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
