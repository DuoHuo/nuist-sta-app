import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/radii.dart';
import 'pu_models.dart';
import 'pu_theme.dart';

/// 宽屏多列布局下的 PU 活动网格卡片，沿用 `pu_theme.dart` 视觉规范。
class PuDesktopGridCard extends StatelessWidget {
  const PuDesktopGridCard({
    super.key,
    required this.activity,
    required this.status,
    required this.onTap,
  });

  final PuActivity activity;
  final PuActivityStatus? status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = puAccent(palette);
    final name = activity.name ?? '活动';
    final category = activity.category;
    final hours = activity.hours;
    final address = (activity.address ?? '').trim();
    final timeRange = formatPuActivityRange(
      activity.startTime,
      activity.endTime,
    );

    Widget line(IconData icon, String text, {bool tabular = false}) => Row(
      children: [
        Icon(icon, size: 14, color: palette.hint),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.25,
              color: palette.labelText,
              fontFeatures: tabular
                  ? const [FontFeature.tabularFigures()]
                  : null,
            ),
          ),
        ),
      ],
    );

    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: accent.withValues(alpha: 0.07),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.28,
                        color: palette.titleText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (status case final value?) ...[
                    const SizedBox(width: 8),
                    _StatusBadge(palette: palette, status: value),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (category != null) ...[
                    Flexible(
                      child: _CategoryBadge(palette: palette, label: category),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      hours != null ? '$hours 学时' : '暂无学时',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.2,
                        fontWeight: hours != null
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: hours != null ? accent : palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              if (address.isNotEmpty) ...[
                line(Icons.location_on_outlined, address),
                const SizedBox(height: 5),
              ],
              line(Icons.schedule_outlined, timeRange, tabular: true),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.palette, required this.status});

  final AppPalette palette;
  final PuActivityStatus status;

  @override
  Widget build(BuildContext context) {
    final style = puStatusStyle(palette, status);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          status.label,
          style: TextStyle(
            fontSize: 11,
            height: 1.15,
            color: style.foreground,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _CategoryBadge extends StatelessWidget {
  const _CategoryBadge({required this.palette, required this.label});

  final AppPalette palette;
  final String label;

  @override
  Widget build(BuildContext context) {
    final style = puCategoryStyle(palette);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: style.border, width: 0.6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 10.5,
            height: 1.15,
            color: style.foreground,
          ),
        ),
      ),
    );
  }
}
