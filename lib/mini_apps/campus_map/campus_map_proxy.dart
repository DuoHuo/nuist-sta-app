import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/digests/sha256.dart';

import '../../core/app_directories.dart';
import '../../core/logging/app_log.dart';

/// 校园地图单源本地环回反向代理，配合分层磁盘缓存与内存元数据索引使用。
///
/// 仅监听 `127.0.0.1` 随机端口并严格锁定上游原点：MapLibre 原生引擎、实拍图片
/// `NetworkImage` 与三维模型 `WebView` 都通过本代理经 `CampusTransport`（含内置
/// 校园 VPN）拉取数据，从而在不连接校园网时也可正常使用校园地图。
class CampusMapProxy {
  CampusMapProxy({
    required this._dio,
    required Uri upstreamOrigin,
    Future<Directory?> Function()? cacheDirectoryProvider,
    this.maxCacheBytes = 64 * 1024 * 1024,
    DateTime Function()? now,
  }) : _upstreamOrigin = _normalizeOrigin(upstreamOrigin),
       _cacheDirectoryProvider =
           cacheDirectoryProvider ?? _defaultCacheDirectory,
       _now = now ?? DateTime.now;

  static final _log = AppLog.logger('campus_map.proxy');

  /// 允许代理转发的地图后端路径前缀（SSRF 防护与最小出口白名单）。
  static const allowedPrefixes = [
    '/martin/',
    '/glyphs/',
    '/admin/',
    '/photos/',
    '/models/',
    '/api/v1/',
  ];

  /// 各类资源的分层缓存时限（公开常量以便调用方与测试对齐预期）。
  static const glyphFreshTtl = Duration(days: 7);
  static const glyphStaleTtl = Duration(days: 30);
  static const spriteFreshTtl = Duration(hours: 1);
  static const spriteStaleTtl = Duration(hours: 24);
  static const spriteOfflineTtl = Duration(days: 7);
  static const vectorTileFreshTtl = Duration(minutes: 15);
  static const vectorTileStaleTtl = Duration(hours: 24);
  static const vectorTileOfflineTtl = Duration(days: 7);
  static const photoFreshTtl = Duration(hours: 1);
  static const photoStaleTtl = Duration(hours: 24);
  static const photoOfflineTtl = Duration(days: 7);
  static const modelFreshTtl = Duration(hours: 6);
  static const modelStaleTtl = Duration(days: 3);
  static const modelOfflineTtl = Duration(days: 14);

  static const _smallEntryMaxBytes = 4 * 1024 * 1024;
  static const _photoEntryMaxBytes = 8 * 1024 * 1024;
  static const _modelEntryMaxBytes = 16 * 1024 * 1024;
  static const _maxCacheIdMemoEntries = 2048;
  static const _streamFlushIntervalBytes = 512 * 1024;
  static const _maxStreamWaitRounds = 2;

  static const _glyphPolicy = _CachePolicy(
    freshTtl: glyphFreshTtl,
    staleTtl: glyphStaleTtl,
    maxOfflineTtl: glyphStaleTtl,
    maxEntryBytes: _smallEntryMaxBytes,
    useConditional: false,
    revalidateInBackground: true,
    streamLarge: false,
  );
  static const _spritePolicy = _CachePolicy(
    freshTtl: spriteFreshTtl,
    staleTtl: spriteStaleTtl,
    maxOfflineTtl: spriteOfflineTtl,
    maxEntryBytes: _smallEntryMaxBytes,
    useConditional: true,
    revalidateInBackground: true,
    streamLarge: false,
  );
  static const _vectorTilePolicy = _CachePolicy(
    freshTtl: vectorTileFreshTtl,
    staleTtl: vectorTileStaleTtl,
    maxOfflineTtl: vectorTileOfflineTtl,
    maxEntryBytes: _smallEntryMaxBytes,
    useConditional: true,
    revalidateInBackground: true,
    streamLarge: false,
  );
  static const _photoPolicy = _CachePolicy(
    freshTtl: photoFreshTtl,
    staleTtl: photoStaleTtl,
    maxOfflineTtl: photoOfflineTtl,
    maxEntryBytes: _photoEntryMaxBytes,
    useConditional: true,
    revalidateInBackground: true,
    streamLarge: true,
  );
  static const _modelPolicy = _CachePolicy(
    freshTtl: modelFreshTtl,
    staleTtl: modelStaleTtl,
    maxOfflineTtl: modelOfflineTtl,
    maxEntryBytes: _modelEntryMaxBytes,
    useConditional: true,
    revalidateInBackground: true,
    streamLarge: true,
  );

  static const _strippedHeaders = {
    'content-encoding',
    'content-length',
    'transfer-encoding',
    'connection',
    'keep-alive',
    'upgrade',
    'te',
    'trailer',
    'proxy-authenticate',
    'proxy-authorization',
    'set-cookie',
  };
  static const _safeCopiedHeaders = [
    'content-type',
    'cache-control',
    'etag',
    'last-modified',
    'vary',
  ];
  static final _modelApiPathPattern = RegExp(
    r'^/api/v1/buildings/[^/]+/model$',
  );

  final Dio _dio;
  final Uri _upstreamOrigin;
  final Future<Directory?> Function() _cacheDirectoryProvider;
  final int maxCacheBytes;
  final DateTime Function() _now;

  HttpServer? _server;
  Uri? _origin;
  Future<Uri>? _starting;
  bool _closed = false;

  final Set<CancelToken> _activeTokens = {};
  final Map<String, Future<_ProxyReply>> _inFlight = {};
  final Map<String, _InFlightStream> _inFlightStreams = {};
  final Map<String, Future<void>> _bgRevalidating = {};

  Future<Directory?>? _cacheDirFuture;
  Future<Directory?>? _indexLoadFuture;
  final LinkedHashMap<String, _CacheIndexEntry> _index = LinkedHashMap();
  int _totalCacheBytes = 0;
  final LinkedHashMap<String, String> _cacheIdMemo = LinkedHashMap();
  final Map<String, int> _activeBodyReads = {};
  final Map<String, Completer<void>> _bodyReadIdle = {};
  final Map<String, Future<void>> _idLocks = {};
  final Set<Future<void>> _pendingWrites = {};
  int _tempSeq = 0;

  /// 仅供测试在缓存文件读句柄释放前注入同步点，复现淘汰与并发重写竞态。
  @visibleForTesting
  Future<void> Function(String cacheId)? debugBeforeBodyReadLeave;

  /// 当前内存缓存索引中的条目数，供测试检查。
  @visibleForTesting
  int get cachedEntryCount => _index.length;

  /// 当前内存缓存索引记录的磁盘正文总字节数，供测试检查。
  @visibleForTesting
  int get cachedTotalBytes => _totalCacheBytes;

  /// 等待当前所有后台验证与缓存写盘完成，供测试在读取或清理缓存目录前同步使用。
  @visibleForTesting
  Future<void> waitForCacheWrites() async {
    while (_bgRevalidating.isNotEmpty ||
        _inFlightStreams.isNotEmpty ||
        _pendingWrites.isNotEmpty ||
        _idLocks.isNotEmpty) {
      final tasks = <Future<void>>[
        ..._bgRevalidating.values,
        ..._inFlightStreams.values.map((flight) => flight.future),
        ..._pendingWrites,
        ..._idLocks.values,
      ];
      if (tasks.isEmpty) break;
      await Future.wait(tasks);
    }
  }

  /// 等待当前所有在途流式响应完成落盘与索引提交（不等待后台验证或受活跃读阻塞的延迟删除）。
  @visibleForTesting
  Future<void> waitForInFlightStreams() async {
    while (_inFlightStreams.isNotEmpty) {
      final tasks = _inFlightStreams.values
          .map((flight) => flight.future)
          .toList();
      if (tasks.isEmpty) break;
      await Future.wait(tasks);
    }
  }

  void _trackWrite(Future<void> task) {
    late final Future<void> tracked;
    tracked = task.whenComplete(() => _pendingWrites.remove(tracked));
    _pendingWrites.add(tracked);
  }

