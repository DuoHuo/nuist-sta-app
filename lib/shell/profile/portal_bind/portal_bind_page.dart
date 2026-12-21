import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/navigation/app_navigation.dart';
import '../../../core/app_info.dart';
import '../../../core/auth/passkey_bundle.dart';
import '../../../core/config/campus_config.dart';
import '../../../core/colors.dart';
import '../../../core/logging/app_log.dart';
import '../../../core/logging/diagnostic_error.dart';
import '../../../core/network/campus_web_vpn.dart';
import '../../../core/network/web_diagnostics.dart';
import '../../../core/ui/miuix_dialog.dart';
import '../../../core/windows_webview.dart';
import 'portal_binding_actions.dart';

/// 「绑定统一门户」页：内嵌门户登录，登录后自动跳到「账户安全-通行密钥」，
/// 注入 assets/js/portal_passkey.js 完成软件 Passkey 注册，私钥包经
/// JavaScriptChannel 回传后存入安全存储。
class PortalBindPage extends StatefulWidget {
  const PortalBindPage({super.key});

  // 门户根地址会 302 到 http://…/authserver/login，Android WebView 禁止明文流量，
  // 所以直接从登录页进；后续任何 http 跳转也一律改写成 https（见 _rewriteToHttps）。
  // 登录后落到个人中心，脚本自己把 SPA 路由到 #/accountsecurity。
  static final portalHost = CampusHosts.authserver;
  static final portalUrl = 'https://$portalHost/authserver/login';

  @override
  State<PortalBindPage> createState() => _PortalBindPageState();
}

class _PortalBindPageState extends State<PortalBindPage> {
  static final _log = AppLog.logger('shell.profile.portal_bind');

  static const _channelName = 'NuistPasskey';
  static const _scriptAsset = 'assets/js/portal_passkey.js';
  static const _vconsoleAsset = 'assets/js/vconsole.min.js';

  // 用桌面 UA 让门户走 PC 版页面，与参考脚本验证过的页面结构保持一致。
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

  late final WebViewController _controller;
  late final WebDiagnostics _diagnostics;
  late final AppLogSpan _bindingFlow;
  // 校园 VPN 依赖门户绑定，绑定页必须直连；从走 VPN 的小程序点「去绑定」进入时会清除代理。
  late final CampusWebVpnLease _vpn;
  int _progress = 0;
  bool _finished = false;

  String _hint =
      '请登录统一门户\n\n无需点击信任此设备，正常登录后，会再次验证密码。\n\n软件通过通行密钥实现自动登录，不保存统一门户密码、不受密码更改影响。\n若后续不使用了，可在「统一门户-账户安全-生物识别」页面彻底删除。';
  String? _error;

