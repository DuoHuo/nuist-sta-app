part of '../profile/settings/settings_page.dart';

/// Windows 设置页只显示当前平台可用的操作。隐私和诊断共用同一套状态与确认流程。
class WindowsSettingsPage extends StatelessWidget {
  const WindowsSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: CenteredListScope(
        maxWidth: 820,
        builder: (context, side) => ListView(
          padding: EdgeInsets.fromLTRB(side, 20, side, 32),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '外观',
                      style: TextStyle(
                        color: p.titleText,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ValueListenableBuilder<ThemeMode>(
                      key: const Key('settings_theme_mode'),
                      valueListenable: AppThemeMode.instance,
                      builder: (context, selected, _) => Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          for (final item in const [
                            (
                              ThemeMode.system,
                              Icons.brightness_auto_outlined,
                              '跟随系统',
                            ),
                            (ThemeMode.light, Icons.light_mode_outlined, '浅色'),
                            (ThemeMode.dark, Icons.dark_mode_outlined, '深色'),
                          ])
                            ChoiceChip(
                              avatar: Icon(item.$2, size: 17),
                              label: Text(item.$3),
                              selected: selected == item.$1,
                              onSelected: (_) =>
                                  AppThemeMode.instance.set(item.$1),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.privacy_tip_outlined),
                    title: const Text('隐私政策'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => AppNavigation.push(context, '/privacy'),
                  ),
                  ValueListenableBuilder<PrivacyDecision>(
                    valueListenable: PrivacyConsent.instance,
                    builder: (context, decision, _) {
                      final accepted = decision == PrivacyDecision.accepted;
                      return ListTile(
                        key: const Key('settings_privacy_consent'),
                        leading: const Icon(Icons.verified_user_outlined),
                        title: Text(accepted ? '撤回隐私政策同意' : '同意隐私政策'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => accepted
                            ? confirmWithdrawPrivacyConsent(context)
                            : PrivacyConsent.instance.set(
                                PrivacyDecision.accepted,
                              ),
                      );
                    },
                  ),
                  if (kDebugMode)
                    ListTile(
                      leading: const Icon(Icons.developer_mode),
                      title: const Text('调试环境'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          AppNavigation.push(context, '/settings/debug'),
                    ),
                ],
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: AppLog.diagnosticsVisible,
              builder: (context, visible, _) => kDebugMode || visible
                  ? MiuixTheme(
                      data: _settingsMiuixTheme(Theme.of(context).brightness),
                      child: const _DiagnosticLogSection(),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
