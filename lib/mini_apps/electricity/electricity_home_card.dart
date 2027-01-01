import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/colors.dart';
import '../../core/radii.dart';
import 'electricity_controller.dart';
import 'electricity_format.dart';

/// 首页电费卡片：支持全宽大卡片与 1:1 小卡片两种尺寸。
///
/// 全宽卡片按字号计算弹性最小高度，1:1 小卡片贴合网格约束并在大字号下自动缩放防溢出；
/// 各种状态只替换局部内容，避免刷新时整页跳动。
class ElectricityHomeCard extends StatefulWidget {
  const ElectricityHomeCard({
    super.key,
    this.controller,
    this.size = HomeCardSize.full,
  });

  /// 宿主可注入独立状态，默认与电费详情共用实例。
  final ElectricityController? controller;

  /// 当前渲染尺寸。
  final HomeCardSize size;

  @override
  State<ElectricityHomeCard> createState() => _ElectricityHomeCardState();
}

class _ElectricityHomeCardState extends State<ElectricityHomeCard> {
  late ElectricityController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? ElectricityController.instance;
    _controller.ensureStarted();
  }

  @override
  void didUpdateWidget(covariant ElectricityHomeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.controller ?? ElectricityController.instance;
    if (!identical(next, _controller)) {
      _controller = next;
      _controller.ensureStarted();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final radius = BorderRadius.circular(AppRadii.of(context).card);
    final textScaler = MediaQuery.textScalerOf(context);
    final elec = ElecColors.of(palette);
    final compact = widget.size == HomeCardSize.compact;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final room = c.room;
        final latest = c.latest;

        final String centerText;
        final Color centerColor;
        final String? statusTag;
        final Color boltColor;
        final String footer;
        final String compactFooter;
        final VoidCallback onTap;
        if (!c.portalBound) {
          centerText = compact ? '未绑定门户' : '请先绑定统一门户';
          centerColor = palette.hint;
          statusTag = null;
          boltColor = palette.hint;
          footer = '去绑定';
          compactFooter = '去绑定';
          onTap = () => AppNavigation.push(context, '/portal-bind');
        } else if (room == null) {
          centerText = compact ? '未绑定宿舍' : '尚未绑定宿舍';
          centerColor = palette.hint;
          statusTag = null;
          boltColor = elec.warning;
          footer = '点击设置';
          compactFooter = '去选择宿舍';
          // 与首页宫格一致用 push：go 会把小程序页替换成栈底，
          // 导致顶栏无返回按钮、系统返回键也退不回首页。
          onTap = () => AppNavigation.push(context, '/apps/electricity');
        } else {
          centerText = latest == null ? '--' : formatKwh(latest.kwh);
          if (c.isOverdue) {
            centerColor = elec.danger;
            statusTag = '已欠费';
            boltColor = elec.danger;
          } else if (c.isLow) {
            centerColor = elec.warningText;
            statusTag = '余额偏低';
            boltColor = elec.warning;
          } else {
            centerColor = latest == null ? palette.hint : palette.titleText;
            statusTag = null;
            boltColor = elec.warning;
          }
          footer = room.displayName;
          // 2x2 小卡片空间紧凑，优先仅展示「楼栋 · 房间」，省略冗余区域前缀。
          final shortParts = [
            if (room.building.name.isNotEmpty) room.building.name,
            if (room.room.name.isNotEmpty) room.room.name,
          ];
          compactFooter = shortParts.isNotEmpty
              ? shortParts.join(' · ')
              : room.displayName;
          onTap = () => AppNavigation.push(context, '/apps/electricity');
        }
        final showValue = room != null && c.portalBound;

        if (compact) {
          return Material(
            color: palette.surface,
            borderRadius: radius,
            child: InkWell(
              onTap: onTap,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.all(13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: boltColor.withValues(
                              alpha: palette.isDark ? 0.18 : 0.12,
                            ),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.bolt_rounded,
                            size: 15,
                            color: boltColor,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '宿舍电费',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: palette.titleText,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: palette.chevron,
                        ),
                      ],
                    ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          if (showValue) {
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (statusTag != null) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: centerColor.withValues(
                                            alpha: palette.isDark ? 0.20 : 0.11,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Text(
                                          statusTag,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: centerColor,
                                            height: 1.1,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                    ],
                                    Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: centerText,
                                            style: TextStyle(
                                              fontSize: 28,
                                              fontWeight: FontWeight.w700,
                                              color: centerColor,
                                              height: 1.05,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                          TextSpan(
                                            text: ' 度',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w500,
                                              color: palette.labelText,
                                            ),
                                          ),
                                        ],
                                      ),
                                      maxLines: 1,
                                      softWrap: false,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: SizedBox(
                                width: constraints.maxWidth,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      !c.portalBound ? '绑定统一门户' : '绑定宿舍房间',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: palette.titleText,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      !c.portalBound
                                          ? '同步查看宿舍剩余电量'
                                          : '随时查看余额与低电提醒',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        height: 1.3,
                                        color: palette.hint,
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
                    if (showValue)
                      Text(
                        compactFooter,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.labelText,
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4.5,
                        ),
                        decoration: BoxDecoration(
                          color: palette.accent.withValues(
                            alpha: palette.isDark ? 0.18 : 0.10,
                          ),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                compactFooter,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: palette.accent,
                                  height: 1.15,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 12,
                              color: palette.accent,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        final minHeight =
            132 +
            (textScaler.scale(32) - 32) +
            (textScaler.scale(15) - 15) +
            (textScaler.scale(12) - 12);

        return Material(
          color: palette.surface,
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.bolt, size: 18, color: boltColor),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '宿舍电费',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.titleText,
                            ),
                          ),
                        ),
                        if (showValue && latest != null) ...[
                          const SizedBox(width: 6),
                          Text(
                            formatShortTime(latest.time),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: palette.hint),
                          ),
                        ],
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: showValue
                            ? FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: centerText,
                                        style: TextStyle(
                                          fontSize: 32,
                                          fontWeight: FontWeight.w700,
                                          color: centerColor,
                                          height: 1.05,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      TextSpan(
                                        text: ' 度',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: palette.labelText,
                                        ),
                                      ),
                                    ],
                                  ),
                                  maxLines: 1,
                                  softWrap: false,
                                ),
                              )
                            : Text(
                                centerText,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: centerColor,
                                ),
                              ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            footer,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.labelText,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 18,
                          color: palette.chevron,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
