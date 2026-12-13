import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/digests/sha256.dart';

import '../../../core/app_directories.dart';
import '../../../core/logging/app_log.dart';

/// 头像按地址和内容版本保存到文档目录，不按时间失效。
class ContributorAvatarStore {
  const ContributorAvatarStore();

  static final _log = AppLog.logger('shell.profile.contributors.avatar_store');

  Future<File> _file(String key) async {
    final base = await AppDirectories.applicationDocuments();
    final hash = SHA256Digest()
        .process(Uint8List.fromList(utf8.encode(key)))
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return File('${base.path}/about/avatars/$hash');
  }

  /// 没有缓存或存储不可用时返回 null。
  Future<Uint8List?> read(String key) async {
    try {
      final file = await _file(key);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (error, stackTrace) {
      _log.debug('cache.read_failed', error: error, stackTrace: stackTrace);
      return null;
    }
  }

  /// 只保存成功下载的头像；平台存储失败由日志记录。
  Future<void> save(String key, Uint8List bytes) async {
    try {
      final file = await _file(key);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    } catch (error, stackTrace) {
      _log.warning('cache.write_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 解码失败时移除对应内容版本，让下次加载重新下载。
  Future<void> remove(String key) async {
    try {
      final file = await _file(key);
      if (await file.exists()) await file.delete();
    } catch (error, stackTrace) {
      _log.warning('cache.remove_failed', error: error, stackTrace: stackTrace);
    }
  }
}
