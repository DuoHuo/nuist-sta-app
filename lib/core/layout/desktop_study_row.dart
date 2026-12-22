import 'package:flutter/material.dart';

import '../colors.dart';
import '../navigation/app_navigation.dart';
import '../refresh/refresh_feedback.dart';

/// 桌面学业概览下的紧凑入口，保留各卡片原有的绑定、重试和加载状态。
class DesktopStudyRow extends StatelessWidget {
  const DesktopStudyRow({
    super.key,
    required this.title,
    required this.icon,
    required this.location,
    required this.value,
    required this.bound,
    required this.loading,
    required this.retry,
    this.error,
  });

  final String title;
  final IconData icon;
  final String location;
  final String? value;
  final bool bound;
  final bool loading;
  final String? error;
  final Future<void> Function() retry;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final waiting = bound && value == null && loading;
    final label = !bound ? '去绑定' : value ?? (waiting ? '加载中…' : '重试');
    return InkWell(
      onTap: waiting
          ? null
          : () {
              if (!bound) {
                AppNavigation.push(context, '/portal-bind');
              } else if (value == null) {
                refreshWithFeedback(context, retry);
              } else {
                AppNavigation.push(context, location);
              }
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            Divider(height: 1, color: p.rowDivider),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: p.labelText),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(fontSize: 14, color: p.titleText),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: 13, color: p.labelText),
                    ),
                  ),
                  if (!waiting)
                    Icon(Icons.chevron_right, size: 18, color: p.labelText),
                ],
              ),
            ),
            if (bound && !loading && value == null && error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  error!,
                  style: TextStyle(fontSize: 12, color: p.danger),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
