import 'package:flutter/material.dart';

import '../../../core/colors.dart';
import '../../../core/navigation/app_navigation.dart';
import '../bulletin_controller.dart';
import '../bulletin_feed_lifecycle.dart';

/// 桌面订阅摘要。整卡进入公告和订阅管理。
class WindowsBulletinHomeCard extends StatefulWidget {
  const WindowsBulletinHomeCard({super.key});
  @override
  State<WindowsBulletinHomeCard> createState() => _BulletinState();
}

class _BulletinState extends State<WindowsBulletinHomeCard>
    with
        WidgetsBindingObserver,
        BulletinFeedLifecycle<WindowsBulletinHomeCard> {
  @override
  BulletinController get feedController => BulletinController.instance;
  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final c = feedController;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final enabled = c.subscription.enabled;
        final error = enabled && c.feedUnavailable;
        return Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.divider),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => AppNavigation.push(context, '/apps/bulletin'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.campaign_outlined, color: p.accent, size: 19),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '订阅公告',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: p.titleText,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, color: p.chevron, size: 18),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (error || c.feed.isEmpty)
                    Text(
                      !enabled
                          ? '开启主题订阅，在这里查看最近匹配的公告'
                          : error
                          ? '暂时无法获取公告，点击查看全部'
                          : c.feedLoading
                          ? '正在加载公告…'
                          : '暂时没有匹配的公告',
                      style: TextStyle(color: p.hint, fontSize: 13),
                    )
                  else
                    for (final b in c.feed.take(3)) ...[
                      Divider(height: 1, color: p.rowDivider),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                b.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.titleText),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              b.publishedAt,
                              style: TextStyle(color: p.hint, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
