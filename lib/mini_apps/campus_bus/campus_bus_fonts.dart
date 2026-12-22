import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 港铁（MTR）样式开源英文字体族名（Vegur，Public Domain）。
const String kMtrSansFamily = 'MtrSans';

/// 港铁（MTR）样式开源中文宋体字族名（Noto Serif SC ExtraBold 800 子集，SIL OFL-1.1）。
const String kMtrSerifFamily = 'MtrSerif';

/// 小公交港铁样式排版工具与开源字体许可登记。
///
/// 参考 railmapgen/rmg 的港铁视觉规范：中文站名采用宋体（带系统 `serif` 回退，
/// 防止子集外字符缺失），英文站名与等宽数字采用人文无衬线字体 Vegur。
abstract final class CampusBusFonts {
  static bool _licensesRegistered = false;

  /// 幂等登记内置开源字体许可，供应用「关于 → 开源许可」自动收录展示。
  static void ensureLicensesRegistered() {
    if (_licensesRegistered) return;
    _licensesRegistered = true;
    LicenseRegistry.addLicense(() async* {
      yield const LicenseEntryWithLineBreaks(
        <String>['Vegur (MtrSans)'],
        'Vegur font family (version 0.701) by Sora Sagano (dotcolon.net).\n'
        'Released into the Public Domain (CC0 / Public Domain dedication).\n'
        'Bundled in assets/fonts/Vegur-Regular.otf and Vegur-Bold.otf for '
        'MTR-inspired English station labels and numeric signage.',
      );
      yield const LicenseEntryWithLineBreaks(
        <String>['Noto Serif SC Subset (MtrSerif)'],
        'Noto Serif CJK SC (ExtraBold 800 subset) — Copyright Google LLC & Adobe.\n'
        'Licensed under the SIL Open Font License, Version 1.1 (OFL-1.1).\n'
        'Subsetted via fontTools for campus shuttle MTR-style Chinese signage '
        'in assets/fonts/MtrSerifSubset-Bold.ttf.',
      );
    });
  }

  /// 拓扑图与站牌中文宋体样式（默认 800 加粗，贴合港铁标识字重）。
  static TextStyle zhStation({
    required Color color,
    double fontSize = 13.5,
    FontWeight fontWeight = FontWeight.w800,
    double height = 1.18,
  }) => TextStyle(
    fontFamily: kMtrSerifFamily,
    fontFamilyFallback: const ['serif'],
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    height: height,
  );

  /// 站牌与弹层中文大标题宋体样式。
  static TextStyle zhHeading({
    required Color color,
    double fontSize = 18,
    FontWeight fontWeight = FontWeight.w800,
    double height = 1.2,
  }) => TextStyle(
    fontFamily: kMtrSerifFamily,
    fontFamilyFallback: const ['serif'],
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    height: height,
  );

  /// 拓扑图与站牌英文人文无衬线样式（仿 Myriad Pro / Vegur）。
  static TextStyle enStation({
    required Color color,
    double fontSize = 9.5,
    FontWeight fontWeight = FontWeight.w600,
    double height = 1.15,
    double letterSpacing = 0.15,
  }) => TextStyle(
    fontFamily: kMtrSansFamily,
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    height: height,
    letterSpacing: letterSpacing,
  );

  /// 等宽数字样式，适合车速、到站倒计时与车辆编号。
  static TextStyle numeric({
    required Color color,
    double fontSize = 20,
    FontWeight fontWeight = FontWeight.w700,
    double height = 1.1,
  }) => TextStyle(
    fontFamily: kMtrSansFamily,
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    height: height,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// 紧凑徽章与车号标签样式。
  static TextStyle badge({
    required Color color,
    double fontSize = 11,
    FontWeight fontWeight = FontWeight.w700,
    double height = 1.1,
  }) => TextStyle(
    fontFamily: kMtrSansFamily,
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    height: height,
    letterSpacing: 0.2,
  );
}
