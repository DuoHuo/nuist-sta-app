import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/digests/sha256.dart';

import '../../core/app_directories.dart';
import '../../core/logging/app_log.dart';
import '../../core/refresh/silent_refresh.dart';
import 'bulletin_models.dart';

/// 在应用文档目录中按分类分片保存公告缓存和订阅状态，并兼容旧单文件。
class BulletinStore {
  static final _log = AppLog.logger('bulletin.store');

  /// 创建公告存储，可注入应用目录解析器。
  BulletinStore({Future<Directory?> Function()? resolveDirectory})
    : _resolveDirectory = resolveDirectory ?? _applicationDirectory;

  static const _legacyFileName = 'announcements.json';
  static const _metaFileName = 'meta.json';
  static const _shardPrefix = 'announcements_';
  static const _shardSuffix = '.json';
  static const _schemaVersion = 2;

  /// 小体量 JSON 直接在当前 Isolate 编解码，避免短命 compute 往返开销。
  static const _computeDecodeCharThreshold = 32 * 1024;
  static const _computeEncodeItemThreshold = 60;

  final Future<Directory?> Function() _resolveDirectory;

  BulletinLocalData? _queuedData;
  List<Completer<void>> _queuedCompleters = [];
  Future<void>? _activeDrain;
  int _writeVersion = 0;

  // 记录当前目录已按分片格式成功落盘的快照，用于跳过未变更分类的重复序列化与写盘。
  String? _persistedDirectoryPath;
  BulletinSubscription? _persistedSubscription;
  List<Bulletin>? _persistedFeed;
  Map<String, Map<String, BulletinListPage>>? _persistedCategories;

  /// 仅供测试断言实际写入的分片文件次数。
  @visibleForTesting
  int shardWriteCountForTesting = 0;

  /// 仅供测试断言实际写入的元数据文件次数。
  @visibleForTesting
  int metaWriteCountForTesting = 0;

