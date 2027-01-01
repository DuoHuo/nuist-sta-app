import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/layout/desktop_study_row.dart';
import '../../core/layout/study_card_density.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'innovation_credit_controller.dart';
import 'innovation_credit_models.dart';

/// 双创小程序自己的配色：标题图标用琥珀色。
const kInnovationColor = Color(0xFFFFB400);

/// 学习页的「双创学分」卡片：总分 + 成绩评定，下面最多列 3 条已认定项目，
/// 整卡可点进详情页看全部。
///
/// 未绑定门户 / 从未拉到数据时只显示一行提示，不撑出空列表。
class InnovationCreditCard extends StatefulWidget {
  const InnovationCreditCard({super.key, this.controller});

  /// 宿主可注入独立状态，默认与双创学分详情共用实例。
  final InnovationCreditController? controller;

  @override
  State<InnovationCreditCard> createState() => _InnovationCreditCardState();
}

class _InnovationCreditCardState extends State<InnovationCreditCard> {
  late final _controller =
      widget.controller ?? InnovationCreditController.instance;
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
        final credit = c.credit;
        if (StudyCardDensityScope.isCompact(context)) {
          return DesktopStudyRow(
            title: '双创学分',
            location: '/apps/innovation-credit',
            value: credit == null
                ? null
                : credit.total.isEmpty
                ? '查看详情'
                : '${credit.total} 学分',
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
        } else if (credit == null) {
          body = _Placeholder(
            text: c.loading ? '正在获取双创学分…' : (error ?? '暂无数据'),
            action: c.loading ? null : '重试',
            onTap: () => refreshWithFeedback(context, c.refresh),
            isError: !c.loading && error != null,
          );
        } else {
          body = _CreditBody(credit: credit);
        }

        final radius = BorderRadius.circular(AppRadii.of(context).card);
        return InkWell(
          onTap: credit == null
              ? null
              : () => AppNavigation.push(context, '/apps/innovation-credit'),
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
                      Icons.lightbulb_outline,
                      size: 18,
                      color: kInnovationColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '双创学分',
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

class _CreditBody extends StatelessWidget {
  const _CreditBody({required this.credit});

  final InnovationCredit credit;

  static const _maxItems = 3;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final items = credit.items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: credit.total.isEmpty ? '--' : credit.total,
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
            if (credit.grade.isNotEmpty) ...[
              _Tag(
                text: gradeLabel(credit),
                color: gradeColor(credit.gradeKind, palette),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Divider(height: 1, color: palette.rowDivider),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '暂无已认定的学分项目',
              style: TextStyle(fontSize: 12, color: palette.hint),
            ),
          )
        else
          for (final item in items.take(_maxItems))
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    item.name,
                    style: TextStyle(fontSize: 13, color: palette.titleText),
                  ),
                  Text(
                    item.date,
                    style: TextStyle(fontSize: 11, color: palette.hint),
                  ),
                  Text(
                    item.score.isEmpty ? '--' : '+${item.score}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: palette.accent,
                    ),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                items.length > _maxItems
                    ? '共 ${items.length} 项 · 查看全部'
                    : '查看明细',
                style: TextStyle(fontSize: 12, color: palette.labelText),
              ),
            ),
            Icon(Icons.chevron_right, color: palette.chevron),
          ],
        ),
      ],
    );
  }
}

/// 成绩评定的展示文案：平台原话「不及格」对还在攒分的学生太刺眼，改成
/// 中性的「未达标」；其余照页面原文显示。
String gradeLabel(InnovationCredit credit) => switch (credit.gradeKind) {
  InnovationStatusKind.rejected => '未达标',
  _ => credit.grade,
};

/// 成绩评定用的颜色：合格绿、未达标灰（只是还没攒够，不是出了什么错）。
///
/// [palette] 由调用方从 `AppPalette.of(context)` 取，保证深色下跟随提亮。
Color gradeColor(InnovationStatusKind? kind, AppPalette palette) =>
    switch (kind) {
      InnovationStatusKind.approved => palette.success,
      InnovationStatusKind.rejected => palette.hint,
      _ => palette.labelText,
    };

/// 条目状态用的颜色：通过绿、审核中橙、驳回红。
///
/// [palette] 由调用方从 `AppPalette.of(context)` 取，保证深色下跟随提亮。
Color statusColor(InnovationStatusKind kind, AppPalette palette) =>
    switch (kind) {
      InnovationStatusKind.approved => palette.success,
      InnovationStatusKind.pending => palette.warning,
      InnovationStatusKind.rejected => palette.danger,
    };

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
