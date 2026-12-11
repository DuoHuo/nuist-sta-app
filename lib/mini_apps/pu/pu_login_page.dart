import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'pu_models.dart';
import 'pu_web_client.dart';

/// 用户在 PU 官方网页完成验证后，主动选择使用当前账号。
class PuLoginPage extends StatefulWidget {
  const PuLoginPage({super.key});

  @override
  State<PuLoginPage> createState() => _PuLoginPageState();
}

class _PuLoginPageState extends State<PuLoginPage> {
  static const origin = 'https://class.pocketuni.net';
  late final WebViewController web;
  bool checking = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    web = WebViewController();
    _open();
  }

  Future<void> _open() async {
    try {
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await web.setNavigationDelegate(
        NavigationDelegate(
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
      await web.loadRequest(Uri.parse('$origin/#/home'));
    } catch (_) {
      if (mounted) setState(() => message = '无法打开 PU 登录页，请返回后重试');
    }
  }

  Future<void> _confirm() async {
    if (checking) return;
    setState(() {
      checking = true;
      message = '';
    });
    final client = PuWebClient();
    try {
      final raw = await web.runJavaScriptReturningResult(r'''
        (() => {
          if (location.origin !== 'https://class.pocketuni.net') return '{}';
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
        if (mounted) setState(() => message = '请先在网页中完成登录和验证');
        return;
      }
      await client.queries(session).totalHours();
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(session);
      }
    } catch (_) {
      if (mounted) setState(() => message = '未能验证 PU 会话，请检查网络或在网页中重新登录');
    } finally {
      client.close();
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('PU 官方登录'),
      actions: [
        TextButton(
          onPressed: checking ? null : _confirm,
          child: Text(checking ? '验证中' : '使用此账号'),
        ),
      ],
    ),
    body: Column(
      children: [
        if (message.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(message)),
        Expanded(child: WebViewWidget(controller: web)),
      ],
    ),
  );
}
