import 'dart:async';

import 'package:flutter/widgets.dart';

import 'bulletin_controller.dart';

/// 首页订阅卡片的前后台计时与刷新，移动和桌面视图共用。
mixin BulletinFeedLifecycle<T extends StatefulWidget>
    on State<T>, WidgetsBindingObserver {
  BulletinController get feedController;
  Timer? _refreshTimer;
  bool _isForeground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(feedController.ensureStarted());
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _isForeground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (_isForeground) _startRefreshTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        final wasForeground = _isForeground;
        _isForeground = true;
        _startRefreshTimer();
        if (!wasForeground) _refreshIfEnabled();
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _isForeground = false;
        _stopRefreshTimer();
      case AppLifecycleState.inactive:
        _isForeground = false;
    }
  }

  void _startRefreshTimer() {
    _refreshTimer ??= Timer.periodic(
      BulletinController.automaticRefreshInterval,
      (_) => _refreshIfEnabled(),
    );
  }

  void _stopRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  void _refreshIfEnabled() {
    if (_isForeground && feedController.subscription.enabled) {
      unawaited(feedController.refreshFeed(automatic: true));
    }
  }

  @override
  void dispose() {
    _stopRefreshTimer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
