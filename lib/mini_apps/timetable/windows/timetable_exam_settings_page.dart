part of '../timetable_exam_settings_page.dart';

/// 考试安排的独立显示设置页，顶部预览直接使用考试列表卡片。
class WindowsTimetableExamSettingsPage extends StatelessWidget {
  /// 创建考试安排显示设置页。
  const WindowsTimetableExamSettingsPage({super.key, this.controller});

  /// 为空时用 [TimetableController.instance]。
  final TimetableController? controller;

  static const _rowMargin = EdgeInsets.symmetric(horizontal: 16, vertical: 12);

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return MiuixTheme(
      data: _examSettingsMiuixTheme(brightness),
      child: _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final controller = this.controller ?? TimetableController.instance;
    final palette = AppPalette.of(context);
    final today = controller.now;
    final sample = ScheduleEvent(
      id: 'exam-settings-preview',
      kind: ScheduleKind.exam,
      source: ScheduleSource.manual,
      title: '高等数学',
      date: DateTime(today.year, today.month, today.day + 1),
      start: const TimeOfDayMinutes(9, 0),
      end: const TimeOfDayMinutes(10, 40),
      location: '明德楼S301',
    );
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('考试安排设置')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final settings = controller.settingsForEditing;
          return WindowsDetail.reading(
            context,
            ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                const MiuixSmallTitle(
                  '预览',
                  insideMargin: EdgeInsets.fromLTRB(4, 8, 4, 8),
                ),
                TimetableUpcomingExamCard(
                  controller: controller,
                  event: sample,
                  today: today,
                  settings: settings,
                  displayMeta: const ExamDisplayMeta(
                    campusName: '校本部',
                    buildingName: '明德楼',
                    roomName: '明德楼S301',
                    seatNumber: '08',
                    examBatchName: '期末集中考试',
                  ),
                ),
                const MiuixSmallTitle(
                  '显示内容',
                  insideMargin: EdgeInsets.fromLTRB(4, 14, 4, 8),
                ),
                _ExamSettingsCard(
                  children: [
                    _preference(
                      key: const Key('exam_settings_campus'),
                      title: '显示校区',
                      value: settings.showExamCampus,
                      onChanged: (value) => controller.updateSettings(
                        controller.settingsForEditing.copyWith(
                          showExamCampus: value,
                        ),
                      ),
                    ),
                    _preference(
                      key: const Key('exam_settings_building'),
                      title: '显示楼栋名称',
                      value: settings.showExamBuilding,
                      onChanged: (value) => controller.updateSettings(
                        controller.settingsForEditing.copyWith(
                          showExamBuilding: value,
                        ),
                      ),
                    ),
                    _preference(
                      key: const Key('exam_settings_batch'),
                      title: '显示考试类型',
                      value: settings.showExamBatch,
                      onChanged: (value) => controller.updateSettings(
                        controller.settingsForEditing.copyWith(
                          showExamBatch: value,
                        ),
                      ),
                    ),
                    _preference(
                      key: const Key('exam_settings_seat'),
                      title: '显示座位号',
                      value: settings.showExamSeat,
                      onChanged: (value) => controller.updateSettings(
                        controller.settingsForEditing.copyWith(
                          showExamSeat: value,
                        ),
                      ),
                    ),
                    _preference(
                      key: const Key('exam_settings_countdown'),
                      title: '显示倒计时',
                      value: settings.showExamCountdown,
                      onChanged: (value) => controller.updateSettings(
                        controller.settingsForEditing.copyWith(
                          showExamCountdown: value,
                        ),
                      ),
                    ),
                    _preference(
                      key: const Key('exam_settings_week'),
                      title: '显示周数',
                      value: settings.showExamWeek,
                      onChanged: (value) => controller.updateSettings(
                        controller.settingsForEditing.copyWith(
                          showExamWeek: value,
                        ),
                      ),
                    ),
                  ],
                ),
                const MiuixSmallTitle(
                  '首页卡片',
                  insideMargin: EdgeInsets.fromLTRB(4, 14, 4, 8),
                ),
                _ExamSettingsCard(
                  children: [
                    _HomeMaxExamsRow(
                      key: const Key('tt_settings_home_max_exams'),
                      value: settings.homeMaxExams,
                      onSave: (value) async =>
                          await withTimetablePersistenceFeedback(
                            context,
                            () async {
                              await controller.updateSettings(
                                controller.settingsForEditing.copyWith(
                                  homeMaxExams: value,
                                ),
                              );
                              return true;
                            },
                          ) ==
                          true,
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _preference({
    required Key key,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => MiuixSwitchPreference(
    key: key,
    title: title,
    insideMargin: _rowMargin,
    value: value,
    onChanged: onChanged,
  );
}
