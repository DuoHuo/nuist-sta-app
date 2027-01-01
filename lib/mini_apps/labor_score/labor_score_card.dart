import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/layout/desktop_study_row.dart';
import '../../core/layout/study_card_density.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'labor_score_controller.dart';
import 'labor_score_models.dart';

/// 劳动小程序自己的配色：标题图标用绿色。
const kLaborColor = Color(0xFF00B42A);

/// 学习页的「劳动积分」卡片：官方核算的总积分 + 确认状态 + 核算日期，
/// 下面四个分项（理论 / 生活 / 服务 / 专业），整卡可点进详情页。
///
/// 未绑定门户 / 从未拉到数据时只显示一行提示，不撑出空表格。
class LaborScoreCard extends StatefulWidget {
  const LaborScoreCard({super.key, this.controller});

  /// 宿主可注入独立状态，默认与劳动积分详情共用实例。
  final LaborScoreController? controller;

  @override
  State<LaborScoreCard> createState() => _LaborScoreCardState();
}

class _LaborScoreCardState extends State<LaborScoreCard> {
  late final _controller = widget.controller ?? LaborScoreController.instance;
  bool _cacheLoadRequested = false;
  bool _startRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_startRequested) return;
    if (AppNavigation.isVisibleOf(context)) {
      _startRequested = true;
      _cacheLoadRequested = true;
      unawaited(_controller.ensureStarted());
    } else if (!_cacheLoadRequested) {
      _cacheLoadRequested = true;
      unawaited(_controller.ensureCacheLoaded());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final score = c.score;
        if (StudyCardDensityScope.isCompact(context)) {
          final total = score?.official?.total ?? '';
          return DesktopStudyRow(
            title: '劳动积分',
            location: '/apps/labor-score',
            value: score == null
                ? null
                : total.isEmpty
                ? '尚未核算'
                : '$total 分',
            bound: c.portalBound,
            loading: c.loading,
            error: c.error,
            retry: c.refresh,
          );
        }
        final error = c.error;

        final Widget body;
        if (!c.portalBound) {
          body = _Placeholder(
            text: '请先绑定统一门户',
            action: '去绑定',
            onTap: () => AppNavigation.push(context, '/portal-bind'),
          );
        } else if (score == null) {
          body = _Placeholder(
            text: c.loading ? '正在获取劳动积分…' : (error ?? '暂无数据'),
            action: c.loading ? null : '重试',
            onTap: () => refreshWithFeedback(context, c.refresh),
            isError: !c.loading && error != null,
          );
        } else {
          body = _ScoreBody(score: score);
        }

        final radius = BorderRadius.circular(AppRadii.of(context).card);
        return InkWell(
          onTap: score == null
              ? null
              : () => AppNavigation.push(context, '/apps/labor-score'),
          borderRadius: radius,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: radius,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.volunteer_activism_outlined,
                      size: 18,
                      color: kLaborColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '劳动积分',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const Spacer(),
                    // 学习页不再显示刷新时间与刷新按钮（作者意见：全部删去）。
                    const SizedBox(height: 32),
                  ],
                ),
                Padding(padding: const EdgeInsets.only(right: 8), child: body),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ScoreBody extends StatelessWidget {
  const _ScoreBody({required this.score});

  final LaborScore score;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final r = score.official;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        if (r == null)
          Text(
            '平台尚未生成你的劳动积分核算结果',
            style: TextStyle(fontSize: 13, color: palette.hint),
          )
        else ...[
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: r.total.isEmpty ? '--' : r.total,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: palette.titleText,
                        height: 1.1,
                      ),
                    ),
                    TextSpan(
                      text: ' 分',
                      style: TextStyle(fontSize: 13, color: palette.labelText),
                    ),
                  ],
                ),
              ),
              // 「未确认」是常态（确认由学生在平台上手动点），标出来只会让人
              // 以为哪里出了问题，所以只在已确认时给个标签。
              if (r.isConfirmed) ...[_Tag(text: '已确认', color: palette.success)],
              if (r.updatedAt.isNotEmpty) ...[
                Text(
                  '核算于 ${r.updatedShort}',
                  style: TextStyle(fontSize: 11, color: palette.hint),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: palette.rowDivider),
          const SizedBox(height: 10),
          AdaptiveCardGrid(
            maxColumns: 4,
            minItemWidth: MediaQuery.textScalerOf(context).scale(48),
            children: [
              _Stat(label: '理论', value: r.theory),
              _Stat(label: '生活', value: r.life),
              _Stat(label: '服务', value: r.service),
              _Stat(label: '专业', value: r.majorTotal),
            ],
          ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              '查看明细',
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
            const Spacer(),
            Icon(Icons.chevron_right, color: palette.chevron),
          ],
        ),
      ],
    );
  }
}

/// 分项：数值在上，标签在下，居中。
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      children: [
        Text(
          value.isEmpty ? '--' : value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: palette.titleText,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(fontSize: 11, color: palette.labelText)),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({
    required this.text,
    required this.onTap,
    this.action,
    this.isError = false,
  });

  final String text;
  final String? action;
  final VoidCallback onTap;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14,
                color: isError
                    ? Theme.of(context).colorScheme.error
                    : palette.hint,
              ),
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

/// 刷新图标按钮，加载中原位换成小转圈，占位尺寸不变。
