import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/app_snack_bar.dart';
import '../../core/colors.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/refresh_feedback.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/schedule/pu_calendar.dart';
import '../../core/ui/miuix_dialog.dart';
import 'pu_activity_sheet.dart';
import 'pu_controller.dart';
import 'pu_login_page.dart';
import 'pu_models.dart';
import 'pu_store.dart';
import 'pu_theme.dart';

/// PU 个人活动列表与账号管理。
class PuPage extends StatefulWidget {
  const PuPage({super.key});

  @override
  State<PuPage> createState() => _PuPageState();
}

class _PuPageState extends State<PuPage> {
  bool busy = false;
  Map<PuActivity, PuActivityStatus> rowStatuses = {};
  int revision = 0;
  PuActivityStatus? status;
  List<PuActivity> rows = [];
  String message = '';

  List<PuActivity> get personalRows =>
      (status == null
            ? [
                for (final group in PuController.instance.groups.values)
                  ...group,
              ]
            : [...?PuController.instance.groups[status]])
        ..sort((a, b) => (b.startTime ?? '').compareTo(a.startTime ?? ''));

  void _syncRowsFromController() {
    rows = personalRows;
    rowStatuses = {
      for (final g in PuController.instance.groups.entries)
        for (final r in g.value) r: g.key,
    };
  }

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await PuController.instance.ensureStarted();
    if (!mounted) return;
    setState(_syncRowsFromController);
    if (PuController.instance.session.value != null) {
      await _query();
    } else {
      await _login();
      if (mounted && PuController.instance.session.value == null) {
        AppNavigation.pop(context);
      }
    }
  }

  Future<void> _login() async {
    if (busy) return;
    final signed = await openPuLogin(context, showNotice: false);
    if (mounted && signed) {
      setState(_syncRowsFromController);
    }
  }

  Future<void> _accountSheet() async {
    final logout = await showMiuixDialog<bool>(
      context,
      title: 'PU 账号与设置',
      insideMargin: const Size(20, 20),
      builder: (_, dialog) => _PuSettingsDialogContent(
        onClose: (value) => dialog.close(value),
        onToggleSync: (enabled) async {
          try {
            await PuController.instance.setSyncToTimetable(enabled);
          } catch (_) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              AppSnackBar(
                tone: AppSnackBarTone.warning,
                content: const Text('已更新同步设置，但立即同步失败，请稍后刷新'),
              ),
            );
            return;
          }
          if (!mounted) return;
          if (!enabled) {
            ScaffoldMessenger.of(context).showSnackBar(
              AppSnackBar(content: const Text('已停止同步，并移除课表中的 PU 活动')),
            );
          }
        },
        onRestoreHidden: () async {
          final restored = await restoreHiddenPuCalendarEntries?.call() ?? 0;
          if (!mounted) return;
          if (restored > 0) {
            ScaffoldMessenger.of(context).showSnackBar(
              AppSnackBar(
                tone: AppSnackBarTone.success,
                content: Text('已恢复 $restored 项已隐藏的 PU 活动'),
              ),
            );
          }
        },
      ),
    );
    if (logout == true && mounted) await _logout();
  }

  Future<void> _logout() async {
    final confirmed = await showMiuixConfirmDialog(
      context,
      title: '退出 PU 账号',
      message: '退出后将清除本机 PU 会话和课表中的 PU 活动及隐藏记录，并停止自动同步。',
      confirmLabel: '退出',
      cancelLabel: '取消',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    revision++;
    PuController.instance.loggingOut = true;
    setState(() => busy = true);
    var siteCleared = true;
    try {
      final deletion = PuController.instance.writes.then((_) async {
        if (Platform.isAndroid) {
          try {
            await const MethodChannel('nuist/pu_site')
                .invokeMethod<void>('clear');
          } on PlatformException {
            siteCleared = false;
          }
        }
        await PuStore.clear();
      });
      PuController.instance.writes = deletion.catchError((Object _) {});
      await deletion;
    } catch (_) {
      PuController.instance.loggingOut = false;
      if (mounted) {
        setState(() {
          busy = false;
          message = '清除本机会话失败，请重试';
        });
      }
      return;
    }
    PuController.instance.loggingOut = false;
    PuController.instance.clearMemoryState();
    status = null;
    rowStatuses = {};
    rows = [];
    if (clearPuCalendarEntries != null) {
      await clearPuCalendarEntries!(clearOverrides: true);
    } else {
      await applyPuCalendarEntries?.call(const []);
    }
    if (mounted) {
      if (!siteCleared) {
        ScaffoldMessenger.of(context).showSnackBar(
          AppSnackBar(
            tone: AppSnackBarTone.warning,
            content: const Text(
              '已退出应用内 PU 账号。系统 WebView 未能清理 PU 网页登录状态，请在官网退出。',
            ),
          ),
        );
      }
      AppNavigation.pop(context);
    }
  }

  Future<void> _query({bool manual = false}) async {
    if (PuController.instance.session.value == null) return;
    final id = ++revision;
    setState(() {
      busy = true;
      message = '';
      _syncRowsFromController();
    });
    try {
      final ok = await SilentRefresh.run(
        'pu.activities',
        action: PuController.instance.syncActivities,
        userInitiated: manual,
        rethrowNonNetwork: false,
      );
      if (!mounted || id != revision) return;
      if (ok && manual) showRefreshSuccess(context);
      if (!ok) {
        setState(() => message = '获取 PU 数据失败，请重试');
      }
      setState(_syncRowsFromController);
    } catch (_) {
      if (mounted && id == revision) {
        setState(() => message = '获取 PU 数据失败，请重试');
      }
    } finally {
      if (mounted && id == revision) setState(() => busy = false);
    }
  }

  Widget _activity(PuActivity row, {required bool grid}) => _ActivityCard(
    key: ValueKey(row),
    activity: row,
    grid: grid,
    status: rowStatuses[row],
    onTap: () => showPuActivityDetails(
      context,
      PuController.instance.session.value!,
      row,
      status: rowStatuses[row],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final signed = PuController.instance.session.value != null;
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(
        title: const Text('第二课堂 PU'),
        actions: [
          if (signed)
            IconButton(
              tooltip: 'PU 账号与设置',
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: busy ? null : _accountSheet,
            ),
        ],
      ),
      body: PullToRefresh(
        onRefresh: () async {
          if (signed && !busy) await _query(manual: true);
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (signed) ...[
                    SliverToBoxAdapter(child: _buildFilterRow(palette)),
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    if (busy && rows.isEmpty)
                      SliverToBoxAdapter(
                        child: _stateCard(
                          palette,
                          iconWidget: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: puAccent(palette),
                            ),
                          ),
                          title: '正在获取活动列表…',
                          subtitle: '数据来自第二课堂 PU',
                        ),
                      )
                    else if (message.isNotEmpty && rows.isEmpty)
                      SliverToBoxAdapter(
                        child: _stateCard(
                          palette,
                          iconWidget: Icon(
                            Icons.error_outline,
                            size: 20,
                            color: palette.danger,
                          ),
                          title: '加载失败',
                          subtitle: message,
                          actionLabel: '重试',
                          onAction: () => _query(manual: true),
                        ),
                      )
                    else if (rows.isEmpty)
                      SliverToBoxAdapter(
                        child: _stateCard(
                          palette,
                          iconWidget: Icon(
                            Icons.inbox_outlined,
                            size: 20,
                            color: palette.hint,
                          ),
                          title: status == null
                              ? '暂无活动'
                              : '暂无${status!.label}的活动',
                          subtitle: '下拉可刷新最新活动记录',
                        ),
                      )
                    else ...[
                      if (message.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _stateCard(
                              palette,
                              iconWidget: Icon(
                                Icons.error_outline,
                                size: 18,
                                color: palette.danger,
                              ),
                              title: message,
                              actionLabel: '重试',
                              onAction: () => _query(manual: true),
                            ),
                          ),
                        ),
                      if (AppNavigationScope.desktopOf(context))
                        SliverLayoutBuilder(
                          builder: (context, constraints) {
                            const gap = 12.0;
                            final scale =
                                (MediaQuery.textScalerOf(context).scale(14) /
                                        14)
                                    .clamp(1.0, double.infinity);
                            final columns =
                                ((constraints.crossAxisExtent + gap) /
                                        (332 * scale + gap))
                                    .floor()
                                    .clamp(1, 4);
                            return SliverGrid.builder(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    crossAxisSpacing: gap,
                                    mainAxisSpacing: gap,
                                    mainAxisExtent: 64 + 124 * scale,
                                  ),
                              itemCount: rows.length,
                              itemBuilder: (_, index) =>
                                  _activity(rows[index], grid: true),
                            );
                          },
                        )
                      else
                        SliverList.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, index) => Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: _activity(rows[index], grid: false),
                          ),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterRow(AppPalette palette) {
    final totalCount = rows.length;
    return Row(
      children: [
        Builder(
          builder: (anchor) => Material(
            color: palette.surface,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () async {
                final choice = await showMiuixOptionMenu<int>(
                  anchor,
                  anchorBounds: miuixAnchorRect(anchor),
                  items: [
                    const MiuixOptionItem(value: -1, label: '全部活动'),
                    for (final s in PuActivityStatus.values)
                      MiuixOptionItem(value: s.index, label: s.label),
                  ],
                );
                if (!mounted || choice == null) return;
                setState(() {
                  status = choice < 0 ? null : PuActivityStatus.values[choice];
                  rows = personalRows;
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.filter_list_rounded,
                      size: 16,
                      color: palette.labelText,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      status?.label ?? '全部活动',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.titleText,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: palette.hint,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const Spacer(),
        if (busy && rows.isNotEmpty)
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: puAccent(palette),
            ),
          )
        else
          Text(
            '共 $totalCount 项',
            style: TextStyle(
              fontSize: 12,
              color: palette.hint,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }

  Widget _stateCard(
    AppPalette palette, {
    required Widget iconWidget,
    required String title,
    String? subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        child: Row(
          children: [
            iconWidget,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.titleText,
                    ),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: palette.hint),
                    ),
                  ],
                ],
              ),
            ),
            if (actionLabel != null && onAction != null)
              TextButton(
                onPressed: onAction,
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(actionLabel),
              ),
          ],
        ),
      ),
    );
  }
}

