import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/radii.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_color_picker.dart';
import 'timetable_colors.dart';
import 'timetable_controller.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_theme.dart';

/// 自定义色卡编辑器：支持新建与逐槽改色、增删槽位（4–24 色）及明暗双态预览。
class TimetablePaletteEditorPage extends StatefulWidget {
  const TimetablePaletteEditorPage({
    super.key,
    required this.controller,
    this.initial,
  });

  final TimetableController controller;
  final CoursePaletteDefinition? initial;

  @override
  State<TimetablePaletteEditorPage> createState() =>
      _TimetablePaletteEditorPageState();
}

class _TimetablePaletteEditorPageState
    extends State<TimetablePaletteEditorPage> {
  late final TextEditingController _nameCtl;
  late List<int> _colors;
  int? _backgroundColor;
  bool _previewDark = false;
  bool _previewDarkInitialized = false;
  bool _saving = false;

  bool get _isEditing => widget.initial != null;

  @override
  void initState() {
    super.initState();
    _nameCtl = TextEditingController(text: widget.initial?.name ?? '我的色卡');
    _colors = widget.initial != null
        ? List<int>.of(widget.initial!.colors)
        : List<int>.of(kSoftPaletteColors.take(12));
    _backgroundColor = widget.initial?.backgroundColor;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_previewDarkInitialized) {
      _previewDark = TimetableTheme.colorsOf(context).isDark;
      _previewDarkInitialized = true;
    }
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    super.dispose();
  }

  Future<void> _editSlot(int index) async {
    final current = Color(_colors[index]);
    final picked = await showTimetableColorPicker(
      context,
      current: current,
      defaultColor: current,
      previewTitle: '槽位 ${index + 1}',
      showReset: false,
      opacity: widget.controller.settings.cellOpacity,
    );
    if (picked == null || picked.color == null || !mounted) return;
    setState(() {
      _colors[index] = picked.color!.toARGB32() | 0xFF000000;
    });
  }

  void _addSlot() {
    if (_colors.length >= kMaxCustomPaletteSize) return;
    final expanded = CoursePaletteCodec.expandPaletteColors(
      _colors,
      targetCount: _colors.length + 1,
    );
    final nextColor = expanded.length > _colors.length
        ? expanded.last
        : kSoftPaletteColors[_colors.length % kSoftPaletteColors.length];
    setState(() => _colors.add(nextColor));
  }

  void _removeSlot(int index) {
    if (_colors.length <= kMinCustomPaletteSize) return;
    setState(() => _colors.removeAt(index));
  }

  Future<void> _pickBundledBackground() async {
    final current = Color(_backgroundColor ?? TimetableTheme.pageBg.toARGB32());
    final picked = await showTimetableColorPicker(
      context,
      current: current,
      defaultColor: TimetableTheme.pageBg,
      previewTitle: '配套背景预览',
      showReset: _backgroundColor != null,
      forBackground: true,
      title: '配套课表背景（可选）',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _backgroundColor = picked.reset
          ? null
          : (picked.color!.toARGB32() | 0xFF000000);
    });
  }

  Future<void> _save({required bool activate}) async {
    if (_saving) return;
    final name = _nameCtl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请填写色卡名称')));
      return;
    }
    setState(() => _saving = true);
    try {
      final draft = CoursePaletteDefinition(
        id: widget.initial?.id ?? '',
        name: name,
        colors: List.unmodifiable(_colors),
        backgroundColor: _backgroundColor,
      );
      final saved = await withTimetablePersistenceFeedback(
        context,
        () => widget.controller.saveCustomPalette(draft, activate: activate),
      );
      if (saved != null && mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final canAdd = _colors.length < kMaxCustomPaletteSize;
    final canRemove = _colors.length > kMinCustomPaletteSize;
    final opacity = widget.controller.settings.cellOpacity;

    return Scaffold(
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
              borderRadius: BorderRadius.circular(AppRadii.of(context).card),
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
    );
  }
}

Color _previewBgColor(int? backgroundColor, bool dark) {
  if (backgroundColor == null) {
    return dark ? TimetableTheme.pageBgDark : TimetableTheme.pageBg;
  }
  final light = Color(backgroundColor | 0xFF000000);
  return dark ? TimetableTheme.autoDarkBackgroundColor(light) : light;
}

class _PreviewChip extends StatelessWidget {
  const _PreviewChip({
    required this.index,
    required this.lightArgb,
    required this.dark,
    required this.opacity,
    this.backgroundColor,
  });

