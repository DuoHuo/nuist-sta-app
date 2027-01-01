import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/navigation/app_page.dart';
import '../../core/colors.dart';
import '../../core/radii.dart';
import '../../core/ui/app_bottom_sheet.dart';
import 'bulletin_controller.dart';
import 'bulletin_detail_page.dart';
import 'bulletin_detail_repository.dart';
import 'bulletin_models.dart';

/// 学校公告浏览与订阅管理页。
class BulletinPage extends StatefulWidget {
  /// 创建公告阅读与订阅设置页面。
  const BulletinPage({super.key, this.controller});

  /// 可选状态控制器；未传入时使用全局单例。
  final BulletinController? controller;

  @override
  State<BulletinPage> createState() => _BulletinPageState();
}

class _BulletinPageState extends State<BulletinPage> {
  late final BulletinController _controller =
      widget.controller ?? BulletinController.instance;
  final _searchController = TextEditingController();
  String _query = '';
  String _queryLower = '';

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    await _controller.ensureStarted();
    if (mounted) await _refresh(automatic: true);
  }

  Future<void> _refresh({bool automatic = false}) async {
    final category = _controller.category;
    await Future.wait([
      _controller
          .refreshCurrentCategory(automatic: automatic)
          .then((_) => _preloadDetails(category)),
      if (_controller.subscription.enabled)
        _controller.refreshFeed(automatic: automatic),
    ]);
  }

  Future<void> _selectCategory(BulletinCategory category) async {
    await _controller.selectCategory(category);
    _preloadDetails(category);
  }

  void _preloadDetails(BulletinCategory category) {
    if (!mounted ||
        _controller.category != category ||
        _controller.isLoadingCategory ||
        _controller.categoryError != null) {
      return;
    }
    final route = ModalRoute.of(context);
    bool shouldContinue() {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      return mounted &&
          (route?.isCurrent ?? true) &&
          _controller.category == category &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    }

    if (!shouldContinue()) return;
    unawaited(
      BulletinDetailRepository.instance.preload(
        _controller.items,
        shouldContinue: shouldContinue,
      ),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openSubscriptionSettings() async {
    final current = _controller.subscription;
    var enabled = current.enabled;
    final selected = current.topics.toSet();
    final palette = AppPalette.of(context);
    await showAppModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: palette.pageBg,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              16 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.72,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '公告订阅',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: palette.titleText,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '选择感兴趣的主题，首页会显示最近匹配的公告。',
                    style: TextStyle(fontSize: 13, color: palette.hint),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: _cardDecoration(
                      palette,
                      AppRadii.of(context).settingsGroup,
                    ),
                    child: SwitchListTile.adaptive(
                      value: enabled,
                      activeTrackColor: palette.accent,
                      title: const Text(
                        '开启首页公告动态',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        enabled ? '展示所选主题最近发布的公告' : '目前不会显示订阅动态',
                        style: const TextStyle(fontSize: 12),
                      ),
                      onChanged: (value) =>
                          setSheetState(() => enabled = value),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '感兴趣的主题',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.titleText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final topic in BulletinTopic.values)
                            FilterChip(
                              label: Text(topic.label),
                              selected: selected.contains(topic),
                              showCheckmark: false,
                              selectedColor: palette.accent.withValues(
                                alpha: 0.12,
                              ),
                              side: BorderSide(
                                color: selected.contains(topic)
                                    ? palette.accent.withValues(alpha: 0.55)
                                    : palette.divider,
                              ),
                              labelStyle: TextStyle(
                                color: selected.contains(topic)
                                    ? palette.accent
                                    : palette.labelText,
                                fontSize: 12,
                              ),
                              onSelected: (value) => setSheetState(() {
                                if (value) {
                                  selected.add(topic);
                                } else {
                                  selected.remove(topic);
                                }
                              }),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: enabled && selected.isEmpty
                          ? null
                          : () async {
                              await _controller.configureSubscription(
                                enabled: enabled,
                                topics: selected,
                              );
                              if (sheetContext.mounted) {
                                Navigator.pop(sheetContext);
                              }
                            },
                      child: Text(
                        enabled && selected.isEmpty ? '至少选择一个主题' : '保存设置',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _onSearchChanged(String value) {
    final trimmed = value.trim();
    if (trimmed == _query && value.isEmpty == _query.isEmpty) return;
    setState(() {
      _query = trimmed;
      _queryLower = trimmed.toLowerCase();
    });
  }

  Widget _buildFooter(AppPalette palette, List<Bulletin> items) {
    if (_controller.isLoadingCategory && items.isNotEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_controller.hasMore && _query.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: OutlinedButton.icon(
          onPressed: _controller.loadMore,
          icon: const Icon(Icons.expand_more),
          label: const Text('加载更多公告'),
        ),
      );
    }
    if (items.isNotEmpty && !_controller.hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: Text(
            '已经看到当前分类的全部公告',
            style: TextStyle(fontSize: 12, color: palette.hint),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(
        title: const Text('信息公告'),
        actions: [
          IconButton(
            tooltip: '订阅设置',
            onPressed: _openSubscriptionSettings,
            icon: const Icon(Icons.notifications_active_outlined),
          ),
          IconButton(
            tooltip: '刷新公告',
            onPressed: _controller.isLoadingCategory ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final allItems = _controller.items;
          final items = _queryLower.isEmpty
              ? allItems
              : allItems
                    .where(
                      (item) =>
                          item.title.toLowerCase().contains(_queryLower) ||
                          item.publisher.toLowerCase().contains(_queryLower),
                    )
                    .toList();
          return RefreshIndicator(
            onRefresh: _refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _IntroCard(
                          enabled: _controller.subscription.enabled,
                          onManage: _openSubscriptionSettings,
                        ),
                        const SizedBox(height: 12),
                        _SearchBox(
                          controller: _searchController,
                          onChanged: _onSearchChanged,
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 38,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: BulletinCategory.all.length,
                            separatorBuilder: (context, index) =>
                                const SizedBox(width: 8),
                            itemBuilder: (context, index) {
                              final category = BulletinCategory.all[index];
                              final selected =
                                  category.path == _controller.category.path;
                              return ChoiceChip(
                                label: Text(category.name),
                                selected: selected,
                                showCheckmark: false,
                                selectedColor: palette.accent,
                                backgroundColor: palette.surface,
                                // 选中时底是实心强调色，白字在两套主题下都成立。
                                labelStyle: TextStyle(
                                  color: selected
                                      ? Colors.white
                                      : palette.labelText,
                                  fontSize: 12,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                                side: BorderSide(
                                  color: selected
                                      ? palette.accent
                                      : palette.divider,
                                ),
                                onSelected: (_) => _selectCategory(category),
                              );
                            },
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_controller.categoryError != null)
                          _ErrorCard(
                            message: _controller.categoryError!,
                            onRetry: () => _controller.loadCategory(
                              _controller.category,
                              forceRefresh: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (items.isEmpty && _controller.isLoadingCategory)
                  const SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(child: _LoadingCard()),
                  )
                else if (items.isEmpty && _query.isNotEmpty)
                  const SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: _EmptyCard(
                        icon: Icons.search_off,
                        title: '没有找到匹配公告',
                        subtitle: '试试更短的标题或发布单位关键词。',
                      ),
                    ),
                  )
                else if (items.isEmpty && _controller.categoryError == null)
                  const SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: _EmptyCard(
                        icon: Icons.campaign_outlined,
                        title: '暂时没有公告',
                        subtitle: '下拉刷新，稍后再来看看吧。',
                      ),
                    ),
                  )
                else if (items.isNotEmpty)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.builder(
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _BulletinTile(
                            bulletin: item,
                            onTap: () => Navigator.of(context).push(
                              AppPageRoute<void>(
                                builder: (_) =>
                                    BulletinDetailPage(bulletin: item),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _buildFooter(palette, items),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({required this.enabled, required this.onManage});

  final bool enabled;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    // 整张卡是实心蓝渐变，里面所有白色都是压在彩色块上的前景，
    // 深浅主题下都成立，整块不随主题变。
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF087DE1), Color(0xFF45B5ED)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.campaign_outlined, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '校园公告，一站阅读',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  enabled ? '订阅已开启 · 首页会整理感兴趣的新公告' : '浏览全部公告，也可按主题开启订阅',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '订阅设置',
            onPressed: onManage,
            icon: const Icon(Icons.tune, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: '搜索公告标题或发布单位',
        prefixIcon: Icon(Icons.search, color: palette.hint),
        suffixIcon: controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清空搜索',
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
                icon: const Icon(Icons.close),
              ),
        filled: true,
        fillColor: palette.surface,
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

class _BulletinTile extends StatelessWidget {
  const _BulletinTile({required this.bulletin, required this.onTap});

  final Bulletin bulletin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final topics = bulletin.topics.take(3).toList();
    final radius = BorderRadius.circular(AppRadii.of(context).card);
    return Material(
      color: palette.surface,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 14, 12, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      bulletin.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.titleText,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.45,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right, size: 20, color: palette.chevron),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (bulletin.officialCategory.isNotEmpty)
                    _Tag(bulletin.officialCategory, highlighted: false),
                  for (final topic in topics)
                    _Tag(topic.label, highlighted: true),
                  for (final action in bulletin.actions.take(1))
                    _Tag(action, highlighted: false),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    Icons.account_balance_outlined,
                    size: 13,
                    color: palette.hint,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      bulletin.publisher.isEmpty
                          ? '学校信息公告栏'
                          : bulletin.publisher,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: palette.hint, fontSize: 11),
                    ),
                  ),
                  Text(
                    bulletin.publishedAt,
                    style: TextStyle(color: palette.hint, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, {required this.highlighted});

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = highlighted ? palette.accent : palette.labelText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        // 高亮标签原来是写死的淡蓝，换成按强调色透明，深色下自然跟着压暗。
        color: highlighted
            ? palette.accent.withValues(alpha: 0.12)
            : palette.pageBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 10, height: 1.2),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: _cardDecoration(palette, AppRadii.of(context).card),
      child: Row(
        children: [
          Icon(Icons.wifi_off, color: palette.warning, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) => Container(
    height: 150,
    decoration: _cardDecoration(
      AppPalette.of(context),
      AppRadii.of(context).card,
    ),
    alignment: Alignment.center,
    child: const CircularProgressIndicator(strokeWidth: 2),
  );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
      decoration: _cardDecoration(palette, AppRadii.of(context).card),
      child: Column(
        children: [
          Icon(icon, size: 32, color: palette.hint),
          const SizedBox(height: 10),
          Text(
            title,
            style: TextStyle(
              color: palette.titleText,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(color: palette.hint, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// 页内各种占位卡的统一外观，底色随主题。
BoxDecoration _cardDecoration(AppPalette palette, double radius) =>
    BoxDecoration(
      color: palette.surface,
      borderRadius: BorderRadius.circular(radius),
    );
