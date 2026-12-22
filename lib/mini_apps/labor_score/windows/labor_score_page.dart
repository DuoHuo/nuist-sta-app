part of '../labor_score_page.dart';

/// Windows 劳动积分详情页：状态头（官方核算总分 / 确认 / 归档）→ 积分构成 →
class WindowsLaborScorePage extends _LaborScorePageInput {
  const WindowsLaborScorePage({super.key});

  @override
  State<WindowsLaborScorePage> createState() =>
      _WindowsLaborScorePageViewState();
}

class _WindowsLaborScorePageViewState
    extends _LaborScorePageState<WindowsLaborScorePage> {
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
          return WindowsDetail.split(
            context,
            available: score != null,
            sidebar: _StatusHeader(controller: c),
            body: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                if (score == null || !WindowsDetail.enabled(context))
                  _StatusHeader(controller: c),
                if (score != null) ...[
                  const SizedBox(height: 12),
                  _Breakdown(result: score.official),
                  const SizedBox(height: 12),
                  _LiveStats(score: score),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
