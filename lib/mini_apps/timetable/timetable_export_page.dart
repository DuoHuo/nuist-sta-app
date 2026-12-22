import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_snack_bar.dart';
import '../../core/colors.dart';
import '../../core/layout/windows_detail.dart';
import '../../core/logging/app_log.dart';
import '../../core/network/owned_api_client.dart';
import '../../core/privacy/privacy_consent_dialog.dart';
import '../../core/ui/app_bottom_sheet.dart';
import 'timetable_controller.dart';
import 'timetable_copy.dart';
import 'timetable_export_api.dart';
import 'timetable_export_models.dart';

part 'mobile/timetable_export_page.dart';
part 'windows/timetable_export_page.dart';

/// WakeUp 导出页：预览范围、生成口令与复制分享文本。
abstract class _TimetableExportPageInput extends StatefulWidget {
  const _TimetableExportPageInput({
    super.key,
    required this.controller,
    this.api,
  });

  final TimetableController controller;
  final TimetableExportApi? api;
}

abstract class _TimetableExportPageState<T extends _TimetableExportPageInput>
    extends State<T> {
  static final _log = AppLog.logger('timetable.export');

  late final TimetableExportApi _api;
  final _cancelToken = CancelToken();
  TimetableExportSnapshot? _snapshot;
  TimetableWakeupShare? _share;
  String? _error;
  bool _generating = false;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? TimetableExportApi();
    try {
      _snapshot = TimetableExportSnapshot.fromController(widget.controller);
    } on TimetableExportException catch (error) {
      _error = error.message;
    }
  }

  @override
  void dispose() {
    _cancelToken.cancel();
    if (widget.api == null) _api.close();
    super.dispose();
  }

  Future<void> _generate() async {
    final snapshot = _snapshot;
    if (_generating || snapshot == null) return;
    final agreed = await ensurePrivacyConsent(
      context,
      reason: providesWakeupExample
          ? '将从调试服务器获取示例口令，不会上传课表快照。需要先同意'
          : '生成 WakeUp 口令会把课表快照（课程、教师、上课地点、备注等）发送到社团服务器，'
                '再由其提交给 WakeUp 分享服务。需要先同意',
    );
    if (!agreed || !mounted) return;
    setState(() {
      _generating = true;
      _error = null;
    });
    try {
      final share = await _log.operation(
        'generate',
        () => _api.generate(snapshot, cancelToken: _cancelToken),
        fields: {
          'course_count': snapshot.courseCount,
          'exam_count': snapshot.examCount,
          'other_count': snapshot.otherCount,
          'skipped_count': snapshot.skippedItems.length,
        },
        failureEvent: 'generate.failed',
        failureLevelForError: (error) =>
            error is DioException && CancelToken.isCancel(error)
            ? AppLogLevel.debug
            : AppLogLevel.warning,
      );
      if (mounted) {
        setState(() => _share = share);
        await _copy(share.shareText, '已复制口令');
      }
    } on TimetableExportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on DioException {
      // 页面退出取消请求时，无需提示。
    } catch (_) {
      if (mounted) setState(() => _error = '生成口令失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _copy(String text, String message) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          AppSnackBar(tone: AppSnackBarTone.success, content: Text(message)),
        );
      }
    } catch (error, stackTrace) {
      _log.warning('copy.failed', error: error, stackTrace: stackTrace);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          AppSnackBar(
            tone: AppSnackBarTone.error,
            content: Text('复制失败，请长按口令手动复制'),
          ),
        );
      }
    }
  }

  String _reasonLabel(TimetableExportSkipReason reason) => switch (reason) {
    TimetableExportSkipReason.noFixedTime =>
      TimetableCopy.exportSkipNoFixedTime,
    TimetableExportSkipReason.emptyWeeks => TimetableCopy.exportSkipEmptyWeeks,
  };

  Future<void> _showSkippedSheet(List<TimetableExportSkippedSlot> items) {
    final palette = AppPalette.of(context);
    return showAppModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  TimetableCopy.exportSkippedSheetTitle,
                  key: const Key('tt_export_skipped_sheet_title'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.45,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final item = items[i];
                      return Row(
                        key: Key('tt_export_skipped_row_$i'),
                        children: [
                          Expanded(
                            child: Text(
                              item.courseName,
                              style: TextStyle(
                                fontSize: 15,
                                color: palette.titleText,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            _reasonLabel(item.reason),
                            key: Key('tt_export_skipped_reason_$i'),
                            style: TextStyle(fontSize: 13, color: palette.hint),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  TimetableCopy.exportSkippedFooter,
                  key: const Key('tt_export_skipped_footer'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: palette.hint),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('tt_export_skipped_got_it'),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(TimetableCopy.exportSkippedGotIt),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
