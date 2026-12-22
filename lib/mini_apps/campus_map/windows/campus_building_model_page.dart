part of '../campus_building_model_page.dart';

/// Windows 楼宇模型页。
class WindowsCampusBuildingModelPage extends _CampusBuildingModelPageInput {
  const WindowsCampusBuildingModelPage({
    super.key,
    required super.source,
    required super.buildingId,
    required super.buildingName,
    required super.model,
    super.initialLevelIndex,
  });

  @override
  State<WindowsCampusBuildingModelPage> createState() =>
      _WindowsCampusBuildingModelPageViewState();
}

class _WindowsCampusBuildingModelPageViewState
    extends _CampusBuildingModelPageState<WindowsCampusBuildingModelPage> {
  @override
  Widget build(BuildContext context) {
    final uri = widget.source.buildingModelViewerUri(
      widget.buildingId,
      levelIndex: _levelIndex,
    );
    final proxy = widget.source is CampusMapResourceProxySource
        ? widget.source as CampusMapResourceProxySource
        : null;
    return Scaffold(
      extendBodyBehindAppBar: false,
      backgroundColor: colors.surface,
      appBar: AppBar(
        title: Text('${widget.buildingName} · 三维模型'),
        actions: [
          IconButton(
            tooltip: '重新加载模型',
            onPressed: () => setState(() => _attempt++),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: AppSelectField<int>(
                key: const Key('building_model_scope'),
                label: '查看范围',
                showLabel: true,
                value:
                    _levelIndex ?? _CampusBuildingModelPageState._wholeBuilding,
                options: [
                  const AppSelectOption(
                    value: _CampusBuildingModelPageState._wholeBuilding,
                    label: '完整模型',
                  ),
                  for (final floor in widget.model.floors)
                    AppSelectOption(
                      value: floor.levelIndex,
                      label: floor.displayName,
                    ),
                ],
                onChanged: (value) => setState(() {
                  _levelIndex =
                      value == _CampusBuildingModelPageState._wholeBuilding
                      ? null
                      : value;
                }),
              ),
            ),
            Expanded(
              child: _ModelWebView(
                key: ValueKey('$uri#$_attempt'),
                uri: uri,
                resolveLoadUri: proxy == null
                    ? null
                    : (canonical) async {
                        final origin = await proxy.ensureResourceProxy();
                        return proxy.rewriteResourceUri(
                          canonical,
                          proxyOrigin: origin,
                        );
                      },
                onRetry: () => setState(() => _attempt++),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
