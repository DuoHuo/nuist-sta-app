import 'dart:async';

import 'package:flutter/material.dart';

import '../navigation/app_navigation.dart';

/// 桌面学业面板共享的可见性约定。隐藏时仅读缓存，可见后才启动远端刷新。
class WindowsStudyBinding extends StatefulWidget {
  const WindowsStudyBinding({
    super.key,
    required this.listenable,
    required this.start,
    required this.loadCache,
    required this.builder,
  });
  final Listenable listenable;
  final Future<void> Function() start;
  final Future<void> Function() loadCache;
  final WidgetBuilder builder;
  @override
  State<WindowsStudyBinding> createState() => _WindowsStudyBindingState();
}

class _WindowsStudyBindingState extends State<WindowsStudyBinding> {
  bool _started = false;
  bool _cached = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    if (AppNavigation.isVisibleOf(context)) {
      _started = true;
      unawaited(widget.start());
    } else if (!_cached) {
      _cached = true;
      unawaited(widget.loadCache());
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.listenable,
    builder: (context, _) => widget.builder(context),
  );
}
