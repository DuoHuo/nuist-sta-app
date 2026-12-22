import 'package:flutter/material.dart';

import '../../../core/colors.dart';
import '../../../core/navigation/app_navigation.dart';
import '../electricity_controller.dart';
import '../electricity_format.dart';

/// 桌面电费卡按可用宽度排列状态和房间信息，不使用移动端的正方形约束。
class WindowsElectricityHomeCard extends StatefulWidget {
  const WindowsElectricityHomeCard({super.key});
  @override
  State<WindowsElectricityHomeCard> createState() => _BalanceState();
}

class _BalanceState extends State<WindowsElectricityHomeCard> {
  final _controller = ElectricityController.instance;
  @override
  void initState() {
    super.initState();
    _controller.ensureStarted();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final room = c.room;
        final latest = c.latest;
        final ready = c.portalBound && room != null;
        final value = !c.portalBound
            ? '请先绑定统一门户'
            : room == null
            ? '尚未绑定宿舍'
            : latest == null
            ? '暂无用电数据'
            : '${formatKwh(latest.kwh)} 度';
        final status = ready && latest != null
            ? (c.isOverdue
                  ? '已欠费'
                  : c.isLow
                  ? '余额偏低'
                  : null)
            : null;
        return Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.divider),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => AppNavigation.push(
              context,
              c.portalBound ? '/apps/electricity' : '/portal-bind',
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.bolt_outlined, size: 19, color: p.warning),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          '宿舍电费',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: p.titleText,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      children: [
                        Text(
                          value,
                          style: TextStyle(
                            fontSize: ready && latest != null ? 24 : 14,
                            color: status != null
                                ? p.danger
                                : ready
                                ? p.titleText
                                : p.hint,
                          ),
                        ),
                        if (status != null)
                          Text(status, style: TextStyle(color: p.danger)),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          !c.portalBound ? '去绑定' : room?.displayName ?? '点击设置',
                          style: TextStyle(color: p.labelText, fontSize: 12),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(Icons.chevron_right, color: p.chevron, size: 18),
                    ],
                  ),
                  if (ready && latest != null)
                    Text(
                      formatShortTime(latest.time),
                      style: TextStyle(color: p.hint, fontSize: 11),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
