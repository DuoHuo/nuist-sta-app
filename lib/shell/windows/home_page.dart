import 'package:flutter/material.dart';

import '../../core/app_registry.dart';
import '../../core/home/home_card_layout_store.dart';
import '../../core/weather/weather_alert_banner.dart';
import '../../core/weather/weather_controller.dart';
import '../announcement/announcement_controller.dart';
import '../announcement/announcement_overlay.dart';
import '../update/update_controller.dart';
import 'windows_board.dart';

/// Windows 首页不挂载移动端的卡片编辑器或拖动协调器。
class WindowsHomePage extends StatelessWidget {
  const WindowsHomePage({
    super.key,
    required this.registry,
    this.updates,
    this.announcements,
    this.cardLayoutStore,
  });
  final AppRegistry registry;
  final UpdateController? updates;
  final AnnouncementController? announcements;
  final HomeCardLayoutStore? cardLayoutStore;
  @override
  Widget build(BuildContext context) {
    final weatherController = WeatherController.instance;
    final updateController = updates ?? UpdateController.instance;
    return Scaffold(
      body: ListenableBuilder(
        listenable: weatherController,
        builder: (context, child) => AnnouncementOverlay(
          controller: announcements,
          updates: updateController,
          priorityBanner: weatherController.topBannerAlert == null
              ? null
              : WeatherAlertBanner(controller: weatherController),
          child: child!,
        ),
        child: WindowsBoardPane(
          registry: registry,
          store: cardLayoutStore ?? HomeCardLayoutStore.windows,
          right: false,
          weather: weatherController,
        ),
      ),
    );
  }
}
