import 'package:flutter/widgets.dart';

import '../core/app_manifest.dart';
import '../core/navigation/app_navigation.dart';
import '../core/ui/miuix_dialog.dart';

/// 进入小程序；声明了 [AppManifest.entryNotice] 时先弹确认，点「继续」才进入。
Future<void> openGridApp(BuildContext context, AppManifest app) async {
  if (app.entryNotice case final notice?) {
    final shouldShow = await notice.shouldShow?.call() ?? true;
    if (!context.mounted) return;
    if (shouldShow) {
      final proceed = await showMiuixConfirmDialog(
        context,
        title: notice.title,
        message: notice.message,
        confirmLabel: '继续',
        useRootNavigator: true,
      );
      if (!proceed || !context.mounted) return;
    }
  }
  if (!context.mounted) return;
  AppNavigation.push(context, '/apps/${app.id}');
}
