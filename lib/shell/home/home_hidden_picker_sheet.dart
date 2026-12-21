import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/home/home_card_layout_store.dart';
import '../../core/ui/app_bottom_sheet.dart';
import 'app_grid_item.dart';

/// 从隐藏内容选择弹窗返回的动作。
sealed class HomeHiddenPickResult {
  const HomeHiddenPickResult();
}

/// 选择恢复校园天气卡片。
final class PickHiddenWeather extends HomeHiddenPickResult {
  const PickHiddenWeather();
}

/// 选择恢复一张隐藏卡片。
final class PickHiddenCard extends HomeHiddenPickResult {
  const PickHiddenCard(this.cardId);

  final String cardId;
}

/// 选择恢复一个隐藏小程序。
final class PickHiddenGridApp extends HomeHiddenPickResult {
  const PickHiddenGridApp(this.appId);

  final String appId;
}

/// 弹出隐藏内容选择底栏，走全局 `showAppModalBottomSheet` 与根导航器。
///
/// 当 [compactCardOnly] 为 `true` 时（点击卡片旁空位加号），仅列出可放到该位置的卡片；
/// 否则同时列出可添加的卡片（含校园天气）与小程序。
Future<HomeHiddenPickResult?> showHomeHiddenPickerSheet(
  BuildContext context, {
  required HomeCardLayout layout,
  required Map<String, AppManifest> cardRegistry,
  required Map<String, AppManifest> gridRegistry,
  required bool compactCardOnly,
}) {
  final showWeather = !compactCardOnly && layout.weatherHidden;
  final hiddenCards = <AppManifest>[
    for (final entry in layout.hiddenCards)
      if (cardRegistry[entry.id] case final app?)
        if (!compactCardOnly ||
            app.effectiveHomeCard!.supportedSizes.contains(
              HomeCardSize.compact,
            ))
          app,
  ];
  final hiddenGridApps = compactCardOnly
      ? const <AppManifest>[]
      : <AppManifest>[for (final id in layout.hiddenGridIds) ?gridRegistry[id]];

  return showAppModalBottomSheet<HomeHiddenPickResult>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) => _HomeHiddenPickerSheetBody(
      showWeather: showWeather,
      hiddenCards: hiddenCards,
      hiddenGridApps: hiddenGridApps,
      compactCardOnly: compactCardOnly,
    ),
  );
}

class _HomeHiddenPickerSheetBody extends StatelessWidget {
  const _HomeHiddenPickerSheetBody({
    required this.showWeather,
    required this.hiddenCards,
    required this.hiddenGridApps,
    required this.compactCardOnly,
  });

  final bool showWeather;
  final List<AppManifest> hiddenCards;
  final List<AppManifest> hiddenGridApps;
  final bool compactCardOnly;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final hasAnyCard = showWeather || hiddenCards.isNotEmpty;
    final isEmpty = !hasAnyCard && hiddenGridApps.isEmpty;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.65;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                compactCardOnly ? '添加到这里' : '添加卡片与小程序',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
              const SizedBox(height: 10),
              if (isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    compactCardOnly ? '没有可添加到此位置的卡片' : '全部卡片和小程序都已在首页显示',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: palette.hint),
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasAnyCard) ...[
                          _SectionLabel(
                            title: compactCardOnly ? '可添加的卡片' : '首页卡片',
                          ),
                          const SizedBox(height: 6),
                          if (showWeather)
                            _HiddenWeatherTile(
                              key: const Key('home_picker_weather'),
                              onTap: () =>
                                  Navigator.of(context)
                                      .pop(const PickHiddenWeather()),
                            ),
                          for (final app in hiddenCards)
                            _HiddenRowTile(
                              key: Key('home_picker_card_${app.id}'),
                              app: app,
                              title: app.label,
                              onTap: () =>
                                  Navigator.of(context)
                                      .pop(PickHiddenCard(app.id)),
                            ),
                        ],
                        if (hasAnyCard && hiddenGridApps.isNotEmpty)
                          const SizedBox(height: 14),
                        if (hiddenGridApps.isNotEmpty) ...[
                          const _SectionLabel(title: '小程序'),
                          const SizedBox(height: 6),
                          for (final app in hiddenGridApps)
                            _HiddenRowTile(
                              key: Key('home_picker_grid_${app.id}'),
                              app: app,
                              title: app.label,
                              onTap: () =>
                                  Navigator.of(context)
                                      .pop(PickHiddenGridApp(app.id)),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Text(
      title,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: palette.hint,
      ),
    );
  }
}

class _HiddenWeatherTile extends StatelessWidget {
  const _HiddenWeatherTile({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: palette.pageBg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.wb_sunny_rounded,
                    size: 19,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '校园天气',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: palette.titleText,
                    ),
                  ),
                ),
                Icon(Icons.add_circle_outline_rounded, color: palette.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HiddenRowTile extends StatelessWidget {
  const _HiddenRowTile({
    super.key,
    required this.app,
    required this.title,
    required this.onTap,
  });

  final AppManifest app;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: palette.pageBg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                AppGridIconBox(app: app, size: 36, radius: 10, iconSize: 18),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: palette.titleText,
                    ),
                  ),
                ),
                Icon(Icons.add_circle_outline_rounded, color: palette.accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