  final int index;
  final int lightArgb;
  final bool dark;
  final int opacity;
  final int? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final containerBg = _previewBgColor(backgroundColor, dark);
    final darkSurface = containerBg.computeLuminance() < 0.35;
    final pair = TimetableTheme.pairFromLightColor(
      Color(lightArgb),
      dark: darkSurface,
    );
    final useAlpha = opacity < 100 || backgroundColor != null;
    final bg = useAlpha
        ? pair.bg.withValues(alpha: opacity.clamp(30, 100) / 100.0)
        : TimetableTheme.blendCellBg(pair.bg, opacity, dark: darkSurface);
    final composited = useAlpha ? Color.alphaBlend(bg, containerBg) : bg;
    final fg = TimetableTheme.readableCellText(composited, pair.fg);
    return Container(
      width: 64,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '课程${index + 1}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _EditableSwatch extends StatelessWidget {
  const _EditableSwatch({
    super.key,
    required this.index,
    required this.lightArgb,
    required this.canRemove,
    required this.onTap,
    required this.onRemove,
  });

  final int index;
  final int lightArgb;
  final bool canRemove;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final pair = TimetableTheme.lightCoursePair(Color(lightArgb));
    final hex =
        '#${(lightArgb & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 96,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: BoxDecoration(
              color: pair.bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: pair.fg.withValues(alpha: 0.2)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '槽位 ${index + 1}',
                  style: TextStyle(
                    color: pair.fg,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hex,
                  style: TextStyle(
                    color: pair.fg.withValues(alpha: 0.85),
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (canRemove)
          Positioned(
            right: -6,
            top: -6,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                width: 20,
                height: 20,
                decoration: const BoxDecoration(
                  color: Color(0xCC1F2329),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 13, color: Colors.white),
              ),
            ),
          ),
      ],
    );
  }
}

/// 弹出 Miuix 自定义色卡导入对话框：支持分享口令、JSON、Coolors/ColorHunt 链接、纯 Hex 文本及 JSON 文件。
Future<void> showTimetablePaletteImportDialog(
  BuildContext context,
  TimetableController controller,
) {
  return showMiuixDialog<void>(
    context,
    title: '导入色卡组合',
    builder: (dialogContext, dialog) =>
        _PaletteImportDialogBody(controller: controller, dialog: dialog),
  );
}

class _PaletteImportDialogBody extends StatefulWidget {
  const _PaletteImportDialogBody({
    required this.controller,
    required this.dialog,
  });

  final TimetableController controller;
  final MiuixDialogController<void> dialog;

  @override
  State<_PaletteImportDialogBody> createState() =>
      _PaletteImportDialogBodyState();
}

