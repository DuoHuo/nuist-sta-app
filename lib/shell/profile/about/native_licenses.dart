import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 读取构建期自动生成的原生组件许可证清单元数据的原生通道。
const _nativeLicensesChannel = MethodChannel('nuist/native_licenses');

/// 资源文件里各条目之间的分隔行。
const _separator = '-----8<-----';

/// 解析原生许可证清单内容：条目以 `-----8<-----` 分隔，每条第一行是组件名，
/// 空一行后是许可证正文。
@visibleForTesting
List<LicenseEntry> parseNativeLicenses(String source) {
  final entries = <LicenseEntry>[];
  for (final section in source.split(_separator)) {
    final text = section.trim();
    if (text.isEmpty) continue;
    final newline = text.indexOf('\n');
    if (newline < 0) continue;
    final name = text.substring(0, newline).trim();
    final body = text.substring(newline).trim();
    if (name.isEmpty || body.isEmpty) continue;
    entries.add(LicenseEntryWithLineBreaks([name], body));
  }
  return entries;
}

Future<String?> _readNativeLicensesFromPlatform() async {
  return _nativeLicensesChannel.invokeMethod<String>('read');
}

/// 登记 Flutter 不会自动收集的原生组件，让「开源许可」页能列出它们及完整正文。
///
/// Dart 依赖由 Flutter 根据各包的 LICENSE 文件自动收集；校园 VPN 的 Rust 依赖
/// （`native/vpn`）、Android 端的 Gradle 依赖和 Flutter 插件内置的原生库，
/// 在 Android 构建期由 Gradle 自动生成到 APK 的 `assets/native_licenses.txt`，
/// 运行时通过原生通道读取。读取失败或在非 Android 平台时静默跳过，不影响应用运行。
void registerNativeLicenses({Future<String?> Function()? loader}) {
  final read = loader ?? _readNativeLicensesFromPlatform;
  LicenseRegistry.addLicense(() async* {
    final String? source;
    try {
      source = await read();
    } catch (_) {
      return;
    }
    if (source == null || source.isEmpty) return;
    yield* Stream.fromIterable(parseNativeLicenses(source));
  });
}
