import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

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
import 'app_icon_controller.dart';

/// App 级设置页：外观模式、预测性返回、应用图标，以及本地诊断日志的导出、详细模式与清理。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, this.showAppIconEntry});

  /// 应用图标入口的可见性；为空时仅在 Android 显示。
  final bool? showAppIconEntry;

  static const themeModeLabels = {
    ThemeMode.system: '跟随系统',
    ThemeMode.light: '浅色',
    ThemeMode.dark: '深色',
  };

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final modes = themeModeLabels.entries.toList();
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final showAppIcon = showAppIconEntry ?? isAndroid;
    // 预测性返回只在 Android 生效，其他平台不显示开关。
    final showPredictiveBack = isAndroid;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Semantics(
              header: true,
              child: Text(
                '深色模式',
                style: TextStyle(color: palette.labelText, fontSize: 13),
              ),
            ),
          ),
          Material(
            color: palette.surface,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: ValueListenableBuilder<ThemeMode>(
              valueListenable: AppThemeMode.instance,
              builder: (context, current, _) => Column(
                children: [
                  for (var i = 0; i < modes.length; i++)
                    _OptionRow(
                      key: Key('settings_theme_${modes[i].key.name}'),
                      label: modes[i].value,
                      selected: modes[i].key == current,
                      showDivider: i < modes.length - 1,
                      onTap: () => AppThemeMode.instance.set(modes[i].key),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              '选择「跟随系统」时，App 会随手机的深色模式自动切换。',
              style: TextStyle(color: palette.labelText, fontSize: 12),
            ),
          ),
          if (showPredictiveBack) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
              child: Semantics(
                header: true,
                child: Text(
                  '返回手势',
                  style: TextStyle(color: palette.labelText, fontSize: 13),
                ),
              ),
            ),
            Material(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ValueListenableBuilder<bool>(
                valueListenable: AppPredictiveBack.instance,
                builder: (context, enabled, _) => SwitchListTile(
                  key: const Key('settings_predictive_back'),
                  contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
                  title: const Text('预测性返回动画'),
                  value: enabled,
                  onChanged: AppPredictiveBack.instance.set,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                '开启后，侧滑返回时页面会跟随手指预览上一页；关闭后松手直接返回。',
                style: TextStyle(color: palette.labelText, fontSize: 12),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
              child: Semantics(
                header: true,
                child: Text(
                  '动画速率',
                  style: TextStyle(color: palette.labelText, fontSize: 13),
                ),
              ),
            ),
            Material(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ValueListenableBuilder<BackAnimationSpeed>(
                valueListenable: AppBackAnimationSpeed.instance,
                builder: (context, current, _) => Column(
                  children: [
                    for (final speed in BackAnimationSpeed.values)
                      _OptionRow(
                        key: Key('settings_back_speed_${speed.name}'),
                        label: speed.label,
                        selected: speed == current,
                        showDivider: speed != BackAnimationSpeed.values.last,
                        onTap: () => AppBackAnimationSpeed.instance.set(speed),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (showAppIcon) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
              child: Semantics(
                header: true,
                child: Text(
                  '应用图标',
                  style: TextStyle(color: palette.labelText, fontSize: 13),
                ),
              ),
            ),
            const _AppIconEntry(),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
            child: Semantics(
              header: true,
              child: Text(
                '隐私',
                style: TextStyle(color: palette.labelText, fontSize: 13),
              ),
            ),
          ),
          const _PrivacyConsentEntry(),
          ValueListenableBuilder<bool>(
            valueListenable: AppLog.diagnosticsVisible,
            builder: (context, visible, _) => visible
                ? const Padding(
                    padding: EdgeInsets.only(top: 20),
                    child: _DiagnosticLogSection(),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 设置页里的隐私政策入口：已同意时可撤回，未同意时可重新同意。
class _PrivacyConsentEntry extends StatelessWidget {
  const _PrivacyConsentEntry();

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ValueListenableBuilder<PrivacyDecision>(
        valueListenable: PrivacyConsent.instance,
        builder: (context, decision, _) {
          final accepted = decision == PrivacyDecision.accepted;
          return ListTile(
            key: const Key('settings_privacy_consent'),
            contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
            title: Text(accepted ? '撤回隐私政策同意' : '同意隐私政策'),
            trailing: Icon(Icons.chevron_right, color: palette.chevron),
            onTap: () => accepted
                ? confirmWithdrawPrivacyConsent(context)
                : PrivacyConsent.instance.set(PrivacyDecision.accepted),
          );
        },
      ),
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
    final iconCacheSize = math.max(
      1,
      (44 * MediaQuery.devicePixelRatioOf(context)).round(),
    );
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final choice = _controller.state.choice;
          return InkWell(
            key: const Key('settings_app_icon'),
            onTap: _open,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: Image.asset(
                      choice.assetPath,
                      width: 44,
                      height: 44,
                      cacheWidth: iconCacheSize,
                      cacheHeight: iconCacheSize,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 44,
                        height: 44,
                        color: palette.pageBg,
                        child: Icon(Icons.apps_rounded, color: palette.hint),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '应用图标',
                          style: TextStyle(
                            color: palette.titleText,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '当前：${choice.label}',
                          style: TextStyle(
                            color: palette.labelText,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: palette.chevron),
                ],
              ),
            ),
          );
        },
      ),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Semantics(
            header: true,
            child: Text(
              '诊断与日志',
              style: TextStyle(color: palette.labelText, fontSize: 13),
            ),
          ),
        ),
        Material(
          color: palette.surface,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                onTap: !verbose && !_working ? _enableVerbose : null,
                leading: Icon(Icons.bug_report_outlined, color: palette.accent),
                title: Text(mode),
                subtitle: Text(
                  !AppLog.storageAvailable.value
                      ? '日志存储暂不可用'
                      : _statsFailed
                      ? '日志统计失败，请稍后重试'
                      : (stats?.unreadableFileCount ?? 0) > 0
                      ? '部分文件不可读，其余日志仍可查看和导出'
                      : detail,
                ),
                trailing: verbose
                    ? TextButton(
                        onPressed: _working ? null : AppLog.disableVerbose,
                        child: const Text('关闭'),
                      )
                    : null,
              ),
              Divider(height: 1, indent: 52, color: palette.rowDivider),
              _SettingsActionRow(
                icon: Icons.subject_outlined,
                title: '查看日志',
                subtitle: '按模块与级别筛选，展开查看堆栈',
                enabled: !_working && (stats?.bytes ?? 0) > 0,
                onTap: _preview,
              ),
              Divider(height: 1, indent: 52, color: palette.rowDivider),
              _SettingsActionRow(
                icon: Icons.ios_share_outlined,
                title: '导出诊断日志',
                subtitle: '生成诊断文件，通过系统分享',
                enabled: !_working && (stats?.bytes ?? 0) > 0,
                onTap: _export,
              ),
              Divider(height: 1, indent: 52, color: palette.rowDivider),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
          child: Text(
            '日志仅保存在本机，不会自动上传。',
            style: TextStyle(color: palette.labelText, fontSize: 12),
          ),
        ),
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
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListTile(
      enabled: enabled,
      leading: Icon(icon, color: enabled ? palette.accent : palette.hint),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: const Icon(Icons.chevron_right),
      onTap: enabled ? onTap : null,
    );
  }
}

/// 单选行：文字 + 选中时右侧对勾。
class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    required this.label,
    required this.selected,
    required this.showDivider,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool showDivider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(
                          color: palette.titleText,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check, color: palette.accent, size: 20),
                  ],
                ),
              ),
            ),
            if (showDivider)
              Divider(height: 1, indent: 16, color: palette.rowDivider),
          ],
        ),
      ),
    );
  }
}
