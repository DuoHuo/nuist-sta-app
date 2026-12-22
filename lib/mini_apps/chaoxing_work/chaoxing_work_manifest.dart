import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';

/// 学习通作业：用通用 H5 承载页直接打开超星的学生作业列表。
///
/// 页面需要超星账号，与统一门户无关，所以不开 `requiresPortal`；
/// 用户首次在网页里登录后，登录态由 WebView 自行保存。
/// 网页按原样呈现，不注入任何样式或脚本。
const chaoxingWorkManifest = AppManifest(
  windowsTile: (
    order: 90,
    icon: Icons.article_outlined,
    color: Color(0xff259dff),
  ),
  id: 'chaoxing-work',
  label: '学习通作业',
  color: Color(0xFF2F54EB),
  icon: Icons.assignment_outlined,
  url: 'https://mooc1-api.chaoxing.com/work/stu-work',
  desktopUrl: 'https://mooc1-api.chaoxing.com/mooc-ans/mooc2/work/all-task',
  showAppBar: false,
  backNavigatesWebHistory: false,
);
