import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/academic_mode.dart';
import '../../../core/app_registry.dart';
import '../../../core/home/home_card_layout_store.dart';
import '../../../core/layout/centered_content.dart';
import '../../../core/navigation/app_navigation.dart';
import '../../../core/navigation/app_page.dart';
import '../../../core/app_snack_bar.dart';
import '../../../core/app_select.dart';
import '../../../core/colors.dart';
import '../../../core/logging/app_log.dart';
import '../../../core/logging/log_export_service.dart';
import '../../../core/ui/miuix_dialog.dart';
import '../../../core/logging/log_store.dart';
import '../../../core/predictive_back_setting.dart';
import '../../../core/privacy/privacy_consent.dart';
import '../../../core/privacy/privacy_consent_dialog.dart';
import '../../../core/theme_mode.dart';
import '../../../mini_apps/registry.dart';
import 'app_icon_controller.dart';

/// App 级设置页：教务模式、外观模式、预测性返回、应用图标，以及本地诊断日志的导出、详细模式与清理。
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    this.showAppIconEntry,
    this.registry,
    this.cardLayoutStore,
    this.academicTrack,
  });

  /// 应用图标入口的可见性；为空时仅在 Android 显示。
  final bool? showAppIconEntry;

  /// 测试可覆盖注册表；默认使用全局注册表。
  final AppRegistry? registry;

  /// 测试可覆盖首页布局存储；默认使用全局单例。
  final HomeCardLayoutStore? cardLayoutStore;

  /// 测试可覆盖教务模式状态；默认使用全局单例。
  final AppAcademicTrack? academicTrack;

  static const themeModeLabels = {
    ThemeMode.system: '跟随系统',
    ThemeMode.light: '浅色',
    ThemeMode.dark: '深色',
  };

  Future<void> _switchAcademicTrack(AcademicTrack next) async {
    final trackStore = academicTrack ?? AppAcademicTrack.instance;
    if (trackStore.value == next) return;
    final layoutStore = cardLayoutStore ?? HomeCardLayoutStore.instance;
    final all = registry ?? appRegistry;
    await Future.wait([
      trackStore.set(next),
      layoutStore.applyAcademicTrack(all.apps, next),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    // 下拉菜单需要页面内的 Miuix 弹层宿主；弹层与设置行共用同一套紧凑主题。
    return MiuixTheme(
      data: _settingsMiuixTheme(Theme.of(context).brightness),
      child: MiuixPopupScope(
        establishRoot: true,
        child: Stack(
          fit: StackFit.expand,
          children: [_buildPage(context), const MiuixPopupHost()],
        ),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    final palette = AppPalette.of(context);
    final modes = themeModeLabels.entries.toList();
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final showAppIcon = showAppIconEntry ?? isAndroid;
    // 预测性返回只在 Android 生效，其他平台不显示开关。
    final showPredictiveBack = isAndroid;
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('设置')),
      body: CenteredListScope(
        builder: (context, side) => ListView(
          padding: EdgeInsets.fromLTRB(
            side,
            0,
            side,
            16 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            const _SectionTitle('教务模式', first: true),
            _SettingsCard(
              children: [
                ValueListenableBuilder<AcademicTrack>(
                  valueListenable: academicTrack ?? AppAcademicTrack.instance,
                  builder: (context, current, _) =>
                      MiuixOverlayDropdownPreference(
                        key: const Key('settings_academic_track'),
                        title: '学生类型',
                        insideMargin: _settingsRowMargin,
                        items: [
                          for (final track in AcademicTrack.values) track.label,
                        ],
                        selectedIndex: current.index,
                        onSelectedIndexChange: (index) => unawaited(
                          _switchAcademicTrack(AcademicTrack.values[index]),
                        ),
                      ),
                ),
              ],
            ),
            const _SectionNote(
              '切换为研究生模式会自动隐藏不适用的功能入口（首页隐藏项仍可在整理首页中手动添加），切回本科生时自动恢复；切换不会清除本地缓存。',
            ),
            const _SectionTitle('外观'),
            _SettingsCard(
              children: [
                ValueListenableBuilder<ThemeMode>(
                  valueListenable: AppThemeMode.instance,
                  builder: (context, current, _) =>
                      MiuixOverlayDropdownPreference(
                        key: const Key('settings_theme_mode'),
                        title: '深色模式',
                        insideMargin: _settingsRowMargin,
                        items: [for (final mode in modes) mode.value],
                        selectedIndex: math.max(
                          0,
                          modes.indexWhere((mode) => mode.key == current),
                        ),
                        onSelectedIndexChange: (index) =>
                            AppThemeMode.instance.set(modes[index].key),
                      ),
                ),
              ],
            ),
            if (showPredictiveBack) ...[
              const _SectionTitle('返回手势'),
              _SettingsCard(
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: AppPredictiveBack.instance,
                    builder: (context, enabled, _) => MiuixSwitchPreference(
                      key: const Key('settings_predictive_back'),
                      title: '预测性返回动画',
                      insideMargin: _settingsRowMargin,
                      value: enabled,
                      onChanged: AppPredictiveBack.instance.set,
                    ),
                  ),
                  ValueListenableBuilder<BackAnimationSpeed>(
                    valueListenable: AppBackAnimationSpeed.instance,
                    builder: (context, current, _) =>
                        MiuixOverlayDropdownPreference(
                          key: const Key('settings_back_speed'),
                          title: '动画速率',
                          insideMargin: _settingsRowMargin,
                          items: [
                            for (final speed in BackAnimationSpeed.values)
                              speed.label,
                          ],
                          selectedIndex: current.index,
                          onSelectedIndexChange: (index) =>
                              AppBackAnimationSpeed.instance.set(
                                BackAnimationSpeed.values[index],
                              ),
                        ),
                  ),
                ],
              ),
            ],
            if (showAppIcon) ...[
              const _SectionTitle('应用图标'),
              const _AppIconEntry(),
            ],
            const _SectionTitle('隐私'),
            const _PrivacyConsentEntry(),
            if (kDebugMode) ...[
              const _SectionTitle('开发者选项'),
              _SettingsCard(
                children: [
                  MiuixArrowPreference(
                    title: '调试环境',
                    summary: '数据来源、故障场景与测试通知',
                    insideMargin: _settingsRowMargin,
                    onClick: () =>
                        AppNavigation.push(context, '/settings/debug'),
                  ),
                ],
              ),
            ],
            ValueListenableBuilder<bool>(
              valueListenable: AppLog.diagnosticsVisible,
              builder: (context, visible, _) => kDebugMode || visible
                  ? const _DiagnosticLogSection()
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

/// 设置行统一内边距：比 Miuix 默认的四周 16 更紧凑一些。
const _settingsRowMargin = EdgeInsets.symmetric(horizontal: 16, vertical: 12);

/// 设置页的 Miuix 主题：字号比默认小一档，字重整体降 100。
///
/// 基础行标题、下拉项等处的 w500 写死在组件内，只能用全局字重偏移降下来；
/// 未指定字重的正文先补到 w500，偏移后仍是常规字重，不会变细。
MiuixThemeData _settingsMiuixTheme(Brightness brightness) {
  final base = MiuixThemeData.of(brightness);
  final styles = base.textStyles;
  return base.copyWith(
    fontWeightAdjustment: base.fontWeightAdjustment - 100,
    textStyles: styles.copy(
      main: styles.main.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
      button: styles.button.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
      headline1: styles.headline1.copyWith(fontSize: 15),
      body1: styles.body1.copyWith(fontSize: 15),
      body2: styles.body2.copyWith(fontSize: 13),
      subtitle: styles.subtitle.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// 分组标题，文字与卡片内的行标题左对齐。
class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.first = false});

  final String text;

  /// 首个分组上方留白更小。
  final bool first;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: MiuixSmallTitle(
      text,
      insideMargin: EdgeInsets.fromLTRB(16, first ? 8 : 20, 16, 8),
    ),
  );
}

/// 分组下方的说明文字。
class _SectionNote extends StatelessWidget {
  const _SectionNote(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
    child: Text(
      text,
      style: TextStyle(color: AppPalette.of(context).labelText, fontSize: 12),
    ),
  );
}

/// Miuix 圆角卡片；按压高亮按卡片形状裁剪。
class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});

  final List<Widget> children;

  static const _radius = 16.0;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ClipPath(
      clipper: const ShapeBorderClipper(
        shape: MiuixSquircleBorder(cornerRadius: _radius),
      ),
      child: MiuixCard(
        cornerRadius: _radius,
        colors: MiuixCardColors(
          color: palette.surface,
          contentColor: palette.titleText,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// 设置页里的隐私政策入口：已同意时可撤回，未同意时可重新同意。
class _PrivacyConsentEntry extends StatelessWidget {
  const _PrivacyConsentEntry();

  @override
  Widget build(BuildContext context) {
    return _SettingsCard(
      children: [
        ValueListenableBuilder<PrivacyDecision>(
          valueListenable: PrivacyConsent.instance,
          builder: (context, decision, _) {
            final accepted = decision == PrivacyDecision.accepted;
            return MiuixArrowPreference(
              key: const Key('settings_privacy_consent'),
              title: accepted ? '撤回隐私政策同意' : '同意隐私政策',
              insideMargin: _settingsRowMargin,
              onClick: () => accepted
                  ? confirmWithdrawPrivacyConsent(context)
                  : PrivacyConsent.instance.set(PrivacyDecision.accepted),
            );
          },
        ),
      ],
    );
  }
}

/// 设置页里的应用图标入口：展示当前图标，点击进入选择页。
class _AppIconEntry extends StatefulWidget {
  const _AppIconEntry();

  @override
  State<_AppIconEntry> createState() => _AppIconEntryState();
}

class _AppIconEntryState extends State<_AppIconEntry>
    with WidgetsBindingObserver {
  late final AppIconController _controller = AppIconController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_controller.ensureStarted());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_controller.refresh());
    }
  }

  Future<void> _open() async {
    await AppNavigation.push(context, '/settings/app-icon');
    if (mounted) await _controller.refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    const iconSize = 40.0;
    final iconCacheSize = math.max(
      1,
      (iconSize * MediaQuery.devicePixelRatioOf(context)).round(),
    );
    return _SettingsCard(
      children: [
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final choice = _controller.state.choice;
            return MiuixArrowPreference(
              key: const Key('settings_app_icon'),
              title: '应用图标',
              summary: '当前：${choice.label}',
              insideMargin: _settingsRowMargin,
              startAction: Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    choice.assetPath,
                    width: iconSize,
                    height: iconSize,
                    cacheWidth: iconCacheSize,
                    cacheHeight: iconCacheSize,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: iconSize,
                      height: iconSize,
                      color: palette.pageBg,
                      child: Icon(Icons.apps_rounded, color: palette.hint),
                    ),
                  ),
                ),
              ),
              onClick: _open,
            );
          },
        ),
      ],
    );
  }
}

