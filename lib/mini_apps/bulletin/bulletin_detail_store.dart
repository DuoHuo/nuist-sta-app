import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/digests/sha256.dart';

import '../../core/app_directories.dart';
import '../../core/logging/app_log.dart';
import 'bulletin_models.dart';

/// 本地正文快照及其缓存时间。
typedef CachedBulletinDetail = ({
  BulletinDetailDocument document,
  DateTime savedAt,
});

typedef _CacheEntryMeta = ({DateTime savedAt, int sizeBytes});

/// 缓存解析后的正文与附件链接，独立于列表及订阅数据。
class BulletinDetailStore {
  /// 可注入目录与时间，便于验证缓存淘汰及过期行为。
  BulletinDetailStore({
    Future<Directory?> Function()? resolveDirectory,
    DateTime Function()? now,
  }) : _resolveDirectory = resolveDirectory ?? AppDirectories.temporary,
       _now = now ?? DateTime.now;

  static final _log = AppLog.logger('bulletin.detail_store');

  /// 本地快照的最长保留时间。
  static const retention = Duration(days: 7);
  static const _maxEntries = 24;
  static const _maxEntryBytes = 512 * 1024;

  /// 小体量正文直接在当前 Isolate 编解码，大文档才下沉到 compute。
  static const _computeDecodeByteThreshold = 32 * 1024;
  static const _computeEncodeCharThreshold = 16 * 1024;

  static final _entryName = RegExp(r'^[a-f0-9]{64}\.json$');
  final Future<Directory?> Function() _resolveDirectory;
  final DateTime Function() _now;
  Future<void> _pendingWrite = Future.value();

  String? _createdDirectoryPath;
  String? _indexedDirectoryPath;
  Map<String, _CacheEntryMeta>? _index;

  /// 仅供测试断言目录全量扫描与 stat 次数，验证首次懒加载后不再扫盘。
  @visibleForTesting
  int directoryScanCountForTesting = 0;

  Future<Directory?> _directory() async {
    final root = await _resolveDirectory();
    if (root == null) return null;
    return Directory(
      '${root.path}${Platform.pathSeparator}bulletin_details_v1',
    );
  }