  /// 按缓存条目 id 串行化磁盘写入与删除操作，完成后自动清理队列节点防止泄漏。
  Future<T> _withIdLock<T>(String id, Future<T> Function() action) {
    final previous = _idLocks[id];
    final completer = Completer<void>();
    final current = completer.future;
    _idLocks[id] = current;

    return () async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        return await action();
      } finally {
        if (identical(_idLocks[id], current)) {
          _idLocks.remove(id);
        }
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    }();
  }

  /// 当前已绑定的本地代理根地址；未启动或已关闭时为 null。
  Uri? get origin => _origin;

  static Uri _normalizeOrigin(Uri uri) {
    final normalized = Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
    return Uri.parse('${normalized.origin}/');
  }

  static Future<Directory?> _defaultCacheDirectory() async {
    try {
      final dir = await AppDirectories.temporary();
      return Directory('${dir.path}/campus_map_proxy_cache');
    } catch (_) {
      return null;
    }
  }

  /// 判断请求路径是否落在允许的地图资源前缀内，并拒绝路径穿越与协议相对路径。
  static bool isAllowedPath(String rawPath) {
    if (rawPath.isEmpty || rawPath.contains('\\') || rawPath.startsWith('//')) {
      return false;
    }
    final decoded = () {
      try {
        return Uri.decodeComponent(rawPath);
      } catch (_) {
        return rawPath;
      }
    }();
    if (decoded.contains('\\') || decoded.startsWith('//')) {
      return false;
    }
    final segments = rawPath.split('/');
    final decodedSegments = decoded.split('/');
    if (segments.contains('..') ||
        segments.contains('.') ||
        decodedSegments.contains('..') ||
        decodedSegments.contains('.')) {
      return false;
    }
    final normalized = Uri(path: rawPath).normalizePath().path;
    if (normalized != rawPath) return false;
    return allowedPrefixes.any(normalized.startsWith);
  }

  static bool _sameOrigin(Uri a, Uri b) =>
      a.scheme == b.scheme && a.host == b.host && a.port == b.port;

  /// 将与地图后端同源且路径允许的 URI 改写为本地代理地址；其余情况原样返回。
  static Uri rewriteUri(
    Uri uri, {
    required Uri upstreamOrigin,
    required Uri proxyOrigin,
  }) {
    final normalizedUpstream = _normalizeOrigin(upstreamOrigin);
    if (!_sameOrigin(uri, normalizedUpstream)) return uri;
    if (!isAllowedPath(uri.path)) return uri;
    return uri.replace(
      scheme: proxyOrigin.scheme,
      host: proxyOrigin.host,
      port: proxyOrigin.port,
    );
  }

  /// 将 MapLibre 样式 JSON 中同源的瓦片/字形/精灵图/数据源改写为本地代理地址。
  static String rewriteStyleJson(
    String styleString, {
    required Uri upstreamOrigin,
    required Uri proxyOrigin,
  }) {
    if (!styleString.trimLeft().startsWith('{')) return styleString;
    final Object? decoded;
    try {
      decoded = jsonDecode(styleString);
    } on FormatException {
      return styleString;
    }
    if (decoded is! Map) return styleString;
    final style = Map<String, dynamic>.from(decoded);
    final normalizedUpstream = _normalizeOrigin(upstreamOrigin);

    String rewriteUrlString(String value) {
      final parsed = Uri.tryParse(value);
      if (parsed == null || !parsed.hasScheme || !parsed.hasAuthority) {
        return value;
      }
      final rewritten = rewriteUri(
        parsed,
        upstreamOrigin: normalizedUpstream,
        proxyOrigin: proxyOrigin,
      );
      return rewritten.toString().replaceAll('%7B', '{').replaceAll('%7D', '}');
    }

    if (style['glyphs'] is String) {
      style['glyphs'] = rewriteUrlString(style['glyphs'] as String);
    }
    final sprite = style['sprite'];
    if (sprite is String) {
      style['sprite'] = rewriteUrlString(sprite);
    } else if (sprite is List) {
      style['sprite'] = [
        for (final entry in sprite)
          if (entry is Map && entry['url'] is String)
            {
              ...Map<String, dynamic>.from(entry),
              'url': rewriteUrlString(entry['url'] as String),
            }
          else
            entry,
      ];
    }
    if (style['sources'] is Map) {
      final sources = <String, dynamic>{};
      for (final entry in (style['sources'] as Map).entries) {
        final key = entry.key.toString();
        final rawSource = entry.value;
        if (rawSource is! Map) {
          sources[key] = rawSource;
          continue;
        }
        final source = Map<String, dynamic>.from(rawSource);
        if (source['tiles'] is List) {
          source['tiles'] = [
            for (final tile in source['tiles'] as List)
              if (tile is String) rewriteUrlString(tile) else tile,
          ];
        }
        if (source['url'] is String) {
          source['url'] = rewriteUrlString(source['url'] as String);
        }
        if (source['data'] is String) {
          source['data'] = rewriteUrlString(source['data'] as String);
        }
        sources[key] = source;
      }
      style['sources'] = sources;
    }
    return jsonEncode(style);
  }

  /// 单飞绑定 `127.0.0.1` 随机端口并返回代理根地址，同时后台预热磁盘缓存索引。
  Future<Uri> start() {
    if (_closed) {
      throw StateError('校园地图本地代理已关闭');
    }
    final current = _origin;
    if (current != null) return Future.value(current);
    final pending = _starting;
    if (pending != null) return pending;

    late final Future<Uri> future;
    future = () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.autoCompress = false;
      if (_closed) {
        await server.close(force: true);
        throw StateError('校园地图本地代理已关闭');
      }
      _server = server;
      final bound = Uri(
        scheme: 'http',
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
      );
      _origin = bound;
      unawaited(_ensureIndexLoaded());
      server.listen(
        (request) => unawaited(_handleRequest(request)),
        onError: (Object error, StackTrace stackTrace) {
          _log.warning(
            'proxy.server_error',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );
      return bound;
    }();
    _starting = future.whenComplete(() {
      if (identical(_starting, future)) _starting = null;
    });
    return _starting!;
  }

  /// 关闭代理服务并取消全部在途上游请求。
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _origin = null;
    _starting = null;
    final tokens = List<CancelToken>.of(_activeTokens);
    _activeTokens.clear();
    for (final token in tokens) {
      if (!token.isCancelled) token.cancel('proxy closed');
    }
    _inFlight.clear();
    final flights = List<_InFlightStream>.of(_inFlightStreams.values);
    _inFlightStreams.clear();
    for (final flight in flights) {
      if (!flight.completer.isCompleted) {
        flight.completer.complete(_InFlightStreamResult.retryable);
      }
    }
    _bgRevalidating.clear();
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  static const desktopAssets = {
    '/desktop/map.html': 'text/html; charset=utf-8',
    '/desktop/maplibre-gl.js': 'text/javascript; charset=utf-8',
    '/desktop/maplibre-gl.css': 'text/css; charset=utf-8',
    '/desktop/campus.js': 'text/javascript; charset=utf-8',
  };

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (_closed) {
        response.statusCode = HttpStatus.serviceUnavailable;
        await response.close();
        return;
      }
      final method = request.method.toUpperCase();
      if (method != 'GET' && method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
        await response.close();
        return;
      }
      final rawUri = request.requestedUri;
      final path = rawUri.path;
      // 桌面地图以本机代理为同源站点，固定资源表不接受任意文件路径。
      if (Platform.isWindows &&
          rawUri.origin == _origin?.origin &&
          desktopAssets.containsKey(path)) {
        final data = await rootBundle.load(
          'assets/map/windows/${path.split('/').last}',
        );
        response.headers.set('Content-Type', desktopAssets[path]!);
        response.headers.set('X-Content-Type-Options', 'nosniff');
        response.headers.set(
          'Content-Security-Policy',
          "default-src 'none'; script-src 'self'; worker-src blob:; connect-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'",
        );
        if (method == 'GET') {
          response.add(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        }
        await response.close();
        return;
      }
      if (!isAllowedPath(path)) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
      final targetUri = _upstreamOrigin.replace(
        path: path,
        query: rawUri.hasQuery ? rawUri.query : null,
      );
      final cachePolicy = method == 'GET' ? _cachePolicyFor(path) : null;

      // 大媒体资源（照片与 3D 模型）走流式转发与流式磁盘缓存，避免整包驻留 Dart 堆。
      if (method == 'GET' && cachePolicy != null && cachePolicy.streamLarge) {
        final cacheKey = _cacheKeyFor(targetUri);
        await _handleStreamableGet(response, targetUri, cacheKey, cachePolicy);
        return;
      }

      final reply = method == 'GET'
          ? await _dedupedGet(targetUri, cachePolicy)
          : await _fetchUpstream(targetUri, method: 'HEAD');
      if (_closed) {
        response.statusCode = HttpStatus.serviceUnavailable;
        await response.close();
        return;
      }
      response.statusCode = reply.statusCode;
      for (final entry in reply.headers.entries) {
        response.headers.set(entry.key, entry.value);
      }
      if (method == 'HEAD' ||
          reply.statusCode == HttpStatus.noContent ||
          reply.statusCode == HttpStatus.notModified) {
        await response.close();
        return;
      }
      response.contentLength = reply.body.length;
      response.add(reply.body);
      await response.close();
    } catch (error, stackTrace) {
      if (!_closed) {
        _log.warning(
          'proxy.upstream_failed',
          fields: {'path': request.requestedUri.path},
          error: error,
          stackTrace: stackTrace,
        );
      }
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {
        // 连接可能已由客户端关闭。
      }
    }
  }

  String _cacheKeyFor(Uri targetUri) => targetUri.hasQuery
      ? '${targetUri.path}?${targetUri.query}'
      : targetUri.path;

  Future<_ProxyReply> _dedupedGet(Uri targetUri, _CachePolicy? policy) {
    final key = _cacheKeyFor(targetUri);
    final existing = _inFlight[key];
    if (existing != null) return existing;
    late final Future<_ProxyReply> pending;
    pending = _getWithCache(targetUri, key, policy).whenComplete(() {
      if (identical(_inFlight[key], pending)) {
        _inFlight.remove(key);
      }
    });
    _inFlight[key] = pending;
    return pending;
  }

  Future<_ProxyReply> _getWithCache(
    Uri targetUri,
    String cacheKey,
    _CachePolicy? policy,
  ) async {
    final now = _now();
    _CachedEntry? cached;
    String? cacheId;
    if (policy != null && maxCacheBytes > 0) {
      cacheId = _cacheId(cacheKey);
      cached = await _readSmallCache(cacheId);
      if (cached != null) {
        final state = policy.freshness(cached.meta, now);
        if (state == _CacheFreshness.fresh) {
          return cached.toReply();
        }
        if (state == _CacheFreshness.stale && policy.revalidateInBackground) {
          _scheduleBackgroundSmallRevalidate(
            targetUri,
            cacheKey,
            cacheId,
            policy,
            cached.meta,
          );
          return cached.toReply();
        }
      }
    }

    final headers = _conditionalHeaders(policy, cached?.meta);
    try {
      final upstream = await _fetchUpstream(
        targetUri,
        method: 'GET',
        extraHeaders: headers.isEmpty ? null : headers,
      );
      final responseNow = _now();
      if (upstream.statusCode == HttpStatus.notModified &&
          cached != null &&
          cacheId != null) {
        final refreshedMeta = cached.meta.refreshed(
          responseNow,
          upstream.headers,
        );
        _scheduleMetaUpdate(
          cacheId,
          refreshedMeta,
          expectedCurrent: cached.meta,
        );
        return _ProxyReply(
          statusCode: refreshedMeta.statusCode,
          headers: refreshedMeta.headers,
          body: cached.body,
        );
      }
      if ((upstream.statusCode == HttpStatus.notFound ||
              upstream.statusCode == HttpStatus.gone) &&
          cached != null &&
          cacheId != null) {
        _scheduleCacheDelete(cacheId);
        return upstream;
      }
      if (upstream.statusCode >= 500 &&
          cached != null &&
          policy != null &&
          policy.canFallbackOffline(cached.meta, responseNow)) {
        return cached.toReply();
      }
      if (policy != null &&
          cacheId != null &&
          maxCacheBytes > 0 &&
          upstream.statusCode == HttpStatus.ok &&
          upstream.body.length <= _effectiveMaxEntryBytes(policy) &&
          !_hasNoStore(upstream.headers)) {
        final meta = _CacheIndexEntry(
          id: cacheId,
          statusCode: upstream.statusCode,
          headers: upstream.headers,
          savedAtMs: responseNow.millisecondsSinceEpoch,
          size: upstream.body.length,
        );
        _scheduleCacheWrite(cacheId, meta, upstream.body);
      }
      return upstream;
    } catch (_) {
      if (cached != null &&
          policy != null &&
          policy.canFallbackOffline(cached.meta, _now())) {
        return cached.toReply();
      }
      rethrow;
    }
  }

  /// 大资源（`/photos/`、`/models/`）流式读取/转发与后台 SWR 更新。
  Future<void> _handleStreamableGet(
    HttpResponse response,
    Uri targetUri,
    String cacheKey,
    _CachePolicy policy,
  ) async {
    final id = _cacheId(cacheKey);
    final dir = maxCacheBytes > 0 ? await _ensureIndexLoaded() : null;

    // 1. 优先尝试内存索引命中，直接从磁盘流式回写。
    var meta = dir != null ? _touchIndex(id) : null;
    if (meta != null && dir != null) {
      final state = policy.freshness(meta, _now());
      if (state == _CacheFreshness.fresh) {
        final outcome = await _tryStreamCachedFile(response, dir, id, meta);
        if (outcome != _StreamCacheOutcome.miss) {
          return;
        }
        meta = null;
      } else if (state == _CacheFreshness.stale &&
          policy.revalidateInBackground) {
        final outcome = await _tryStreamCachedFile(response, dir, id, meta);
        if (outcome == _StreamCacheOutcome.served) {
          _scheduleBackgroundStreamRevalidate(
            targetUri,
            cacheKey,
            id,
            policy,
            meta,
          );
          return;
        }
        if (outcome == _StreamCacheOutcome.abortedAfterHeaders) {
          return;
        }
        meta = null;
      }
    }

    // 2. 若同 key 正有其他请求在流式下载落盘，循环等待 leader 完成并复用磁盘缓存，
    //    前序 leader 失败时重新竞争单一新 leader，避免多等待者同时穿透雪崩；
    //    明确不可缓存或超过最大等待轮数时直接回源，避免死循环空等。
    var waitRounds = 0;
    _InFlightStream? activeFlight;
    while (true) {
      final pending = _inFlightStreams[cacheKey];
      if (pending == null) {
        final flight = _InFlightStream();
        _inFlightStreams[cacheKey] = flight;
        activeFlight = flight;
        break;
      }
      if (waitRounds >= _maxStreamWaitRounds) {
        break;
      }
      waitRounds++;
      pending.waiters++;
      _InFlightStreamResult outcome;
      try {
        outcome = await pending.future;
      } catch (_) {
        outcome = _InFlightStreamResult.retryable;
      } finally {
        pending.waiters--;
      }
      if (_closed) {
        response.statusCode = HttpStatus.serviceUnavailable;
        await response.close();
        return;
      }
      if (outcome == _InFlightStreamResult.cached && dir != null) {
        final afterMeta = _touchIndex(id);
        if (afterMeta != null) {
          final afterState = policy.freshness(afterMeta, _now());
          if (afterState == _CacheFreshness.fresh ||
              afterState == _CacheFreshness.stale) {
            final cacheOutcome = await _tryStreamCachedFile(
              response,
              dir,
              id,
              afterMeta,
            );
            if (cacheOutcome != _StreamCacheOutcome.miss) {
              return;
            }
          }
        }
      }
      if (outcome == _InFlightStreamResult.uncacheable) {
        break;
      }
      meta = dir != null ? _touchIndex(id) : null;
    }

    // 3. 同步向上游发起流式请求（超期条目携带条件头），边转发边 tee 落盘。
    var result = _InFlightStreamResult.retryable;
    try {
      result = await _streamFromUpstream(
        response,
        targetUri,
        dir,
        id,
        policy,
        meta,
        activeFlight: activeFlight,
      );
    } finally {
      if (activeFlight != null) {
        if (identical(_inFlightStreams[cacheKey], activeFlight)) {
          _inFlightStreams.remove(cacheKey);
        }
        if (!activeFlight.completer.isCompleted) {
          activeFlight.completer.complete(result);
        }
      }
    }
  }

  Future<_InFlightStreamResult> _streamFromUpstream(
    HttpResponse response,
    Uri targetUri,
    Directory? dir,
    String id,
    _CachePolicy policy,
    _CacheIndexEntry? staleMeta, {
    _InFlightStream? activeFlight,
  }) async {
    final headers = _conditionalHeaders(policy, staleMeta);
    final token = CancelToken();
    _activeTokens.add(token);
    var responseStarted = false;
    var canFallbackStale = staleMeta != null;
    final hadConnectionInfo = response.connectionInfo != null;
    var clientDisconnected = false;
    var responseClosing = false;
    var streamingBody = false;
    var abortedEarly = false;
    IOSink? cacheSink;
    File? tempFile;
    var cacheAborted = false;

    void handleClientDisconnect() {
      // dart:io HttpResponse 在对端断开（FIN/RST）时可能以正常值而非异常完成 done；
      // 只要尚未主动调用 response.close()，done 完成即代表客户端提前断连。
      if (responseClosing) return;
      clientDisconnected = true;
      if (streamingBody &&
          !(cacheSink != null &&
              !cacheAborted &&
              (activeFlight?.hasWaiters ?? false))) {
        abortedEarly = true;
        if (!token.isCancelled) token.cancel('client disconnected');
      }
    }

    unawaited(
      response.done.then<void>(
        (_) => handleClientDisconnect(),
        onError: (Object _) => handleClientDisconnect(),
      ),
    );

    try {
      final upstream = await _dio.request<ResponseBody>(
        targetUri.toString(),
        cancelToken: token,
        options: Options(
          method: 'GET',
          headers: headers.isEmpty ? null : headers,
          responseType: ResponseType.stream,
          validateStatus: (status) => status != null && status < 600,
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 60),
          extra: const {
            'idempotent': true,
            'followRedirects': true,
            'sameHostOnly': true,
          },
        ),
      );
      final body = upstream.data;
      final status = upstream.statusCode ?? HttpStatus.badGateway;
      final sanitized = _sanitizeResponseHeaders(upstream.headers);
      final responseNow = _now();

      if (status == HttpStatus.notModified &&
          staleMeta != null &&
          dir != null) {
        unawaited(_drainQuietly(body));
        final refreshed = staleMeta.refreshed(responseNow, sanitized);
        final cacheOutcome = await _tryStreamCachedFile(
          response,
          dir,
          id,
          refreshed,
        );
        if (cacheOutcome == _StreamCacheOutcome.served) {
          _scheduleMetaUpdate(id, refreshed, expectedCurrent: staleMeta);
          return _InFlightStreamResult.cached;
        }
        if (cacheOutcome == _StreamCacheOutcome.abortedAfterHeaders) {
          // 写头后失败：若为磁盘错误 _tryStreamCachedFile 已清理，客户端断连则保留完好缓存。
          return _InFlightStreamResult.retryable;
        }
        // 本地 .bin 缺失或长度不符：确保旧索引与 .meta.json 已清理，再走无条件全量拉取。
        if (_index.containsKey(id)) {
          _scheduleCacheDelete(id);
        }
        canFallbackStale = false;
        _activeTokens.remove(token);
        return await _streamFromUpstream(
          response,
          targetUri,
          dir,
          id,
          policy,
          null,
          activeFlight: activeFlight,
        );
      }

      if ((status == HttpStatus.notFound || status == HttpStatus.gone) &&
          staleMeta != null) {
        _scheduleCacheDelete(id);
      }

      if (status >= 500 &&
          staleMeta != null &&
          dir != null &&
          policy.canFallbackOffline(staleMeta, responseNow)) {
        // 先校验并尝试流式读取旧缓存；仅在已消费响应时才排空上游单订阅流，
        // 避免 .bin 缺失回退透传 5xx 时因重复监听 body.stream 抛出 StateError。
        final cacheOutcome = await _tryStreamCachedFile(
          response,
          dir,
          id,
          staleMeta,
        );
        if (cacheOutcome != _StreamCacheOutcome.miss) {
          unawaited(_drainQuietly(body));
          return _InFlightStreamResult.retryable;
        }
      }

      if (_closed) {
        unawaited(_drainQuietly(body));
        responseClosing = true;
        try {
          response.statusCode = HttpStatus.serviceUnavailable;
          await response.close();
        } catch (_) {}
        return _InFlightStreamResult.retryable;
      }

      responseStarted = true;
      response.statusCode = status;
      for (final entry in sanitized.entries) {
        response.headers.set(entry.key, entry.value);
      }
      final upstreamLength = _safeUpstreamContentLength(upstream.headers);
      if (upstreamLength != null && status != HttpStatus.noContent) {
        response.contentLength = upstreamLength;
      }

      if (status == HttpStatus.noContent ||
          status == HttpStatus.notModified ||
          body == null) {
        if (body != null) {
          unawaited(_drainQuietly(body));
        }
        responseClosing = true;
        try {
          await response.close();
        } catch (_) {}
        return status >= 500
            ? _InFlightStreamResult.retryable
            : _InFlightStreamResult.uncacheable;
      }

      final shouldCache =
          dir != null &&
          maxCacheBytes > 0 &&
          status == HttpStatus.ok &&
          !_hasNoStore(sanitized) &&
          (upstreamLength == null ||
              upstreamLength <= _effectiveMaxEntryBytes(policy));
      if (shouldCache) {
        tempFile = File('${dir.path}/$id.bin.${_nextTempSuffix()}.tmp');
        try {
          cacheSink = tempFile.openWrite();
        } catch (_) {
          cacheSink = null;
          tempFile = null;
        }
      }

      var receivedBytes = 0;
      var responseBuffered = 0;
      var cacheBuffered = 0;
      streamingBody = true;
      await for (final chunk in body.stream) {
        if (_closed) {
          abortedEarly = true;
          break;
        }
        receivedBytes += chunk.length;
        if (!clientDisconnected &&
            hadConnectionInfo &&
            response.connectionInfo == null) {
          clientDisconnected = true;
        }
        if (!clientDisconnected) {
          try {
            response.add(chunk);
            responseBuffered += chunk.length;
            if (responseBuffered >= _streamFlushIntervalBytes) {
              responseBuffered = 0;
              await response.flush();
            }
            // dart:io _HttpOutgoing 会静默吞掉 HttpResponse 的 SocketException，
            // 但底层 _HttpConnection 会关闭 socket 使 connectionInfo 立刻变为 null。
            if (hadConnectionInfo && response.connectionInfo == null) {
              clientDisconnected = true;
            }
          } catch (_) {
            clientDisconnected = true;
          }
        }
        if (cacheSink != null && !cacheAborted) {
          if (receivedBytes <= _effectiveMaxEntryBytes(policy)) {
            try {
              cacheSink.add(chunk);
              cacheBuffered += chunk.length;
              if (cacheBuffered >= _streamFlushIntervalBytes) {
                cacheBuffered = 0;
                await cacheSink.flush();
              }
            } catch (_) {
              cacheAborted = true;
              await _discardTempSink(cacheSink, tempFile);
              cacheSink = null;
              tempFile = null;
            }
          } else {
            cacheAborted = true;
            await _discardTempSink(cacheSink, tempFile);
            cacheSink = null;
            tempFile = null;
          }
        }
        if (clientDisconnected) {
          final keepForWaiters =
              cacheSink != null &&
              !cacheAborted &&
              (activeFlight?.hasWaiters ?? false);
          if (!keepForWaiters) {
            abortedEarly = true;
            if (!token.isCancelled) token.cancel('client disconnected');
            break;
          }
        }
      }
      streamingBody = false;

      // 隔离客户端关闭异常，避免已读完响应后因客户端断开摧毁待提交的临时缓存。
      responseClosing = true;
      try {
        await response.close();
      } catch (_) {
        clientDisconnected = true;
      }

      final lengthValid =
          upstreamLength == null || receivedBytes == upstreamLength;
      if (!abortedEarly &&
          !_closed &&
          !token.isCancelled &&
          lengthValid &&
          dir != null &&
          cacheSink != null &&
          tempFile != null &&
          !cacheAborted) {
        final sinkToCommit = cacheSink;
        final fileToCommit = tempFile;
        cacheSink = null;
        tempFile = null;
        var committed = false;
        try {
          await sinkToCommit.close();
          final meta = _CacheIndexEntry(
            id: id,
            statusCode: status,
            headers: sanitized,
            savedAtMs: _now().millisecondsSinceEpoch,
            size: receivedBytes,
          );
          // 在同步释放 _inFlightStreams 门闩前先提交落盘，使并发等待方能立即命中磁盘缓存。
          committed = await _commitStreamedCache(dir, id, fileToCommit, meta);
        } catch (_) {
          await _discardTempSink(null, fileToCommit);
        }
        return committed
            ? _InFlightStreamResult.cached
            : _InFlightStreamResult.uncacheable;
      } else {
        await _discardTempSink(cacheSink, tempFile);
        cacheSink = null;
        tempFile = null;
        if (abortedEarly ||
            _closed ||
            token.isCancelled ||
            status >= 500 ||
            !lengthValid) {
          return _InFlightStreamResult.retryable;
        }
        return _InFlightStreamResult.uncacheable;
      }
    } catch (_) {
      streamingBody = false;
      await _discardTempSink(cacheSink, tempFile);
      cacheSink = null;
      tempFile = null;
      if (!responseStarted &&
          canFallbackStale &&
          staleMeta != null &&
          dir != null &&
          policy.canFallbackOffline(staleMeta, _now())) {
        final cacheOutcome = await _tryStreamCachedFile(
          response,
          dir,
          id,
          staleMeta,
        );
        if (cacheOutcome != _StreamCacheOutcome.miss) {
          return _InFlightStreamResult.retryable;
        }
      }
      if (responseStarted) {
        responseClosing = true;
        try {
          await response.close();
        } catch (_) {}
        if (clientDisconnected) {
          return _InFlightStreamResult.retryable;
        }
      }
      rethrow;
    } finally {
      _activeTokens.remove(token);
    }
  }

  Future<_StreamCacheOutcome> _tryStreamCachedFile(
    HttpResponse response,
    Directory dir,
    String id,
    _CacheIndexEntry meta,
  ) async {
    final bodyFile = File('${dir.path}/$id.bin');
    _enterBodyRead(id);
    var responseStarted = false;
    try {
      final stat = await bodyFile.stat();
      if (stat.type != FileSystemEntityType.file || stat.size != meta.size) {
        _scheduleCacheDelete(id);
        return _StreamCacheOutcome.miss;
      }
      responseStarted = true;
      response.statusCode = meta.statusCode;
      for (final entry in meta.headers.entries) {
        response.headers.set(entry.key, entry.value);
      }
      response.contentLength = meta.size;
      await response.addStream(bodyFile.openRead());
      final hook = debugBeforeBodyReadLeave;
      if (hook != null) {
        await hook(id);
      }
      await response.close();
      return _StreamCacheOutcome.served;
    } on FileSystemException {
      _scheduleCacheDelete(id);
      if (!responseStarted) {
        return _StreamCacheOutcome.miss;
      }
      try {
        await response.close();
      } catch (_) {}
      return _StreamCacheOutcome.abortedAfterHeaders;
    } catch (_) {
      if (!responseStarted) {
        return _StreamCacheOutcome.miss;
      }
      try {
        await response.close();
      } catch (_) {}
      return _StreamCacheOutcome.abortedAfterHeaders;
    } finally {
      _leaveBodyRead(id);
    }
  }

  void _scheduleBackgroundSmallRevalidate(
    Uri targetUri,
    String cacheKey,
    String id,
    _CachePolicy policy,
    _CacheIndexEntry currentMeta,
  ) {
    if (_closed || _bgRevalidating.containsKey(cacheKey)) return;
    late final Future<void> task;
    task =
        () async {
          try {
            final headers = _conditionalHeaders(policy, currentMeta);
            final upstream = await _fetchUpstream(
              targetUri,
              method: 'GET',
              extraHeaders: headers.isEmpty ? null : headers,
            );
            if (_closed) return;
            final responseNow = _now();
            if (upstream.statusCode == HttpStatus.notModified) {
              _scheduleMetaUpdate(
                id,
                currentMeta.refreshed(responseNow, upstream.headers),
                expectedCurrent: currentMeta,
              );
              return;
            }
            if (upstream.statusCode == HttpStatus.notFound ||
                upstream.statusCode == HttpStatus.gone) {
              _scheduleCacheDelete(id);
              return;
            }
            if (upstream.statusCode == HttpStatus.ok &&
                upstream.body.length <= _effectiveMaxEntryBytes(policy) &&
                !_hasNoStore(upstream.headers)) {
              final meta = _CacheIndexEntry(
                id: id,
                statusCode: upstream.statusCode,
                headers: upstream.headers,
                savedAtMs: responseNow.millisecondsSinceEpoch,
                size: upstream.body.length,
              );
              _scheduleCacheWrite(id, meta, upstream.body);
            }
          } catch (error) {
            if (!_closed) {
              _log.debug(
                'proxy.swr_revalidate_failed',
                fields: {'path': targetUri.path, 'error': error.runtimeType},
              );
            }
          }
        }().whenComplete(() {
          if (identical(_bgRevalidating[cacheKey], task)) {
            _bgRevalidating.remove(cacheKey);
          }
        });
    _bgRevalidating[cacheKey] = task;
  }

  void _scheduleBackgroundStreamRevalidate(
    Uri targetUri,
    String cacheKey,
    String id,
    _CachePolicy policy,
    _CacheIndexEntry currentMeta,
  ) {
    if (_closed || _bgRevalidating.containsKey(cacheKey)) return;
    late final Future<void> task;
    task =
        () async {
          final token = CancelToken();
          _activeTokens.add(token);
          IOSink? sink;
          File? tempFile;
          try {
            final dir = await _ensureIndexLoaded();
            if (dir == null || _closed) return;
            final headers = _conditionalHeaders(policy, currentMeta);
            final upstream = await _dio.request<ResponseBody>(
              targetUri.toString(),
              cancelToken: token,
              options: Options(
                method: 'GET',
                headers: headers.isEmpty ? null : headers,
                responseType: ResponseType.stream,
                validateStatus: (status) => status != null && status < 600,
                sendTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(seconds: 60),
                extra: const {
                  'idempotent': true,
                  'followRedirects': true,
                  'sameHostOnly': true,
                },
              ),
            );
            final body = upstream.data;
            final status = upstream.statusCode ?? HttpStatus.badGateway;
            final sanitized = _sanitizeResponseHeaders(upstream.headers);
            final responseNow = _now();
            if (status == HttpStatus.notModified) {
              unawaited(_drainQuietly(body));
              _scheduleMetaUpdate(
                id,
                currentMeta.refreshed(responseNow, sanitized),
                expectedCurrent: currentMeta,
              );
              return;
            }
            if (status == HttpStatus.notFound || status == HttpStatus.gone) {
              unawaited(_drainQuietly(body));
              _scheduleCacheDelete(id);
              return;
            }
            if (status != HttpStatus.ok ||
                body == null ||
                _hasNoStore(sanitized)) {
              unawaited(_drainQuietly(body));
              return;
            }
            final upstreamLength = _safeUpstreamContentLength(upstream.headers);
            if (upstreamLength != null &&
                upstreamLength > _effectiveMaxEntryBytes(policy)) {
              unawaited(_drainQuietly(body));
              return;
            }
            final activeFile = File(
              '${dir.path}/$id.bin.${_nextTempSuffix()}.tmp',
            );
            final activeSink = activeFile.openWrite();
            tempFile = activeFile;
            sink = activeSink;
            var writtenBytes = 0;
            var cacheBuffered = 0;
            await for (final chunk in body.stream) {
              if (_closed) {
                await _discardTempSink(activeSink, activeFile);
                sink = null;
                tempFile = null;
                return;
              }
              writtenBytes += chunk.length;
              if (writtenBytes > _effectiveMaxEntryBytes(policy)) {
                await _discardTempSink(activeSink, activeFile);
                sink = null;
                tempFile = null;
                return;
              }
              activeSink.add(chunk);
              cacheBuffered += chunk.length;
              if (cacheBuffered >= _streamFlushIntervalBytes) {
                cacheBuffered = 0;
                await activeSink.flush();
              }
            }
            if (upstreamLength != null && writtenBytes != upstreamLength) {
              await _discardTempSink(activeSink, activeFile);
              sink = null;
              tempFile = null;
              return;
            }
            await activeSink.close();
            sink = null;
            tempFile = null;
            final meta = _CacheIndexEntry(
              id: id,
              statusCode: status,
              headers: sanitized,
              savedAtMs: _now().millisecondsSinceEpoch,
              size: writtenBytes,
            );
            await _commitStreamedCache(dir, id, activeFile, meta);
          } catch (error) {
            await _discardTempSink(sink, tempFile);
            if (!_closed) {
              _log.debug(
                'proxy.swr_stream_revalidate_failed',
                fields: {'path': targetUri.path, 'error': error.runtimeType},
              );
            }
          } finally {
            _activeTokens.remove(token);
          }
        }().whenComplete(() {
          if (identical(_bgRevalidating[cacheKey], task)) {
            _bgRevalidating.remove(cacheKey);
          }
        });
    _bgRevalidating[cacheKey] = task;
  }

  Map<String, dynamic> _conditionalHeaders(
    _CachePolicy? policy,
    _CacheIndexEntry? meta,
  ) {
    if (policy == null || !policy.useConditional || meta == null) {
      return const {};
    }
    final etag = meta.etag;
    if (etag != null && etag.isNotEmpty) {
      return {'If-None-Match': etag};
    }
    final lastModified = meta.lastModified;
    if (lastModified != null && lastModified.isNotEmpty) {
      return {'If-Modified-Since': lastModified};
    }
    return const {};
  }

  Future<_ProxyReply> _fetchUpstream(
    Uri targetUri, {
    required String method,
    Map<String, dynamic>? extraHeaders,
  }) async {
    final token = CancelToken();
    _activeTokens.add(token);
    try {
      final response = await _dio.request<List<int>>(
        targetUri.toString(),
        cancelToken: token,
        options: Options(
          method: method,
          headers: extraHeaders,
          responseType: ResponseType.bytes,
          validateStatus: (status) => status != null && status < 600,
          sendTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 45),
          extra: const {
            'idempotent': true,
            'followRedirects': true,
            'sameHostOnly': true,
          },
        ),
      );
      final status = response.statusCode ?? HttpStatus.badGateway;
      final headers = _sanitizeResponseHeaders(response.headers);
      final rawData = response.data;
      var bytes = rawData == null
          ? Uint8List(0)
          : (rawData is Uint8List ? rawData : Uint8List.fromList(rawData));
      if (method == 'GET' &&
          status == HttpStatus.ok &&
          _modelApiPathPattern.hasMatch(targetUri.path) &&
          (headers['content-type']?.toLowerCase().contains('json') ?? false)) {
        bytes = _rewriteModelPayloadOrigins(bytes);
      }
      return _ProxyReply(statusCode: status, headers: headers, body: bytes);
    } finally {
      _activeTokens.remove(token);
    }
  }

  Map<String, String> _sanitizeResponseHeaders(Headers raw) {
    final result = <String, String>{};
    for (final name in _safeCopiedHeaders) {
      if (_strippedHeaders.contains(name)) continue;
      final value = raw.value(name);
      if (value != null && value.isNotEmpty) {
        result[name] = value;
      }
    }
    return result;
  }

  static int? _safeUpstreamContentLength(Headers raw) {
    // 若上游响应带压缩编码，Dio 解压后的真实长度与原始 content-length 不同，不可透传。
    final encoding = raw.value('content-encoding');
    if (encoding != null && encoding.isNotEmpty && encoding != 'identity') {
      return null;
    }
    final lengthText = raw.value('content-length');
    if (lengthText == null || lengthText.isEmpty) return null;
    final parsed = int.tryParse(lengthText.trim());
    return parsed != null && parsed >= 0 ? parsed : null;
  }

  int _effectiveMaxEntryBytes(_CachePolicy policy) =>
      maxCacheBytes < policy.maxEntryBytes
      ? maxCacheBytes
      : policy.maxEntryBytes;

  static bool _hasNoStore(Map<String, String> headers) {
    final control = headers['cache-control'];
    if (control == null || control.isEmpty) return false;
    for (final token in control.split(',')) {
      if (token.trim().toLowerCase() == 'no-store') return true;
    }
    return false;
  }

  static Future<void> _drainQuietly(ResponseBody? body) async {
    if (body == null) return;
    try {
      await body.stream.drain<void>();
    } catch (_) {
      // 忽略排空过程中的传输异常。
    }
  }

  static Future<void> _discardTempSink(IOSink? sink, File? file) async {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    if (file != null) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// 防止 `model-viewer.js` 因后端返回绝对线上 URL 而触发 `url.origin !== location.origin`。
  Uint8List _rewriteModelPayloadOrigins(Uint8List bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return bytes;
      final payload = Map<String, dynamic>.from(decoded);
      var changed = false;

      Object? rewriteField(Object? value) {
        if (value is! String) return value;
        final uri = Uri.tryParse(value);
        if (uri == null ||
            !uri.hasScheme ||
            !uri.hasAuthority ||
            !_sameOrigin(uri, _upstreamOrigin)) {
          return value;
        }
        changed = true;
        return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
      }

      void rewriteNode(Map<String, dynamic> node) {
        if (node['url'] != null) {
          node['url'] = rewriteField(node['url']);
        }
        if (node['floors'] is List) {
          final updated = <dynamic>[];
          for (final entry in node['floors'] as List) {
            if (entry is Map) {
              final floor = Map<String, dynamic>.from(entry);
              floor['url'] = rewriteField(floor['url']);
              updated.add(floor);
            } else {
              updated.add(entry);
            }
          }
          node['floors'] = updated;
        }
      }

      if (payload['data'] is Map) {
        final data = Map<String, dynamic>.from(payload['data'] as Map);
        rewriteNode(data);
        payload['data'] = data;
      } else {
        rewriteNode(payload);
      }
      if (!changed) return bytes;
      return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    } catch (_) {
      return bytes;
    }
  }

  _CachePolicy? _cachePolicyFor(String path) {
    if (path.startsWith('/glyphs/')) {
      return _glyphPolicy;
    }
    if (path.startsWith('/admin/vendor/sprite/') ||
        path.startsWith('/martin/sprite/')) {
      return _spritePolicy;
    }
    if (path.startsWith('/martin/campus/')) {
      return _vectorTilePolicy;
    }
    if (path.startsWith('/photos/')) {
      return _photoPolicy;
    }
    if (path.startsWith('/models/')) {
      return _modelPolicy;
    }
    return null;
  }

  Future<Directory?> _cacheDirectory() {
    return _cacheDirFuture ??= () async {
      try {
        final dir = await _cacheDirectoryProvider();
        if (dir == null) return null;
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        return dir;
      } catch (_) {
        return null;
      }
    }();
  }

  /// 启动时一次性扫描缓存目录并加载至内存索引，后续所有查询与 LRU 淘汰均为 O(1) 内存操作。
  Future<Directory?> _ensureIndexLoaded() {
    return _indexLoadFuture ??= () async {
      final dir = await _cacheDirectory();
      if (dir == null) return null;
      try {
        final bins = <String, ({File file, int size, DateTime modified})>{};
        final metas = <String, File>{};
        final cleanups = <Future<void>>[];
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          final name = entity.uri.pathSegments.isEmpty
              ? entity.path
              : entity.uri.pathSegments.last;
          if (name.endsWith('.tmp')) {
            cleanups.add(_deleteQuietly(entity));
            continue;
          }
          if (name.endsWith('.bin')) {
            final id = name.substring(0, name.length - 4);
            final stat = await entity.stat();
            bins[id] = (file: entity, size: stat.size, modified: stat.modified);
          } else if (name.endsWith('.meta.json')) {
            final id = name.substring(0, name.length - 10);
            metas[id] = entity;
          }
        }

        final loaded = <({int sortKey, _CacheIndexEntry entry})>[];
        for (final pair in bins.entries) {
          final id = pair.key;
          final metaFile = metas.remove(id);
          if (metaFile == null) {
            cleanups.add(_deleteQuietly(pair.value.file));
            continue;
          }
          final parsed = await _parseMetaFile(metaFile, id, pair.value.size);
          if (parsed == null) {
            cleanups.add(_deleteQuietly(pair.value.file));
            cleanups.add(_deleteQuietly(metaFile));
            continue;
          }
          loaded.add((sortKey: parsed.savedAtMs, entry: parsed));
        }
        // 清理没有对应 .bin 的孤儿元数据文件。
        for (final orphanMeta in metas.values) {
          cleanups.add(_deleteQuietly(orphanMeta));
        }
        if (cleanups.isNotEmpty) {
          await Future.wait(cleanups);
        }

        loaded.sort((a, b) => a.sortKey.compareTo(b.sortKey));
        for (final item in loaded) {
          _putIndexEntry(item.entry);
        }
        await _evictOverflow(dir, waitForDisk: true);
      } catch (_) {
        // 索引初始化异常不影响代理回源。
      }
      return dir;
    }();
  }

  Future<_CacheIndexEntry?> _parseMetaFile(
    File metaFile,
    String id,
    int diskBodySize,
  ) async {
    try {
      final raw = jsonDecode(await metaFile.readAsString());
      if (raw is! Map) return null;
      final status = raw['status'];
      final savedAtMs = raw['savedAtMs'];
      final rawHeaders = raw['headers'];
      if (status is! int || savedAtMs is! int || rawHeaders is! Map) {
        return null;
      }
      final recordedSize = raw['size'];
      if (recordedSize != null &&
          (recordedSize is! int || recordedSize != diskBodySize)) {
        return null;
      }
      final headers = <String, String>{
        for (final e in rawHeaders.entries)
          if (e.value != null) e.key.toString(): e.value.toString(),
      };
      return _CacheIndexEntry(
        id: id,
        statusCode: status,
        headers: headers,
        savedAtMs: savedAtMs,
        size: diskBodySize,
      );
    } catch (_) {
      return null;
    }
  }

  String _cacheId(String key) {
    final cached = _cacheIdMemo.remove(key);
    if (cached != null) {
      _cacheIdMemo[key] = cached;
      return cached;
    }
    final digest = SHA256Digest().process(Uint8List.fromList(utf8.encode(key)));
    final buffer = StringBuffer();
    for (final b in digest) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    final id = buffer.toString();
    if (_cacheIdMemo.length >= _maxCacheIdMemoEntries) {
      _cacheIdMemo.remove(_cacheIdMemo.keys.first);
    }
    _cacheIdMemo[key] = id;
    return id;
  }

  String _nextTempSuffix() => '${++_tempSeq}_${_now().microsecondsSinceEpoch}';

  _CacheIndexEntry? _touchIndex(String id) {
    final entry = _index.remove(id);
    if (entry != null) {
      _index[id] = entry;
    }
    return entry;
  }

  void _putIndexEntry(_CacheIndexEntry entry) {
    final previous = _index.remove(entry.id);
    if (previous != null) {
      _totalCacheBytes -= previous.size;
    }
    _index[entry.id] = entry;
    _totalCacheBytes += entry.size;
  }

  _CacheIndexEntry? _evictIndexEntry(String id) {
    final removed = _index.remove(id);
    if (removed != null) {
      _totalCacheBytes -= removed.size;
      if (_totalCacheBytes < 0) _totalCacheBytes = 0;
    }
    return removed;
  }

  void _enterBodyRead(String id) {
    _activeBodyReads[id] = (_activeBodyReads[id] ?? 0) + 1;
  }

  void _leaveBodyRead(String id) {
    final count = (_activeBodyReads[id] ?? 0) - 1;
    if (count <= 0) {
      _activeBodyReads.remove(id);
      final waiter = _bodyReadIdle.remove(id);
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete();
      }
    } else {
      _activeBodyReads[id] = count;
    }
  }

  Future<void> _waitForBodyReads(String id) async {
    while ((_activeBodyReads[id] ?? 0) > 0) {
      final waiter = _bodyReadIdle.putIfAbsent(id, Completer<void>.new);
      await waiter.future;
    }
  }

  Future<_CachedEntry?> _readSmallCache(String id) async {
    final dir = await _ensureIndexLoaded();
    if (dir == null) return null;
    final meta = _touchIndex(id);
    if (meta == null) return null;
    final bodyFile = File('${dir.path}/$id.bin');
    _enterBodyRead(id);
    try {
      final body = await bodyFile.readAsBytes();
      if (body.length != meta.size) {
        _scheduleCacheDelete(id);
        return null;
      }
      return _CachedEntry(meta: meta, body: body);
    } catch (_) {
      _scheduleCacheDelete(id);
      return null;
    } finally {
      _leaveBodyRead(id);
    }
  }

  void _scheduleCacheWrite(String id, _CacheIndexEntry meta, Uint8List body) {
    if (_closed || maxCacheBytes <= 0) return;
    _trackWrite(_writeFullCache(id, meta, body));
  }

  /// 304 Not Modified 专属刷新：仅更新仍存在于索引中的条目与轻量 `.meta.json`，绝不重写 `.bin`。
  void _scheduleMetaUpdate(
    String id,
    _CacheIndexEntry refreshedMeta, {
    _CacheIndexEntry? expectedCurrent,
  }) {
    if (_closed || maxCacheBytes <= 0) return;
    final current = _index[id];
    if (current == null) return;
    if (expectedCurrent != null && !identical(current, expectedCurrent)) {
      return;
    }
    _putIndexEntry(refreshedMeta);
    _trackWrite(_writeMetaOnly(id, refreshedMeta));
  }

  void _scheduleCacheDelete(String id) {
    _evictIndexEntry(id);
    _trackWrite(_deleteCacheEntry(id));
  }

  Future<void> _writeFullCache(
    String id,
    _CacheIndexEntry meta,
    Uint8List body,
  ) async {
    if (_closed || maxCacheBytes <= 0) return;
    Directory? dirToEvict;
    await _withIdLock(id, () async {
      if (_closed || maxCacheBytes <= 0) return;
      File? bodyTemp;
      File? metaTemp;
      File? bodyFile;
      File? metaFile;
      var bodyRenamed = false;
      try {
        final dir = await _ensureIndexLoaded();
        if (dir == null || _closed) return;
        final suffix = _nextTempSuffix();
        bodyTemp = File('${dir.path}/$id.bin.$suffix.tmp');
        metaTemp = File('${dir.path}/$id.meta.$suffix.tmp');
        bodyFile = File('${dir.path}/$id.bin');
        metaFile = File('${dir.path}/$id.meta.json');

        await bodyTemp.writeAsBytes(body);
        await metaTemp.writeAsString(jsonEncode(meta.toJson()));
        await _waitForBodyReads(id);
        if (_closed) {
          await _deleteQuietly(bodyTemp);
          await _deleteQuietly(metaTemp);
          bodyTemp = null;
          metaTemp = null;
          return;
        }
        await bodyTemp.rename(bodyFile.path);
        bodyTemp = null;
        bodyRenamed = true;
        await metaTemp.rename(metaFile.path);
        metaTemp = null;
        _putIndexEntry(meta);
        dirToEvict = dir;
      } catch (_) {
        if (bodyRenamed) {
          _evictIndexEntry(id);
          if (bodyFile != null) await _deleteQuietly(bodyFile);
          if (metaFile != null) await _deleteQuietly(metaFile);
        }
        if (bodyTemp != null) await _deleteQuietly(bodyTemp);
        if (metaTemp != null) await _deleteQuietly(metaTemp);
      }
    });
    final evictDir = dirToEvict;
    if (evictDir != null) {
      await _evictOverflow(evictDir);
    }
  }

  Future<void> _writeMetaOnly(String id, _CacheIndexEntry meta) {
    return _withIdLock(id, () async {
      if (_closed || maxCacheBytes <= 0 || !identical(_index[id], meta)) return;
      File? metaTemp;
      try {
        final dir = await _ensureIndexLoaded();
        if (dir == null || _closed || !identical(_index[id], meta)) return;
        final bodyFile = File('${dir.path}/$id.bin');
        final stat = await bodyFile.stat();
        if (stat.type != FileSystemEntityType.file || stat.size != meta.size) {
          _evictIndexEntry(id);
          await _deleteQuietly(File('${dir.path}/$id.meta.json'));
          return;
        }
        final suffix = _nextTempSuffix();
        metaTemp = File('${dir.path}/$id.meta.$suffix.tmp');
        final metaFile = File('${dir.path}/$id.meta.json');

        await metaTemp.writeAsString(jsonEncode(meta.toJson()));
        if (_closed || !identical(_index[id], meta)) {
          await _deleteQuietly(metaTemp);
          metaTemp = null;
          return;
        }
        await metaTemp.rename(metaFile.path);
        metaTemp = null;
      } catch (_) {
        if (metaTemp != null) await _deleteQuietly(metaTemp);
      }
    });
  }

  Future<bool> _commitStreamedCache(
    Directory dir,
    String id,
    File bodyTemp,
    _CacheIndexEntry meta,
  ) async {
    final committed = await _withIdLock(id, () async {
      File? metaTemp;
      final bodyFile = File('${dir.path}/$id.bin');
      final metaFile = File('${dir.path}/$id.meta.json');
      var bodyRenamed = false;
      try {
        if (_closed || maxCacheBytes <= 0) {
          await _deleteQuietly(bodyTemp);
          return false;
        }
        final suffix = _nextTempSuffix();
        metaTemp = File('${dir.path}/$id.meta.$suffix.tmp');

        await metaTemp.writeAsString(jsonEncode(meta.toJson()));
        await _waitForBodyReads(id);
        if (_closed) {
          await _deleteQuietly(bodyTemp);
          await _deleteQuietly(metaTemp);
          metaTemp = null;
          return false;
        }
        await bodyTemp.rename(bodyFile.path);
        bodyRenamed = true;
        await metaTemp.rename(metaFile.path);
        metaTemp = null;
        _putIndexEntry(meta);
        return true;
      } catch (_) {
        if (bodyRenamed) {
          _evictIndexEntry(id);
          await _deleteQuietly(bodyFile);
          await _deleteQuietly(metaFile);
        } else {
          await _deleteQuietly(bodyTemp);
        }
        if (metaTemp != null) await _deleteQuietly(metaTemp);
        return false;
      }
    });
    if (committed) {
      await _evictOverflow(dir);
    }
    return committed;
  }

  Future<void> _deleteCacheEntry(String id) {
    return _withIdLock(id, () async {
      try {
        final dir = await _ensureIndexLoaded();
        if (dir == null) return;
        await _waitForBodyReads(id);
        // 等待读句柄释放期间若该 id 已被并发重写入新缓存，禁止误删。
        if (_index.containsKey(id)) return;
        await _deleteQuietly(File('${dir.path}/$id.bin'));
        await _deleteQuietly(File('${dir.path}/$id.meta.json'));
      } catch (_) {
        // 删除失败不影响主流程。
      }
    });
  }

  /// 基于内存 `LinkedHashMap` 顺序的 O(1) LRU 淘汰，不再遍历目录执行 `stat()`。
  Future<void> _evictOverflow(Directory dir, {bool waitForDisk = false}) async {
    if (maxCacheBytes <= 0 || _totalCacheBytes <= maxCacheBytes) return;
    final evictedIds = <String>[];
    while (_totalCacheBytes > maxCacheBytes && _index.isNotEmpty) {
      final oldestId = _index.keys.first;
      _evictIndexEntry(oldestId);
      evictedIds.add(oldestId);
    }
    if (evictedIds.isEmpty) return;
    final deletes = <Future<void>>[];
    for (final id in evictedIds) {
      final task = _deleteEvictedFiles(dir, id);
      _trackWrite(task);
      deletes.add(task);
    }
    if (waitForDisk) {
      await Future.wait(deletes);
    }
  }

  Future<void> _deleteEvictedFiles(Directory dir, String id) {
    return _withIdLock(id, () async {
      try {
        await _waitForBodyReads(id);
        // 等待读句柄释放期间若该 id 已被并发重写入新缓存，禁止误删。
        if (_index.containsKey(id)) return;
        await _deleteQuietly(File('${dir.path}/$id.bin'));
        await _deleteQuietly(File('${dir.path}/$id.meta.json'));
      } catch (_) {
        // 删除失败不影响主流程。
      }
    });
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

class _ProxyReply {
  const _ProxyReply({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;
}

enum _CacheFreshness { fresh, stale, expired }

enum _StreamCacheOutcome { served, miss, abortedAfterHeaders }

enum _InFlightStreamResult { cached, uncacheable, retryable }

class _InFlightStream {
  final Completer<_InFlightStreamResult> completer =
      Completer<_InFlightStreamResult>();
  int waiters = 0;

  Future<_InFlightStreamResult> get future => completer.future;
  bool get hasWaiters => waiters > 0;
}

class _CachePolicy {
  const _CachePolicy({
    required this.freshTtl,
    required this.staleTtl,
    required this.maxOfflineTtl,
    required this.maxEntryBytes,
    required this.useConditional,
    required this.revalidateInBackground,
    required this.streamLarge,
  });

  final Duration freshTtl;
  final Duration staleTtl;
  final Duration maxOfflineTtl;
  final int maxEntryBytes;
  final bool useConditional;
  final bool revalidateInBackground;
  final bool streamLarge;

  _CacheFreshness freshness(_CacheIndexEntry entry, DateTime now) {
    final ageMs = now.millisecondsSinceEpoch - entry.savedAtMs;
    if (ageMs < 0) return _CacheFreshness.expired;
    if (freshTtl > Duration.zero && ageMs < freshTtl.inMilliseconds) {
      return _CacheFreshness.fresh;
    }
    if (staleTtl > Duration.zero && ageMs < staleTtl.inMilliseconds) {
      return _CacheFreshness.stale;
    }
    return _CacheFreshness.expired;
  }

  /// 上游失败或 5xx 时是否允许回退到过期缓存（受 [maxOfflineTtl] 上限约束）。
  bool canFallbackOffline(_CacheIndexEntry entry, DateTime now) {
    final ageMs = now.millisecondsSinceEpoch - entry.savedAtMs;
    // 系统时钟回拨（ageMs < 0）时允许作为兜底返回，避免离线白屏。
    if (ageMs < 0) return true;
    return ageMs < maxOfflineTtl.inMilliseconds;
  }
}

class _CacheIndexEntry {
  const _CacheIndexEntry({
    required this.id,
    required this.statusCode,
    required this.headers,
    required this.savedAtMs,
    required this.size,
  });

  final String id;
  final int statusCode;
  final Map<String, String> headers;
  final int savedAtMs;
  final int size;

  String? get etag => headers['etag'];
  String? get lastModified => headers['last-modified'];

  _CacheIndexEntry refreshed(
    DateTime now,
    Map<String, String> upstreamHeaders,
  ) => _CacheIndexEntry(
    id: id,
    statusCode: statusCode,
    headers: {...headers, ...upstreamHeaders},
    savedAtMs: now.millisecondsSinceEpoch,
    size: size,
  );

  Map<String, Object?> toJson() => {
    'status': statusCode,
    'savedAtMs': savedAtMs,
    'size': size,
    'headers': headers,
  };
}

class _CachedEntry {
  const _CachedEntry({required this.meta, required this.body});

  final _CacheIndexEntry meta;
  final Uint8List body;

  _ProxyReply toReply() => _ProxyReply(
    statusCode: meta.statusCode,
    headers: meta.headers,
    body: body,
  );
}
