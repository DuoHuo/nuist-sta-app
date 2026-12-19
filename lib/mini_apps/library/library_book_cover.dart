import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:pointycastle/digests/sha256.dart';

/// 在卡片中按原比例展示封面，去掉方形缩略图中可以确认的左右白边。
class LibraryBookCover extends StatefulWidget {
  const LibraryBookCover({super.key, required this.bytes, required this.width});

  final Uint8List bytes;
  final double width;

  @override
  State<LibraryBookCover> createState() => _LibraryBookCoverState();
}

class _LibraryBookCoverState extends State<LibraryBookCover> {
  static final _cropCache = LibraryCoverCropCache();

  ui.Image? _image;
  Rect? _source;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    _load(widget.bytes);
  }

  @override
  void didUpdateWidget(LibraryBookCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bytes == widget.bytes) return;
    _image?.dispose();
    _image = null;
    _source = null;
    _unavailable = false;
    _load(widget.bytes);
  }

  Future<void> _load(Uint8List bytes) async {
    ui.Image? image;
    Rect? source;
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (width, height) {
          const maxSide = 480;
          if (width <= maxSide && height <= maxSide) {
            return const ui.TargetImageSize();
          }
          return width >= height
              ? const ui.TargetImageSize(width: maxSide)
              : const ui.TargetImageSize(height: maxSide);
        },
      );
      try {
        image = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      final decoded = image;
      if (decoded.width == decoded.height && decoded.width >= 32) {
        source = await _cropCache.resolve(
          bytes: bytes,
          width: decoded.width,
          height: decoded.height,
          probe: () async {
            final pixels = await decoded.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            if (pixels == null) return (cacheable: false, sourceRect: null);
            return (
              cacheable: true,
              sourceRect: paddedCoverSourceRect(pixels, decoded.width),
            );
          },
        );
      }
    } on Exception {
      // 读取不到像素时仍可展示已解码的原图。
    }
    if (!mounted || widget.bytes != bytes) {
      image?.dispose();
      return;
    }
    setState(() {
      _image = image;
      _source = source;
      _unavailable = image == null;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_unavailable) return const SizedBox.shrink();
    final image = _image;
    return Semantics(
      label: '图书封面',
      image: true,
      child: SizedBox(
        width: widget.width,
        height: widget.width * 1.42,
        child: image == null
            ? null
            : CustomPaint(
                painter: _CoverPainter(
                  image,
                  _source ??
                      Rect.fromLTWH(
                        0,
                        0,
                        image.width.toDouble(),
                        image.height.toDouble(),
                      ),
                ),
              ),
      ),
    );
  }
}

/// 封面探测结果；仅当成功读取像素时才可写入内存缓存。
typedef CoverCropProbeResult = ({bool cacheable, Rect? sourceRect});

/// 基于封面字节内容指纹与解码尺寸的有界 LRU 裁剪缓存，支持负缓存与并发去重。
///
/// 不使用 ISBN 或 URL 作为键，确保封面换图后立即失效，不会误复用旧封面的裁剪框。
@visibleForTesting
class LibraryCoverCropCache {
  LibraryCoverCropCache({this.maxEntries = 128}) : assert(maxEntries > 0);

  final int maxEntries;
  final _entries = <String, _CoverCropCacheEntry>{};
  final _inFlight = <String, Future<Rect?>>{};
  int _epoch = 0;

  /// 当前已缓存的条目数。
  int get length => _entries.length;

  /// 清空缓存。
  void clear() {
    _epoch++;
    _entries.clear();
    _inFlight.clear();
  }

  /// 查询或探测封面裁剪矩形；同指纹同尺寸命中时零 GPU Readback、零像素扫描。
  Future<Rect?> resolve({
    required Uint8List bytes,
    required int width,
    required int height,
    required Future<CoverCropProbeResult> Function() probe,
  }) {
    final key = '${coverContentFingerprint(bytes)}:${width}x$height';
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return Future<Rect?>.value(cached.sourceRect);
    }
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final epoch = _epoch;
    late final Future<Rect?> task;
    task = Future<CoverCropProbeResult>.sync(probe)
        .then((result) {
          if (result.cacheable && epoch == _epoch) {
            _entries.remove(key);
            _entries[key] = _CoverCropCacheEntry(result.sourceRect);
            while (_entries.length > maxEntries) {
              _entries.remove(_entries.keys.first);
            }
          }
          return result.sourceRect;
        })
        .whenComplete(() {
          if (identical(_inFlight[key], task)) {
            _inFlight.remove(key);
          }
        });
    _inFlight[key] = task;
    return task;
  }
}

class _CoverCropCacheEntry {
  const _CoverCropCacheEntry(this.sourceRect);

  final Rect? sourceRect;
}

