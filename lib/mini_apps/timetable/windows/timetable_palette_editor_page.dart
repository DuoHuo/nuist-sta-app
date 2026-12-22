part of '../timetable_palette_editor_page.dart';

/// Windows 编辑课表配色页。
class WindowsTimetablePaletteEditorPage
    extends _TimetablePaletteEditorPageInput {
  const WindowsTimetablePaletteEditorPage({
    super.key,
    required super.controller,
    super.initial,
  });

  @override
  State<WindowsTimetablePaletteEditorPage> createState() =>
      _WindowsTimetablePaletteEditorPageViewState();
}

class _WindowsTimetablePaletteEditorPageViewState
    extends
        _TimetablePaletteEditorPageState<WindowsTimetablePaletteEditorPage> {
  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final canAdd = _colors.length < kMaxCustomPaletteSize;
    final canRemove = _colors.length > kMinCustomPaletteSize;
    final opacity = widget.controller.settings.cellOpacity;

    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: colors.pageBg,
        appBar: AppBar(
          title: Text(_isEditing ? '编辑色卡' : '新建色卡'),
          actions: [
            TextButton(
              key: const Key('tt_palette_editor_save'),
              onPressed: _saving ? null : () => _save(activate: true),
              child: const Text('保存并应用'),
            ),
          ],
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            TextField(
              key: const Key('tt_palette_editor_name'),
              controller: _nameCtl,
              maxLength: 20,
              decoration: const InputDecoration(
                labelText: '色卡名称',
                hintText: '例如：晴空蓝绿 / 莫兰迪自配',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '明暗实时预览',
                  style: TextStyle(
                    color: colors.titleText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('浅色')),
                    ButtonSegment(value: true, label: Text('深色')),
                  ],
                  selected: {_previewDark},
                  onSelectionChanged: (s) =>
                      setState(() => _previewDark = s.first),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _previewBgColor(_backgroundColor, _previewDark),
                borderRadius: BorderRadius.circular(TimetableTheme.cardRadius),
                border: Border.all(color: colors.divider),
              ),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < _colors.length; i++)
                    _PreviewChip(
                      index: i,
                      lightArgb: _colors[i],
                      dark: _previewDark,
                      opacity: opacity,
                      backgroundColor: _backgroundColor,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _backgroundColor == null ? '配套课表背景（可选）：未设置' : '配套课表背景（已绑定）',
                    style: TextStyle(fontSize: 13, color: colors.labelText),
                  ),
                ),
                if (_backgroundColor != null) ...[
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: Color(_backgroundColor!),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: colors.divider),
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    key: const Key('tt_palette_editor_clear_bg'),
                    onPressed: () => setState(() => _backgroundColor = null),
                    child: const Text('清除'),
                  ),
                ],
                TextButton(
                  key: const Key('tt_palette_editor_pick_bg'),
                  onPressed: _pickBundledBackground,
                  child: Text(_backgroundColor == null ? '设置背景色' : '修改'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '色卡槽位（${_colors.length}/$kMaxCustomPaletteSize，最少 $kMinCustomPaletteSize 色）',
                    style: TextStyle(
                      color: colors.titleText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (canAdd)
                  TextButton.icon(
                    key: const Key('tt_palette_editor_add_slot'),
                    onPressed: _addSlot,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('添加颜色'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '底层仅保存浅色底色，浅色文字与深色模式色对均自动实时换算。点击任意色块可修改颜色。',
              style: TextStyle(fontSize: 12, color: colors.hint),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 0; i < _colors.length; i++)
                  _EditableSwatch(
                    key: Key('tt_palette_slot_$i'),
                    index: i,
                    lightArgb: _colors[i],
                    canRemove: canRemove,
                    onTap: () => _editSlot(i),
                    onRemove: () => _removeSlot(i),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
