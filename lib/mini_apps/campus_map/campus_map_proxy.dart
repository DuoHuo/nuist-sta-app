import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/digests/sha256.dart';

import '../../core/app_directories.dart';
import '../../core/logging/app_log.dart';

/// 校园地图单源本地环回反向代理，配合轻量磁盘缓存使用。
///
/// 仅监听 `127.0.0.1` 随机端口并严格锁定上游原点：MapLibre 原生引擎、实拍图片
/// `NetworkImage` 与三维模型 `WebView` 都通过本代理经 `CampusTransport`（含内置
/// 校园 VPN）拉取数据，从而在不连接校园网时也可正常使用校园地图。
class CampusMapProxy {
  CampusMapProxy({
    required this._dio,
    required Uri upstreamOrigin,
    Future<Directory?> Function()? cacheDirectoryProvider,
    this.maxCacheBytes = 32 * 1024 * 1024,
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

  static const _glyphTtl = Duration(days: 7);
  static const _spriteTtl = Duration(hours: 1);
  static const _maxCacheEntryBytes = 4 * 1024 * 1024;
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
  Future<Directory?>? _cacheDirFuture;
  int _writesSincePrune = 0;
  final Set<Future<void>> _pendingWrites = {};

  /// 等待当前所有后台缓存写盘完成，供测试在读取缓存目录前同步使用。
  @visibleForTesting
  Future<void> waitForCacheWrites() async {
    while (_pendingWrites.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_pendingWrites));
    }
  }

