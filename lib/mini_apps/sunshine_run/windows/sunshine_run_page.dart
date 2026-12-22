part of '../sunshine_run_page.dart';

/// Windows 阳光跑原生计算器：活动场次与已有次数独立保存，明暗随应用主题变化。
class WindowsSunshineRunPage extends _SunshineRunPageInput {
  const WindowsSunshineRunPage({super.key, super.controller});

  @override
  State<WindowsSunshineRunPage> createState() =>
      _WindowsSunshineRunPageViewState();
}

class _WindowsSunshineRunPageViewState
    extends _SunshineRunPageState<WindowsSunshineRunPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final colors = _RunColors(palette);
    final textScaler = MediaQuery.textScalerOf(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final state = _controller.state;
        final result = _controller.result;
        final canEdit = !_controller.restoringState;
        final canReset =
            canEdit &&
            (result.total > 0 ||
                state.customActivities.isNotEmpty ||
                state.exemption != SunshineRunExemption.none);
        return Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.keyZ, control: true):
                _UndoRunIntent(),
            SingleActivator(LogicalKeyboardKey.keyZ, meta: true):
                _UndoRunIntent(),
          },
          child: Actions(
            actions: {
              _UndoRunIntent: CallbackAction<_UndoRunIntent>(
                onInvoke: (_) {
                  if (canEdit &&
                      _controller.canUndo &&
                      (ModalRoute.of(context)?.isCurrent ?? false)) {
                    unawaited(
                      _perform(_controller.undo, '已撤销上一步', undo: false),
                    );
                  }
                  return null;
                },
              ),
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                backgroundColor: palette.pageBg,
                appBar: AppBar(
                  centerTitle: false,
                  titleSpacing: 0,
                  toolbarHeight: math.max(
                    64,
                    textScaler.scale(16) * 1.3 + textScaler.scale(11) * 2.6 + 8,
                  ),
                  title: _RunHeading(result: result),
                ),
                body: SafeArea(
                  top: false,
                  bottom: false,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: WindowsDetail.enabled(context) ? 1280 : 720,
                      ),
                      child: IgnorePointer(
                        ignoring: !canEdit,
                        child: WindowsDetail.split(
                          context,
                          available: true,
                          sidebar: _RunSummary(result: result),
                          body: ListView(
                            key: const PageStorageKey('sunshine-run-scroll'),
                            padding: EdgeInsets.fromLTRB(
                              12,
                              8,
                              12,
                              12 + MediaQuery.paddingOf(context).bottom,
                            ),
                            children: [
                              if (_controller.restoringState) ...[
                                Text(
                                  '正在恢复本机记录…',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.hint,
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                              if (_controller.storageWarning
                                  case final warning?) ...[
                                _StorageWarning(
                                  message: warning,
                                  corrupt: _controller.storageCorrupt,
                                  onRetry: () => _perform(
                                    _controller.retrySave,
                                    '已保存当前记录',
                                    undo: false,
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                              if (!WindowsDetail.enabled(context))
                                _RunSummary(result: result),
                              const SizedBox(height: _RunSpacing.section),
                              const _SectionHeading(
                                title: '活动计数',
                                note: '点数字可直填 · 长按 ± 连增减',
                              ),
                              const SizedBox(height: _RunSpacing.group),
                              _ActivityGrid(
                                children: [
                                  for (final activity in kSunshineRunActivities)
                                    _activityTile(
                                      activity,
                                      state.activities[activity.id]!,
                                    ),
                                  for (final custom in state.customActivities)
                                    _activityTile(
                                      SunshineRunActivity(
                                        id: custom.id,
                                        label: custom.label,
                                        total: custom.total,
                                        morning: custom.morning,
                                      ),
                                      custom.count,
                                      custom: custom,
                                    ),
                                  _AddActivityTile(
                                    key: const ValueKey('sunshine-add-custom'),
                                    onPressed:
                                        state.customActivities.length <
                                            kSunshineRunMaxCustomActivities
                                        ? _editCustom
                                        : null,
                                  ),
                                ],
                              ),
                              const SizedBox(height: _RunSpacing.section),
                              _ExemptionCard(
                                state: state,
                                onChanged: (value) => _perform(
                                  () => _controller.toggleExemption(value),
                                  state.exemption == value
                                      ? '已取消减免'
                                      : '已设置${value == SunshineRunExemption.half ? '半免' : '全免'}',
                                ),
                              ),
                              const SizedBox(height: 8),
                              Semantics(
                                liveRegion: _controller.storageWarning != null,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.lock_outline_rounded,
                                      size: 13,
                                      color: colors.hint,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        _controller.storageWarning == null
                                            ? '记录自动保存在本机'
                                            : '当前记录尚未保存',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: colors.hint,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                bottomNavigationBar: _ActionDock(
                  onBaseline: canEdit ? _editBaseline : null,
                  onReset: canReset ? _reset : null,
                  onRules: () => showDialog<void>(
                    context: context,
                    useRootNavigator: false,
                    builder: (_) => _RulesDialog(state: state),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
