import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/config/campus_config.dart';

/// 体测成绩：用通用 H5 承载页打开学校的体测成绩查询系统。
///
/// 该系统只在校园网内可用，所以经内置校园 VPN 访问；账号体系独立于统一门户，
/// 不开 `requiresPortal`。系统只能查本学期成绩，进入前先提示查询范围、
/// 初始密码和往年成绩的去处。
///
/// 主机名来自运行时解码的 [CampusHosts]，所以本常量是 `final` 而不是 `const`。
final physicalTestManifest = AppManifest(
  windowsTile: (
    order: 100,
    icon: Icons.monitor_heart_outlined,
    color: const Color(0xfff07199),
  ),
  id: 'physical-test',
  label: '体测成绩',
  color: const Color(0xFF13A8A8),
  icon: Icons.fitness_center,
  url: 'http://${CampusHosts.physicalTest}',
  useCampusVpn: true,
  entryNotice: const EntryNotice(
    title: '体测成绩查询说明',
    message:
        '这里只能查询本学期的体测成绩，初始密码为身份证号后六位。\n\n'
        '往年的体测成绩请移步「学习 → 成绩查询」，但只能查询总成绩，无法查询往年体测的各分项具体分数。',
  ),
);
