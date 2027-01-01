import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../core/app_snack_bar.dart';
import '../../../core/app_info.dart';
import '../../../core/colors.dart';
import '../../../core/layout/centered_content.dart';
import '../../../core/logging/app_log.dart';
import '../../../core/navigation/app_navigation.dart';
import '../../../core/radii.dart';
import '../../update/update_controller.dart';
import '../../update/update_dialog.dart';
import 'contributor_avatar.dart';
import 'contributor_controller.dart';
import 'contributor_models.dart';

/// 版本号展示格式：`v1.2.3 (45)`。
String formatAppVersion(String version, String buildNumber) =>
    buildNumber.isEmpty ? 'v$version' : 'v$version ($buildNumber)';

/// 按卡片可用宽度与缩放后标签字号计算贡献者网格列数。
@visibleForTesting
int computeContributorColumns({
  required double maxWidth,
  required double scaledLabelFontSize,
}) {
  const spacing = 8.0;
  final minCellWidth = math.max(66.0, scaledLabelFontSize * 5);
  if (!maxWidth.isFinite || maxWidth <= 0) return 1;
  return math.max(1, ((maxWidth + spacing) / (minCellWidth + spacing)).floor());
}

/// 关于页：应用图标、名称、版本号与贡献者名单。
class AboutPage extends StatefulWidget {
  const AboutPage({
    super.key,
    this.updates,
    this.contributors,
    this.avatarLoader,
  });

  /// 默认使用应用级更新状态，测试可注入同一控制器。
  final UpdateController? updates;

  /// 测试可注入自定义贡献者控制器；为空时由页面自建并在退出时释放。
  final ContributorController? contributors;

  /// 测试可注入自定义头像加载器；为空时使用全局单例。
  final ContributorAvatarLoader? avatarLoader;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  late final ContributorController _controller =
      widget.contributors ?? ContributorController();
  late final bool _ownsController = widget.contributors == null;
  String? _version;
  int _versionTapCount = 0;
  Timer? _versionTapReset;
  bool _checkingUpdate = false;
  UpdateController get _updates => widget.updates ?? UpdateController.instance;

  @override
  void initState() {
    super.initState();
    if (_controller.items == null &&
        !_controller.loading &&
        !_controller.failed) {
      _controller.load();
    }
    _loadVersion();
    unawaited(_updates.ensureStarted());
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(
          () => _version = formatAppVersion(info.version, info.buildNumber),
        );
      }
    } catch (_) {
      // 没有平台通道时不显示版本号。
    }
  }

  void _onVersionTap() {
    if (_version == null) return;
    _versionTapReset?.cancel();
    _versionTapCount++;
    if (_versionTapCount < 5) {
      _versionTapReset = Timer(const Duration(seconds: 3), () {
        _versionTapCount = 0;
      });
      return;
    }
    _versionTapCount = 0;
    AppLog.diagnosticsVisible.value = true;
    _message('已显示诊断与日志入口');
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        AppSnackBar(tone: AppSnackBarTone.success, content: Text(text)),
      );
  }

  Future<void> _checkUpdates() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    await _updates.check(manual: true);
    if (!mounted) return;
    setState(() => _checkingUpdate = false);
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final release = _updates.available;
    final failed = _updates.checkError != null;
    final navigator = Navigator.of(context, rootNavigator: true);
    final updates = _updates;
    if (!failed && release != null) _updates.markPrompted(release);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        AppSnackBar(
          tone: failed ? AppSnackBarTone.error : AppSnackBarTone.info,
          content: Text(
            failed
                ? '检查更新失败'
                : release == null
                ? '暂无新版本'
                : '发现新版本 v${release.versionName}',
          ),
          action: !failed && release != null
              ? SnackBarAction(
                  label: '查看',
                  onPressed: () {
                    if (navigator.mounted) {
                      showUpdateDetails(navigator.context, controller: updates);
                    }
                  },
                )
              : null,
        ),
      );
  }

  @override
  void dispose() {
    _versionTapReset?.cancel();
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final iconCacheSize = math.max(
      1,
      (72 * MediaQuery.devicePixelRatioOf(context)).round(),
    );
    return Scaffold(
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
                  'assets/images/app_icon.png',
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
                borderRadius: BorderRadius.circular(AppRadii.of(context).card),
                clipBehavior: Clip.antiAlias,
                child: ListenableBuilder(
                  listenable: _updates,
                  builder: (context, _) => ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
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
                borderRadius: BorderRadius.circular(AppRadii.of(context).card),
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
              borderRadius: BorderRadius.circular(AppRadii.of(context).card),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  ListTile(
                    key: const Key('about_privacy'),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: Icon(
                      Icons.privacy_tip_outlined,
                      color: palette.accent,
                    ),
                    title: const Text('隐私政策'),
                    trailing: Icon(Icons.chevron_right, color: palette.chevron),
                    onTap: () => AppNavigation.push(context, '/privacy'),
                  ),
                  Divider(height: 1, indent: 16, color: palette.rowDivider),
                  ListTile(
                    key: const Key('about_licenses'),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: Icon(
                      Icons.description_outlined,
                      color: palette.accent,
                    ),
                    title: const Text('开源许可'),
                    trailing: Icon(Icons.chevron_right, color: palette.chevron),
                    onTap: () => AppNavigation.push(context, '/licenses'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContributors(AppPalette palette) {
    final items = _controller.items;
    if (items == null) {
      if (_controller.failed) {
        return Center(
          child: Column(
            children: [
              Text(
                '贡献者名单暂时无法获取',
                style: TextStyle(color: palette.hint, fontSize: 13),
              ),
              TextButton(onPressed: _controller.retry, child: const Text('重试')),
            ],
          ),
        );
      }
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (items.isEmpty) {
      return Text('暂无', style: TextStyle(color: palette.hint, fontSize: 13));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaledLabelFontSize = MediaQuery.textScalerOf(context).scale(12);
        final columns = computeContributorColumns(
          maxWidth: constraints.maxWidth,
          scaledLabelFontSize: scaledLabelFontSize,
        );
        final rowCount = (items.length + columns - 1) ~/ columns;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var row = 0; row < rowCount; row++) ...[
              if (row > 0) const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var col = 0; col < columns; col++) ...[
                    if (col > 0) const SizedBox(width: 8),
                    if (row * columns + col < items.length)
                      Expanded(
                        child: _ContributorChip(
                          contributor: items[row * columns + col],
                          avatarLoader: widget.avatarLoader,
                        ),
                      )
                    else
                      const Spacer(),
                  ],
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class _ContributorChip extends StatelessWidget {
  const _ContributorChip({required this.contributor, this.avatarLoader});

  final Contributor contributor;
  final ContributorAvatarLoader? avatarLoader;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // 首字母贴在 accent 实心圆上，仅在无头像、加载中或加载失败时展示；
    // 头像解码完成后不叠加底色，避免带透明通道的图片透出蓝色圆底。
    final fallback = ColoredBox(
      color: palette.accent,
      child: Center(
        child: Text(
          contributor.name.characters.first,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
    );
    final avatar = contributor.avatar;
    return LayoutBuilder(
      builder: (context, constraints) {
        final avatarSize = constraints.maxWidth.isFinite
            ? math.min(44.0, math.max(0.0, constraints.maxWidth))
            : 44.0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipOval(
              child: SizedBox.square(
                dimension: avatarSize,
                child: avatar == null
                    ? fallback
                    : ContributorAvatar(
                        url: avatar,
                        crc32: contributor.crc32,
                        size: avatarSize,
                        loader: avatarLoader,
                        fallback: fallback,
                      ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              contributor.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.labelText, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}
