import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/colors.dart';
import '../../core/logging/app_log.dart';
import '../../core/navigation/app_page.dart';
import '../../core/network/campus_web_vpn.dart';
import '../../core/platform_capabilities.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/ui/notice_banner.dart';
import '../../core/windows_webview.dart';
import 'pu_controller.dart';
import 'pu_models.dart';
import 'pu_theme.dart';
import 'pu_web_client.dart';

/// 用户在 PU 官方网页完成验证后，自动返回当前账号。
class PuLoginPage extends StatefulWidget {
  const PuLoginPage({super.key});

  @override
  State<PuLoginPage> createState() => _PuLoginPageState();
}

class _PuLoginPageState extends State<PuLoginPage> {
  static final _log = AppLog.logger('pu.login');
  static const origin = 'https://class.pocketuni.net';
  static const _nuistSchoolId = '223825283317760';
  // PU 网页登录使用 PC 站，保持与已验证的桌面浏览器入口一致。
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36';

  late final WebViewController web;
  late final CampusWebVpnLease _vpn;
  bool checking = false;
  bool _loadFailed = false;
  bool _sawPuDocument = false;
  String message = '';
  bool isError = false;

  static bool _isAllowedPuUri(Uri uri, Uri? _) =>
      uri.scheme == 'https' &&
      uri.host == 'class.pocketuni.net' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty;

  @override
  void initState() {
    super.initState();
    web = WebViewController();
    // PU 是公网站点，必须登记为直连以清除下层页面可能留下的校园 VPN 代理。
    _vpn = WindowsWebViewPlatform.bindCampus(
      web.platform,
      useCampusVpn: false,
      policy: const WindowsWebViewPolicy(
        profile: 'pu',
        disableDevToolsRuntime: true,
        allowedNavigation: _isAllowedPuUri,
      ),
    );
    _open();
  }

  @override
  void dispose() {
    unawaited(_vpn.release());
    super.dispose();
  }

