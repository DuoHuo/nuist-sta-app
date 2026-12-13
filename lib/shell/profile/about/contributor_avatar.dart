import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../core/network/owned_api_client.dart';
import 'contributor_avatar_store.dart';

/// 同域头像通过受控客户端加载，避免图片诊断对象持有设备请求头。
class ContributorAvatarLoader {
  ContributorAvatarLoader({Dio? dio, ContributorAvatarStore? store})
    : _dio = dio ?? createOwnedApiDio(),
      _ownsDio = dio == null,
      _store = store ?? const ContributorAvatarStore();

  /// 应用内复用连接和有限内存缓存。
  static final instance = ContributorAvatarLoader();

  static const _maxImageBytes = 2 * 1024 * 1024;
  static const _maxCacheBytes = 8 * 1024 * 1024;
  static const _maxEntries = 64;
  final Dio _dio;
  final bool _ownsDio;
  final ContributorAvatarStore _store;
  final _cache = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _evicting = <String, Future<void>>{};
  final _cancellations = <CancelToken>{};
  int _cacheBytes = 0;
  bool _closed = false;

  /// 合并同一头像的并发请求；失败显示占位，且不缓存失败结果。
  Future<Uint8List?> load(String url, {String? crc32}) {
    if (_closed) return Future.value();
    final uri = Uri.tryParse(url);
    if (uri == null || !isOwnedApiUri(uri)) return Future.value();
    final key = '$url|${crc32 ?? ''}';
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return Future.value(cached);
    }
    return _pending.putIfAbsent(
      key,
      () => _load(url, key, crc32).whenComplete(() {
        _pending.remove(key);
      }),
    );
  }

  Future<Uint8List?> _load(String url, String key, String? crc32) async {
    await _evicting[key];
    final stored = await _store.read(key);
    if (_closed) return null;
    if (stored != null) {
      _remember(key, stored);
      return stored;
    }
    final cancel = CancelToken();
    _cancellations.add(cancel);
    try {
      final response = await _dio.get<List<int>>(
        crc32 == null
            ? url
            : Uri.parse(url)
                  .replace(
                    queryParameters: {
                      ...Uri.parse(url).queryParameters,
                      'v': crc32,
                    },
                  )
                  .toString(),
        options: Options(responseType: ResponseType.bytes),
        cancelToken: cancel,
        onReceiveProgress: (received, total) {
          if (received > _maxImageBytes || total > _maxImageBytes) {
            cancel.cancel('头像大小超过限制');
          }
        },
      );
      final raw = response.data;
      if (_closed ||
          cancel.isCancelled ||
          raw == null ||
          raw.isEmpty ||
          raw.length > _maxImageBytes) {
        return null;
      }
      final bytes = Uint8List.fromList(raw);
      await _store.save(key, bytes);
      if (_closed) return null;
      _remember(key, bytes);
      return bytes;
    } catch (_) {
      // 图片失败只显示首字占位，不让含请求元数据的异常进入图片诊断对象。
      return null;
    } finally {
      _cancellations.remove(cancel);
    }
  }

  void _remember(String key, Uint8List bytes) {
    while (_cache.isNotEmpty &&
        (_cache.length >= _maxEntries ||
            _cacheBytes + bytes.length > _maxCacheBytes)) {
      _cacheBytes -= _cache.remove(_cache.keys.first)!.length;
    }
    _cache[key] = bytes;
    _cacheBytes += bytes.length;
  }

  /// 图片解码失败时移除对应缓存，使下次加载可以重新请求。
  Future<void> evict(String url, {String? crc32}) {
    final key = '$url|${crc32 ?? ''}';
    final cached = _cache.remove(key);
    if (cached != null) _cacheBytes -= cached.length;
    return _evicting.putIfAbsent(
      key,
      () => _store.remove(key).whenComplete(() {
        _evicting.remove(key);
      }),
    );
  }

  /// 释放自建客户端和内存缓存；注入客户端由调用者管理。
  void close() {
    _closed = true;
    for (final cancel in _cancellations.toList()) {
      cancel.cancel('头像加载已结束');
    }
    if (_ownsDio) _dio.close(force: true);
    _cache.clear();
    _cacheBytes = 0;
  }
}

/// 贡献者头像；历史缓存中的外部 HTTPS 图片不携带设备元数据。
class ContributorAvatar extends StatefulWidget {
  const ContributorAvatar({
    super.key,
    required this.url,
    required this.fallback,
    this.crc32,
    this.size = 44,
    this.loader,
  });

  final String url;
  final String? crc32;
  final Widget fallback;

  /// 头像展示的逻辑宽高（正方形边长）。
  final double size;
  final ContributorAvatarLoader? loader;

  @override
  State<ContributorAvatar> createState() => _ContributorAvatarState();
}

class _ContributorAvatarState extends State<ContributorAvatar> {
  Future<Uint8List?>? _bytes;
  Uri? _uri;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ContributorAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.crc32 != widget.crc32 ||
        oldWidget.loader != widget.loader) {
      _load();
    }
  }

  void _load() {
    _uri = Uri.tryParse(widget.url);
    _bytes = _uri != null && isOwnedApiUri(_uri!)
        ? (widget.loader ?? ContributorAvatarLoader.instance).load(
            widget.url,
            crc32: widget.crc32,
          )
        : null;
  }

  Widget _buildFallback() =>
      SizedBox.square(dimension: widget.size, child: widget.fallback);

  Widget _buildFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (wasSynchronouslyLoaded || frame != null) return child;
    return _buildFallback();
  }

  @override
  Widget build(BuildContext context) {
    final uri = _uri;
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return _buildFallback();
    }
    final cacheSize = math.max(
      1,
      (widget.size * MediaQuery.devicePixelRatioOf(context)).round(),
    );
    if (_bytes == null) {
      return Image.network(
        widget.url,
        width: widget.size,
        height: widget.size,
        cacheWidth: cacheSize,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        frameBuilder: _buildFrame,
        errorBuilder: (_, _, _) => _buildFallback(),
      );
    }
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) {
        final data = snapshot.data;
        // 切换请求时 FutureBuilder 会保留旧数据，等待期间只显示当前占位。
        if (snapshot.connectionState != ConnectionState.done || data == null) {
          return _buildFallback();
        }
        return Image.memory(
          data,
          width: widget.size,
          height: widget.size,
          cacheWidth: cacheSize,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          frameBuilder: _buildFrame,
          errorBuilder: (_, _, _) {
            unawaited(
              (widget.loader ?? ContributorAvatarLoader.instance).evict(
                widget.url,
                crc32: widget.crc32,
              ),
            );
            return _buildFallback();
          },
        );
      },
    );
  }
}
