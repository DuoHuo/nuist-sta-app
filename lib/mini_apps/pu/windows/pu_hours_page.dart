part of '../pu_hours_page.dart';

/// Windows PU 已获活动与实践学时明细。
class WindowsPuHoursPage extends _PuHoursPageInput {
  const WindowsPuHoursPage({super.key, required super.session, super.api});

  @override
  State<WindowsPuHoursPage> createState() => _WindowsPuHoursPageViewState();
}

class _WindowsPuHoursPageViewState
    extends _PuHoursPageState<WindowsPuHoursPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final records = _records;
    final summaryOnly = _summaryOnly;
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('PU 学时明细')),
        body: records != null
            ? _details(records)
            : summaryOnly != null
            ? _summaryWithLoading(summaryOnly)
            : _loadingOrError(),
      ),
    );
  }
}
