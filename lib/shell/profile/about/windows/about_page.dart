part of '../about_page.dart';

/// Windows 关于页。
class WindowsAboutPage extends _AboutPageInput {
  const WindowsAboutPage({
    super.key,
    super.updates,
    super.contributors,
    super.avatarLoader,
  });

  @override
  State<WindowsAboutPage> createState() => _WindowsAboutPageViewState();
}

class _WindowsAboutPageViewState extends _AboutPageState<WindowsAboutPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final iconCacheSize = math.max(
      1,
      (72 * MediaQuery.devicePixelRatioOf(context)).round(),
    );
    return WindowsDetail.reading(
      context,
      Scaffold(
        appBar: AppBar(title: const Text('关于')),
        body: CenteredListScope(
          builder: (context, side) => ListView(
            padding: EdgeInsets.fromLTRB(
              side,
              24,
              side,
              16 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.asset(
                    'assets/images/app_icon_mascot_color.png',
                    width: 72,
                    height: 72,
                    cacheWidth: iconCacheSize,
                    cacheHeight: iconCacheSize,
                    semanticLabel: '$kAppName 图标',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                kAppName,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.titleText,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: kDebugMode ? null : _onVersionTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    _version ?? '',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: palette.hint, fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              if (!_updates.disabled) ...[
                // 底色与水波纹画在卡片自己的 Material 上：tileColor 会画到 Scaffold 的
                // Material，列表滚动时不重绘，白底停在原处不跟随。
                Material(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: ListenableBuilder(
                    listenable: _updates,
                    builder: (context, _) => ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      leading: Icon(
                        Icons.system_update_rounded,
                        color: palette.accent,
                      ),
                      title: Text(_checkingUpdate ? '正在检查更新…' : '检查更新'),
                      trailing: _checkingUpdate
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : _updates.task.hasTask || _updates.available != null
                          ? TextButton(
                              onPressed: () => showUpdateDetails(
                                context,
                                controller: _updates,
                              ),
                              child: Text(
                                _updates.task.hasTask ? '下载进度' : '查看更新',
                              ),
                            )
                          : null,
                      onTap: _checkingUpdate ? null : _checkUpdates,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '贡献者',
                      style: TextStyle(
                        color: palette.titleText,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ListenableBuilder(
                      listenable: _controller,
                      builder: (context, _) => _buildContributors(palette),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Material(
                color: palette.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      key: const Key('about_privacy'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      leading: Icon(
                        Icons.privacy_tip_outlined,
                        color: palette.accent,
                      ),
                      title: const Text('隐私政策'),
                      trailing: Icon(
                        Icons.chevron_right,
                        color: palette.chevron,
                      ),
                      onTap: () => AppNavigation.push(context, '/privacy'),
                    ),
                    Divider(height: 1, indent: 16, color: palette.rowDivider),
                    ListTile(
                      key: const Key('about_licenses'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      leading: Icon(
                        Icons.description_outlined,
                        color: palette.accent,
                      ),
                      title: const Text('开源许可'),
                      trailing: Icon(
                        Icons.chevron_right,
                        color: palette.chevron,
                      ),
                      onTap: () => AppNavigation.push(context, '/licenses'),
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
}
