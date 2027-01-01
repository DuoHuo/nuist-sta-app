import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import 'sunshine_run_controller.dart';
import 'sunshine_run_models.dart';
import 'sunshine_run_visuals.dart';

/// 阳光跑计算器首页只读进度卡片：支持 2×2（compact）与 4×2（full）两种尺寸。
///
/// 卡片本身不提供快捷写入按钮，点击整卡通过 [AppNavigation.push] 进入计算器详情页。
/// 存储降级时与读取中采用相同的中性占位样式，完整原因与重试入口保留在详情页。
class SunshineRunHomeCard extends StatefulWidget {
  const SunshineRunHomeCard({
    super.key,
    this.controller,
    this.size = HomeCardSize.full,
  });

  /// 测试或宿主可注入独立状态；默认与详情页共用单例。
  final SunshineRunController? controller;

  /// 当前渲染尺寸（`compact` 对应 2×2，`full` 对应 4×2）。
  final HomeCardSize size;

  @override
  State<SunshineRunHomeCard> createState() => _SunshineRunHomeCardState();
}

class _SunshineRunHomeCardState extends State<SunshineRunHomeCard> {
  late SunshineRunController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? SunshineRunController.instance;
    unawaited(_controller.ensureStarted());
  }

  @override
  void didUpdateWidget(covariant SunshineRunHomeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.controller ?? SunshineRunController.instance;
    if (!identical(next, _controller)) {
      _controller = next;
      unawaited(_controller.ensureStarted());
    }
  }

  void _openCalculator() => AppNavigation.push(context, '/apps/sunshine-run');

  @override
  Widget build(BuildContext context) {
    final compact = widget.size == HomeCardSize.compact;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final state = _controller.state;
        final result = _controller.result;
        final restoring = _controller.restoringState;
        final storageWarning = _controller.storageWarning != null;
        if (compact) {
          return _CompactSunshineRunCard(
            result: result,
            restoring: restoring,
            storageWarning: storageWarning,
            onTap: _openCalculator,
          );
        }
        return _FullSunshineRunCard(
          state: state,
          result: result,
          restoring: restoring,
          storageWarning: storageWarning,
          onTap: _openCalculator,
        );
      },
    );
  }
}

/// 2×2 半宽正方形卡片（变体 A：环左数右，底部显示缺口短摘要）。
class _CompactSunshineRunCard extends StatelessWidget {
  const _CompactSunshineRunCard({
    required this.result,
    required this.restoring,
    required this.storageWarning,
    required this.onTap,
  });

  final SunshineRunResult result;
  final bool restoring;
  final bool storageWarning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final colors = SunshineRunColors(palette);
    final style = resolveSunshineRunStatusStyle(result, colors);
    final showPlaceholder = restoring || storageWarning;
    final exempt = result.status == SunshineRunStatus.exempt;
    final footerText = restoring
        ? '正在恢复本机记录…'
        : storageWarning
        ? '记录暂未保存 · 点此查看'
        : sunshineRunCompactGap(result);
    final footerColor =
        !showPlaceholder && result.status == SunshineRunStatus.passed
        ? colors.success
        : colors.hint;
    final radius = BorderRadius.circular(AppRadii.of(context).card);

