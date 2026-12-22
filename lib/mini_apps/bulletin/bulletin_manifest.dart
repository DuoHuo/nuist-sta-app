import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'bulletin_controller.dart';
import 'bulletin_home_card.dart';
import 'windows/bulletin_home_card.dart';
import 'bulletin_page.dart';

/// 信息公告小程序：浏览学校公告并按主题订阅首页动态。
const bulletinManifest = AppManifest(
  windowsTile: (
    order: 80,
    icon: Icons.campaign_outlined,
    color: Color(0xffff9138),
  ),
  id: 'bulletin',
  label: '信息公告',
  color: Color(0xFF1687E8),
  icon: Icons.campaign_outlined,
  entry: _entry,
  windowsBuilder: _windowsEntry,
  homeCard: _homeCard,
  homeCardContribution: HomeCardContribution(
    builder: _homeCardSized,
    windowsBuilder: _windowsCard,
    windowsPosition: WindowsCardPosition.sidebar,
    supportedSizes: {HomeCardSize.compact, HomeCardSize.full},
    defaultSize: HomeCardSize.full,
    defaultOrder: 5,
    onRefresh: _homeRefresh,
  ),
  onHomeRefresh: _homeRefresh,
);

Widget _entry(BuildContext context) => const BulletinPage();

Widget _homeCard(BuildContext context) => const BulletinHomeCard();

Widget _homeCardSized(BuildContext context, HomeCardSize size) =>
    BulletinHomeCard(size: size);

/// 订阅关闭时 [BulletinController.refreshFeed] 自己会直接返回。
Future<void> _homeRefresh() => BulletinController.instance.refreshFeed();

Widget _windowsCard(BuildContext context, HomeCardSize size) =>
    const WindowsBulletinHomeCard();

Widget _windowsEntry(BuildContext context) => const WindowsBulletinPage();
