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
        <String>['Noto Serif CJK SC Subset (MtrSerif)'],
        'Copyright © 2017-2023 Adobe (http://www.adobe.com/).\n'
        'Derived from Noto Serif CJK SC (Google LLC & Adobe), subsetted via '
        'fontTools for campus bus MTR-style Chinese signage in '
        'assets/fonts/MtrSerifSubset-Bold.ttf (family: MtrSerif).\n'
        '\n'
        'This Font Software is licensed under the SIL Open Font License, Version 1.1.\n'
        'This license is copied below, and is also available with a FAQ at:\n'
        'https://openfontlicense.org\n'
        '\n'
        '-----------------------------------------------------------\n'
        'SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007\n'
        '-----------------------------------------------------------\n'
        '\n'
        'PREAMBLE\n'
        'The goals of the Open Font License (OFL) are to stimulate worldwide\n'
        'development of collaborative font projects, to support the font creation\n'
        'efforts of academic and linguistic communities, and to provide a free and\n'
        'open framework in which fonts may be shared and improved in partnership\n'
        'with others.\n'
        '\n'
        'The OFL allows the licensed fonts to be used, studied, modified and\n'
        'redistributed freely as long as they are not sold by themselves. The\n'
        'fonts, including any derivative works, can be bundled, embedded, \n'
        'redistributed and/or sold with any software provided that any reserved\n'
        'names are not used by derivative works. The fonts and derivatives,\n'
        'however, cannot be released under any other type of license. The\n'
        'requirement for fonts to remain under this license does not apply\n'
        'to any document created using the fonts or their derivatives.\n'
        '\n'
        'DEFINITIONS\n'
        '"Font Software" refers to the set of files released by the Copyright\n'
        'Holder(s) under this license and clearly marked as such. This may\n'
        'include source files, build scripts and documentation.\n'
        '\n'
        '"Reserved Font Name" refers to any names specified as such after the\n'
        'copyright statement(s).\n'
        '\n'
        '"Original Version" refers to the collection of Font Software components as\n'
        'distributed by the Copyright Holder(s).\n'
        '\n'
        '"Modified Version" refers to any derivative made by adding to, deleting,\n'
        'or substituting -- in part or in whole -- any of the components of the\n'
        'Original Version, by changing formats or by porting the Font Software to a\n'
        'new environment.\n'
        '\n'
        '"Author" refers to any designer, engineer, programmer, technical\n'
        'writer or other person who contributed to the Font Software.\n'
        '\n'
        'PERMISSION & CONDITIONS\n'
        'Permission is hereby granted, free of charge, to any person obtaining\n'
        'a copy of the Font Software, to use, study, copy, merge, embed, modify,\n'
        'redistribute, and sell modified and unmodified copies of the Font\n'
        'Software, subject to the following conditions:\n'
        '\n'
        '1) Neither the Font Software nor any of its individual components,\n'
        'in Original or Modified Versions, may be sold by itself.\n'
        '\n'
        '2) Original or Modified Versions of the Font Software may be bundled,\n'
        'redistributed and/or sold with any software, provided that each copy\n'
        'contains the above copyright notice and this license. These can be\n'
        'included either as stand-alone text files, human-readable headers or\n'
        'in the appropriate machine-readable metadata fields within text or\n'
        'binary files as long as those fields can be easily viewed by the user.\n'
        '\n'
        '3) No Modified Version of the Font Software may use the Reserved Font\n'
        'Name(s) unless explicit written permission is granted by the corresponding\n'
        'Copyright Holder. This restriction only applies to the primary font name as\n'
        'presented to the users.\n'
        '\n'
        '4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font\n'
        'Software shall not be used to endorse or promote products derived from\n'
        'the Font Software, except to acknowledge the authorship of the Font\n'
        'Software or with the explicit written permission of the Copyright Holder(s).\n'
        '\n'
        '5) The Font Software, modified or unmodified, in part or in whole,\n'
        'must be distributed entirely under this license, and must not be\n'
        'distributed under any other license. The requirement for fonts to\n'
        'remain under this license does not apply to any document created using\n'
        'the Font Software.\n'
        '\n'
        'TERMINATION\n'
        'This license becomes null and void if any of the above conditions are\n'
        'not met.\n'
        '\n'
        'DISCLAIMER\n'
        'THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,\n'
        'EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF\n'
        'MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT\n'
        'OF COPYRIGHT, PATENT, TRADE MARK, OR OTHER RIGHT. IN NO EVENT SHALL THE\n'
        'COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,\n'
        'INCLUDING ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR\n'
        'CONSEQUENTIAL DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR\n'
        'OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE\n'
        'USE OR OTHER DEALINGS IN THE SOFTWARE.',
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
