import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../logging/app_log.dart';
import '../privacy/privacy_consent.dart';

/// 自有服务请求使用的客户端信息，不包含门户身份或业务内容。
@immutable
class ClientMetadata {
  const ClientMetadata({
    this.platform,
    this.appPackage,
    this.appChannel,
    this.appVersion,
    this.appVersionCode,
    this.clientId,
    this.osVersion,
    this.osBuild,
    this.romName,
    this.romVersion,
    this.anonymousId,
  });

  final String? platform;
  final String? appPackage;
  final String? appChannel;
  final String? appVersion;
  final int? appVersionCode;
  final String? clientId;

  /// 跨平台系统版本：Android 为系统版本号（如 `16`），Windows 为大版本（如 `10` / `11`）。
  final String? osVersion;

  /// 跨平台系统构建号：Android 为 API level（如 `36`），Windows 为 NT Build（如 `26100`）。
  final int? osBuild;
  final String? romName;
  final String? romVersion;

  /// 非空表示匿名模式（用户已拒绝隐私政策）：设备标识使用这份随机 UUID，系统版本统一报
  /// `anonymous`（Android 同时将厂商系统报为 `anonymous`，不发送构建号），
  /// [clientId]、[osBuild]、[romName]、[romVersion] 被忽略。
  final String? anonymousId;

  /// 是否匿名模式。
  bool get anonymous => anonymousId != null;

  /// 转为匿名模式（用户已拒绝）：丢弃设备派生标识、真实系统版本与厂商系统信息，
  /// 改带随机 UUID，系统版本报 `anonymous`。
  ClientMetadata toAnonymous(String id) => ClientMetadata(
    platform: platform,
    appPackage: appPackage,
    appChannel: appChannel,
    appVersion: appVersion,
    appVersionCode: appVersionCode,
    osVersion: 'anonymous',
    anonymousId: id,
  );

  /// 用户还没选择时：不带任何设备标识和系统信息，只保留应用版本、包名与渠道。
  ClientMetadata withoutDevice() => ClientMetadata(
    platform: platform,
    appPackage: appPackage,
    appChannel: appChannel,
    appVersion: appVersion,
    appVersionCode: appVersionCode,
  );

  /// 只生成通过格式校验的请求头；不可用字段直接省略。
  Map<String, String> get headers {
    final result = <String, String>{'X-Client-Metadata-Version': '2'};
    void add(String key, String? value) {
      if (value != null) result[key] = value;
    }

    final validPlatform = _member(platform, _platforms);
    final validPackage = validPlatform == 'windows'
        ? null
        : _text(appPackage, _packagePattern, 255);
    add('X-Client-Platform', validPlatform);
    add('X-App-Package', validPackage);
    add('X-App-Channel', _member(appChannel, _channels));
    add('X-App-Version', _text(appVersion, _versionPattern, 64));
    add('X-App-Version-Code', _positiveNumber(appVersionCode, 2100000000));
    if (validPlatform == 'android' || validPlatform == 'windows') {
      final validAnonymous = anonymous && PrivacyConsent.isUuid(anonymousId!);
      if (anonymous) {
        if (validAnonymous) {
          result['X-Client-ID'] = anonymousId!;
          result['X-Client-ID-Type'] = 'random_uuid_v1';
          result['X-OS-Version'] = 'anonymous';
          if (validPlatform == 'android') {
            result['X-ROM-Name'] = 'anonymous';
          }
        }
      } else {
        final validId = _text(clientId, _idPattern, 64);
        if (validId != null) {
          result['X-Client-ID'] = validId;
          result['X-Client-ID-Type'] = validPlatform == 'android'
              ? 'ssaid_sha256_v1'
              : 'machine_guid_sha256_v1';
        }
        final validOsVersion = _text(osVersion, _versionPattern, 32);
        if (validOsVersion != null && validOsVersion != 'anonymous') {
          result['X-OS-Version'] = validOsVersion;
        }
        final maxBuild = validPlatform == 'android' ? 1000 : 10000000;
        add('X-OS-Build', _positiveNumber(osBuild, maxBuild));
        if (validPlatform == 'android') {
          final validRom = _member(romName, _romNames);
          add('X-ROM-Name', validRom);
          if (validRom != null) {
            add(
              'X-ROM-Version',
              validRom == 'OriginOS' && romVersion == 'Ocean'
                  ? 'Ocean'
                  : _text(romVersion, _romVersionPattern, 32),
            );
          }
        }
      }
    }
    return Map.unmodifiable(result);
  }

