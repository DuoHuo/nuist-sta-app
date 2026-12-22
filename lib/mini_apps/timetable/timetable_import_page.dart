import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_snack_bar.dart';
import '../../core/colors.dart';
import '../../core/layout/windows_detail.dart';
import '../../core/logging/app_log.dart';
import '../../core/privacy/privacy_consent_dialog.dart';
import 'timetable_controller.dart';
import 'timetable_import_api.dart';
import 'timetable_import_models.dart';
import 'timetable_multi_models.dart';
import 'timetable_persistence_feedback.dart';

part 'mobile/timetable_import_page.dart';
part 'windows/timetable_import_page.dart';

/// WakeUp 口令导入页：粘贴口令 → 解析预览 → 命名并导入为独立课表。
abstract class _TimetableImportPageInput extends StatefulWidget {
  const _TimetableImportPageInput({super.key, this.controller, this.api});

  final TimetableController? controller;
  final TimetableImportApi? api;
}

abstract class _TimetableImportPageState<T extends _TimetableImportPageInput>
    extends State<T> {
  static final _log = AppLog.logger('timetable.import');

  late final TimetableImportApi _api;
  final _cancelToken = CancelToken();
  final _inputController = TextEditingController();
  final _nameController = TextEditingController();

  WakeupImportResult? _preview;
  String? _error;
  bool _parsing = false;
  bool _saving = false;
  bool _setAsPrimary = false;

  TimetableController get _host =>
      widget.controller ?? TimetableController.instance;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? TimetableImportApi();
  }

  @override
  void dispose() {
    _cancelToken.cancel();
    if (widget.api == null) _api.close();
    _inputController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (!mounted) return;
      if (text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          AppSnackBar(
            tone: AppSnackBarTone.info,
            content: const Text('剪贴板暂无文本内容'),
          ),
        );
        return;
      }
      setState(() {
        _inputController.text = text;
        _error = null;
      });
    } catch (_) {}
  }

  void _fillDemoToken() {
    setState(() {
      _inputController.text = TimetableImportApi.demoShareText;
      _error = null;
    });
  }

  Future<void> _parse() async {
    if (_parsing) return;
    FocusScope.of(context).unfocus();
    final input = _inputController.text;
    try {
      TimetableImportApi.validateShareText(input);
      final agreed = await ensurePrivacyConsent(
        context,
        reason: TimetableImportApi.canUseExample
            ? '导入课表会从调试服务器获取示例数据，输入的口令不会发送。需要先同意'
            : '导入课表会把口令发送到社团服务器，再由其向 WakeUp 分享服务解析。需要先同意',
      );
      if (!agreed || !mounted) return;
      setState(() {
        _parsing = true;
        _error = null;
      });
      final result = await _log.operation(
        'parse',
        () => _api.fetchByShareText(input, cancelToken: _cancelToken),
        fields: {'input_length': input.trim().length},
        resultFields: (r) => {
          'course_count': r.courseCount,
          'slot_count': r.slotCount,
          'is_mock': r.isMock,
        },
        failureEvent: 'parse.failed',
      );
      if (!mounted) return;
      setState(() {
        _preview = result;
        _nameController.text = result.defaultName;
      });
    } on TimetableImportException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _preview = null;
      });
    } on DioException {
      // 页面退出取消请求时不提示。
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '解析口令失败，请稍后重试';
        _preview = null;
      });
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _confirmImport() async {
    final preview = _preview;
    if (preview == null || _saving) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写导入后的课表名称');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final meta = await withTimetablePersistenceFeedback<ScheduleMetadata>(
      context,
      () => _host.importWakeupSchedule(
        preview,
        name: name,
        setAsPrimary: _setAsPrimary,
      ),
      onError: (msg) => setState(() => _error = msg),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (meta != null) {
      Navigator.of(context).pop(meta);
    }
  }
}
