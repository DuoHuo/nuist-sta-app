part of '../timetable_change_log_page.dart';

/// Windows 课表变动记录页。
class WindowsTimetableChangeLogPage extends _TimetableChangeLogPageInput {
  const WindowsTimetableChangeLogPage({super.key, super.controller});

  @override
  State<WindowsTimetableChangeLogPage> createState() =>
      _WindowsTimetableChangeLogPageViewState();
}

class _WindowsTimetableChangeLogPageViewState
    extends _TimetableChangeLogPageState<WindowsTimetableChangeLogPage> {
  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return WindowsDetail.reading(
      context,
      Scaffold(
        key: const Key('tt_change_log_page'),
        backgroundColor: colors.pageBg,
        appBar: AppBar(title: const Text(TimetableCopy.changeLogTitle)),
        body: FutureBuilder<List<TimetableChangeRecord>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final records = snap.data ?? const [];
            if (records.isEmpty) {
              return Center(
                child: Text(
                  TimetableCopy.changeLogEmpty,
                  key: const Key('tt_change_log_empty'),
                  style: TextStyle(color: colors.hint, fontSize: 15),
                ),
              );
            }
            final groups = _groupByFingerprintTime(records);
            return ListView.builder(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: groups.length,
              itemBuilder: (context, gi) {
                final g = groups[gi];
                return Padding(
                  padding: EdgeInsets.only(top: gi == 0 ? 0 : 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          TimetableChangeFormat.groupTitle(g.time),
                          key: Key('tt_change_log_group_$gi'),
                          style: TextStyle(fontSize: 13, color: colors.hint),
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < g.items.length; i++) ...[
                              if (i > 0)
                                Divider(height: 1, color: colors.divider),
                              _LogRow(
                                record: g.items[i],
                                index: i,
                                group: gi,
                                fallbackTermStart:
                                    widget.controller?.settings.termStartDate,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
