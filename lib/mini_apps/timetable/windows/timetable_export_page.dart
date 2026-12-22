part of '../timetable_export_page.dart';

/// Windows 导出课表页。
class WindowsTimetableExportPage extends _TimetableExportPageInput {
  const WindowsTimetableExportPage({
    super.key,
    required super.controller,
    super.api,
  });

  @override
  State<WindowsTimetableExportPage> createState() =>
      _WindowsTimetableExportPageViewState();
}

class _WindowsTimetableExportPageViewState
    extends _TimetableExportPageState<WindowsTimetableExportPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final snapshot = _snapshot;
    final share = _share;
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('导出到 WakeUp')),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            20 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            if (snapshot != null) ...[
              Text(
                snapshot.payload['name'] as String,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${snapshot.courseCount} 门课程、${snapshot.examCount} 场考试、${snapshot.otherCount} 个其他日程。',
                style: TextStyle(color: palette.labelText),
              ),
              for (final warning in snapshot.warnings) ...[
                const SizedBox(height: 12),
                Text(warning, style: TextStyle(color: palette.warning)),
              ],
            ],
            if (_error != null) ...[
              const SizedBox(height: 20),
              Text(
                _error!,
                key: const Key('timetable_export_error'),
                style: TextStyle(color: palette.danger),
              ),
            ],
            if (snapshot != null && share == null) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                key: const Key('timetable_export_generate'),
                onPressed: _generating ? null : _generate,
                icon: _generating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.ios_share),
                label: Text(
                  _generating
                      ? '正在生成…'
                      : _error == null
                      ? '生成 WakeUp 口令'
                      : '重新生成',
                ),
              ),
            ],
            if (share != null) ...[
              const SizedBox(height: 24),
              SelectableText(
                share.shareText,
                key: const Key('timetable_export_share_id'),
                style: TextStyle(
                  fontSize: 15,
                  color: palette.labelText,
                  height: 1.6,
                ),
              ),
              if (snapshot != null && snapshot.skippedItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    key: const Key('tt_export_skipped_link'),
                    onTap: () => _showSkippedSheet(snapshot.skippedItems),
                    child: Text(
                      TimetableCopy.exportSkippedLinkLabel(
                        snapshot.skippedItems.length,
                      ),
                      style: TextStyle(fontSize: 13, color: palette.hint),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => _copy(share.shareText, '已复制口令'),
                icon: const Icon(Icons.copy_outlined),
                label: const Text('复制口令'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
