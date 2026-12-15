import 'package:flutter/material.dart';

import '../app_snack_bar.dart';
import '../navigation/app_navigation.dart';
import 'silent_refresh.dart';

/// 单卡和详情页保留原有失败展示，只在手动操作成功时反馈。
Future<void> refreshWithFeedback(
  BuildContext context,
  Future<void> Function() refresh,
) async {
  final updated = await SilentRefresh.runSingle(refresh);
  if (context.mounted && updated) showRefreshSuccess(context);
}

/// 由操作发起页展示一次成功提示。
void showRefreshSuccess(BuildContext context) =>
    _show(context, '已更新', AppSnackBarTone.success);

/// 批次结束后按来源一次性告知结果，跳过的任务不参与提示。
void showRefreshBatch(
  BuildContext context,
  RefreshBatch batch, {
  required VoidCallback onRetry,
  Key? retryKey,
  String successMessage = '已更新',
  Key? key,
}) {
  if (batch.isEmpty) return;
  if (!batch.hasFailure) {
    _show(context, successMessage, AppSnackBarTone.success, key: key);
    return;
  }
  if (!batch.hasUpdated) {
    _show(
      context,
      '更新失败，请稍后再试',
      AppSnackBarTone.error,
      retry: SnackBarAction(
        key: retryKey,
        label: '重试',
        onPressed: () {
          if (context.mounted && _isVisible(context)) onRetry();
        },
      ),
      key: key,
    );
    return;
  }
  final failed = [
    for (final entry in batch.parts.entries)
      if (entry.value == RefreshStatus.failure) entry.key,
  ];
  final message = failed.length == 1
      ? '${failed.single} 更新失败'
      : '有 ${failed.length} 项数据更新失败';
  _show(context, message, AppSnackBarTone.warning, key: key);
}

bool _isVisible(BuildContext context) =>
    AppNavigation.isVisibleOf(context) &&
    ModalRoute.isCurrentOf(context) != false;

void _show(
  BuildContext context,
  String message,
  AppSnackBarTone tone, {
  SnackBarAction? retry,
  Key? key,
}) {
  if (!_isVisible(context)) return;
  ScaffoldMessenger.of(context).showSnackBar(
    AppSnackBar(
      key: key,
      tone: tone,
      content: Text(message),
      duration: Duration(seconds: tone == AppSnackBarTone.success ? 2 : 4),
      persist: false,
      action: retry,
    ),
  );
}