  /// 公告缓存的客户端变体，不使用设备标识或系统版本。
  String get cacheKey {
    final values = headers;
    final code = values['X-App-Version-Code'];
    return jsonEncode([
      2,
      values['X-Client-Platform'],
      values['X-App-Package'],
      values['X-App-Channel'],
      code,
      // 缺少数字版本时也不能误用另一未知构建的已筛选公告。
      if (code == null) values['X-App-Version'],
    ]);
  }

  static const _platforms = {
    'android',
    'ios',
    'windows',
    'linux',
    'macos',
    'fuchsia',
    'web',
  };
  static const _channels = {'release', 'dev', 'ci'};
  static const _romNames = {
    'HyperOS',
    'MIUI',
    'HarmonyOS',
    'HarmonyOSNEXT',
    'EMUI',
    'MagicOS',
    'MagicUI',
    'ColorOS',
    'realmeUI',
    'OxygenOS',
    'H2OS',
    'OriginOS',
    'FuntouchOS',
    'OneUI',
    'Flyme',
  };
  static final _packagePattern = RegExp(
    r'^[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+$',
  );
  static final _versionPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+\-]*$');
  static final _romVersionPattern = RegExp(r'^\d{1,3}(?:\.\d{1,3}){0,3}$');
  static final _idPattern = RegExp(r'^[0-9a-f]{64}$');

  static String? _member(String? value, Set<String> allowed) =>
      allowed.contains(value) ? value : null;

  static String? _text(String? value, RegExp pattern, int maxLength) {
    if (value == null ||
        value.isEmpty ||
        value.length > maxLength ||
        value.codeUnits.any((unit) => unit < 0x21 || unit > 0x7e)) {
      return null;
    }
    return pattern.hasMatch(value) ? value : null;
  }

  static String? _positiveNumber(int? value, int maximum) =>
      value != null && value > 0 && value <= maximum ? '$value' : null;
}

/// 惰性获取并在进程内缓存客户端信息，读取失败不阻断网络功能。
class ClientMetadataProvider {
  ClientMetadataProvider({
    Future<PackageInfo> Function()? packageLoader,
    Future<Map<Object?, Object?>?> Function()? nativeLoader,
    String? platform,
    String? appChannel,
    PrivacyConsent? consent,
  }) : _consent = consent ?? PrivacyConsent.instance,
       _packageLoader = packageLoader ?? PackageInfo.fromPlatform,
       _nativeLoader = nativeLoader ?? _readNative,
       _platform = platform ?? _currentPlatform,
       _appChannel =
           appChannel ??
           const String.fromEnvironment('APP_CHANNEL', defaultValue: 'dev');

  /// 公告、贡献者和其他自有服务共用同一份元数据。
  static final instance = ClientMetadataProvider();
  static final _log = AppLog.logger('client_metadata');
  static const _channel = MethodChannel('nuist/client_metadata');
  final Future<PackageInfo> Function() _packageLoader;
  final Future<Map<Object?, Object?>?> Function() _nativeLoader;
  final String _platform;
  final String _appChannel;
  final PrivacyConsent _consent;
  Future<PackageInfo?>? _packageLoading;
  Future<Map<Object?, Object?>>? _nativeLoading;
  Future<ClientMetadata>? _acceptedLoading;
  bool _channelWarned = false;