    return Material(
      color: palette.surface,
      borderRadius: radius,
      child: InkWell(
        key: const Key('sunshine_home_card_tap'),
        onTap: onTap,
        borderRadius: radius,
        child: LayoutBuilder(
          builder: (context, cardConstraints) {
            final isNarrow = cardConstraints.maxWidth < 152;
            final pad = isNarrow ? 11.0 : 13.0;
            return Padding(
              padding: EdgeInsets.all(pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: isNarrow ? 21 : 24,
                        height: isNarrow ? 21 : 24,
                        decoration: BoxDecoration(
                          color: colors.sunSoft,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.directions_run_rounded,
                          size: isNarrow ? 13 : 15,
                          color: colors.sun,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          '阳光跑',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: isNarrow ? 12.5 : 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.titleText,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: isNarrow ? 14 : 16,
                        color: palette.chevron,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, bodyConstraints) {
                        final ringSize = math
                            .min(
                              bodyConstraints.maxWidth * 0.45,
                              bodyConstraints.maxHeight * 0.92,
                            )
                            .clamp(40.0, 68.0);
                        final rowContent = Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _CardDualRing(
                              result: result,
                              style: style,
                              colors: colors,
                              size: ringSize,
                              restoring: restoring,
                              storageWarning: storageWarning,
                              percentFontSize: isNarrow ? 11.5 : 15,
                            ),
                            SizedBox(width: isNarrow ? 7 : 10),
                            Expanded(
                              child: showPlaceholder
                                  ? Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          restoring ? '读取中' : '未保存',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: isNarrow ? 11 : 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: colors.hint,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '离线记录',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: colors.hint,
                                          ),
                                        ),
                                      ],
                                    )
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        _CompactCountLine(
                                          prefix: '总 ',
                                          value: result.total,
                                          target: result.fullTotal,
                                          exempt: exempt,
                                          fontSize: isNarrow ? 10.5 : 12,
                                          colors: colors,
                                        ),
                                        SizedBox(height: isNarrow ? 2 : 3),
                                        _CompactCountLine(
                                          prefix: '晨 ',
                                          value: result.morning,
                                          target: result.requiredMorning,
                                          exempt: exempt,
                                          fontSize: isNarrow ? 10.5 : 12,
                                          colors: colors,
                                        ),
                                        SizedBox(height: isNarrow ? 3 : 5),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: SunshineRunStatusPill(
                                            label: style.statusText,
                                            color: style.badgeColor,
                                            background: style.badgeBg,
                                            fontSize: isNarrow ? 9.5 : 10,
                                            horizontalPadding: isNarrow ? 5 : 6,
                                            verticalPadding: 2,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        );
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: SizedBox(
                              width: bodyConstraints.maxWidth,
                              child: rowContent,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    footerText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isNarrow ? 10.5 : 11.5,
                      color: footerColor,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CompactCountLine extends StatelessWidget {
  const _CompactCountLine({
    required this.prefix,
    required this.value,
    required this.target,
    required this.exempt,
    required this.fontSize,
    required this.colors,
  });

  final String prefix;
  final int value;
  final int target;
  final bool exempt;
  final double fontSize;
  final SunshineRunColors colors;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: prefix,
              style: TextStyle(color: colors.hint),
            ),
            TextSpan(
              text: '$value',
              style: TextStyle(
                color: palette.titleText,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text: exempt ? ' 次' : '/$target',
              style: TextStyle(color: colors.hint),
            ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
          fontSize: fontSize,
          height: 1.2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// 4×2 整行卡片：常规宽度下为左双环 + 右双指标进度条，窄屏/大字号自动堆叠。
class _FullSunshineRunCard extends StatelessWidget {
  const _FullSunshineRunCard({
    required this.state,
    required this.result,
    required this.restoring,
    required this.storageWarning,
    required this.onTap,
  });

  final SunshineRunState state;
  final SunshineRunResult result;
  final bool restoring;
  final bool storageWarning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final colors = SunshineRunColors(palette);
    final style = resolveSunshineRunStatusStyle(result, colors);
    final textScaler = MediaQuery.textScalerOf(context);
    final showPlaceholder = restoring || storageWarning;
    final metaLabel =
        '${sunshineRunGradeLabel(state.grade)} · ${sunshineRunExemptionLabel(state.exemption)}';
    final ringSub = restoring
        ? '读取中'
        : storageWarning
        ? '未保存'
        : result.status == SunshineRunStatus.exempt
        ? '免跑完成'
        : '总完成率';
    final detailText = restoring
        ? '正在恢复本机跑步记录…'
        : storageWarning
        ? '本机记录暂未保存 · 点击进入详情页处理'
        : sunshineRunStatusDetail(result);
    final exempt = result.status == SunshineRunStatus.exempt;
    final radius = BorderRadius.circular(AppRadii.of(context).card);

    return Material(
      color: palette.surface,
      borderRadius: radius,
      child: InkWell(
        key: const Key('sunshine_home_card_tap'),
        onTap: onTap,
        borderRadius: radius,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 152),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final stacked =
                  constraints.maxWidth < 310 || textScaler.scale(14) > 19;
              final hPadLeft = stacked ? 12.0 : 16.0;
              final hPadRight = stacked ? 12.0 : 14.0;
              final innerWidth = math.max(
                0.0,
                constraints.maxWidth - hPadLeft - hPadRight,
              );
              final ringSize = stacked
                  ? 84.0
                  : (innerWidth * 0.28).clamp(84.0, 100.0);

              final header = Row(
                children: [
                  Icon(
                    Icons.directions_run_rounded,
                    size: 18,
                    color: colors.sun,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: stacked
                        ? Text(
                            '阳光跑',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.titleText,
                            ),
                          )
                        : Row(
                            children: [
                              Text(
                                '阳光跑',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: palette.titleText,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  metaLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: colors.hint,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  if (!showPlaceholder) ...[
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: innerWidth * 0.34),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: SunshineRunStatusPill(
                          label: style.statusText,
                          color: style.badgeColor,
                          background: style.badgeBg,
                          fontSize: 10.5,
                          horizontalPadding: 7,
                          verticalPadding: 3,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: palette.chevron,
                  ),
                ],
              );

              final metrics = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _MetricProgressBlock(
                      label: '累计总次数',
                      value: result.total,
                      target: result.fullTotal,
                      progress: showPlaceholder ? 0 : result.percentage / 100,
                      colorsPair: style.totalColors,
                      trackColor: colors.ringTrack,
                      hintColor: colors.hint,
                      exempt: exempt,
                      placeholder: showPlaceholder,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _MetricProgressBlock(
                      label: '其中晨跑',
                      value: result.morning,
                      target: result.requiredMorning,
                      progress: showPlaceholder
                          ? 0
                          : result.morningPercentage / 100,
                      colorsPair: style.morningColors,
                      trackColor: colors.ringTrack,
                      hintColor: colors.hint,
                      exempt: exempt,
                      placeholder: showPlaceholder,
                    ),
                  ),
                ],
              );

              final ring = _CardDualRing(
                result: result,
                style: style,
                colors: colors,
                size: ringSize,
                restoring: restoring,
                storageWarning: storageWarning,
                percentFontSize: stacked ? 20 : 22,
                centerSubtitle: ringSub,
              );

              return Padding(
                padding: EdgeInsets.fromLTRB(hPadLeft, 12, hPadRight, 13),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    header,
                    if (stacked) ...[
                      const SizedBox(height: 2),
                      Text(
                        metaLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: colors.hint),
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (stacked)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: ring),
                          const SizedBox(height: 12),
                          metrics,
                          const SizedBox(height: 10),
                          Text(
                            detailText,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.35,
                              color: colors.hint,
                            ),
                          ),
                        ],
                      )
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          ring,
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                metrics,
                                const SizedBox(height: 12),
                                Text(
                                  detailText,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.35,
                                    color: colors.hint,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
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
}

class _MetricProgressBlock extends StatelessWidget {
  const _MetricProgressBlock({
    required this.label,
    required this.value,
    required this.target,
    required this.progress,
    required this.colorsPair,
    required this.trackColor,
    required this.hintColor,
    required this.exempt,
    required this.placeholder,
  });

  final String label;
  final int value;
  final int target;
  final double progress;
  final (Color, Color) colorsPair;
  final Color trackColor;
  final Color hintColor;
  final bool exempt;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gradient = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [colorsPair.$1, colorsPair.$2],
    );
    final unitText = placeholder
        ? '次'
        : exempt
        ? '次 · 已免'
        : '/ $target 次';
    final clampedProgress = progress.clamp(0.0, 1.0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                gradient: gradient,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: palette.labelText,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: placeholder ? '--' : '$value',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1.05,
                    fontWeight: FontWeight.w700,
                    color: placeholder ? hintColor : palette.titleText,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                TextSpan(
                  text: ' $unitText',
                  style: TextStyle(fontSize: 11.5, color: hintColor),
                ),
              ],
            ),
            maxLines: 1,
            softWrap: false,
          ),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 5,
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(color: trackColor),
              child: clampedProgress <= 0
                  ? const SizedBox.shrink()
                  : FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: clampedProgress,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: gradient,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CardDualRing extends StatelessWidget {
  const _CardDualRing({
    required this.result,
    required this.style,
    required this.colors,
    required this.size,
    required this.restoring,
    required this.storageWarning,
    required this.percentFontSize,
    this.centerSubtitle,
  });

  final SunshineRunResult result;
  final SunshineRunStatusStyle style;
  final SunshineRunColors colors;
  final double size;
  final bool restoring;
  final bool storageWarning;
  final double percentFontSize;
  final String? centerSubtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final placeholder = restoring || storageWarning;
    final semanticLabel = restoring
        ? '正在读取本机跑步记录'
        : storageWarning
        ? '本机跑步记录暂未保存'
        : result.status == SunshineRunStatus.exempt
        ? '阳光跑免跑完成度'
        : '阳光跑进度，${style.statusText}';
    final semanticValue = placeholder
        ? ''
        : '总次数完成率 ${result.percentage}%，晨跑完成率 ${result.morningPercentage}%';

    return Semantics(
      excludeSemantics: true,
      label: semanticLabel,
      value: semanticValue,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: SunshineRunRingPainter(
            totalProgress: placeholder ? 0 : result.percentage / 100,
            morningProgress: placeholder ? 0 : result.morningPercentage / 100,
            totalColor: style.totalColors.$1,
            totalEndColor: style.totalColors.$2,
            morningColor: style.morningColors.$1,
            morningEndColor: style.morningColors.$2,
            trackColor: colors.ringTrack,
          ),
          child: Center(
            child: Container(
              width: size * 0.64,
              height: size * 0.64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: palette.surface,
              ),
              padding: EdgeInsets.all(size * 0.03),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      placeholder ? '--' : '${result.percentage}%',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: percentFontSize,
                        height: 1.05,
                        letterSpacing: -0.6,
                        fontWeight: FontWeight.w800,
                        color: placeholder ? colors.hint : style.labelColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (centerSubtitle case final sub? when sub.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        sub,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 9.5,
                          height: 1.2,
                          color: colors.hint,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
