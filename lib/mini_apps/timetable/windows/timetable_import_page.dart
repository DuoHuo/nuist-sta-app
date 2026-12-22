part of '../timetable_import_page.dart';

/// Windows 导入课表页。
class WindowsTimetableImportPage extends _TimetableImportPageInput {
  const WindowsTimetableImportPage({super.key, super.controller, super.api});

  @override
  State<WindowsTimetableImportPage> createState() =>
      _WindowsTimetableImportPageViewState();
}

class _WindowsTimetableImportPageViewState
    extends _TimetableImportPageState<WindowsTimetableImportPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final preview = _preview;
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('从口令导入')),
        body: SafeArea(
          top: false,
          // 内容画到导航栏下方，列表末尾留白里补上导航栏高度。
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  20,
                  20,
                  20,
                  20 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  Text(
                    '粘贴课表分享文案或 32 位口令（兼容 WakeUp 格式），解析后将保存为「导入的课表」，与你自己的教务课表分开管理。',
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.hint,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('tt_import_input'),
                    controller: _inputController,
                    minLines: 3,
                    maxLines: 5,
                    enabled: !_parsing && !_saving,
                    decoration: InputDecoration(
                      labelText: '分享口令或完整文案',
                      hintText: '例如：分享口令为「...」',
                      border: const OutlineInputBorder(),
                      filled: true,
                      fillColor: palette.surface,
                    ),
                    onChanged: (_) {
                      if (_error != null) {
                        setState(() {
                          _error = null;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ActionChip(
                        key: const Key('tt_import_paste_chip'),
                        avatar: const Icon(Icons.content_paste, size: 16),
                        label: const Text('粘贴剪贴板'),
                        onPressed: _parsing || _saving
                            ? null
                            : _pasteFromClipboard,
                      ),
                      if (TimetableImportApi.canUseExample)
                        ActionChip(
                          key: const Key('tt_import_demo_chip'),
                          avatar: const Icon(Icons.science_outlined, size: 16),
                          label: const Text('填入示例口令'),
                          onPressed: _parsing || _saving
                              ? null
                              : _fillDemoToken,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    key: const Key('tt_import_parse_btn'),
                    onPressed: _parsing || _saving ? null : _parse,
                    icon: _parsing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_outlined),
                    label: Text(_parsing ? '正在解析…' : '解析口令'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      _error!,
                      key: const Key('tt_import_error'),
                      style: TextStyle(color: palette.danger, fontSize: 13),
                    ),
                  ],
                  if (preview != null) ...[
                    const SizedBox(height: 24),
                    Material(
                      key: const Key('tt_import_preview'),
                      color: palette.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(color: palette.divider),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '课表预览',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: palette.titleText,
                                    ),
                                  ),
                                ),
                                if (TimetableImportApi.canUseExample &&
                                    preview.isMock)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.accent.withValues(
                                        alpha: 0.14,
                                      ),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '调试服务器',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: palette.accent,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              [
                                if (preview.courseCount > 0)
                                  '${preview.courseCount} 门课程',
                                if (preview.slotCount > 0)
                                  '${preview.slotCount} 个时段',
                                if (preview.examCount > 0)
                                  '${preview.examCount} 场考试',
                                '共 ${preview.snapshot.settings.maxWeeks} 周',
                              ].join(' · '),
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.labelText,
                              ),
                            ),
                            for (final warning in preview.warnings) ...[
                              const SizedBox(height: 6),
                              Text(
                                warning,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.warning,
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),
                            TextField(
                              key: const Key('tt_import_name_input'),
                              controller: _nameController,
                              enabled: !_saving,
                              maxLength: 24,
                              decoration: const InputDecoration(
                                labelText: '课表名称（可自定义，如「室友课表」）',
                                border: OutlineInputBorder(),
                                counterText: '',
                              ),
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile.adaptive(
                              key: const Key('tt_import_set_primary'),
                              contentPadding: EdgeInsets.zero,
                              title: const Text('同时设为主课表'),
                              subtitle: Text(
                                '主课表将用于首页卡片、桌面小组件与上课提醒',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.hint,
                                ),
                              ),
                              value: _setAsPrimary,
                              onChanged: _saving
                                  ? null
                                  : (v) => setState(() => _setAsPrimary = v),
                            ),
                            const Divider(height: 16),
                            for (final course in preview.snapshot.courses.take(
                              6,
                            ))
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        course.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.titleText,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${course.slots.length} 个时段',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.hint,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (preview.snapshot.courses.length > 6)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  '还有 ${preview.snapshot.courses.length - 6} 门课程…',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.hint,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 16),
                            FilledButton(
                              key: const Key('tt_import_confirm_btn'),
                              onPressed: _saving ? null : _confirmImport,
                              child: Text(_saving ? '正在导入…' : '导入并查看'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