class _DiagnosticLogSection extends StatefulWidget {
  const _DiagnosticLogSection();

  @override
  State<_DiagnosticLogSection> createState() => _DiagnosticLogSectionState();
}

class _DiagnosticLogSectionState extends State<_DiagnosticLogSection> {
  static final _log = AppLog.logger('app.logging');
  LogStoreStats? _stats;
  bool _working = false;
  String? _progress;
  bool _statsFailed = false;
  bool _statsLoading = false;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _loadStats();
    AppLog.verboseEnabled.addListener(_updateMode);
    AppLog.verboseExpiresAt.addListener(_updateMode);
    AppLog.storageAvailable.addListener(_updateMode);
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      _updateMode();
      if (!_working) unawaited(_loadStats());
    });
  }

  void _updateMode() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ticker?.cancel();
    AppLog.verboseEnabled.removeListener(_updateMode);
    AppLog.verboseExpiresAt.removeListener(_updateMode);
    AppLog.storageAvailable.removeListener(_updateMode);
    super.dispose();
  }

  Future<void> _loadStats() async {
    if (_statsLoading) return;
    _statsLoading = true;
    try {
      final stats = await AppLog.stats();
      if (mounted) {
        setState(() {
          _stats = stats;
          _statsFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _statsFailed = true);
    } finally {
      _statsLoading = false;
    }
  }

  Future<void> _preview() async {
    if (_working) return;
    setState(() {
      _working = true;
      _progress = '正在读取日志…';
    });
    try {
      final preview = await _log.operation('preview.read', () async {
        final snapshot = await AppLog.snapshot(expandAttachments: false);
        final records = await compute(_parseLogPreview, snapshot.content);
        return (records: records, stats: snapshot.stats);
      }, successLevel: AppLogLevel.debug);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        AppPageRoute(
          builder: (_) =>
              _LogPreviewPage(records: preview.records, stats: preview.stats),
        ),
      );
      await _loadStats();
    } catch (_) {
      if (mounted) _message('日志读取失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _export() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final confirmed = await showMiuixConfirmDialog(
        context,
        title: '导出诊断日志',
        message:
            '诊断文件包含完整请求与响应内容、错误原因和调用堆栈。文本会遮蔽可识别的凭据和个人信息；'
            '二进制附件保留原文件，无法自动检查其中的所有内容。'
            '分享前请检查内容，并确认接收方可信。',
        confirmLabel: '继续',
        cancelLabel: '取消',
      );
      if (!confirmed || !mounted) return;
      await _log.operation(
        'export.share',
        () async {
          setState(() => _progress = '正在生成诊断日志…');
          final file = await LogExportService.createExport();
          if (!mounted) return null;
          final box = context.findRenderObject() as RenderBox?;
          setState(() => _progress = '正在打开分享面板…');
          return SharePlus.instance.share(
            ShareParams(
              files: [XFile(file.path, mimeType: 'text/plain')],
              subject: 'NUIST++ 诊断日志',
              sharePositionOrigin: box == null
                  ? null
                  : box.localToGlobal(Offset.zero) & box.size,
            ),
          );
        },
        resultFields: (result) => {
          'outcome': result?.status.name ?? 'cancelled',
        },
      );
      await _loadStats();
    } catch (_) {
      if (mounted) _message('日志导出失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _clear() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final confirmed = await showMiuixConfirmDialog(
        context,
        title: '清除诊断日志',
        message: '将清除本机运行日志和应用生成的导出副本。清除后无法恢复，当前日志模式不变。',
        confirmLabel: '清除',
        cancelLabel: '取消',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
      setState(() => _progress = '正在清除日志…');
      await AppLog.clear();
      await _loadStats();
      if (mounted) _message('诊断日志已清除');
    } catch (error, stackTrace) {
      _log.warning('clear.failed', error: error, stackTrace: stackTrace);
      if (mounted) _message('部分日志未能清除，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _progress = null;
        });
      }
    }
  }

  void _message(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(AppSnackBar(content: Text(text)));
  }

  Future<void> _enableVerbose() async {
    if (_working || AppLog.verboseEnabled.value) return;
    await AppLog.enableVerbose();
    if (mounted) _message('详细日志已开启，将在 30 分钟后自动关闭');
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final stats = _stats;
    final detail = stats == null
        ? '正在统计…'
        : stats.bytes == 0
        ? '暂无可导出的日志'
        : '${_formatBytes(stats.bytes)}，最多保留 7 天';
    final verbose = AppLog.verboseEnabled.value;
    final until = AppLog.verboseExpiresAt.value;
    final remaining = until?.difference(DateTime.now().toUtc());
    final mode = !verbose
        ? '标准模式 · 关键步骤摘要，完整详情已保存'
        : '详细控制台 · 剩余 ${((remaining?.inSeconds ?? 0).clamp(0, 1800) / 60).ceil()} 分钟';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionTitle('诊断与日志'),
        _SettingsCard(
          children: [
            MiuixBasicComponent(
              title: mode,
              summary: !AppLog.storageAvailable.value
                  ? '日志存储暂不可用'
                  : _statsFailed
                  ? '日志统计失败，请稍后重试'
                  : (stats?.unreadableFileCount ?? 0) > 0
                  ? '部分文件不可读，其余日志仍可查看和导出'
                  : detail,
              insideMargin: _settingsRowMargin,
              startAction: _SettingsRowIcon(
                Icons.bug_report_outlined,
                enabled: true,
              ),
              endActions: verbose
                  ? [
                      MiuixTextButton(
                        '关闭',
                        minHeight: 32,
                        insideMargin: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        enabled: !_working,
                        onPressed: AppLog.disableVerbose,
                      ),
                    ]
                  : null,
              onClick: !verbose && !_working ? _enableVerbose : null,
            ),
            _SettingsActionRow(
              icon: Icons.subject_outlined,
              title: '查看日志',
              subtitle: '按模块与级别筛选，展开查看堆栈',
              enabled: !_working && (stats?.bytes ?? 0) > 0,
              onTap: _preview,
            ),
            _SettingsActionRow(
              icon: Icons.ios_share_outlined,
              title: '导出诊断日志',
              subtitle: '生成诊断文件，通过系统分享',
              enabled: !_working && (stats?.bytes ?? 0) > 0,
              onTap: _export,
            ),
            _SettingsActionRow(
              icon: Icons.delete_outline,
              title: '清除诊断日志',
              enabled:
                  !_working &&
                  ((stats?.bytes ?? 0) > 0 ||
                      (stats?.unreadableFileCount ?? 0) > 0 ||
                      (stats?.exportFileCount ?? 0) > 0),
              onTap: _clear,
            ),
          ],
        ),
        if (_progress != null) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
          const SizedBox(height: 6),
          Semantics(
            liveRegion: true,
            child: Text(_progress!, style: TextStyle(color: palette.labelText)),
          ),
        ],
        const _SectionNote('日志仅保存在本机，不会自动上传。'),
      ],
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
}

