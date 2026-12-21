import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';

/// 学习通作业：用通用 H5 承载页直接打开超星的学生作业列表。
///
/// 页面需要超星账号，与统一门户无关，所以不开 `requiresPortal`；
/// 用户首次在网页里登录后，登录态由 WebView 自行保存。
const chaoxingWorkManifest = AppManifest(
  id: 'chaoxing-work',
  label: '学习通作业',
  color: Color(0xFF2F54EB),
  icon: Icons.assignment_outlined,
  url: 'https://mooc1-api.chaoxing.com/work/stu-work',
  desktopListCss: _workGridCss,
  showAppBar: false,
  backNavigatesWebHistory: false,
);

// 只重排作业项，保留原节点上的搜索、分页、刷新和点击行为。
String _workGridCss(AppPalette p) {
  String css(Color color) =>
      '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2)}';
  return '''
    body:has(#refreshId #content ul.nav > li > .spanImg) {
      background: ${css(p.pageBg)} !important;
    }
    #refreshId #content ul.nav:has(> li > .spanImg) {
      display: grid !important;
      grid-template-columns: repeat(auto-fill, minmax(min(100%, 332px), 1fr));
      grid-auto-rows: 1fr;
      gap: 12px;
      box-sizing: border-box;
      max-width: 1440px;
      padding: 16px;
      margin: 0 auto;
      background: transparent;
      font: 14px/1.5 "Segoe UI", "Microsoft YaHei UI", sans-serif;
    }
    #refreshId #content ul.nav > li:has(> .spanImg) {
      display: flex;
      align-items: flex-start;
      gap: 12px;
      box-sizing: border-box;
      min-width: 0;
      width: auto;
      min-height: 144px;
      height: auto;
      padding: 18px 16px;
      margin: 0;
      border: 1px solid ${css(p.divider)};
      border-radius: 14px;
      background: ${css(p.surface)};
      cursor: pointer;
    }
    #refreshId #content ul.nav > li:has(> .spanImg):is(:hover, :focus-within) {
      border-color: ${css(p.accent)};
      background: ${css(Color.alphaBlend(p.accent.withValues(alpha: .07), p.surface))};
    }
    #refreshId #content ul.nav > li > .spanImg,
    #refreshId #content ul.nav > li > .spanImg img {
      position: static;
      flex: none;
      width: 40px;
      height: 40px;
      margin: 0;
      transform: none;
    }
    #refreshId #content ul.nav > li > .spanImg ~ div {
      flex: 1;
      min-width: 0;
      width: auto;
      height: auto;
      margin: 0;
      padding: 0;
    }
    #refreshId #content ul.nav > li > .spanImg ~ div > p {
      display: -webkit-box;
      -webkit-box-orient: vertical;
      -webkit-line-clamp: 2;
      overflow: hidden;
      white-space: normal;
      overflow-wrap: anywhere;
      height: auto;
      margin: 0 0 12px;
      font-size: 16px;
      font-weight: 600;
      line-height: 24px;
      color: ${css(p.titleText)};
    }
    #refreshId #content ul.nav > li > .spanImg ~ div > span {
      float: none;
      width: auto;
      max-width: 100%;
      height: auto;
      margin: 0;
      font-size: 13px;
      line-height: 21px;
      color: ${css(p.labelText)};
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }
    #refreshId #content ul.nav > li > .spanImg ~ div > span:first-of-type {
      padding: 2px 7px;
      margin-right: 8px;
      border-radius: 6px;
      background: ${css(Color.alphaBlend(p.hint.withValues(alpha: .16), p.surface))};
    }
  ''';
}
