import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'pu_models.dart';

/// PU 会话与活动缓存的本机存储。
class PuStore {
  static const _storage = FlutterSecureStorage();
  static const _key = 'pu_web_session';

  static Future<File> _cacheFile() async => File(
    '${(await getApplicationSupportDirectory()).path}/pu_activity_cache.json',
  );

  /// 从安全存储读取会话。
  static Future<String?> readSession() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  /// 将当前登录态写入本机，活动缓存单独维护。
  static Future<void> saveSession(PuSession session) => _storage.write(
    key: _key,
    value: jsonEncode({'token': session.token, 'sid': session.schoolId}),
  );

  /// 读取活动和学时缓存。
  static Future<String?> readCache() async {
    try {
      final file = await _cacheFile();
      return await file.exists() ? await file.readAsString() : null;
    } catch (_) {
      return null;
    }
  }

  /// 保存缓存并将令牌单独写入安全存储。
  static Future<void> save(PuSession session, String payload) async {
    try {
      final file = await _cacheFile();
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(payload, flush: true);
      await temp.rename(file.path);
      await saveSession(session);
    } catch (_) {
      return;
    }
  }

  /// 清除会话与缓存；失败由账号页提示，保留当前登录状态。
  static Future<void> clear() async {
    try {
      final file = await _cacheFile();
      if (await file.exists()) await file.delete();
      final temp = File('${file.path}.tmp');
      if (await temp.exists()) await temp.delete();
      await _storage.delete(key: _key);
    } catch (_) {
      rethrow;
    }
  }
}