List<Map<String, Object?>> _parseLogPreview(String content) {
  final lines = const LineSplitter().convert(content);
  final records = <Map<String, Object?>>[];
  for (final line in lines.reversed) {
    try {
      final record = jsonDecode(line);
      if (record is Map<String, dynamic> &&
          record['level'] is String &&
          record['scope'] is String &&
          record['event'] is String) {
        records.add(record);
      }
    } catch (_) {
      // 损坏的单行跳过，不影响其他诊断事件。
    }
  }
  final times = <Map<String, Object?>, int>{
    for (final record in records)
      record: DateTime.tryParse('${record['ts']}')?.microsecondsSinceEpoch ?? 0,
  };
  records.sort((a, b) {
    final time = times[b]!.compareTo(times[a]!);
    return time != 0
        ? time
        : ((b['seq'] as int?) ?? 0).compareTo((a['seq'] as int?) ?? 0);
  });
  return records;
}

class _LogPreviewPage extends StatefulWidget {
  const _LogPreviewPage({required this.records, required this.stats});
  final List<Map<String, Object?>> records;
  final LogStoreStats stats;

  @override
  State<_LogPreviewPage> createState() => _LogPreviewPageState();
}

class _LogPreviewPageState extends State<_LogPreviewPage> {
  static final _log = AppLog.logger('app.logging');
  String _level = 'results';
  String? _scope;
  String? _trace;
  final _expanded = <String>{};
  late List<Map<String, Object?>> _records = widget.records;
  late LogStoreStats _stats = widget.stats;
  late List<String> _scopes = _collectScopes(_records);
  bool _refreshing = false;
  final _loadingDetails = <String>{};
  final _loadedDetails = <String, String>{};

