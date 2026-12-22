part of '../labor_score_page.dart';

/// 劳动积分详情页：状态头（官方核算总分 / 确认 / 归档）→ 积分构成 →
/// 各分项页面的实时统计（与核算结果对照）。
class LaborScorePage extends _LaborScorePageInput {
  const LaborScorePage({super.key});

  @override
  State<LaborScorePage> createState() => _LaborScorePageViewState();
}

class _LaborScorePageViewState extends _LaborScorePageState<LaborScorePage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('劳动积分')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final c = _controller;
          final score = c.score;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _StatusHeader(controller: c),
              if (score != null) ...[
                const SizedBox(height: 12),
                _Breakdown(result: score.official),
                const SizedBox(height: 12),
                _LiveStats(score: score),
              ],
            ],
          );
        },
      ),
    );
  }
}
