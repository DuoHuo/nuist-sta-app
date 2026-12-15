import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../auth/passkey_bundle.dart';
import '../auth/passkey_store.dart';
import '../auth/portal_exceptions.dart';
import 'debug_server_client.dart';
import 'debug_settings.dart';

export 'debug_settings.dart';

/// 开发环境选择和模拟绑定的统一入口。
///
/// 环境只在引擎启动时读取一次。后台不能切换本机环境或更换服务地址。
abstract final class DebugEnvironment {
  static DebugSettings _settings = const DebugSettings();
  static DebugServerClient? _client;
  static String? _startupError;
  static DebugSnapshot? _snapshot;

  /// 当前启动时读取的快照，编辑时必须使用其原始版本。
  static DebugSnapshot? get snapshot => _snapshot;
  static String get origin => _client?.origin ?? debugServerOrigin;
  static bool get configured => kDebugMode && isDebugOrigin(origin);

  static DebugSettings get settings => _settings;
  static String? get startupError => _startupError;
  static bool get enabled => kDebugMode && settings.anyServer;

  /// 每个模块分别解析来源，云端只提供场景，无权修改来源。
  static bool mock(DebugModule module) =>
      kDebugMode && settings.usesServer(module);

  static bool get mixed => kDebugMode && settings.mixed;

  static Future<File> _file() async {
    // 本机只保存来源选择，业务缓存继续使用 AppDirectories。
    final root = await getApplicationSupportDirectory();
    return File('${root.path}/nuist-debug/mode');
  }

  /// Debug 首次启动使用云端调试服务。仅本机明确保存的真实模式允许访问真实业务。
  static Future<void> initialize() async {
    if (!kDebugMode) return;
    _settings = const DebugSettings(mode: DebugMode.server);
    _snapshot = null;
    _startupError = null;
    try {
      final file = await _file();
      if (await file.exists()) {
        _settings = DebugSettings.fromDevice(
          jsonDecode(await file.readAsString()),
        );
        if (!enabled) return;
      }
    } on Object {
      _startupError = '无法读取环境选择，请重新选择并应用。';
      return;
    }
    if (!configured) {
      _startupError = '此调试包缺少有效的固定 HTTPS 域名，请检查调试包。';
      return;
    }
    try {
      final state = await server.session();
      _snapshot = state;
      _settings = _settings.withRemote(state.settings);
    } on Object {
      _startupError = '无法读取云端调试设置，模拟模块已停用。请检查网络后重新读取并应用。';
    }
  }

  /// 启动时把合成账号直接写入应用原有的登录存储。切换来源不备份或恢复账号。
  static Future<void> applyLocalIdentity({
    required Future<void> Function() savePuSession,
  }) async {
    if (!enabled || startupError != null) return;
    try {
      if (DebugModule.portal.any(mock)) {
        if (settings.bound) {
          await PasskeyStore.save(
            PasskeyBundle(
              rpId: 'debug.invalid',
              credentialId: 'debug',
              privateKeyPkcs8Pem: '',
              userId: base64Url.encode(utf8.encode(debugStudentId)),
              anonbiometricsd: '',
              deviceName: '调试设备',
              createdAt: DateTime.now(),
            ),
          );
        } else {
          await PasskeyStore.delete();
        }
      }
      if (DebugModule.pu.mocked) await savePuSession();
    } catch (_) {
      _startupError = '无法写入本地调试身份，请检查应用存储。';
    }
  }

  /// 仅持久化环境选择。当前引擎及其在途请求继续使用原有来源。
  static Future<void> saveForNextLaunch(DebugSettings next) async {
    if (!kDebugMode) throw UnsupportedError('此构建不支持切换调试环境');
    final file = await _file();
    await file.parent.create(recursive: true);
    final staging = File('${file.path}.tmp');
    await staging.writeAsString(jsonEncode(next.toDevice()), flush: true);
    await staging.rename(file.path);
  }

  /// 真实环境可在调试页主动读取云端设置，普通业务只能在调试环境读取模块数据。
  static DebugServerClient get server => _client ??= DebugServerClient();

  /// 发出调试请求前检查本机环境和启动结果。
  static void requireReady() {
    if (!enabled) throw StateError('当前没有启用调试服务');
    if (_startupError case final message?) {
      throw PortalNetworkError(
        message,
        code: 'debug_server_unavailable',
        stage: 'debug.state',
      );
    }
  }

  @visibleForTesting
  static void configureForTesting(
    DebugSettings value, {
    DebugServerClient? client,
  }) {
    _client?.close();
    _client = client;
    _snapshot = null;
    _startupError = null;
    _settings = value;
  }

  @visibleForTesting
  static void resetForTesting() => configureForTesting(const DebugSettings());
}

/// 按模块判断当前数据来源。
extension DebugModuleEnvironment on DebugModule {
  bool get mocked => DebugEnvironment.mock(this);
}
