import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/auth/portal_exceptions.dart';
import '../../core/auth/portal_identity.dart';
import '../../core/auth/portal_session.dart';
import '../../core/auth/student_id_mask.dart';
import '../../core/colors.dart';
import '../../core/layout/centered_content.dart';
import '../../core/layout/windows_detail.dart';
import '../../core/navigation/app_navigation.dart';
import '../profile/profile_list_tile.dart';
import '../profile/user_card.dart';

/// 「我的」页。
class WindowsProfilePage extends StatefulWidget {
  const WindowsProfilePage({super.key, required this.registry});
  final AppRegistry registry;

  @override
  State<WindowsProfilePage> createState() => _WindowsProfilePageState();
}

class _WindowsProfilePageState extends State<WindowsProfilePage> {
  static const _settingsTile = ProfileTile(
    icon: Icons.settings_outlined,
    label: '设置',
  );
  static const _aboutTile = ProfileTile(icon: Icons.info_outline, label: '关于');

  // null = 还没读到安全存储的结果。
  bool? _portalBound;
  // 只存脱敏后的学号，原文不留在状态里，也绝不打印。
  String? _maskedStudentId;

  @override
  void initState() {
    super.initState();
    _loadPortalBound();
  }

  Future<void> _loadPortalBound() async {
    final identity = await PortalIdentity.read();
    final id = identity.studentId;
    if (mounted) {
      setState(() {
        _portalBound = identity.bound;
        _maskedStudentId = id == null ? null : maskStudentId(id);
      });
    }
  }

  Future<void> _openPortalBind() async {
    await AppNavigation.push(context, '/portal-bind');
    _loadPortalBound();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    return Scaffold(
      body: WindowsDetail.split(
        context,
        available: _portalBound == true,
        sidebar: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final app in widget.registry.studyApps)
              if (app.studyCard!.group == StudyCardGroup.header) ...[
                Builder(
                  builder:
                      app.studyCard!.windowsBuilder ?? app.studyCard!.builder,
                ),
                const SizedBox(height: 14),
              ],
            Material(
              color: palette.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: palette.divider),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final app in widget.registry.studyApps)
                    if (app.studyCard!.group == StudyCardGroup.academicSummary)
                      Builder(
                        builder:
                            app.studyCard!.windowsBuilder ??
                            app.studyCard!.builder,
                      ),
                ],
              ),
            ),
          ],
        ),
        body: CenteredListScope(
          builder: (context, side) => ListView(
            padding: EdgeInsets.fromLTRB(
              side,
              24,
              side,
              16 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              ...[
                Text(
                  '我的',
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: palette.titleText,
                  ),
                ),
                const SizedBox(height: 14),
              ],
              // 凭据被门户拒绝过的话，表头要能看出来，否则用户只会觉得
              // 「明明绑了，功能却用不了」。
              ValueListenableBuilder<PortalCredentialError?>(
                valueListenable: PortalSession.instance.credentialError,
                builder: (context, credentialError, _) => PortalStatusCard(
                  bound: _portalBound,
                  maskedStudentId: _maskedStudentId,
                  revoked: credentialError != null,
                  onTap: _openPortalBind,
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: palette.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ProfileListTile(
                      tile: _settingsTile,
                      showDivider: true,
                      onTap: () => AppNavigation.push(context, '/settings'),
                    ),
                    ProfileListTile(
                      tile: _aboutTile,
                      showDivider: false,
                      onTap: () => AppNavigation.push(context, '/about'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