class _PuSettingsDialogContent extends StatefulWidget {
  const _PuSettingsDialogContent({
    required this.onClose,
    required this.onToggleSync,
    required this.onRestoreHidden,
  });

  final void Function(bool? result) onClose;
  final Future<void> Function(bool enabled) onToggleSync;
  final Future<void> Function() onRestoreHidden;

  @override
  State<_PuSettingsDialogContent> createState() =>
      _PuSettingsDialogContentState();
}

class _PuSettingsDialogContentState extends State<_PuSettingsDialogContent> {
  static const _cardRadius = 16.0;
  static const _rowMargin = EdgeInsets.symmetric(horizontal: 14, vertical: 12);

  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final miuix = MiuixTheme.of(context);
    final hiddenCount = hiddenPuCalendarCount?.call() ?? 0;
    final cardTheme = miuix.copyWith(
      fontWeightAdjustment: miuix.fontWeightAdjustment - 100,
      colors: miuix.colors.copy(
        primary: palette.accent,
        onBackground: palette.titleText,
        onSurfaceVariantSummary: palette.hint,
      ),
      textStyles: miuix.textStyles.copy(
        main: miuix.textStyles.main.copyWith(
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        headline1: miuix.textStyles.headline1.copyWith(fontSize: 15),
        body2: miuix.textStyles.body2.copyWith(fontSize: 12.5),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipPath(
          clipper: const ShapeBorderClipper(
            shape: MiuixSquircleBorder(cornerRadius: _cardRadius),
          ),
          child: Material(
            color: palette.pageBg,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              child: Row(
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 16,
                    color: palette.success,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '已登录第二课堂',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: palette.titleText,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _saving ? null : () => widget.onClose(true),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.danger,
                      disabledForegroundColor: palette.danger.withValues(
                        alpha: 0.45,
                      ),
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    child: const Text('退出账号'),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        MiuixTheme(
          data: cardTheme,
          child: ClipPath(
            clipper: const ShapeBorderClipper(
              shape: MiuixSquircleBorder(cornerRadius: _cardRadius),
            ),
            child: MiuixCard(
              cornerRadius: _cardRadius,
              colors: MiuixCardColors(
                color: palette.pageBg,
                contentColor: palette.titleText,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: PuController.instance.syncToTimetable,
                    builder: (context, enabled, _) => MiuixSwitchPreference(
                      title: '同步活动到课表',
                      summary: '同步未开始与进行中的活动到课表',
                      value: enabled,
                      enabled: !_saving,
                      insideMargin: _rowMargin,
                      onChanged: (next) async {
                        if (_saving) return;
                        setState(() => _saving = true);
                        try {
                          await widget.onToggleSync(next);
                        } finally {
                          if (mounted) setState(() => _saving = false);
                        }
                      },
                    ),
                  ),
                  if (hiddenCount > 0)
                    MiuixArrowPreference(
                      title: '恢复已隐藏的活动',
                      summary: '当前已隐藏 $hiddenCount 项，点击恢复显示',
                      enabled: !_saving,
                      insideMargin: _rowMargin,
                      onClick: () async {
                        if (_saving) return;
                        setState(() => _saving = true);
                        try {
                          await widget.onRestoreHidden();
                        } finally {
                          if (mounted) setState(() => _saving = false);
                        }
                      },
                    )
                  else
                    const MiuixBasicComponent(
                      title: '恢复已隐藏的活动',
                      summary: '暂无在课表中隐藏的 PU 活动',
                      enabled: false,
                      insideMargin: _rowMargin,
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        MiuixButton(
          onPressed: _saving ? null : () => widget.onClose(false),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    super.key,
    required this.activity,
    this.grid = false,
    required this.status,
    required this.onTap,
  });

  final PuActivity activity;
  final bool grid;
  final PuActivityStatus? status;
  final VoidCallback onTap;

  String _trimSeconds(String raw) =>
      RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$').hasMatch(raw)
      ? raw.substring(0, 16)
      : raw;

  String _range(String? start, String? end) {
    final s = _trimSeconds((start ?? '').trim());
    final e = _trimSeconds((end ?? '').trim());
    if (s.isEmpty && e.isEmpty) return '待定';
    if (s.length >= 10 &&
        e.length > 11 &&
        s.substring(0, 10) == e.substring(0, 10) &&
        e[10] == ' ') {
      return '$s ～ ${e.substring(11)}';
    }
    return '${s.isEmpty ? "待定" : s} ～ ${e.isEmpty ? "待定" : e}';
  }

  Widget _gridCard(AppPalette colors, TextTheme theme) {
    final tone = switch (status) {
      PuActivityStatus.pending => colors.warning,
      PuActivityStatus.upcoming => colors.accent,
      PuActivityStatus.ongoing => colors.success,
      PuActivityStatus.ended ||
      PuActivityStatus.completed ||
      null => colors.hint,
    };
    final name = activity.name ?? '活动';
    final category = activity.category;
    final address = activity.address?.trim() ?? '';
    final label = theme.bodySmall?.copyWith(color: colors.labelText);
    Widget line(IconData icon, String text) => Row(
      children: [
        Icon(icon, size: 16, color: colors.labelText),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: label,
          ),
        ),
      ],
    );
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.accent.withValues(alpha: .07),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: theme.titleMedium?.copyWith(
                        color: colors.titleText,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (status case final value?) ...[
                    const SizedBox(width: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, size: 8, color: tone),
                            const SizedBox(width: 5),
                            Text(
                              value.label,
                              style: theme.labelMedium?.copyWith(
                                color: colors.titleText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                [
                  ?category,
                  'PU 学时  ${activity.hours ?? '暂无数据'}',
                ].join('   ·   '),
                style: label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const Spacer(),
              if (address.isNotEmpty) ...[
                line(Icons.location_on_outlined, address),
                const SizedBox(height: 6),
              ],
              line(Icons.schedule_outlined, activity.compactTimeRange),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (grid) return _gridCard(palette, Theme.of(context).textTheme);
    final accent = puAccent(palette);
    final category = activity.category;
    final hours = activity.hours;
    final address = (activity.address ?? '').trim();
    final hasMetaRow = category != null || address.isNotEmpty;

    Widget statusBadge(PuActivityStatus value) {
      final style = puStatusStyle(palette, value);
      return DecoratedBox(
        decoration: BoxDecoration(
          color: style.background,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            value.label,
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

    Widget categoryBadge(String label) {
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
            style: TextStyle(
              fontSize: 10.5,
              height: 1.15,
              color: style.foreground,
            ),
          ),
        ),
      );
    }

    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      activity.name ?? '活动',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.titleText,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                  ),
                  if (status case final value?) ...[
                    const SizedBox(width: 8),
                    statusBadge(value),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  Icon(Icons.schedule_outlined, size: 13, color: palette.hint),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      _range(activity.startTime, activity.endTime),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (hours != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '$hours 学时',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
              if (hasMetaRow) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (category != null) categoryBadge(category),
                    if (category != null && address.isNotEmpty)
                      const SizedBox(width: 6),
                    if (address.isNotEmpty) ...[
                      Icon(
                        Icons.location_on_outlined,
                        size: 13,
                        color: palette.hint,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          address,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.2,
                            color: palette.labelText,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
