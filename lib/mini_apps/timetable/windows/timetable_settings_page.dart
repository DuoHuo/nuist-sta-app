part of '../timetable_settings_page.dart';

/// 桌面课表偏好：外观、天气和课表管理。桌面小组件与通知属于移动端。
class WindowsTimetableSettingsPage extends StatelessWidget {
  const WindowsTimetableSettingsPage({super.key, required this.controller});
  final TimetableController controller;
  @override
  Widget build(BuildContext context) {
    final c = controller;
    Future<bool> update(
      TimetableSettings Function(TimetableSettings s) change,
    ) => _saveSettingsAction(
      context,
      () => c.updateSettings(change(c.settingsForEditing)),
    );

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: TimetableTheme.colorsOf(context).pageBg,
      appBar: AppBar(title: const Text('课表设置')),
      body: SafeArea(
        top: false,
        // 列表画到导航栏下方，末尾留白里补上导航栏高度。
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) {
                final s = c.settings;
                return ListView(
                  padding: EdgeInsets.only(
                    bottom: 24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    TimetableSettingsGroup(
                      key: const Key('tt_settings_appearance_card'),
                      title: '课表',
                      children: [
                        TimetableSettingsRow(
                          key: const Key('tt_settings_appearance_entry'),
                          title: '外观',
                          showChevron: true,
                          onTap: () => Navigator.of(context).push(
                            AppPageRoute<void>(
                              builder: (_) =>
                                  WindowsTimetableAppearancePage(controller: c),
                            ),
                          ),
                        ),
                        TimetableSettingsSwitchRow(
                          key: const Key('tt_settings_show_weather'),
                          title: '日期天气底纹',
                          subtitle: '在日期栏显示天气图标，点击查看预报',
                          value: s.showWeather,
                          onChanged: (v) =>
                              update((x) => x.copyWith(showWeather: v)),
                        ),
                        if (s.showWeather)
                          TimetableSettingsChoiceRow<WeatherIconWeight>(
                            key: const Key('tt_settings_weather_icon_weight'),
                            title: '天气图标线条',
                            showInlineOptions: false,
                            options: {
                              for (final weight in WeatherIconWeight.values)
                                weight: weight.label,
                            },
                            selected: s.weatherIconWeight,
                            onSelected: (weight) => update(
                              (x) => x.copyWith(weatherIconWeight: weight),
                            ),
                          ),
                      ],
                    ),
                    TimetableSettingsGroup(
                      key: const Key('tt_settings_group_management'),
                      children: [
                        TimetableSettingsRow(
                          key: const Key('tt_settings_management_entry'),
                          title: '课表管理',
                          subtitle: '整天调课、变动记录与恢复课表',
                          showChevron: true,
                          onTap: () => Navigator.of(context).push(
                            AppPageRoute<void>(
                              builder: (_) =>
                                  WindowsTimetableManagementPage(controller: c),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 桌面课表管理。
class WindowsTimetableManagementPage extends StatelessWidget {
  const WindowsTimetableManagementPage({super.key, this.controller});

  final TimetableController? controller;

  @override
  Widget build(BuildContext context) {
    final c = controller ?? TimetableController.instance;
    return _SettingsSubpage(
      title: '课表管理',
      controller: c,
      children: () => [
        TimetableSettingsGroup(
          key: const Key('tt_settings_group_management'),
          title: '课程调整',
          children: [
            TimetableSettingsRow(
              key: const Key('tt_settings_day_swaps'),
              title: '整天调课',
              subtitle: '互换任意两天的全部课程',
              showChevron: true,
              onTap: () => openDaySwapPage(context, c),
            ),
            TimetableSettingsRow(
              key: const Key('tt_settings_change_log'),
              title: TimetableCopy.changeLogSettingsTitle,
              subtitle: TimetableCopy.changeLogSettingsSubtitle,
              showChevron: true,
              onTap: () => openTimetableChangeLogPage(context, controller: c),
            ),
          ],
        ),
        if (!c.isImportedSchedule)
          TimetableSettingsGroup(
            key: const Key('tt_settings_group_restore'),
            children: [
              TimetableSettingsRow(
                key: const Key('tt_settings_restore_jwxt'),
                title: '恢复教务课程',
                subtitle: '清除本地编辑与调课，还原教务原始课表',
                titleColor: TimetableTheme.colorsOf(context).danger,
                onTap: () => _confirmRestoreAll(context, c),
              ),
            ],
          ),
        if (kDebugMode && c.hasCourses)
          TimetableSettingsGroup(
            key: const Key('tt_settings_group_debug'),
            title: '调试',
            children: [
              TimetableSettingsRow(
                key: const Key('tt_settings_debug_clear'),
                title: '[DEBUG] 清空本地课表',
                onTap: () =>
                    withTimetablePersistenceFeedback(context, c.clearCourses),
              ),
            ],
          ),
      ],
    );
  }
}