/// 计算封面原始字节的内容指纹（字节长度 + SHA-256），确保换图立即失效。
@visibleForTesting
String coverContentFingerprint(Uint8List bytes) {
  final digest = SHA256Digest().process(bytes);
  final hex = StringBuffer()
    ..write(bytes.length)
    ..write(':');
  for (final byte in digest) {
    hex.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return hex.toString();
}

/// 仅在方形缩略图两侧都有对称白边且封面主体贯穿上下时裁边。
///
/// 通过先扫描顶底两行完成精确早退与列扫描上界收紧，并与全像素逐列扫描保持
/// 100% 像素级等价（避免缩图滤波破坏白边边界阈值）。
@visibleForTesting
Rect? paddedCoverSourceRect(ByteData pixels, int side) {
  if (side <= 0 || pixels.lengthInBytes < side * side * 4) return null;

  final bytes = pixels.buffer.asUint8List(
    pixels.offsetInBytes,
    pixels.lengthInBytes,
  );
  final rowStride = side * 4;
  final maxInset = side ~/ 4;
  final minMargin = side / 10;
  final maxAsymmetry = side / 20;

  bool isContent(int offset) =>
      bytes[offset + 3] >= 8 &&
      (bytes[offset] < 248 ||
          bytes[offset + 1] < 248 ||
          bytes[offset + 2] < 248);

  // 1) 仅先扫描顶行与底行：因为白边列整列均为空白，顶底两行全宽的非白像素总数
  //    精确等于 [left, side - right) 内的非白像素数，可直接实现数学等价早退。
  var topContent = 0;
  var bottomContent = 0;
  var firstContentX = -1;
  var lastContentX = -1;
  final bottomRowStart = (side - 1) * rowStride;

  for (var x = 0; x < side; x++) {
    final colOffset = x * 4;
    final topHasContent = isContent(colOffset);
    final bottomHasContent = isContent(bottomRowStart + colOffset);
    if (topHasContent) topContent++;
    if (bottomHasContent) bottomContent++;
    if (topHasContent || bottomHasContent) {
      if (firstContentX == -1) firstContentX = x;
      lastContentX = x;
    }
  }

  final minPossibleEdgeContent = (side - 2 * maxInset) / 2;
  if (topContent < minPossibleEdgeContent ||
      bottomContent < minPossibleEdgeContent ||
      firstContentX == -1) {
    return null;
  }

  // left <= firstContentX 且 right <= side - 1 - lastContentX，不满足最小白边直接早退。
  final rightEdgeBound = side - 1 - lastContentX;
  if (firstContentX < minMargin || rightEdgeBound < minMargin) {
    return null;
  }

  // 2) 扫描左侧白边列，上界收紧到 min(maxInset, firstContentX)，跳过已确认空白的顶底行。
  final leftLimit = firstContentX < maxInset ? firstContentX : maxInset;
  var left = leftLimit;
  for (var inset = 0; inset < leftLimit; inset++) {
    var offset = rowStride + inset * 4;
    var found = false;
    for (var y = 1; y < side - 1; y++) {
      if (isContent(offset)) {
        found = true;
        break;
      }
      offset += rowStride;
    }
    if (found) {
      left = inset;
      break;
    }
  }
  if (left < minMargin) return null;

  // 3) 扫描右侧白边列，上界收紧到 min(maxInset, rightEdgeBound)。
  final rightLimit = rightEdgeBound < maxInset ? rightEdgeBound : maxInset;
  var right = rightLimit;
  for (var inset = 0; inset < rightLimit; inset++) {
    final x = side - inset - 1;
    var offset = rowStride + x * 4;
    var found = false;
    for (var y = 1; y < side - 1; y++) {
      if (isContent(offset)) {
        found = true;
        break;
      }
      offset += rowStride;
    }
    if (found) {
      right = inset;
      break;
    }
  }
  if (right < minMargin || (left - right).abs() > maxAsymmetry) {
    return null;
  }

  // 4) 复用第一阶段顶底两行的精确非白像素统计，无需再次遍历边缘。
  final requiredEdgeContent = (side - left - right) / 2;
  if (topContent < requiredEdgeContent || bottomContent < requiredEdgeContent) {
    return null;
  }

  // 在内容两侧各留两个像素，保留扫描边缘。
  return Rect.fromLTRB(
    (left - 2).toDouble(),
    0,
    (side - right + 2).toDouble(),
    side.toDouble(),
  );
}

class _CoverPainter extends CustomPainter {
  const _CoverPainter(this.image, this.source);

  final ui.Image image;
  final Rect source;

  @override
  void paint(Canvas canvas, Size size) {
    final fitted = applyBoxFit(BoxFit.contain, source.size, size);
    final destination = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      image,
      source,
      destination,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CoverPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.source != source;
}
