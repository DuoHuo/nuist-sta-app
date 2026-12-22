part of '../timetable_day_swap_ui.dart';

/// Windows 整天调课页。
class WindowsTimetableDaySwapsPage extends _TimetableDaySwapsPageInput {
  const WindowsTimetableDaySwapsPage({
    super.key,
    super.controller,
    super.initialFrom,
  });

  @override
  State<WindowsTimetableDaySwapsPage> createState() =>
      _WindowsTimetableDaySwapsPageViewState();
}

class _WindowsTimetableDaySwapsPageViewState
    extends _TimetableDaySwapsPageState<WindowsTimetableDaySwapsPage> {
  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return WindowsDetail.reading(
      context,
      Scaffold(
        key: const Key('day_swaps_page'),
        backgroundColor: colors.pageBg,
        appBar: AppBar(title: const Text('整天调课')),
        body: ListenableBuilder(
          listenable: _c,
          builder: (context, _) {
            final list = [..._c.daySwaps]
              ..sort((x, y) => x.dateA.compareTo(y.dateA));
            return ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Material(
                  color: colors.surface,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '两天课程互换',
                          style: TimetableTheme.captionStyle(
                            color: colors.hint,
                          ),
                        ),
                        const SizedBox(height: 12),
                        _DateBlock(
                          key: const Key('day_swap_from'),
                          label: '原日期',
                          value: _from == null
                              ? '选择日期'
                              : daySwapDateLabel(_from!),
                          selected: _editingFrom,
                          onTap: () => _pick(from: true),
                        ),
                        const SizedBox(height: 8),
                        _DateBlock(
                          key: const Key('day_swap_to'),
                          label: '目标日期',
                          value: _to == null ? '选择日期' : daySwapDateLabel(_to!),
                          selected: !_editingFrom,
                          onTap: () => _pick(from: false),
                        ),
                        const SizedBox(height: 12),
                        _DaySwapCalendar(
                          key: ValueKey('day_swap_calendar_$_editingFrom'),
                          initial: _calendarSeed(),
                          first: semesterRangeOf(_c).first,
                          last: semesterRangeOf(_c).last,
                          onChanged: _setDate,
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 48,
                          child: FilledButton(
                            key: const Key('day_swap_submit'),
                            onPressed: _submit,
                            child: const Text('互换'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                  child: Text(
                    '调课记录',
                    style: TimetableTheme.titleStyle(color: colors.titleText),
                  ),
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '还没有调课记录。\n在周视图长按日期或在上方选择两天互换。',
                      key: const Key('day_swaps_empty'),
                      textAlign: TextAlign.center,
                      style: TimetableTheme.bodyStyle(color: colors.hint),
                    ),
                  )
                else
                  for (final s in list)
                    Material(
                      color: colors.surface,
                      child: ListTile(
                        key: Key('day_swap_item_${s.id}'),
                        leading: Icon(Icons.swap_horiz, color: colors.accent),
                        title: Text(
                          daySwapDescription(s),
                          style: TimetableTheme.bodyStyle(
                            color: colors.titleText,
                          ),
                        ),
                        trailing: TextButton(
                          key: Key('day_swap_restore_${s.id}'),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.accent,
                          ),
                          onPressed: () async {
                            final m = ScaffoldMessenger.maybeOf(context);
                            await withTimetablePersistenceFeedback(
                              context,
                              () async {
                                final ok = await _c.removeDaySwap(s.id);
                                _snack(m, ok ? '已恢复' : '恢复失败');
                              },
                            );
                          },
                          child: const Text('恢复'),
                        ),
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }
}