  Future<void> _open() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    _sawPuDocument = false;
    try {
      await _vpn.prepare();
      if (!mounted) return;
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setUserAgent(_desktopUserAgent);
      await web.setNavigationDelegate(
        NavigationDelegate(
          onUrlChange: (change) => _handleUrl(change.url),
          onPageFinished: _handleUrl,
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) {
              _log.warning(
                'webview.load_failed',
                fields: {
                  'stage': 'pu.login',
                  'error_code': error.errorCode,
                  'reason_code': error.errorType?.name,
                },
              );
              setState(() => _loadFailed = true);
            }
          },
          onHttpError: (error) {
            final uri = error.request?.uri;
            final code = error.response?.statusCode;
            if (mounted &&
                uri?.host == 'apis.pocketuni.net' &&
                uri?.path == '/uc/user/login' &&
                code != null) {
              setState(() {
                message = 'PU 网页登录请求失败（HTTP $code）';
                isError = true;
              });
            }
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            return uri != null && _isAllowedPuUri(uri, null)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      );
      // 官方登录页使用 sid 参数预选学校，按其公开的选校链接格式编码。
      final id = ascii.encode(_nuistSchoolId);
      final key = ascii.encode('sid');
      final school = base64Encode([
        for (var i = 0; i < id.length; i++) id[i] ^ key[i % key.length],
      ]);
      final login = Uri(path: '/login', queryParameters: {'sid': school});
      await web.loadRequest(Uri.parse('$origin/#$login'));
    } catch (error, stackTrace) {
      _log.warning(
        'webview.open_failed',
        error: error,
        stackTrace: stackTrace,
        fields: const {'stage': 'pu.login'},
      );
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _handleUrl(String? url) {
    if (!mounted || url == null) return;
    if (PlatformCapabilities.isDesktop &&
        _sawPuDocument &&
        url == 'about:blank') {
      _log.warning(
        'webview.blank_redirect',
        fields: const {'stage': 'pu.login', 'reason_code': 'about_blank'},
      );
      setState(() => _loadFailed = true);
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && _isAllowedPuUri(uri, null)) {
      _sawPuDocument = true;
      if (uri.fragment.split('?').first == '/home') {
        _confirm();
      }
    }
  }

  Future<void> _confirm() async {
    if (checking) return;
    setState(() {
      checking = true;
      message = '';
      isError = false;
    });
    final client = PuWebClient();
    try {
      final raw = await web.runJavaScriptReturningResult(r'''
        (() => {
          if (location.origin !== 'https://class.pocketuni.net' || location.hash.split('?')[0] !== '#/home') return '{}';
          for (const store of [localStorage, sessionStorage]) {
            const u = JSON.parse(store.getItem('user') || '{}');
            if (u && u.token && u.sid) return JSON.stringify({token:u.token,sid:u.sid});
          }
          return '{}';
        })()
      ''');
      Object? fields = jsonDecode(raw.toString());
      if (fields is String) fields = jsonDecode(fields);
      final session = PuSession.fromWebFields(fields);
      if (session == null) {
        if (mounted) {
          setState(() {
            message = '正在等待官网登录信息，点此重试';
            isError = false;
          });
        }
        return;
      }
      final hours = await client.queries(session).totalHours();
      final current = Uri.tryParse(await web.currentUrl() ?? '');
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          current != null &&
          _isAllowedPuUri(current, null) &&
          current.fragment.split('?').first == '/home') {
        Navigator.of(context).pop((session: session, hours: hours));
      }
    } catch (error, stackTrace) {
      _log.warning(
        'session.verify_failed',
        error: error,
        stackTrace: stackTrace,
        fields: const {'stage': 'pu.login.confirm'},
      );
      if (mounted) {
        setState(() {
          message = '未能验证 PU 会话，请检查网络或在网页中重新登录';
          isError = true;
        });
      }
    } finally {
      client.close();
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = puAccent(palette);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('PU 官方登录')),
      body: Stack(
        children: [
          Column(
            children: [
              if (checking)
                LinearProgressIndicator(
                  minHeight: 2,
                  color: accent,
                  backgroundColor: palette.divider.withValues(alpha: 0.4),
                ),
              if (message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  child: AppNoticeBanner(
                    icon: isError
                        ? Icons.error_outline_rounded
                        : Icons.info_outline_rounded,
                    iconColor: isError ? palette.danger : accent,
                    text: message,
                    elevation: 0,
                    borderColor: palette.divider,
                    onTap: () async => _handleUrl(await web.currentUrl()),
                    onClose: () => setState(() {
                      message = '';
                      isError = false;
                    }),
                  ),
                ),
              Expanded(child: WebViewWidget(controller: web)),
            ],
          ),
          if (_loadFailed)
            Positioned.fill(
              child: ColoredBox(
                color: palette.pageBg,
                child: Center(
                  child: TextButton(
                    onPressed: _open,
                    child: const Text('PU 登录页未能正常显示，点击重新加载'),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 打开官方登录页并保存已验证的 PU 会话。
Future<bool> openPuLogin(BuildContext context, {bool showNotice = true}) async {
  await PuController.instance.ensureStarted();
  if (!context.mounted) return false;
  if (PuController.instance.session.value != null) return true;
  if (showNotice) {
    final proceed = await showMiuixConfirmDialog(
      context,
      title: 'PU 登录',
      message: '首次使用需登录 PU，账号为学号。',
      confirmLabel: '继续',
    );
    if (!proceed || !context.mounted) return false;
  }
  final result = await Navigator.of(context)
      .push<({PuSession session, PuHours hours})>(
        AppPageRoute(builder: (_) => const PuLoginPage()),
      );
  if (result == null) return false;
  PuController.instance.hours.value = result.hours;
  PuController.instance.session.value = result.session;
  await PuController.instance.saveCache();
  try {
    await PuController.instance.syncActivities();
  } catch (_) {
    // 会话已验证，活动可稍后刷新。
  }
  return true;
}
