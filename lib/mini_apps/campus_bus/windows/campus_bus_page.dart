part of '../campus_bus_page.dart';

/// Windows 小公交页面，宽窗并排展示标题和线路筛选，竖版线路图居中。
class WindowsCampusBusPage extends _BusInput {
  const WindowsCampusBusPage({
    super.key,
    super.source,
    super.tracker,
    super.clock,
  });

  @override
  State<WindowsCampusBusPage> createState() => _WindowsBusState();
}

class _WindowsBusState extends _BusState<WindowsCampusBusPage> {
  @override
  Widget _layout(Widget header, Widget filters, List<Widget> content) {
    final vertical = _orientation == CampusBusTopologyOrientation.vertical;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >= 840 &&
                MediaQuery.textScalerOf(context).scale(14) <= 18;
            return ListView(
              padding: EdgeInsets.all(wide ? 24 : 12),
              children: [
                if (wide)
                  Row(
                    children: [
                      Expanded(child: header),
                      const SizedBox(width: 32),
                      Expanded(child: filters),
                    ],
                  )
                else ...[
                  header,
                  const SizedBox(height: 8),
                  filters,
                ],
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: vertical ? 520 : 1120,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: content,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
