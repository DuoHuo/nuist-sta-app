part of '../bulletin_page.dart';

/// Windows 学校公告浏览与订阅管理页。
class WindowsBulletinPage extends _BulletinPageInput {
  const WindowsBulletinPage({super.key, super.controller});

  @override
  State<WindowsBulletinPage> createState() => _WindowsBulletinPageViewState();
}

class _WindowsBulletinPageViewState
    extends _BulletinPageState<WindowsBulletinPage> {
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
          return WindowsDetail.split(
            context,
            available: true,
            sidebar: _IntroCard(
              enabled: _controller.subscription.enabled,
              onManage: _openSubscriptionSettings,
            ),
            body: RefreshIndicator(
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
                          if (!WindowsDetail.enabled(context)) ...[
                            _IntroCard(
                              enabled: _controller.subscription.enabled,
                              onManage: _openSubscriptionSettings,
                            ),
                            const SizedBox(height: 12),
                          ],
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
                                      WindowsBulletinDetailPage(bulletin: item),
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
            ),
          );
        },
      ),
    );
  }
}