  void _scheduleCacheWrite(String key, _CachedEntry entry) {
    late final Future<void> write;
    write = _writeCache(
      key,
      entry,
    ).whenComplete(() => _pendingWrites.remove(write));
    _pendingWrites.add(write);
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

  /// 单飞绑定 `127.0.0.1` 随机端口并返回代理根地址。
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
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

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

  Future<_ProxyReply> _dedupedGet(Uri targetUri, _CachePolicy? policy) {
    final key = targetUri.hasQuery
        ? '${targetUri.path}?${targetUri.query}'
        : targetUri.path;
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
    _CachedEntry? cached;
    if (policy != null) {
      cached = await _readCache(cacheKey);
      if (cached != null && policy.isFresh(cached, _now())) {
        return cached.toReply();
      }
    }

    final headers = <String, dynamic>{};
    if (policy != null &&
        policy.useConditional &&
        cached?.etag != null &&
        cached!.etag!.isNotEmpty) {
      headers['If-None-Match'] = cached.etag;
    }

    try {
      final upstream = await _fetchUpstream(
        targetUri,
        method: 'GET',
        extraHeaders: headers.isEmpty ? null : headers,
      );
      if (upstream.statusCode == HttpStatus.notModified && cached != null) {
        final refreshed = cached.refreshed(_now(), upstream.headers);
        _scheduleCacheWrite(cacheKey, refreshed);
        return refreshed.toReply();
      }
      if (upstream.statusCode >= 500 && cached != null) {
        return cached.toReply();
      }
      if (policy != null &&
          upstream.statusCode == HttpStatus.ok &&
          upstream.body.length <= _maxCacheEntryBytes) {
        final entry = _CachedEntry(
          statusCode: upstream.statusCode,
          headers: upstream.headers,
          body: upstream.body,
          savedAtMs: _now().millisecondsSinceEpoch,
        );
        _scheduleCacheWrite(cacheKey, entry);
      }
      return upstream;
    } catch (error) {
      if (cached != null) return cached.toReply();
      rethrow;
    }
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
      var bytes = Uint8List.fromList(response.data ?? const <int>[]);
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
      return const _CachePolicy(ttl: _glyphTtl, useConditional: false);
    }
    if (path.startsWith('/admin/vendor/sprite/') ||
        path.startsWith('/martin/sprite/')) {
      return const _CachePolicy(ttl: _spriteTtl, useConditional: true);
    }
    if (path.startsWith('/martin/campus/')) {
      return const _CachePolicy(ttl: Duration.zero, useConditional: true);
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

  String _cacheId(String key) {
    final digest = SHA256Digest().process(Uint8List.fromList(utf8.encode(key)));
    final buffer = StringBuffer();
    for (final b in digest) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  Future<_CachedEntry?> _readCache(String key) async {
    try {
      final dir = await _cacheDirectory();
      if (dir == null) return null;
      final id = _cacheId(key);
      final metaFile = File('${dir.path}/$id.meta.json');
      final bodyFile = File('${dir.path}/$id.bin');
      if (!await metaFile.exists() || !await bodyFile.exists()) return null;
      final metaRaw = jsonDecode(await metaFile.readAsString());
      if (metaRaw is! Map) return null;
      final status = metaRaw['status'];
      final savedAtMs = metaRaw['savedAtMs'];
      final rawHeaders = metaRaw['headers'];
      if (status is! int || savedAtMs is! int || rawHeaders is! Map) {
        return null;
      }
      final headers = <String, String>{
        for (final e in rawHeaders.entries)
          if (e.value != null) e.key.toString(): e.value.toString(),
      };
      final body = await bodyFile.readAsBytes();
      return _CachedEntry(
        statusCode: status,
        headers: headers,
        body: body,
        savedAtMs: savedAtMs,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String key, _CachedEntry entry) async {
    if (_closed || maxCacheBytes <= 0) return;
    try {
      final dir = await _cacheDirectory();
      if (dir == null) return;
      final id = _cacheId(key);
      final suffix =
          '${identityHashCode(entry)}_${_now().microsecondsSinceEpoch}';
      final metaTemp = File('${dir.path}/$id.meta.$suffix.tmp');
      final bodyTemp = File('${dir.path}/$id.bin.$suffix.tmp');
      final metaFile = File('${dir.path}/$id.meta.json');
      final bodyFile = File('${dir.path}/$id.bin');

      await bodyTemp.writeAsBytes(entry.body, flush: true);
      await metaTemp.writeAsString(
        jsonEncode({
          'status': entry.statusCode,
          'savedAtMs': entry.savedAtMs,
          'headers': entry.headers,
        }),
        flush: true,
      );
      await bodyTemp.rename(bodyFile.path);
      await metaTemp.rename(metaFile.path);

      if (++_writesSincePrune >= 25) {
        _writesSincePrune = 0;
        await _pruneCache(dir);
      }
    } catch (_) {
      // 缓存写盘失败不影响代理正常响应。
    }
  }

  Future<void> _pruneCache(Directory dir) async {
    try {
      final entries = <({File bin, File meta, int size, DateTime modified})>[];
      var total = 0;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.bin')) continue;
        final stat = await entity.stat();
        final meta = File(
          '${entity.path.substring(0, entity.path.length - 4)}.meta.json',
        );
        total += stat.size;
        entries.add((
          bin: entity,
          meta: meta,
          size: stat.size,
          modified: stat.modified,
        ));
      }
      if (total <= maxCacheBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final item in entries) {
        if (total <= maxCacheBytes) break;
        total -= item.size;
        if (await item.bin.exists()) await item.bin.delete();
        if (await item.meta.exists()) await item.meta.delete();
      }
    } catch (_) {
      // 清理失败不影响主流程。
    }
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

class _CachePolicy {
  const _CachePolicy({required this.ttl, required this.useConditional});

  final Duration ttl;
  final bool useConditional;

  bool isFresh(_CachedEntry entry, DateTime now) {
    if (ttl <= Duration.zero) return false;
    final ageMs = now.millisecondsSinceEpoch - entry.savedAtMs;
    return ageMs >= 0 && ageMs < ttl.inMilliseconds;
  }
}

class _CachedEntry {
  const _CachedEntry({
    required this.statusCode,
    required this.headers,
    required this.body,
    required this.savedAtMs,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;
  final int savedAtMs;

  String? get etag => headers['etag'];

  _CachedEntry refreshed(DateTime now, Map<String, String> upstreamHeaders) =>
      _CachedEntry(
        statusCode: statusCode,
        headers: {...headers, ...upstreamHeaders},
        body: body,
        savedAtMs: now.millisecondsSinceEpoch,
      );

  _ProxyReply toReply() =>
      _ProxyReply(statusCode: statusCode, headers: headers, body: body);
}