  @override
  void initState() {
    super.initState();
    _bindingFlow = _log.startSpan();
    _controller = WebViewController();
    _vpn = WindowsWebViewPlatform.bindCampus(
      _controller.platform,
      useCampusVpn: false,
      policy: WindowsWebViewPolicy(
        profile: 'portal',
        allowedBridgeOrigin: (uri, _) =>
            uri.scheme == 'https' && uri.host == PortalBindPage.portalHost,
      ),
    );
    _controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_desktopUserAgent)
      ..addJavaScriptChannel(
        _channelName,
        onMessageReceived: (m) => _bindingFlow.run(() => _onMessage(m.message)),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) => setState(() => _progress = p),
          onNavigationRequest: (request) {
            final https = _rewriteToHttps(request.url);
            if (https == null) return NavigationDecision.navigate;
            _controller.loadRequest(Uri.parse(https));
            return NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            _diagnostics.resourceError(error);
            // 服务端 302 到 http 时 shouldOverrideUrlLoading 可能拦不到，兜底改写。
            final url = error.url;
            if (error.isForMainFrame == false || url == null) return;
            final https = _rewriteToHttps(url);
            if (https != null) _controller.loadRequest(Uri.parse(https));
          },
          onHttpError: (error) => _diagnostics.httpError(error),
          onPageStarted: (url) => _diagnostics.pageStarted(url),
          // 登录后落到个人中心（URL 含 personCenter）就注入；跳到通行密钥页、
          // polyfill、等按钮都由脚本自己完成。URL 变化时也注入一次，尽量赶在
          // SPA 组件挂载前把 polyfill 装上；脚本自身幂等。
          onUrlChange: (change) => _injectIfPersonCenter(change.url),
          onPageFinished: (url) {
            _diagnostics.pageFinished(url);
            // 先装 vConsole 再跑注册脚本：让我们的 XHR/fetch 钩子留在最外层，
            // 拦截不被 vConsole 的网络面板挡在里面。
            _injectVConsole();
            _injectIfPersonCenter(url);
          },
        ),
      );
    _diagnostics = WebDiagnostics(
      _controller,
      scope: 'shell.profile.portal_bind',
    );
    _start();
  }

  /// 指向门户的 http 地址返回对应的 https 地址，其余返回 null。
  static String? _rewriteToHttps(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'http') return null;
    if (uri.host != PortalBindPage.portalHost) return null;
    return uri.replace(scheme: 'https').toString();
  }

  Future<void> _start() async {
    // 刻意**不清** WebView 的 Cookie：门户那边还登录着的话，用户就不必再输一
    // 遍密码和验证码。残留的万一不是本人账号，顶部有「换个账号」可以退出，
    // 且注册通行密钥本身要过一次身份验证、绑完状态页还会把学号摆出来，绑错
    // 了看得见。
    await _bindingFlow.run(
      () => _log.operation('registration.open', () async {
        try {
          await _diagnostics.attach();
        } catch (error, stackTrace) {
          _log.warning(
            'diagnostics.attach_failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
        await _vpn.prepare();
        await _controller.loadRequest(Uri.parse(PortalBindPage.portalUrl));
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_vpn.release());
    _diagnostics.dispose();
    super.dispose();
  }

  /// 退出门户登录态，从头登一个别的账号。
  Future<void> _switchAccount() async {
    try {
      await WebViewCookieManager().clearCookies();
    } catch (error, stackTrace) {
      _log.warning(
        'account.clear_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'stage': 'registration.switch_account'},
      );
    }
    if (!mounted) return;
    setState(() {
      _error = null;
      _hint = '已退出登录，请用要绑定的账号重新登录';
    });
    await _bindingFlow.run(
      () => _log.operation(
        'registration.switch_account',
        () => _controller.loadRequest(Uri.parse(PortalBindPage.portalUrl)),
      ),
    );
  }

  void _injectIfPersonCenter(String? url) {
    if (url == null || _finished) return;
    if (url.toLowerCase().contains('personcenter')) _inject();
  }

  /// debug 构建解锁日志入口后往页面装一个 vConsole：手机右下角会出现绿色按钮，
  /// 能看页面自己的 console、网络请求、Element 和 Storage。release 不注入。
  ///
  /// runJavaScript 走 evaluateJavascript，不受页面 CSP 限制，所以直接把
  /// 整份源码丢进去执行，不用 <script src>。页面每次跳转都要重装，故放在
  /// onPageFinished；重复执行由 window.__vConsole 兜住。
  Future<void> _injectVConsole() async {
    if (!kDebugMode || !AppLog.diagnosticsVisible.value) return;
    try {
      final source = await rootBundle.loadString(_vconsoleAsset);
      if (!mounted) return;
      await _controller.runJavaScript(
        '$source\n'
        'window.__vConsole = window.__vConsole || new window.VConsole();',
      );
    } catch (error, stackTrace) {
      _log.warning(
        'vconsole.inject_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  static String get _deviceName {
    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'Android',
      TargetPlatform.iOS => 'iOS',
      final other => other.name,
    };

    const letters = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';
    final random = Random.secure();
    final randomChar = List.generate(
      4,
      (_) => letters[random.nextInt(letters.length)],
    ).join();

    return '$kAppName($platform)_$randomChar';
  }

  Future<void> _inject() async {
    if (_finished) return;
    try {
      await _bindingFlow.run(
        () => _log.operation('registration.inject', () async {
          final script = (await rootBundle.loadString(_scriptAsset))
              .replaceFirst('__DEVICE_NAME__', jsonEncode(_deviceName))
              // 门户 origin 来自 campus_config，脚本里不写明文域名。
              .replaceFirst(
                '__PORTAL_ALLOWED_ORIGIN__',
                jsonEncode('https://${CampusHosts.authserver}'),
              );
          if (!mounted || _finished) return;
          await _controller.runJavaScript(script);
        }, successLevel: AppLogLevel.debug),
      );
    } catch (_) {
      if (mounted) setState(() => _error = '注册脚本未能加载，请重新打开绑定页面');
    }
  }

  void _onMessage(String raw) {
    if (_finished) return;
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (error, stackTrace) {
      _log.warning(
        'registration.message_invalid',
        error: error,
        stackTrace: stackTrace,
        fields: {
          'stage': 'registration.bridge',
          'reason_code': 'script_message_invalid',
          'secret_context': true,
        },
      );
      return;
    }
    switch (msg['type']) {
      case 'status':
        setState(() {
          _error = null;
          _hint = switch (msg['stage']) {
            'navigating' => '正在跳转到通行密钥页…',
            'waiting_page' => '等待页面加载…',
            'enabling_biometrics' => '正在开启生物识别登录…',
            'verifying' => '请在页面中完成身份验证（登录密码 + 验证码）',
            'registering' => '正在注册通行密钥…',
            _ => _hint,
          };
        });
      case 'error':
        _log.warning(
          'registration.script_failed',
          error: DiagnosticException(
            msg['message'] as String? ?? '注册脚本失败',
            code: 'registration_script_failed',
            stage: 'registration.script',
          ),
        );
        setState(() => _error = msg['message'] as String? ?? '未知错误');
      case 'success':
        _onSuccess(msg['bundle']);
      case 'log':
        // 脚本原文交给统一日志出口脱敏，固定事件用于筛选。
        final message = msg['message'];
        final fields = AppLog.scriptEventFields(
          message is String ? message : '',
        );
        _log.debug(
          'passkey.script.${fields['script_event']}',
          fields: {
            ...fields,
            'details': {'message': message},
          },
        );
    }
  }

  Future<void> _onSuccess(Object? raw) async {
    if (raw is! Map) {
      _log.warning(
        'registration.result_invalid',
        fields: {
          'reason_code': 'registration_bundle_not_object',
          'stage': 'registration.save',
        },
      );
      setState(() => _error = '注册结果格式异常');
      return;
    }
    _finished = true;
    final PasskeyBundle bundle;
    try {
      bundle = await _log.operation('registration.save', () async {
        final value = PasskeyBundle.fromJson({
          ...raw.cast<String, dynamic>(),
          'deviceName': _deviceName,
          'createdAt': DateTime.now().toIso8601String(),
        });
        await PortalBindingActions.instance.bind(value);
        return value;
      }, fields: const {'stage': 'registration.save', 'secret_context': true});
    } catch (_) {
      _finished = false;
      if (mounted) setState(() => _error = '绑定未完成，请重试');
      return;
    }
    if (!mounted) return;
    await showMiuixInfoDialog(
      context,
      title: '绑定成功',
      message: '已注册通行密钥「${bundle.deviceName}」并保存到本机安全存储。',
      confirmLabel: '完成',
      dismissible: false,
    );
    if (mounted) AppNavigation.pop(context, true);
  }

  void _retry() {
    setState(() {
      _error = null;
      _hint = '正在重新加载…';
    });
    _controller.reload();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final error = _error;
    // WebView 里是门户自己的页面，不注入任何样式脚本，只适配容器层。
    return Scaffold(
      appBar: AppBar(
        title: const Text('绑定统一门户'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          // 加载完成后隐藏；value 传 null 会变成无限循环的不确定进度动画。
          child: _progress < 100
              ? LinearProgressIndicator(
                  minHeight: 2,
                  value: _progress / 100,
                  color: Theme.of(context).colorScheme.primary,
                  backgroundColor: palette.rowDivider,
                )
              : const SizedBox(height: 2),
        ),
      ),
      body: Column(
        children: [
          Material(
            color: error == null
                ? Theme.of(context).colorScheme.primaryContainer
                : Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Icon(
                    error == null ? Icons.info_outline : Icons.error_outline,
                    size: 18,
                    color: error == null
                        ? Theme.of(context).colorScheme.onPrimaryContainer
                        : Theme.of(context).colorScheme.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      error ?? _hint,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  if (error != null)
                    TextButton(onPressed: _retry, child: const Text('重试'))
                  else if (!_finished)
                    TextButton(
                      onPressed: _switchAccount,
                      child: const Text('换个账号'),
                    ),
                ],
              ),
            ),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
        ],
      ),
    );
  }
}