  Future<void> _loadAttachment(
    Map<String, Object?> record,
    String identity,
  ) async {
    if (_loadingDetails.contains(identity) ||
        _loadedDetails.containsKey(identity)) {
      return;
    }
    setState(() => _loadingDetails.add(identity));
    try {
      final full = await AppLog.readRecord({
        'session_id': record['session_id'],
        'seq': record['seq'],
      }, timeout: const Duration(seconds: 30));
      final details = full == null
          ? '完整详情已过期或不可读取；导出会明确标记缺失的内容。'
          : await compute(AppLog.formatDetails, full);
      if (mounted && _expanded.contains(identity)) {
        setState(() => _loadedDetails[identity] = details);
      }
    } catch (_) {
      if (mounted && _expanded.contains(identity)) {
        setState(() => _loadedDetails[identity] = '附件暂不可读取，可重试读取或导出诊断。');
      }
    } finally {
      if (mounted) setState(() => _loadingDetails.remove(identity));
    }
  }

  static List<String> _collectScopes(List<Map<String, Object?>> records) =>
      records.map((record) => record['scope']! as String).toSet().toList()
        ..sort();

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final preview = await _log.operation('preview.refresh', () async {
        final snapshot = await AppLog.snapshot(expandAttachments: false);
        final records = await compute(_parseLogPreview, snapshot.content);
        return (records: records, stats: snapshot.stats);
      }, successLevel: AppLogLevel.debug);
      if (!mounted) return;
      setState(() {
        _records = preview.records;
        _stats = preview.stats;
        _scopes = _collectScopes(preview.records);
        if (!_scopes.contains(_scope)) _scope = null;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          AppSnackBar(
            tone: AppSnackBarTone.error,
            content: Text('日志刷新失败，已保留当前内容'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final relatedTraces = _trace == null
        ? const <String>{}
        : AppLog.relatedTraceIds(_records, _trace!);
    final matching = _records.where((r) {
      if (_trace != null) return relatedTraces.contains(r['trace_id']);
      if (_scope != null && r['scope'] != _scope) return false;
      return switch (_level) {
        'results' => r['level'] != 'DEBUG',
        'warnings' => ['WARNING', 'ERROR', 'FATAL'].contains(r['level']),
        'errors' => ['ERROR', 'FATAL'].contains(r['level']),
        _ => true,
      };
    });
    final count = matching.length;
    final records = (_trace == null ? matching.take(300) : matching).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('诊断日志'),
        actions: [
          IconButton(
            tooltip: '刷新日志',
            onPressed: _refreshing ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        // 日志列表画到导航栏下方，末尾补上导航栏高度。
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '匹配 $count 条 · 显示最近 ${records.length} 条',
                      style: TextStyle(color: palette.labelText),
                    ),
                    if (_trace != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: InputChip(
                          label: const Text('当前操作及关联阶段'),
                          onDeleted: () => setState(() => _trace = null),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      '最新记录在前，时间已转换为本地时间',
                      style: TextStyle(color: palette.labelText, fontSize: 12),
                    ),
                    if (_stats.unreadableFileCount > 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        '部分文件不可读，已显示其余可用记录',
                        style: TextStyle(color: palette.labelText),
                      ),
                    ],
                    if (_refreshing) ...[
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in {
                          'results': '结果与错误',
                          'all': '全部',
                          'warnings': '警告及以上',
                          'errors': '仅错误',
                        }.entries)
                          FilterChip(
                            label: Text(option.value),
                            selected: _level == option.key,
                            onSelected: (_) =>
                                setState(() => _level = option.key),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    AppSelectField<String?>(
                      key: const Key('log_scope'),
                      label: '模块',
                      showLabel: true,
                      value: _scope,
                      options: [
                        const AppSelectOption(value: null, label: '所有模块'),
                        for (final scope in _scopes)
                          AppSelectOption(value: scope, label: scope),
                      ],
                      onChanged: (value) => setState(() => _scope = value),
                    ),
                  ],
                ),
              ),
            ),
            if (records.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: Text('没有符合条件的日志')),
                ),
              )
            else
              SliverList.builder(
                itemCount: records.length,
                itemBuilder: (context, index) {
                  final record = records[index];
                  final level = record['level'] as String;
                  final at = DateTime.tryParse('${record['ts']}')?.toLocal();
                  final time = at == null ? '' : _formatLogTime(at);
                  final attrs = record['attrs'] as Map?;
                  final stack = attrs?['stack_trace'] as String?;
                  final identity =
                      '${record['session_id']}:${record['seq']}:${record['ts']}';
                  return ExpansionTile(
                    key: PageStorageKey(identity),
                    initiallyExpanded: _expanded.contains(identity),
                    onExpansionChanged: (expanded) {
                      setState(() {
                        if (expanded) {
                          _expanded.add(identity);
                        } else {
                          _expanded.remove(identity);
                          _loadedDetails.remove(identity);
                        }
                      });
                      if (expanded && record['record_attachment'] is String) {
                        unawaited(_loadAttachment(record, identity));
                      }
                    },
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _LogLevelBadge(level: level),
                            Text(
                              time,
                              style: TextStyle(
                                color: palette.labelText,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          AppLog.formatSummary(record),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(height: 1.5),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      '${record['scope']}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_expanded.contains(identity)) ...[
                        if (record['trace_id'] case final String trace)
                          TextButton.icon(
                            onPressed: () => setState(() => _trace = trace),
                            icon: const Icon(Icons.account_tree_outlined),
                            label: const Text('查看关联操作'),
                          ),
                        _LogDetailText(
                          _loadedDetails[identity] ??
                              AppLog.formatDetails(record),
                          key: PageStorageKey(
                            '${record['session_id']}:${record['seq']}:summary',
                          ),
                        ),
                        if (_loadingDetails.contains(identity))
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text('正在读取完整附件…'),
                          ),
                        if (stack != null) ...[
                          const SizedBox(height: 12),
                          const Text('调用堆栈'),
                          const SizedBox(height: 4),
                          _LogDetailText(
                            stack,
                            key: PageStorageKey(
                              '${record['session_id']}:${record['seq']}:stack',
                            ),
                          ),
                        ],
                      ],
                    ],
                  );
                },
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatLogTime(DateTime at) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}:${two(at.second)}.'
        '${at.millisecond.toString().padLeft(3, '0')}';
  }
}

