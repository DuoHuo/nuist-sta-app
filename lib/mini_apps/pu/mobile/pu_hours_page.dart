part of '../pu_hours_page.dart';

/// PU 已获活动与实践学时明细。
class PuHoursPage extends _PuHoursPageInput {
  const PuHoursPage({super.key, required super.session, super.api});

  @override
  State<PuHoursPage> createState() => _PuHoursPageViewState();
}

class _PuHoursPageViewState extends _PuHoursPageState<PuHoursPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final records = _records;
    final summaryOnly = _summaryOnly;
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('PU 学时明细')),
      body: records != null
          ? _details(records)
          : summaryOnly != null
          ? _summaryWithLoading(summaryOnly)
          : _loadingOrError(),
    );
  }
}