class _PaletteImportDialogBodyState extends State<_PaletteImportDialogBody> {
  final TextEditingController _inputCtl = TextEditingController();
  final TextEditingController _nameCtl = TextEditingController();
  PaletteImportResult? _parsed;
  String? _errorText;
  bool _expandTo12 = false;
  bool _previewDark = false;
  bool _previewDarkInitialized = false;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_previewDarkInitialized) {
      _previewDark = TimetableTheme.colorsOf(context).isDark;
      _previewDarkInitialized = true;
    }
  }

  @override
  void dispose() {
    _inputCtl.dispose();
    _nameCtl.dispose();
    super.dispose();
  }

  void _parseNow(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _parsed = null;
        _errorText = null;
      });
      return;
    }
    try {
      final res = CoursePaletteCodec.parseInput(trimmed);
      setState(() {
        _parsed = res;
        _errorText = null;
        if (_nameCtl.text.trim().isEmpty && res.name != null) {
          _nameCtl.text = res.name!;
        }
        if (res.colors.length >= 12) {
          _expandTo12 = false;
        }
      });
    } on FormatException catch (e) {
      setState(() {
        _parsed = null;
        _errorText = e.message;
      });
    }
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted || text.isEmpty) return;
    _inputCtl.text = text;
    _parseNow(text);
  }

  Future<void> _pickJsonFile() async {
    try {
      final file = await FilePicker.pickFile(dialogTitle: '选择色卡 JSON 文件');
      if (!mounted || file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final content = utf8.decode(bytes, allowMalformed: true);
      if (content.isEmpty) return;
      _inputCtl.text = content;
      _parseNow(content);
    } catch (_) {
      if (!mounted) return;
      setState(() => _errorText = '读取文件失败，请检查文件格式');
    }
  }

  Future<void> _confirmImport(List<int> previewColors) async {
    if (_saving || previewColors.length < kMinCustomPaletteSize) return;
    setState(() => _saving = true);
    try {
      final name = _nameCtl.text.trim().isEmpty
          ? (_parsed?.name ?? '导入色卡')
          : _nameCtl.text.trim();
      final draft = CoursePaletteDefinition(
        id: '',
        name: name,
        colors: List.unmodifiable(previewColors),
        backgroundColor: _parsed?.backgroundColor,
      );
      final saved = await withTimetablePersistenceFeedback(
        context,
        () => widget.controller.saveCustomPalette(draft, activate: true),
      );
      if (saved != null && mounted) {
        widget.dialog.close();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final previewColors = _parsed == null
        ? const <int>[]
        : (_expandTo12 && _parsed!.colors.length < 12
              ? CoursePaletteCodec.expandPaletteColors(
                  _parsed!.colors,
                  targetCount: 12,
                )
              : _parsed!.colors);
    final canConfirm =
        !_saving && previewColors.length >= kMinCustomPaletteSize;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.62,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '支持分享口令、JSON、Coolors / ColorHunt 链接或逗号/换行分隔的 Hex 色值（4–24 色）。',
              style: TextStyle(fontSize: 12, color: colors.hint),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _pasteClipboard,
                  icon: const Icon(Icons.content_paste, size: 16),
                  label: const Text('粘贴'),
                ),
                OutlinedButton.icon(
                  onPressed: _pickJsonFile,
                  icon: const Icon(Icons.folder_open, size: 16),
                  label: const Text('选 JSON 文件'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('tt_palette_import_input'),
              controller: _inputCtl,
              maxLines: 3,
              minLines: 2,
              onChanged: _parseNow,
              decoration: InputDecoration(
                hintText: 'NUIST-PALETTE:v1:... 或 #DCEBFF, #FFE4D6, ...',
                errorText: _errorText,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('tt_palette_import_name'),
              controller: _nameCtl,
              maxLength: 20,
              decoration: const InputDecoration(
                labelText: '色卡名称（可选）',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_parsed != null) ...[
              if (_parsed!.colors.length < 12)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('自动按色相补齐至 12 色'),
                  subtitle: Text('当前解析到 ${_parsed!.colors.length} 色'),
                  value: _expandTo12,
                  onChanged: (v) => setState(() => _expandTo12 = v),
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '预览（${previewColors.length} 色）',
                      style: TextStyle(fontSize: 12, color: colors.labelText),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        setState(() => _previewDark = !_previewDark),
                    child: Text(_previewDark ? '切浅色预览' : '切深色预览'),
                  ),
                ],
              ),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _previewBgColor(
                    _parsed!.backgroundColor,
                    _previewDark,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (var i = 0; i < previewColors.length; i++)
                      _PreviewChip(
                        index: i,
                        lightArgb: previewColors[i],
                        dark: _previewDark,
                        opacity: widget.controller.settings.cellOpacity,
                        backgroundColor: _parsed!.backgroundColor,
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: MiuixButton(
                    onPressed: () => widget.dialog.close(),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MiuixButton(
                    key: const Key('tt_palette_import_confirm'),
                    colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                    onPressed: canConfirm
                        ? () => _confirmImport(previewColors)
                        : null,
                    child: const Text('导入并应用'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 导出自定义或内置色卡为 JSON 文件并调起系统分享。
Future<void> shareTimetablePaletteJson(
  BuildContext context,
  CoursePaletteDefinition palette,
) async {
  try {
    final jsonText = CoursePaletteCodec.encodeJson(palette);
    final dir = await getTemporaryDirectory();
    final safeName = palette.name.replaceAll(
      RegExp(r'[^\w\u4e00-\u9fff-]'),
      '_',
    );
    final file = File('${dir.path}/palette_$safeName.json');
    await file.writeAsString(jsonText);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/json')],
        text: 'NUIST++ 课表色卡：${palette.name}',
      ),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('导出色卡文件失败')));
  }
}

/// 复制色卡离线分享口令到剪贴板。
Future<void> copyTimetablePaletteShareCode(
  BuildContext context,
  CoursePaletteDefinition palette,
) async {
  final code = CoursePaletteCodec.encodeShareCode(palette);
  await Clipboard.setData(ClipboardData(text: code));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text('已复制「${palette.name}」色卡分享口令')));
}

/// 渲染单行色卡缩略条（跟随当前明暗模式实时展示）。
class PaletteSwatchStrip extends StatelessWidget {
  const PaletteSwatchStrip({
    super.key,
    required this.palette,
    required this.dark,
    this.maxCount = 8,
  });

  final CoursePaletteDefinition palette;
  final bool dark;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    final hasBackground = palette.backgroundColor != null;
    final colorCount = hasBackground ? math.max(0, maxCount - 1) : maxCount;
    final shown = palette.colors.take(colorCount).toList();
    final divider = TimetableTheme.colorsOf(context).divider;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasBackground)
          Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              gradient: palette.backgroundGradientEndColor != null && !dark
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(palette.backgroundColor!),
                        Color(palette.backgroundGradientEndColor!),
                      ],
                    )
                  : null,
              color: palette.backgroundGradientEndColor == null || dark
                  ? (dark
                        ? (palette.darkBackgroundColor != null
                              ? Color(palette.darkBackgroundColor!)
                              : TimetableTheme.autoDarkBackgroundColor(
                                  Color(palette.backgroundColor!),
                                ))
                        : Color(palette.backgroundColor!))
                  : null,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: divider, width: 1),
            ),
          ),
        for (var i = 0; i < shown.length; i++)
          Container(
            width: 14,
            height: 14,
            margin: EdgeInsets.only(left: (!hasBackground && i == 0) ? 0 : 3),
            decoration: BoxDecoration(
              color: palette.useWakeupStyle
                  ? Color(shown[i])
                  : TimetableTheme.pairFromLightColor(
                      Color(shown[i]),
                      dark: dark,
                    ).bg,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
      ],
    );
  }
}