/// 大正文逐步展开以控制布局开销，复制和导出始终使用完整内容。
class _LogDetailText extends StatefulWidget {
  const _LogDetailText(this.text, {super.key});
  final String text;

  @override
  State<_LogDetailText> createState() => _LogDetailTextState();
}

class _LogDetailTextState extends State<_LogDetailText> {
  int _visibleCharacters = 12000;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final complete = widget.text.length <= _visibleCharacters;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectableText(
          complete ? widget.text : widget.text.substring(0, _visibleCharacters),
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            height: 1.5,
            color: palette.titleText,
          ),
        ),
        if (!complete) ...[
          Text(
            '已显示 $_visibleCharacters / ${widget.text.length} 字符，完整内容已保存',
            style: TextStyle(color: palette.labelText),
          ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => setState(() => _visibleCharacters += 12000),
                child: const Text('继续展开'),
              ),
              TextButton(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: widget.text)),
                child: const Text('复制完整内容'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _LogLevelBadge extends StatelessWidget {
  const _LogLevelBadge({required this.level});
  final String level;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final label =
        const {
          'DEBUG': '调试',
          'INFO': '信息',
          'WARNING': '警告',
          'ERROR': '错误',
          'FATAL': '严重',
        }[level] ??
        level;
    final color = switch (level) {
      'ERROR' || 'FATAL' => palette.danger,
      'WARNING' => palette.warning,
      _ => palette.accent,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: palette.titleText,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SettingsActionRow extends StatelessWidget {
  const _SettingsActionRow({
    required this.icon,
    required this.title,
    required this.enabled,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MiuixArrowPreference(
    title: title,
    summary: subtitle,
    insideMargin: _settingsRowMargin,
    enabled: enabled,
    startAction: _SettingsRowIcon(icon, enabled: enabled),
    onClick: enabled ? onTap : null,
  );
}

/// 设置行左侧的功能图标，禁用时置灰。
class _SettingsRowIcon extends StatelessWidget {
  const _SettingsRowIcon(this.icon, {required this.enabled});

  final IconData icon;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 12),
      child: Icon(
        icon,
        size: 24,
        color: enabled ? palette.accent : palette.hint,
      ),
    );
  }
}
