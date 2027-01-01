import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/colors.dart';
import '../../core/radii.dart';
import 'bulletin_controller.dart';
import 'bulletin_models.dart';

/// 将公告发布日期压缩为半宽卡片用的短日期（如 `2026-10-19` → `10-19`）。
@visibleForTesting
String formatCompactBulletinDate(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final match = RegExp(r'^\d{4}[-/.](\d{1,2})[-/.](\d{1,2})(?:\b|T|\s|$)')
      .firstMatch(trimmed);
  if (match != null) {
    final month = match.group(1)!.padLeft(2, '0');
    final day = match.group(2)!.padLeft(2, '0');
    return '$month-$day';
  }
  return trimmed;
}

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
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final enabled = controller.subscription.enabled;
        final feed = controller.feed;
        final hideFeed = enabled && controller.feedUnavailable;
        final radius = BorderRadius.circular(AppRadii.of(context).card);

        if (compact) {
          return _CompactBulletinCard(
            enabled: enabled,
            feed: feed,
            hideFeed: hideFeed,
            loading: controller.feedLoading,
            onTap: _openBulletin,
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

class _CompactBulletinCard extends StatelessWidget {
  const _CompactBulletinCard({
    required this.enabled,
    required this.feed,
    required this.hideFeed,
    required this.loading,
    required this.onTap,
  });

  final bool enabled;
  final List<Bulletin> feed;
  final bool hideFeed;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final radius = BorderRadius.circular(AppRadii.of(context).card);
    final visibleFeed = hideFeed ? const <Bulletin>[] : feed;
    final silentEmpty =
        visibleFeed.isEmpty && (hideFeed || (enabled && loading));

    final String footerText;
    if (visibleFeed.length == 1) {
      final publisher = visibleFeed.first.publisher.trim();
      footerText = publisher.isNotEmpty ? publisher : '1 条动态';
    } else {
      footerText = '${visibleFeed.length} 条动态';
    }

    return Material(
      color: palette.surface,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: palette.accent.withValues(
                        alpha: palette.isDark ? 0.18 : 0.12,
                      ),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.campaign_outlined,
                      size: 14,
                      color: palette.accent,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '信息公告',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.titleText,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: palette.chevron,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    if (silentEmpty) {
                      return const SizedBox.shrink();
                    }
                    if (visibleFeed.isEmpty) {
                      return _CompactEmptyBody(
                        maxWidth: constraints.maxWidth,
                        title: enabled ? '暂无匹配公告' : '开启主题订阅',
                        subtitle: enabled ? '可调整订阅主题或浏览全部' : '首页实时查看匹配的校内公告',
                      );
                    }
                    if (visibleFeed.length >= 2) {
                      final metaHeight =
                          math.max(
                            textScaler.scale(10) * 1.15 + 3,
                            textScaler.scale(10.5) * 1.15,
                          ) +
                          2;
                      final titleLineHeight = textScaler.scale(12) * 1.28 + 1.5;
                      final compactItemHeight =
                          metaHeight + 2.5 + titleLineHeight;
                      const dividerHeight = 9.0;
                      final twoItemBase = compactItemHeight * 2 + dividerHeight;
                      if (constraints.maxHeight >= twoItemBase) {
                        final extra = constraints.maxHeight - twoItemBase;
                        final firstLines = extra >= titleLineHeight ? 2 : 1;
                        final secondLines = extra >= titleLineHeight * 2
                            ? 2
                            : 1;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _CompactBulletinItem(
                              bulletin: visibleFeed[0],
                              maxTitleLines: firstLines,
                              dense: true,
                              showMeta: true,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Divider(
                                height: 1,
                                thickness: 0.75,
                                color: palette.rowDivider,
                              ),
                            ),
                            _CompactBulletinItem(
                              bulletin: visibleFeed[1],
                              maxTitleLines: secondLines,
                              dense: true,
                              showMeta: true,
                            ),
                          ],
                        );
                      }
                    }

                    final single = visibleFeed.first;
                    final metaHeight =
                        math.max(
                          textScaler.scale(10.5) * 1.15 + 4,
                          textScaler.scale(10.5) * 1.15,
                        ) +
                        2;
                    final titleLineHeight = textScaler.scale(12.5) * 1.32 + 1.5;
                    final showMeta =
                        constraints.maxHeight >=
                        metaHeight + 5 + titleLineHeight;
                    final availableForTitle = showMeta
                        ? constraints.maxHeight - metaHeight - 5
                        : constraints.maxHeight;
                    final maxLines = (availableForTitle / titleLineHeight)
                        .floor()
                        .clamp(1, 3);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: _CompactBulletinItem(
                        bulletin: single,
                        maxTitleLines: maxLines,
                        dense: false,
                        showMeta: showMeta,
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 4),
              if (visibleFeed.isNotEmpty)
                Text(
                  footerText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: palette.hint),
                )
              else
                _CompactCtaPill(
                  label: silentEmpty ? '查看全部' : (enabled ? '浏览全部' : '去设置'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 半宽卡片内的单条公告展示（主题胶囊 + 短日期 + 标题）。
class _CompactBulletinItem extends StatelessWidget {
  const _CompactBulletinItem({
    required this.bulletin,
    required this.maxTitleLines,
    required this.dense,
    required this.showMeta,
  });

  final Bulletin bulletin;
  final int maxTitleLines;
  final bool dense;
  final bool showMeta;

  String? _tagLabel() {
    if (bulletin.topics.isNotEmpty) return bulletin.topics.first.label;
    final category = bulletin.officialCategory.trim();
    if (category.isNotEmpty) return category;
    final publisher = bulletin.publisher.trim();
    if (publisher.isNotEmpty) return publisher;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tag = _tagLabel();
    final shortDate = formatCompactBulletinDate(bulletin.publishedAt);
    final hasMeta = showMeta && (tag != null || shortDate.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasMeta) ...[
          Row(
            children: [
              if (tag != null)
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: dense ? 5 : 6,
                        vertical: dense ? 1.5 : 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(
                          alpha: palette.isDark ? 0.18 : 0.10,
                        ),
                        borderRadius: BorderRadius.circular(dense ? 4.5 : 5),
                      ),
                      child: Text(
                        tag,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: dense ? 10 : 10.5,
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                          height: 1.15,
                        ),
                      ),
                    ),
                  ),
                ),
              if (tag != null && shortDate.isNotEmpty) const SizedBox(width: 6),
              if (shortDate.isNotEmpty)
                Text(
                  shortDate,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: palette.hint,
                    height: 1.15,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
          SizedBox(height: dense ? 2.5 : 5),
        ],
        Text(
          bulletin.title,
          maxLines: maxTitleLines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: palette.titleText,
            fontSize: dense ? 12 : 12.5,
            fontWeight: dense ? FontWeight.w500 : FontWeight.w600,
            height: dense ? 1.28 : 1.32,
          ),
        ),
      ],
    );
  }
}

/// 半宽卡片未订阅或无匹配时的主副引导区，大字号下自动缩放防溢出。
class _CompactEmptyBody extends StatelessWidget {
  const _CompactEmptyBody({
    required this.maxWidth,
    required this.title,
    required this.subtitle,
  });

  final double maxWidth;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: maxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.3,
                  color: palette.hint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 半宽卡片空态底部轻量胶囊入口，与电费 50% 卡片视觉对齐。
class _CompactCtaPill extends StatelessWidget {
  const _CompactCtaPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.accent.withValues(alpha: palette.isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: palette.accent,
                height: 1.15,
              ),
            ),
          ),
          const SizedBox(width: 2),
          Icon(Icons.arrow_forward_rounded, size: 12, color: palette.accent),
        ],
      ),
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