  static Future<Directory?> _applicationDirectory() async {
    try {
      return await AppDirectories.applicationDocuments();
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  Future<Directory?> _directory({required bool create}) async {
    try {
      final base = await _resolveDirectory();
      if (base == null) return null;
      final directory = Directory(
        '${base.path}${Platform.pathSeparator}announcements',
      );
      if (create && !await directory.exists()) {
        await directory.create(recursive: true);
      }
      return directory;
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  File _legacyFile(Directory directory) =>
      File('${directory.path}${Platform.pathSeparator}$_legacyFileName');

  File _metaFile(Directory directory) =>
      File('${directory.path}${Platform.pathSeparator}$_metaFileName');

  File _shardFile(Directory directory, String categoryKey) => File(
    '${directory.path}${Platform.pathSeparator}'
    '$_shardPrefix${shardFileSlugForTesting(categoryKey)}$_shardSuffix',
  );

  /// 将分类标识确定性编码为跨平台安全的小写文件名片段。
  @visibleForTesting
  static String shardFileSlugForTesting(String categoryKey) {
    if (categoryKey.isEmpty) return 'default';
    final buffer = StringBuffer();
    for (final unit in categoryKey.codeUnits) {
      // 仅原样保留小写字母、数字和连字符，大写字母走转义以避免大小写不敏感文件系统碰撞。
      final isSafeLowerAscii =
          (unit >= 0x30 && unit <= 0x39) ||
          (unit >= 0x61 && unit <= 0x7A) ||
          unit == 0x2D; // '-'
      if (isSafeLowerAscii) {
        buffer.writeCharCode(unit);
      } else {
        buffer
          ..write('_')
          ..write(unit.toRadixString(16))
          ..write('_');
      }
    }
    final slug = buffer.toString();
    if (slug.length <= 80) return slug;
    final digest = SHA256Digest().process(utf8.encode(categoryKey));
    final hex = digest
        .take(16)
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return 'h_$hex';
  }

  bool _canUpdatePersistedBaseline(int version) =>
      version == _writeVersion && _activeDrain == null && _queuedData == null;

  /// 读取本地数据；优先兼容未迁移的旧单文件，不可用时返回空数据。
  Future<BulletinLocalData> read() => _log.inSpan(() async {
    int? readVersion;
    try {
      await _waitForPendingSaves();
      readVersion = _writeVersion;
      final directory = await _directory(create: false);
      if (directory == null || !await directory.exists()) {
        return const BulletinLocalData();
      }
      final legacy = _legacyFile(directory);
      if (await legacy.exists()) {
        // 旧单文件仍存在时按旧格式读取，并重置增量基线以便下次保存时平滑迁移到分片格式。
        if (_canUpdatePersistedBaseline(readVersion)) {
          _resetPersistedState();
        }
        final raw = await legacy.readAsString();
        return await _decodeLocalDataAdaptive(raw);
      }
      final metaFile = _metaFile(directory);
      if (!await metaFile.exists()) {
        return const BulletinLocalData();
      }
      final metaRaw = await metaFile.readAsString();
      final metaJson = jsonDecode(metaRaw);
      if (metaJson is! Map<String, dynamic>) {
        throw const FormatException('公告元数据格式无效');
      }
      final subscription = BulletinSubscription.fromJson(
        metaJson['subscription'] is Map<String, dynamic>
            ? metaJson['subscription'] as Map<String, dynamic>
            : null,
      );
      final rawFeed = metaJson['feed'];
      final feed = [
        if (rawFeed is List)
          for (final item in rawFeed)
            if (item is Map<String, dynamic>) Bulletin.fromJson(item),
      ];
      final rawCategories = metaJson['categories'];
      final categoryKeys = [
        if (rawCategories is List)
          for (final entry in rawCategories.whereType<String>())
            if (entry.isNotEmpty) entry,
      ];

      final pages = <String, BulletinListPage>{};
      final loadedByCategory = <String, Map<String, BulletinListPage>>{};
      if (categoryKeys.isNotEmpty) {
        final shardResults = await Future.wait(
          categoryKeys.map((key) => _readCategoryShard(directory, key)),
        );
        for (var i = 0; i < categoryKeys.length; i++) {
          final shardPages = shardResults[i];
          if (shardPages != null && shardPages.isNotEmpty) {
            pages.addAll(shardPages);
            loadedByCategory[categoryKeys[i]] = shardPages;
          }
        }
      }

      if (_canUpdatePersistedBaseline(readVersion)) {
        if (loadedByCategory.length == categoryKeys.length) {
          _persistedDirectoryPath = directory.path;
          _persistedSubscription = subscription;
          _persistedFeed = List.unmodifiable(feed);
          _persistedCategories = {
            for (final entry in loadedByCategory.entries)
              entry.key: Map.unmodifiable(entry.value),
          };
        } else {
          _resetPersistedState();
        }
      }
      return BulletinLocalData(
        subscription: subscription,
        pages: pages,
        feed: feed,
      );
    } catch (error, stackTrace) {
      if (readVersion != null && _canUpdatePersistedBaseline(readVersion)) {
        _resetPersistedState();
      }
      _log.warning('cache.read_failed', error: error, stackTrace: stackTrace);
      return const BulletinLocalData();
    }
  });

  Future<Map<String, BulletinListPage>?> _readCategoryShard(
    Directory directory,
    String categoryKey,
  ) async {
    try {
      final file = _shardFile(directory, categoryKey);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      return await _decodeShardAdaptive(raw);
    } catch (error, stackTrace) {
      _log.warning(
        'cache.read_failed',
        fields: {'file_kind': 'bulletin_shard'},
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// 保存本地数据；串行合并连续写入，仅落盘发生变化的分类分片，存储不可用时安静降级。
  Future<void> save(BulletinLocalData data) {
    final completer = Completer<void>();
    _writeVersion++;
    _queuedData = data;
    _queuedCompleters.add(completer);
    _activeDrain ??= Future<void>.microtask(_drainSaves);
    return completer.future;
  }

  Future<void> _waitForPendingSaves() async {
    while (_activeDrain != null) {
      await _activeDrain;
    }
  }

  Future<void> _drainSaves() async {
    try {
      while (_queuedData != null) {
        final data = _queuedData!;
        final completers = _queuedCompleters;
        _queuedData = null;
        _queuedCompleters = [];
        try {
          await _writeSnapshot(data);
        } finally {
          for (final completer in completers) {
            if (!completer.isCompleted) completer.complete();
          }
        }
      }
    } finally {
      _activeDrain = null;
      if (_queuedData != null) {
        _activeDrain = Future<void>.microtask(_drainSaves);
      }
    }
  }

  Future<void> _writeSnapshot(BulletinLocalData data) => _log.inSpan(() async {
    try {
      final directory = await _directory(create: true);
      if (directory == null) return;
      final legacy = _legacyFile(directory);
      final legacyExists = await legacy.exists();
      if (legacyExists || _persistedDirectoryPath != directory.path) {
        _resetPersistedState();
      }

      final nextByCategory = _groupPagesByCategory(data.pages);
      final prevCategories = _persistedCategories;
      final changedCategories = <String>[];
      final removedCategories = <String>[];

      for (final entry in nextByCategory.entries) {
        final prev = prevCategories?[entry.key];
        if (!_categoryPagesEqual(prev, entry.value)) {
          changedCategories.add(entry.key);
        }
      }
      if (prevCategories != null) {
        for (final key in prevCategories.keys) {
          if (!nextByCategory.containsKey(key)) {
            removedCategories.add(key);
          }
        }
      }

      final categoriesChanged =
          prevCategories == null ||
          removedCategories.isNotEmpty ||
          nextByCategory.keys.any((key) => !prevCategories.containsKey(key));
      final metaChanged =
          prevCategories == null ||
          categoriesChanged ||
          !_subscriptionEqual(_persistedSubscription, data.subscription) ||
          !_bulletinListEqual(_persistedFeed, data.feed);

      if (changedCategories.isEmpty &&
          removedCategories.isEmpty &&
          !metaChanged &&
          !legacyExists) {
        return;
      }

      for (final categoryKey in changedCategories) {
        final categoryPages = nextByCategory[categoryKey]!;
        final encoded = await _encodeShardAdaptive(categoryKey, categoryPages);
        await _writeFileAtomically(_shardFile(directory, categoryKey), encoded);
        shardWriteCountForTesting++;
      }

      if (metaChanged) {
        final metaEncoded = jsonEncode({
          'version': _schemaVersion,
          'subscription': data.subscription.toJson(),
          'feed': [for (final item in data.feed) item.toJson()],
          'categories': nextByCategory.keys.toList(growable: false),
        });
        await _writeFileAtomically(_metaFile(directory), metaEncoded);
        metaWriteCountForTesting++;
      }

      for (final categoryKey in removedCategories) {
        await _deleteQuietly(_shardFile(directory, categoryKey));
      }
      if (prevCategories == null) {
        await _pruneOrphanShards(directory, nextByCategory.keys);
      }
      if (legacyExists) {
        await _deleteQuietly(legacy);
      }

      _persistedDirectoryPath = directory.path;
      _persistedSubscription = data.subscription;
      _persistedFeed = List.unmodifiable(data.feed);
      _persistedCategories = {
        for (final entry in nextByCategory.entries)
          entry.key: Map.unmodifiable(entry.value),
      };
    } catch (error, stackTrace) {
      _resetPersistedState();
      SilentRefresh.degradeCurrent(reason: 'cache_write_failed');
      AppLog.reportOutcome('degraded', reason: 'cache_write_failed');
      _log.warning(
        'cache.write_failed',
        fields: {'file_kind': _metaFileName, 'outcome': 'memory_fallback'},
        error: error,
        stackTrace: stackTrace,
      );
    }
  });

  Future<void> _writeFileAtomically(File target, String contents) async {
    final temp = File('${target.path}.tmp');
    try {
      await temp.writeAsString(contents);
      await temp.rename(target.path);
    } catch (_) {
      await _deleteQuietly(temp);
      rethrow;
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // 忽略清理失败，不影响主缓存读写。
    }
  }

  Future<void> _pruneOrphanShards(
    Directory directory,
    Iterable<String> activeCategories,
  ) async {
    final activeFileNames = {
      for (final key in activeCategories)
        '$_shardPrefix${shardFileSlugForTesting(key)}$_shardSuffix',
    };
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        final isShard =
            name.startsWith(_shardPrefix) && name.endsWith(_shardSuffix);
        final isShardTemp =
            name.startsWith(_shardPrefix) && name.endsWith('$_shardSuffix.tmp');
        if ((isShard && !activeFileNames.contains(name)) || isShardTemp) {
          await _deleteQuietly(entity);
        }
      }
    } on FileSystemException {
      // 忽略孤儿清理失败。
    }
  }

  void _resetPersistedState() {
    _persistedDirectoryPath = null;
    _persistedSubscription = null;
    _persistedFeed = null;
    _persistedCategories = null;
  }

  static Future<BulletinLocalData> _decodeLocalDataAdaptive(String raw) {
    if (raw.length < _computeDecodeCharThreshold) {
      return Future.value(_decodeLocalData(raw));
    }
    return compute(_decodeLocalData, raw, debugLabel: 'bulletin.decode_cache');
  }

  static Future<Map<String, BulletinListPage>> _decodeShardAdaptive(
    String raw,
  ) {
    if (raw.length < _computeDecodeCharThreshold) {
      return Future.value(_decodeShard(raw));
    }
    return compute(_decodeShard, raw, debugLabel: 'bulletin.decode_shard');
  }

  static Future<String> _encodeShardAdaptive(
    String categoryKey,
    Map<String, BulletinListPage> pages,
  ) {
    var totalItems = 0;
    for (final page in pages.values) {
      totalItems += page.items.length;
    }
    final payload = _ShardEncodePayload(categoryKey: categoryKey, pages: pages);
    if (totalItems < _computeEncodeItemThreshold) {
      return Future.value(_encodeShard(payload));
    }
    return compute(_encodeShard, payload, debugLabel: 'bulletin.encode_shard');
  }

  static Map<String, Map<String, BulletinListPage>> _groupPagesByCategory(
    Map<String, BulletinListPage> pages,
  ) {
    final grouped = <String, Map<String, BulletinListPage>>{};
    for (final entry in pages.entries) {
      final categoryKey = _categoryOfPageKey(entry.key);
      (grouped[categoryKey] ??= <String, BulletinListPage>{})[entry.key] =
          entry.value;
    }
    return grouped;
  }

  static String _categoryOfPageKey(String pageKey) {
    final separator = pageKey.indexOf('|');
    if (separator <= 0) return 'default';
    return pageKey.substring(0, separator);
  }

  static bool _categoryPagesEqual(
    Map<String, BulletinListPage>? previous,
    Map<String, BulletinListPage> next,
  ) {
    if (previous == null || previous.length != next.length) return false;
    for (final entry in next.entries) {
      final oldPage = previous[entry.key];
      if (oldPage == null || !_listPageEqual(oldPage, entry.value)) {
        return false;
      }
    }
    return true;
  }

  static bool _listPageEqual(BulletinListPage a, BulletinListPage b) {
    if (identical(a, b)) return true;
    return a.pageNumber == b.pageNumber &&
        a.nextUrl == b.nextUrl &&
        a.totalCount == b.totalCount &&
        _bulletinListEqual(a.items, b.items);
  }

  static bool _subscriptionEqual(
    BulletinSubscription? a,
    BulletinSubscription b,
  ) {
    if (a == null) return false;
    if (identical(a, b)) return true;
    return a.enabled == b.enabled &&
        a.topics.length == b.topics.length &&
        a.topics.containsAll(b.topics);
  }

  static bool _bulletinListEqual(List<Bulletin>? a, List<Bulletin> b) {
    if (a == null || a.length != b.length) return false;
    if (identical(a, b)) return true;
    for (var i = 0; i < a.length; i++) {
      if (!_bulletinEqual(a[i], b[i])) return false;
    }
    return true;
  }

  static bool _bulletinEqual(Bulletin a, Bulletin b) {
    if (identical(a, b)) return true;
    if (a.id != b.id ||
        a.title != b.title ||
        a.url != b.url ||
        a.officialCategory != b.officialCategory ||
        a.publisher != b.publisher ||
        a.publishedAt != b.publishedAt ||
        a.taggerVersion != b.taggerVersion ||
        a.actions.length != b.actions.length ||
        a.topicScores.length != b.topicScores.length) {
      return false;
    }
    for (var i = 0; i < a.actions.length; i++) {
      if (a.actions[i] != b.actions[i]) return false;
    }
    for (final entry in a.topicScores.entries) {
      if (b.topicScores[entry.key] != entry.value) return false;
    }
    return true;
  }
}

class _ShardEncodePayload {
  const _ShardEncodePayload({required this.categoryKey, required this.pages});

  final String categoryKey;
  final Map<String, BulletinListPage> pages;
}

// 编解码与模型构造可在后台完成；存储降级和日志仍由调用方处理。
BulletinLocalData _decodeLocalData(String raw) {
  final json = jsonDecode(raw);
  return BulletinLocalData.fromJson(json is Map<String, dynamic> ? json : null);
}

Map<String, BulletinListPage> _decodeShard(String raw) {
  final json = jsonDecode(raw);
  if (json is! Map<String, dynamic>) {
    throw const FormatException('公告分片格式无效');
  }
  final rawPages = json['pages'];
  final pages = <String, BulletinListPage>{};
  if (rawPages is Map) {
    for (final entry in rawPages.entries) {
      if (entry.value is Map<String, dynamic>) {
        pages[entry.key.toString()] = BulletinListPage.fromJson(
          entry.value as Map<String, dynamic>,
        );
      }
    }
  }
  return pages;
}

String _encodeShard(_ShardEncodePayload payload) => jsonEncode({
  'version': BulletinStore._schemaVersion,
  'category': payload.categoryKey,
  'pages': {
    for (final entry in payload.pages.entries) entry.key: entry.value.toJson(),
  },
});
