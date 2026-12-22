part of '../innovation_credit_page.dart';

/// Windows 双创学分详情页：状态头（总分 / 成绩评定 / 项数）→ 全部已认定项目列表。
class WindowsInnovationCreditPage extends _InnovationCreditPageInput {
  const WindowsInnovationCreditPage({super.key, super.controller});

  @override
  State<WindowsInnovationCreditPage> createState() =>
      _WindowsInnovationCreditPageViewState();
}

class _WindowsInnovationCreditPageViewState
    extends _InnovationCreditPageState<WindowsInnovationCreditPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('双创学分')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final c = _controller;
          final credit = c.credit;
          return WindowsDetail.split(
            context,
            available: credit != null,
            sidebar: _StatusHeader(controller: c),
            body: CustomScrollView(
              slivers: [
                if (credit == null || !WindowsDetail.enabled(context))
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      12,
                      16,
                      credit == null ? 24 : 12,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: _StatusHeader(controller: c),
                    ),
                  ),
                if (credit != null)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      WindowsDetail.enabled(context) ? 12 : 0,
                      16,
                      24 + MediaQuery.paddingOf(context).bottom,
                    ),
                    sliver: _ItemList(items: credit.items),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
