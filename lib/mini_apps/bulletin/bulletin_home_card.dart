import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/colors.dart';
import 'bulletin_controller.dart';
import 'bulletin_models.dart';

/// 首页展示用户订阅主题命中的最新公告。
class BulletinHomeCard extends StatefulWidget {
  /// 创建展示订阅动态的首页卡片。
  const BulletinHomeCard({
    super.key,
    this.controller,
    this.size = HomeCardSize.full,
  });

  /// 可注入独立状态；默认与公告阅读页共用状态。
  final BulletinController? controller;

  /// 当前渲染尺寸。
  final HomeCardSize size;

  @override
  State<BulletinHomeCard> createState() => _BulletinHomeCardState();
}

class _BulletinHomeCardState extends State<BulletinHomeCard>
    with WidgetsBindingObserver {
  late final _controller = widget.controller ?? BulletinController.instance;
  Timer? _refreshTimer;
  bool _isForeground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_controller.ensureStarted());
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
    if (_isForeground && _controller.subscription.enabled) {
      unawaited(_controller.refreshFeed(automatic: true));
    }
  }

  void _openBulletin() => AppNavigation.push(context, '/apps/bulletin');

  @override
  void dispose() {
    _stopRefreshTimer();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final controller = _controller;
    final compact = widget.size == HomeCardSize.compact;
    final textScaler = MediaQuery.textScalerOf(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final enabled = controller.subscription.enabled;
        final feed = controller.feed;
        final hideFeed = enabled && controller.feedUnavailable;
        final radius = BorderRadius.circular(12);

        if (compact) {
          final latest = !hideFeed && feed.isNotEmpty ? feed.first : null;
          return Material(
            color: palette.surface,
            borderRadius: radius,
            child: InkWell(
              onTap: _openBulletin,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.campaign_outlined,
                          size: 16,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '信息公告',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.titleText,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: palette.chevron,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final lineHeight = textScaler.scale(12.5) * 1.35;
                          final maxLines = (constraints.maxHeight / lineHeight)
                              .floor()
                              .clamp(1, 3);
                          return Align(
                            alignment: Alignment.topLeft,
                            child: Text(
                              latest != null
                                  ? latest.title
                                  : (enabled ? '暂时没有匹配的公告' : '开启主题订阅，查看最新公告'),
                              maxLines: maxLines,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: latest != null
                                    ? palette.titleText
                                    : palette.hint,
                                fontSize: 12.5,
                                fontWeight: latest != null
                                    ? FontWeight.w500
                                    : FontWeight.w400,
                                height: 1.35,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Material(
          color: palette.surface,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _openBulletin,
            borderRadius: radius,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 13, 12, 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.campaign_outlined,
                        size: 19,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          '信息公告',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.titleText,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (enabled &&
                          !hideFeed &&
                          (feed.isNotEmpty || !controller.feedLoading))
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text(
                            '${feed.length} 条动态',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: palette.hint, fontSize: 11),
                          ),
                        ),
                      const SizedBox(width: 5),
                      Icon(
                        Icons.chevron_right,
                        size: 19,
                        color: palette.chevron,
                      ),
                    ],
                  ),
                ),
                if (!hideFeed &&
                    feed.isEmpty &&
                    (!enabled || !controller.feedLoading))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                    child: Row(
                      children: [
                        Icon(
                          enabled
                              ? Icons.inbox_outlined
                              : Icons.notifications_none,
                          size: 17,
                          color: palette.hint,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            enabled ? '暂时没有匹配的公告' : '开启主题订阅，在这里查看最近匹配的公告',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: palette.hint, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (!hideFeed)
                  for (final bulletin in feed)
                    _HomeBulletinRow(bulletin: bulletin),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HomeBulletinRow extends StatelessWidget {
  const _HomeBulletinRow({required this.bulletin});

  final Bulletin bulletin;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final topics = bulletin.topics;
    final topic = topics.isEmpty ? null : topics.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 7, 16, 11),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 30,
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  bulletin.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.labelText,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (topic != null) topic.label,
                    bulletin.publishedAt,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.hint, fontSize: 10),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
