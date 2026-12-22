part of '../innovation_credit_page.dart';

/// 双创学分详情页：状态头（总分 / 成绩评定 / 项数）→ 全部已认定项目列表。
class InnovationCreditPage extends _InnovationCreditPageInput {
  const InnovationCreditPage({super.key, super.controller});

  @override
  State<InnovationCreditPage> createState() => _InnovationCreditPageViewState();
}

class _InnovationCreditPageViewState
    extends _InnovationCreditPageState<InnovationCreditPage> {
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
          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  credit == null ? 24 : 12,
                ),
                sliver: SliverToBoxAdapter(child: _StatusHeader(controller: c)),
              ),
              if (credit != null)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    24 + MediaQuery.paddingOf(context).bottom,
                  ),
                  sliver: _ItemList(items: credit.items),
                ),
            ],
          );
        },
      ),
    );
  }
}
