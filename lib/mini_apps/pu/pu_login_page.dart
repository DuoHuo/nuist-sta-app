import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/colors.dart';
import '../../core/navigation/app_page.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/ui/notice_banner.dart';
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
  static const origin = 'https://class.pocketuni.net';
  static const _nuistSchoolId = '223825283317760';
  // PU 网页登录使用 PC 站，保持与已验证的桌面浏览器入口一致。
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36';
  late final WebViewController web;
  bool checking = false;
  bool _loadFailed = false;
  String message = '';
  bool isError = false;

  @override
  void initState() {
    super.initState();
    web = WebViewController();
    _open();
  }

  Future<void> _open() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    try {
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setUserAgent(_desktopUserAgent);
      await web.setNavigationDelegate(
        NavigationDelegate(
          onUrlChange: (change) => _checkHome(change.url),
          onPageFinished: _checkHome,
          onWebResourceError: (error) {
            if (mounted &&
                error.isForMainFrame == true &&
                error.url == 'about:blank') {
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
            return uri?.scheme == 'https' &&
                    uri?.host == 'class.pocketuni.net' &&
                    uri?.port == 443 &&
                    uri?.userInfo == ''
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
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _checkHome(String? url) {
    final uri = Uri.tryParse(url ?? '');
    if (mounted &&
        uri?.scheme == 'https' &&
        uri?.host == 'class.pocketuni.net' &&
        uri?.port == 443 &&
        uri?.fragment.split('?').first == '/home') {
      _confirm();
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
          current?.scheme == 'https' &&
          current?.host == 'class.pocketuni.net' &&
          current?.port == 443 &&
          current?.fragment.split('?').first == '/home') {
        Navigator.of(context).pop((session: session, hours: hours));
      }
    } catch (_) {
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
      body: _loadFailed
          ? Center(
              child: TextButton(
                onPressed: _open,
                child: const Text('PU 登录页未能正常显示，点击重新加载'),
              ),
            )
          : Column(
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
                      onTap: () async => _checkHome(await web.currentUrl()),
                      onClose: () => setState(() {
                        message = '';
                        isError = false;
                      }),
                    ),
                  ),
                Expanded(child: WebViewWidget(controller: web)),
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