  /// 同时发起的调用复用同一读取，不重复访问平台通道。
  ///
  /// 仅在用户同意隐私政策后才会调用原生通道采集设备标识与系统信息；未选择或已拒绝时
  /// 不会触碰 `ANDROID_ID` / `MachineGuid` 或读取厂商系统属性；异步等待期间若用户切
  /// 换隐私选择，会按最新选择重新生成结果，避免返回过期状态对应的标识：
  /// - 已同意：设备派生标识（Android 为 SSAID，Windows 为 MachineGuid）、系统版本与构建号（Android 另含厂商系统信息）；
  /// - 已拒绝：随机匿名 UUID，系统版本（及 Android 厂商系统）报 `anonymous`；
  /// - 未选择：不带任何设备标识和系统信息，随机 UUID 也不发送。
  Future<ClientMetadata> get() async {
    while (true) {
      final decision = _consent.value;
      switch (decision) {
        case PrivacyDecision.accepted:
          final accepted = await (_acceptedLoading ??= _loadAccepted());
          if (_consent.value == PrivacyDecision.accepted) return accepted;
        case PrivacyDecision.declined:
          final info = await (_packageLoading ??= _readPackage());
          final anonymousId = await _consent.anonymousId();
          if (_consent.value == PrivacyDecision.declined) {
            return _buildMetadata(info, const {}).toAnonymous(anonymousId);
          }
        case PrivacyDecision.undecided:
          final info = await (_packageLoading ??= _readPackage());
          if (_consent.value == PrivacyDecision.undecided) {
            return _buildMetadata(info, const {}).withoutDevice();
          }
      }
    }
  }

  Future<ClientMetadata> _loadAccepted() async {
    final packageFuture = _packageLoading ??= _readPackage();
    final nativeFuture = _nativeLoading ??= _readPlatformNative();
    final info = await packageFuture;
    final native = await nativeFuture;
    return _buildMetadata(info, native);
  }

  ClientMetadata _buildMetadata(
    PackageInfo? info,
    Map<Object?, Object?> native,
  ) {
    if (!_channelWarned && !ClientMetadata._channels.contains(_appChannel)) {
      _channelWarned = true;
      _log.warning('channel.invalid');
    }
    String? nativeText(String key) =>
        native[key] is String ? native[key] as String : null;
    int? nativeInt(String key) =>
        native[key] is int ? native[key] as int : null;
    // Windows 没有包名概念，省略 X-App-Package。
    final package = _platform == 'windows'
        ? null
        : (info?.packageName ?? nativeText('appPackage'));
    final rawBuild = info?.buildNumber;
    final buildNumber =
        rawBuild != null && RegExp(r'^\d{1,10}$').hasMatch(rawBuild)
        ? int.tryParse(rawBuild)
        : null;
    return ClientMetadata(
      platform: _platform,
      appPackage: package,
      appChannel: _appChannel,
      appVersion: info?.version,
      appVersionCode: buildNumber,
      // 设备标识与包名独立；同源标识的不同包共用一个统计标识。
      clientId: nativeText('clientId'),
      osVersion: nativeText('osVersion') ?? nativeText('androidVersion'),
      osBuild: nativeInt('osBuild') ?? nativeInt('androidSdk'),
      romName: nativeText('romName'),
      romVersion: nativeText('romVersion'),
    );
  }

  Future<PackageInfo?> _readPackage() async {
    try {
      return await _packageLoader().timeout(const Duration(seconds: 2));
    } catch (error) {
      _log.warning(
        'package.unavailable',
        errorKind: AppLog.errorKindFor(error),
      );
      return null;
    }
  }

  Future<Map<Object?, Object?>> _readPlatformNative() async {
    if (_platform != 'android' && _platform != 'windows') return const {};
    try {
      return await _nativeLoader().timeout(const Duration(seconds: 2)) ??
          const {};
    } catch (error) {
      _log.warning('native.unavailable', errorKind: AppLog.errorKindFor(error));
      return const {};
    }
  }

  static Future<Map<Object?, Object?>?> _readNative() =>
      _channel.invokeMapMethod<Object?, Object?>('getMetadata');

  static String get _currentPlatform => kIsWeb
      ? 'web'
      : switch (defaultTargetPlatform) {
          TargetPlatform.android => 'android',
          TargetPlatform.iOS => 'ios',
          TargetPlatform.linux => 'linux',
          TargetPlatform.macOS => 'macos',
          TargetPlatform.windows => 'windows',
          TargetPlatform.fuchsia => 'fuchsia',
        };
}
