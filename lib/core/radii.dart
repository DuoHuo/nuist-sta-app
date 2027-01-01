import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 根据平台、开关和屏幕四角计算卡片与设置分组的圆角。
abstract final class AppCardRadius {
  /// 普通卡片的默认圆角。
  static const double defaultCard = 12.0;

  /// 设置分组的默认圆角。
  static const double defaultSettingsGroup = 16.0;

  /// 自适应圆角的上限。
  static const double maxAdaptiveCard = 24.0;

  /// 取屏幕各角有效横向半径的中位数并限制范围，无有效值时返回空。
  static double? resolveAdaptiveRadius(BorderRadius? displayCorners) {
    if (displayCorners == null) return null;
    final corners = [
      displayCorners.topLeft.x,
      displayCorners.topRight.x,
      displayCorners.bottomRight.x,
      displayCorners.bottomLeft.x,
    ].where((radius) => radius.isFinite && radius > 0).toList()..sort();
    if (corners.isEmpty) return null;

    final lower = corners[(corners.length - 1) ~/ 2];
    final upper = corners[corners.length ~/ 2];
    final median = lower + (upper - lower) / 2;
    return median.clamp(defaultCard, maxAdaptiveCard).toDouble();
  }

  /// 仅在平台支持、开关开启且屏幕圆角有效时统一两类圆角。
  static AppRadii resolve({
    required bool supported,
    required bool enabled,
    required BorderRadius? displayCorners,
  }) {
    if (!supported || !enabled) return AppRadii.defaults;
    final adaptive = resolveAdaptiveRadius(displayCorners);
    if (adaptive == null) return AppRadii.defaults;
    return AppRadii(card: adaptive, settingsGroup: adaptive);
  }
}

/// 主题中的普通卡片与设置分组圆角，单位为逻辑像素。
@immutable
class AppRadii extends ThemeExtension<AppRadii> {
  /// 指定当前主题的两类圆角。
  const AppRadii({required this.card, required this.settingsGroup});

  /// 普通卡片圆角。
  final double card;

  /// 设置分组圆角。
  final double settingsGroup;

  /// 普通卡片的默认圆角。
  static const double cardDefault = AppCardRadius.defaultCard;

  /// 设置分组的默认圆角。
  static const double settingsGroupDefault = AppCardRadius.defaultSettingsGroup;

  /// 公告与更新弹窗的固定圆角。
  static const double dialog = 24.0;

  /// 全局底部提示条的固定圆角。
  static const double snackBar = 16.0;

  /// 屏幕圆角自适应未生效时使用的主题圆角。
  static const AppRadii defaults = AppRadii(
    card: cardDefault,
    settingsGroup: settingsGroupDefault,
  );

  /// 获取当前主题圆角，未挂载扩展时使用默认值。
  static AppRadii of(BuildContext context) =>
      Theme.of(context).extension<AppRadii>() ?? defaults;

  /// 仅替换指定的圆角。
  @override
  AppRadii copyWith({double? card, double? settingsGroup}) => AppRadii(
    card: card ?? this.card,
    settingsGroup: settingsGroup ?? this.settingsGroup,
  );

  /// 在两个主题之间分别插值卡片与设置分组圆角。
  @override
  AppRadii lerp(AppRadii? other, double progress) {
    if (other == null) return this;
    return AppRadii(
      card: ui.lerpDouble(card, other.card, progress)!,
      settingsGroup: ui.lerpDouble(
        settingsGroup,
        other.settingsGroup,
        progress,
      )!,
    );
  }

  /// 按两类圆角的值判断相等。
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppRadii &&
          card == other.card &&
          settingsGroup == other.settingsGroup;

  /// 由两类圆角共同生成哈希值。
  @override
  int get hashCode => Object.hash(card, settingsGroup);

  /// 输出两类圆角，便于调试主题。
  @override
  String toString() => 'AppRadii(card: $card, settingsGroup: $settingsGroup)';
}
