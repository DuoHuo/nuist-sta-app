/// 系统通知和桌面小组件进入课表时直接显示内容，返回仍沿用 Material 手势。
const timetableDirectLaunch = 'timetableDirectLaunch';

/// 需要复用当前课表页并重新聚焦（如重复点击明日课表通知）时携带的启动标记。
class TimetableLaunchExtra {
  const TimetableLaunchExtra({this.focusToken});

  final int? focusToken;
}

/// 桌面周组件的热启动操作可以按相同地址重复触发。
class TimetableWidgetLaunchRequest extends TimetableLaunchExtra {
  TimetableWidgetLaunchRequest({super.focusToken});
}

bool isTimetableDirectLaunch(Object? extra) =>
    extra == timetableDirectLaunch || extra is TimetableLaunchExtra;
