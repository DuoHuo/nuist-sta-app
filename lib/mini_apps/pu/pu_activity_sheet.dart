import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/colors.dart';
import '../../core/ui/miuix_dialog.dart';
import 'pu_controller.dart';
import 'pu_models.dart';
import 'pu_theme.dart';

/// 展示 PU 活动详情（Miuix 底部弹窗风格）。
Future<void> showPuActivityDetails(
  BuildContext context,
  PuSession session,
  PuActivity row, {
  PuActivityStatus? status,
}) async {
  final request = row.id == null
      ? null
      : PuController.instance.client.queries(session).activityDetail(row.id!);
  await showMiuixDialog<void>(
    context,
    title: row.name ?? '活动详情',
    maxWidth: 480,
    insideMargin: const Size(18, 16),
    builder: (context, dialog) => _PuActivityDetailContent(
      row: row,
      status: status,
      request: request,
      onClose: () => dialog.close(),
    ),
  );
}

class _PuActivityDetailContent extends StatelessWidget {
  const _PuActivityDetailContent({
    required this.row,
    required this.status,
    required this.request,
    required this.onClose,
  });

  final PuActivity row;
  final PuActivityStatus? status;
  final Future<PuActivity>? request;
  final VoidCallback onClose;

  String _range(String? start, String? end) {
    final s = (start ?? '').trim();
    final e = (end ?? '').trim();
    if (s.isEmpty && e.isEmpty) return '待定';
    return '${s.isEmpty ? "待定" : s} ～ ${e.isEmpty ? "待定" : e}';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final maxScrollHeight = (MediaQuery.sizeOf(context).height * 0.56).clamp(
      220.0,
      480.0,
    );

    return FutureBuilder<PuActivity>(
      future: request,
      builder: (context, snapshot) {
        final detail = snapshot.data;
        final category = detail?.category ?? row.category;
        final hours = detail?.hours ?? row.hours;
        final joinRange = _range(
          detail?.joinStartTime ?? row.joinStartTime,
          detail?.joinEndTime ?? row.joinEndTime,
        );
        final eventRange = _range(
          detail?.startTime ?? row.startTime,
          detail?.endTime ?? row.endTime,
        );
        final address = (detail?.address ?? row.address ?? '').trim();
        final contact = (detail?.contact ?? row.contact ?? '').trim();
        final phone = (detail?.phone ?? row.phone ?? '').trim();
        final description = (detail?.description ?? row.description ?? '')
            .trim();
        final loading = snapshot.connectionState == ConnectionState.waiting;
        final hasContact = contact.isNotEmpty || phone.isNotEmpty;
        final contactText = [
          if (contact.isNotEmpty) contact,
          if (phone.isNotEmpty) phone,
        ].join('　');

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxScrollHeight),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (status != null ||
                        category != null ||
                        hours != null ||
                        loading)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (status case final s?)
                              _statusPill(palette, theme, s),
                            if (category != null)
                              _neutralPill(palette, theme, category),
                            if (hours != null)
                              _neutralPill(
                                palette,
                                theme,
                                '$hours 学时',
                                tabular: true,
                              ),
                            if (loading)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: palette.hint,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      '正在加载详情…',
                                      style: theme.labelSmall?.copyWith(
                                        color: palette.hint,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (snapshot.hasError) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          '详情加载失败，重新打开可重试',
                          style: theme.bodySmall?.copyWith(
                            color: palette.danger,
                          ),
                        ),
                      ),
                    ],
                    Container(
                      decoration: BoxDecoration(
                        color: palette.pageBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Column(
                        children: [
                          _infoRow(
                            palette,
                            theme,
                            Icons.how_to_reg_outlined,
                            '报名时间',
                            joinRange,
                          ),
                          Divider(height: 1, color: palette.rowDivider),
                          _infoRow(
                            palette,
                            theme,
                            Icons.schedule_outlined,
                            '活动时间',
                            eventRange,
                          ),
                          Divider(height: 1, color: palette.rowDivider),
                          _infoRow(
                            palette,
                            theme,
                            Icons.location_on_outlined,
                            '活动地点',
                            address.isEmpty ? '暂无信息' : address,
                          ),
                          if (hasContact) ...[
                            Divider(height: 1, color: palette.rowDivider),
                            _infoRow(
                              palette,
                              theme,
                              Icons.person_outline,
                              '负责人',
                              contactText,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '活动简介',
                      style: theme.titleSmall?.copyWith(
                        color: palette.titleText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      description.isEmpty ? '暂无简介' : description,
                      style: theme.bodySmall?.copyWith(
                        fontSize: 13,
                        color: description.isEmpty
                            ? palette.hint
                            : palette.labelText,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            MiuixButton(onPressed: onClose, child: const Text('关闭')),
          ],
        );
      },
    );
  }

  Widget _statusPill(
    AppPalette palette,
    TextTheme theme,
    PuActivityStatus status,
  ) {
    final style = puStatusStyle(palette, status);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          status.label,
          style: theme.labelSmall?.copyWith(
            color: style.foreground,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _neutralPill(
    AppPalette palette,
    TextTheme theme,
    String text, {
    bool tabular = false,
  }) {
    final style = puCategoryStyle(palette);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: style.border, width: 0.7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Text(
          text,
          style: theme.labelSmall?.copyWith(
            color: style.foreground,
            fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
          ),
        ),
      ),
    );
  }

  Widget _infoRow(
    AppPalette palette,
    TextTheme theme,
    IconData icon,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: palette.labelText),
          const SizedBox(width: 8),
          SizedBox(
            width: 56,
            child: Text(
              label,
              style: theme.bodySmall?.copyWith(color: palette.hint),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SelectableText(
              value,
              style: theme.bodySmall?.copyWith(
                color: palette.titleText,
                height: 1.35,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