  String _keyFor(Uri uri) {
    final bytes = SHA256Digest().process(utf8.encode(uri.toString()));
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  File _fileForKey(Directory directory, String key) =>
      File('${directory.path}${Platform.pathSeparator}$key.json');

  /// 读取仍在保留期内的正文；缓存丢失或损坏时当作未命中。
  Future<CachedBulletinDetail?> read(Uri uri) => _log.inSpan(() async {
    Directory? directory;
    String? key;
    try {
      directory = await _directory();
      if (directory == null) return null;
      key = _keyFor(uri);
      final file = _fileForKey(directory, key);
      final now = _now();

      final index = _indexedDirectoryPath == directory.path ? _index : null;
      DateTime savedAt;
      if (index != null) {
        final meta = index[key];
        if (meta == null ||
            meta.sizeBytes > _maxEntryBytes ||
            now.difference(meta.savedAt) >= retention) {
          return null;
        }
        savedAt = meta.savedAt;
      } else {
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file ||
            stat.size > _maxEntryBytes ||
            now.difference(stat.modified) >= retention) {
          return null;
        }
        savedAt = stat.modified;
      }

      final bytes = await file.readAsBytes();
      if (bytes.length > _maxEntryBytes) return null;
      final document = await _decodeDetailAdaptive(bytes);
      return (document: document, savedAt: savedAt);
    } on FileSystemException catch (error) {
      // 系统主动清理临时缓存时同步移除失效索引条目。
      if (directory != null &&
          key != null &&
          _indexedDirectoryPath == directory.path) {
        _index?.remove(key);
      }
      _log.debug(
        'cache.read_failed',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    } catch (error) {
      _log.debug(
        'cache.read_failed',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  });

  /// 保存有效正文；限制单篇大小，保留最近写入的有限篇数。
  Future<void> save(Uri uri, BulletinDetailDocument document) {
    if (document.isEmpty) return Future.value();
    return _pendingWrite = _pendingWrite.then(
      (_) => _log.inSpan(() async {
        try {
          final directory = await _directory();
          if (directory == null) return;
          final data = await _encodeDetailAdaptive(document);
          if (data.length > _maxEntryBytes) return;
          if (_createdDirectoryPath != directory.path) {
            await directory.create(recursive: true);
            _createdDirectoryPath = directory.path;
          }
          final key = _keyFor(uri);
          final file = _fileForKey(directory, key);
          final savedAt = _now();
          try {
            await _writeEntryAtomically(file, data, savedAt);
          } on PathNotFoundException {
            // 临时缓存目录可能已被系统整目录清理：重置失效内存索引、重建目录并重试写入一次。
            _resetDirectoryState();
            await directory.create(recursive: true);
            _createdDirectoryPath = directory.path;
            await _writeEntryAtomically(file, data, savedAt);
          }

          final index = await _ensureIndex(directory, now: savedAt);
          index[key] = (savedAt: savedAt, sizeBytes: data.length);
          await _pruneFromIndex(directory, index, now: savedAt);
        } catch (error) {
          _resetDirectoryState();
          _log.warning(
            'cache.write_failed',
            fields: {'error_type': error.runtimeType.toString()},
          );
        }
      }),
    );
  }

  Future<void> _writeEntryAtomically(
    File file,
    List<int> data,
    DateTime savedAt,
  ) async {
    final temp = File('${file.path}.tmp');
    try {
      await temp.writeAsBytes(data);
      await temp.setLastModified(savedAt);
      await temp.rename(file.path);
    } catch (_) {
      await _deleteQuietly(temp);
      rethrow;
    }
  }

  void _resetDirectoryState() {
    _createdDirectoryPath = null;
    _indexedDirectoryPath = null;
    _index = null;
  }

  /// 首次访问目录时懒加载一次内存索引并顺带清理残留临时文件与过期条目。
  Future<Map<String, _CacheEntryMeta>> _ensureIndex(
    Directory directory, {
    required DateTime now,
  }) async {
    final cached = _index;
    if (cached != null && _indexedDirectoryPath == directory.path) {
      return cached;
    }
    directoryScanCountForTesting++;
    final loaded = <String, _CacheEntryMeta>{};
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if (name.endsWith('.tmp') &&
          _entryName.hasMatch(name.substring(0, name.length - 4))) {
        // 写入串行，剩下的临时文件均来自中断的旧写入。
        await _deleteQuietly(entity);
        continue;
      }
      if (!_entryName.hasMatch(name)) continue;
      final stat = await entity.stat();
      if (stat.size > _maxEntryBytes ||
          now.difference(stat.modified) >= retention) {
        await _deleteQuietly(entity);
      } else {
        final key = name.substring(0, name.length - 5);
        loaded[key] = (savedAt: stat.modified, sizeBytes: stat.size);
      }
    }
    _indexedDirectoryPath = directory.path;
    _index = loaded;
    return loaded;
  }

  Future<void> _pruneFromIndex(
    Directory directory,
    Map<String, _CacheEntryMeta> index, {
    required DateTime now,
  }) async {
    final expiredKeys = [
      for (final entry in index.entries)
        if (entry.value.sizeBytes > _maxEntryBytes ||
            now.difference(entry.value.savedAt) >= retention)
          entry.key,
    ];
    for (final key in expiredKeys) {
      index.remove(key);
      await _deleteQuietly(_fileForKey(directory, key));
    }

    if (index.length <= _maxEntries) return;
    final entries = index.entries.toList(growable: false)
      ..sort((a, b) => b.value.savedAt.compareTo(a.value.savedAt));
    for (final entry in entries.skip(_maxEntries)) {
      index.remove(entry.key);
      await _deleteQuietly(_fileForKey(directory, entry.key));
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // 文件可能已被系统清理，忽略即可。
    }
  }

  static Future<List<int>> _encodeDetailAdaptive(
    BulletinDetailDocument document,
  ) {
    if (!_exceedsEncodeThreshold(document)) {
      return Future.value(_encodeDetail(document));
    }
    return compute(
      _encodeDetail,
      document,
      debugLabel: 'bulletin.encode_detail_cache',
    );
  }

  static Future<BulletinDetailDocument> _decodeDetailAdaptive(List<int> bytes) {
    if (bytes.length < _computeDecodeByteThreshold) {
      return Future.value(_decodeDetail(bytes));
    }
    return compute(
      _decodeDetail,
      bytes,
      debugLabel: 'bulletin.decode_detail_cache',
    );
  }

  static bool _exceedsEncodeThreshold(BulletinDetailDocument document) {
    var chars = 0;
    for (final block in document.blocks) {
      chars +=
          block.text.length + block.altText.length + (block.url?.length ?? 0);
      for (final item in block.items) {
        chars += item.length;
        if (chars >= _computeEncodeCharThreshold) return true;
      }
      if (chars >= _computeEncodeCharThreshold) return true;
    }
    for (final item in document.attachments) {
      chars += item.name.length + item.url.length;
      if (chars >= _computeEncodeCharThreshold) return true;
    }
    return false;
  }
}

List<int> _encodeDetail(BulletinDetailDocument document) => utf8.encode(
  jsonEncode({
    'blocks': [
      for (final block in document.blocks)
        {
          'kind': block.kind.name,
          if (block.text.isNotEmpty) 'text': block.text,
          if (block.items.isNotEmpty) 'items': block.items,
          if (block.url != null) 'url': block.url,
          if (block.altText.isNotEmpty) 'altText': block.altText,
          if (block.level != 0) 'level': block.level,
          if (block.centered) 'centered': true,
        },
    ],
    'attachments': [
      for (final item in document.attachments)
        {'name': item.name, 'url': item.url},
    ],
  }),
);

BulletinDetailDocument _decodeDetail(List<int> bytes) {
  final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final document = BulletinDetailDocument(
    blocks: List.unmodifiable([
      for (final raw in json['blocks'] as List<dynamic>)
        _decodeBlock(raw as Map<String, dynamic>),
    ]),
    attachments: List.unmodifiable([
      for (final raw in json['attachments'] as List<dynamic>)
        BulletinAttachment(
          name: raw['name'] as String,
          url: raw['url'] as String,
        ),
    ]),
  );
  if (document.isEmpty) throw const FormatException('缓存正文为空');
  return document;
}

BulletinDetailBlock _decodeBlock(Map<String, dynamic> json) {
  final kind = BulletinDetailBlockKind.values.byName(json['kind'] as String);
  final url = json['url'] as String?;
  if (kind == BulletinDetailBlockKind.image && url == null) {
    throw const FormatException('缓存图片缺少地址');
  }
  return BulletinDetailBlock(
    kind: kind,
    text: json['text'] as String? ?? '',
    items: List.unmodifiable(
      (json['items'] as List<dynamic>? ?? const []).cast<String>(),
    ),
    url: url,
    altText: json['altText'] as String? ?? '',
    level: json['level'] as int? ?? 0,
    centered: json['centered'] as bool? ?? false,
  );
}
