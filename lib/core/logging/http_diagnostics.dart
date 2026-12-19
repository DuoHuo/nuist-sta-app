import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../config/campus_config.dart';
import 'app_log.dart';
import 'diagnostic_error.dart';
import 'diagnostic_redactor.dart';
import 'diagnostic_worker.dart';

/// HTTP 诊断正文采集策略。
enum HttpBodyCapturePolicy {
  /// 默认策略：业务文本与结构化正文完整脱敏留存；明确属于二进制媒体/静态资源的响应
  /// 自动采用 metadataOnly 并标明原因，避免图片/瓦片/字体/3D 模型拖慢业务流。
  auto,

  /// 强制完整采集所有请求与响应正文（即使 Content-Type 为二进制媒体）。
  full,

  /// 仅采集元数据（状态、头、Content-Type、字节长度），不采集正文内容，
  /// 并在诊断记录与导出中显式标出 complete: false 与省略原因。
  metadataOnly,
}

const _defaultMaxPerBodyBufferBytes = 2 * 1024 * 1024;
const _defaultMaxGlobalBufferBytes = 4 * 1024 * 1024;
int _globalBufferedBytes = 0;

/// 仅测试中覆盖单正文内存缓冲预算，用于模拟单请求过载。
@visibleForTesting
int? diagnosticMaxPerBodyBufferBytesForTesting;

/// 仅测试中覆盖全局内存缓冲池预算，用于模拟并发过载。
@visibleForTesting
int? diagnosticMaxGlobalBufferBytesForTesting;

/// 仅测试中观察全局内存缓冲池当前占用字节数，校验释放无泄漏。
@visibleForTesting
int get diagnosticCurrentGlobalBufferBytesForTesting => _globalBufferedBytes;

const _mediaFileExtensions = {
  '.pbf',
  '.mvt',
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.avif',
  '.ico',
  '.bmp',
  '.woff',
  '.woff2',
  '.ttf',
  '.otf',
  '.glb',
  '.gltf',
  '.mp4',
  '.webm',
  '.mp3',
  '.m4a',
  '.ogg',
  '.wav',
  '.pdf',
  '.doc',
  '.docx',
  '.xls',
  '.xlsx',
  '.ppt',
  '.pptx',
};

const _binaryMediaMimeTypes = {
  'application/vnd.mapbox-vector-tile',
  'application/x-protobuf',
  'application/protobuf',
  'application/pdf',
  'application/msword',
  'application/vnd.ms-excel',
  'application/vnd.ms-powerpoint',
  'application/font-woff',
  'application/font-woff2',
  'application/vnd.ms-fontobject',
  'application/x-font-ttf',
  'application/x-font-opentype',
};

String? _responseHeaderValue(Map<String, List<String>> headers, String name) {
  final direct = headers[name];
  if (direct != null) return direct.firstOrNull;
  final target = name.toLowerCase();
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == target) return entry.value.firstOrNull;
  }
  return null;
}

String? _autoMetadataOnlyReason(
  String? contentType,
  Uri target, {
  int? status,
}) {
  final mime = contentType?.split(';').first.trim().toLowerCase() ?? '';
  if (mime.isNotEmpty) {
    if ((mime.startsWith('image/') && mime != 'image/svg+xml') ||
        mime.startsWith('audio/') ||
        mime.startsWith('video/') ||
        mime.startsWith('font/') ||
        mime.startsWith('model/') ||
        mime.startsWith('application/vnd.openxmlformats-officedocument.') ||
        _binaryMediaMimeTypes.contains(mime)) {
      return 'binary_media_asset';
    }
  }
  // 4xx/5xx 故障响应若 Content-Type 非明确媒体，一律完整采集以便排障。
  if (status != null && status >= 400) return null;
  if (mime.isEmpty || mime == 'application/octet-stream') {
    final path = target.path.toLowerCase();
    for (final ext in _mediaFileExtensions) {
      if (path.endsWith(ext)) return 'binary_media_asset';
    }
  }
  return null;
}

// 独立会计租约，供 Finalizer 在未消费流被 GC 回收时归还全局缓冲预算；绝不反向引用采集器。
class _BodyBufferLease {
  int reservedBytes = 0;
}

final Finalizer<_BodyBufferLease> _bodyBufferFinalizer =
    Finalizer<_BodyBufferLease>((lease) {
      if (lease.reservedBytes > 0) {
        _globalBufferedBytes = max(
          0,
          _globalBufferedBytes - lease.reservedBytes,
        );
        lease.reservedBytes = 0;
      }
    });

// 内存有界正文采集器：绝不反向暂停业务流，也避免临时加密写盘的 3× I/O 放大。
class _BodyCapture {
  _BodyCapture({this.privateBufferLimit}) {
    _bodyBufferFinalizer.attach(this, _lease, detach: _lease);
  }

  static const inlineLimit = 64 * 1024;

  final int? privateBufferLimit;
  final _BodyBufferLease _lease = _BodyBufferLease();
  final List<Uint8List> _chunks = <Uint8List>[];
  final BytesBuilder _privateBytes = BytesBuilder(copy: false);
  String? _metadataOnlyReason;
  bool _useAttachment = false;
  bool _overflowed = false;
  String? _overflowScope;
  bool _disposed = false;
  int length = 0;
  int _capturedBytes = 0;

  bool get isMetadataOnly => _metadataOnlyReason != null;
  String? get metadataOnlyReason => _metadataOnlyReason;
  bool get useAttachment => _useAttachment;
  bool get isOverflowed => _overflowed;
  bool get isDisposed => _disposed;
  String? get overflowScope => _overflowScope;
  int get capturedBytes => _capturedBytes;

  void markMetadataOnly(String reason) {
    _metadataOnlyReason = reason;
    _releaseBufferedChunks();
  }

  void enqueue(Uint8List bytes) {
    if (_disposed) return;
    length += bytes.length;
    if (bytes.isEmpty) return;
    if (_metadataOnlyReason != null) return;
    // 需整段遮蔽的原文不进入后台附件；检索请求仅暂存在有上限的内存中。
    if (privateBufferLimit case final limit?) {
      if (length <= limit) {
        _privateBytes.add(Uint8List.fromList(bytes));
      } else {
        _privateBytes.clear();
      }
      return;
    }
    if (_overflowed) return;
    final perBodyLimit =
        diagnosticMaxPerBodyBufferBytesForTesting ??
        _defaultMaxPerBodyBufferBytes;
    final globalLimit =
        diagnosticMaxGlobalBufferBytesForTesting ??
        _defaultMaxGlobalBufferBytes;
    final perBodyAvail = max(0, perBodyLimit - _capturedBytes);
    final globalAvail = max(0, globalLimit - _globalBufferedBytes);
    final avail = min(perBodyAvail, globalAvail);
    if (bytes.length <= avail) {
      _chunks.add(Uint8List.fromList(bytes));
      _capturedBytes += bytes.length;
      _lease.reservedBytes += bytes.length;
      _globalBufferedBytes += bytes.length;
      if (_capturedBytes > inlineLimit) _useAttachment = true;
      return;
    }
    _overflowed = true;
    _overflowScope = globalAvail < perBodyAvail ? 'global' : 'per_body';
    if (avail > 0) {
      _chunks.add(Uint8List.fromList(Uint8List.sublistView(bytes, 0, avail)));
      _capturedBytes += avail;
      _lease.reservedBytes += avail;
      _globalBufferedBytes += avail;
      if (_capturedBytes > inlineLimit) _useAttachment = true;
    }
  }

  DiagnosticBodyFile? buildAttachmentBody(
    String? contentType,
    bool complete, {
    String? incompleteReason,
  }) {
    if (!_useAttachment || _metadataOnlyReason != null) return null;
    return DiagnosticBodyFile.memory(
      chunks: List<Uint8List>.of(_chunks),
      length: _capturedBytes,
      complete: complete && !_overflowed,
      contentType: contentType,
      incompleteReason: _overflowed
          ? 'capture_buffer_overflow'
          : incompleteReason,
    );
  }

  Uint8List peekBytes() {
    if (privateBufferLimit != null) return _privateBytes.toBytes();
    if (_chunks.isEmpty) return Uint8List(0);
    if (_chunks.length == 1) return _chunks.first;
    final builder = BytesBuilder(copy: false);
    for (final chunk in _chunks) {
      builder.add(chunk);
    }
    return builder.toBytes();
  }

  void _releaseBufferedChunks() {
    if (_lease.reservedBytes > 0) {
      _globalBufferedBytes = max(
        0,
        _globalBufferedBytes - _lease.reservedBytes,
      );
      _lease.reservedBytes = 0;
    }
    _capturedBytes = 0;
    _useAttachment = false;
    _chunks.clear();
  }

  void dispose() {
    _disposed = true;
    _releaseBufferedChunks();
    _privateBytes.clear();
    _bodyBufferFinalizer.detach(_lease);
  }
}

final _exchanges = Expando<_HttpExchange>();
int _requestSequence = 0;
final Set<Future<void>> _inFlightFinishes = <Future<void>>{};
bool _barrierRegistered = false;

void _ensureBarrierRegistered() {
  if (_barrierRegistered) return;
  _barrierRegistered = true;
  AppLog.registerPendingBarrier(waitForPendingHttpDiagnostics);
}

/// 等待当前所有并发在途的 HTTP 诊断整理与落盘任务完成。
Future<void> waitForPendingHttpDiagnostics() async {
  while (_inFlightFinishes.isNotEmpty) {
    await Future.wait(List<Future<void>>.of(_inFlightFinishes));
  }
}

/// 仅测试中模拟后台落盘前阻塞，验证业务响应交付及并发请求互不阻塞。
@visibleForTesting
Future<void> Function()? diagnosticBeforePersistForTesting;

Future<Map<String, Object?>> _describeBodyInBackground(
  Uint8List bytes,
  String? contentType,
  bool complete,
) => DiagnosticWorker.describeBody(bytes, contentType, complete);

/// 校园和普通客户端共用的请求编号，只存在于本机诊断上下文。
int httpDiagnosticRequestId(RequestOptions options) =>
    _exchangeFor(options).requestId;

/// Dio 拦截器之间显式复用同一阶段，不依赖 handler.next 的 Zone 传播。
AppLogSpan httpDiagnosticSpan(RequestOptions options) =>
    _exchangeFor(options).span;

/// 获取已经读完或中断的真实交流快照；不二次读取流、不拼造缺失响应。
Map<String, Object?>? httpDiagnosticEvidence(RequestOptions options) =>
    _exchanges[options]?.currentEvidence();

_HttpExchange _exchangeFor(
  RequestOptions options, {
  HttpBodyCapturePolicy defaultPolicy = HttpBodyCapturePolicy.auto,
  String? defaultMetadataOnlyReason,
}) {
  _ensureBarrierRegistered();
  var exchange = _exchanges[options];
  if (exchange == null || exchange.finished) {
    exchange = _HttpExchange(
      options,
      defaultPolicy: defaultPolicy,
      defaultMetadataOnlyReason: defaultMetadataOnlyReason,
    );
    _exchanges[options] = exchange;
  }
  return exchange;
}

const _targetKey = 'nuist.http.diagnosticTarget';
const _policyKey = 'nuist.http.capturePolicy';
const _policyReasonKey = 'nuist.http.capturePolicyReason';

/// 代理请求按原业务主机与路径分类和脱敏。仅保存在 Dio 本机上下文，
/// 不复制原查询参数、凭据或正文，诊断详情仍采集实际传输的地址。
Map<String, Object> httpDiagnosticTarget(String host, String path) => {
  _targetKey: Uri(host: host, path: path),
};

/// 为单次请求覆盖诊断正文采集策略（优先级高于 installHttpDiagnostics 默认配置）。
Map<String, Object> httpDiagnosticCapturePolicy(
  HttpBodyCapturePolicy policy, {
  String? reason,
}) => {_policyKey: policy, _policyReasonKey: ?reason};

/// 在最终适配器上安装正文采集，重复调用不会重复包装或重复输出。
///
/// 采集位置在 Dio 的 JSON 转换之前；只旁路复制消费者实际读取的字节，
/// 不重放请求、不提前耗尽流、绝不反向暂停业务流，也不更改 TLS、Cookie 或业务错误策略。
void installHttpDiagnostics(
  Dio dio, {
  HttpBodyCapturePolicy capturePolicy = HttpBodyCapturePolicy.auto,
  String? metadataOnlyReason,
}) {
  _ensureBarrierRegistered();
  final existingAdapter = dio.httpClientAdapter;
  if (existingAdapter is _DiagnosticHttpAdapter) {
    existingAdapter.defaultPolicy = capturePolicy;
    existingAdapter.defaultMetadataOnlyReason = metadataOnlyReason;
  } else {
    dio.httpClientAdapter = _DiagnosticHttpAdapter(
      existingAdapter,
      defaultPolicy: capturePolicy,
      defaultMetadataOnlyReason: metadataOnlyReason,
    );
  }
  final existingInterceptor = dio.interceptors
      .whereType<_DiagnosticInterceptor>()
      .firstOrNull;
  if (existingInterceptor != null) {
    existingInterceptor.defaultPolicy = capturePolicy;
    existingInterceptor.defaultMetadataOnlyReason = metadataOnlyReason;
  } else {
    dio.interceptors.insert(
      0,
      _DiagnosticInterceptor(
        defaultPolicy: capturePolicy,
        defaultMetadataOnlyReason: metadataOnlyReason,
      ),
    );
  }
}

/// 证书补链等调用可取得被包装的原始适配器。
HttpClientAdapter unwrapHttpDiagnostics(HttpClientAdapter adapter) =>
    adapter is _DiagnosticHttpAdapter ? adapter.delegate : adapter;

class _DiagnosticInterceptor extends Interceptor {
  _DiagnosticInterceptor({
    required this.defaultPolicy,
    this.defaultMetadataOnlyReason,
  });

  HttpBodyCapturePolicy defaultPolicy;
  String? defaultMetadataOnlyReason;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final exchange = _exchangeFor(
      options,
      defaultPolicy: defaultPolicy,
      defaultMetadataOnlyReason: defaultMetadataOnlyReason,
    );
    exchange.span.run(() => handler.next(options));
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final exchange = _exchanges[response.requestOptions];
    if (exchange != null && !exchange.adapterReached) {
      exchange.status = response.statusCode;
      exchange.statusMessage = response.statusMessage;
      exchange.responseHeaders = response.headers.map;
      exchange.interceptedResponse = response.data;
    }
    if (exchange != null &&
        (response.requestOptions.responseType != ResponseType.stream ||
            !exchange.adapterReached)) {
      exchange.enqueueFinish();
    }
    handler.next(response);
  }

  @override
  void onError(DioException error, ErrorInterceptorHandler handler) async {
    await (_exchanges[error.requestOptions] ??
            _exchangeFor(
              error.requestOptions,
              defaultPolicy: defaultPolicy,
              defaultMetadataOnlyReason: defaultMetadataOnlyReason,
            ))
        .enqueueFinish(error: error, stackTrace: error.stackTrace);
    handler.next(error);
  }
}

class _DiagnosticHttpAdapter implements HttpClientAdapter {
  _DiagnosticHttpAdapter(
    this.delegate, {
    required this.defaultPolicy,
    this.defaultMetadataOnlyReason,
  });

  final HttpClientAdapter delegate;
  HttpBodyCapturePolicy defaultPolicy;
  String? defaultMetadataOnlyReason;
  // 弱引用追踪未 finish 的活跃 exchange，既能在 close(force: true) 时回收全部残留缓冲，
  // 又不会在长生命周期 Dio 上阻碍未消费流对象被 GC 与 Finalizer 回收。
  final Map<int, WeakReference<_HttpExchange>> _activeExchanges =
      <int, WeakReference<_HttpExchange>>{};

  void _trackExchange(_HttpExchange exchange) {
    if (_activeExchanges.length >= 32) {
      _activeExchanges.removeWhere((_, ref) => ref.target == null);
    }
    final id = exchange.requestId;
    _activeExchanges[id] = WeakReference<_HttpExchange>(exchange);
    exchange.onFinishEnqueued = () {
      _activeExchanges.remove(id);
    };
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final exchange = _exchangeFor(
      options,
      defaultPolicy: defaultPolicy,
      defaultMetadataOnlyReason: defaultMetadataOnlyReason,
    );
    _trackExchange(exchange);
    return exchange.span.run(() async {
      exchange.adapterReached = true;
      exchange.requestHeaders = Map<String, Object?>.from(options.headers);
      exchange.requestComplete = requestStream == null;
      exchange.applyRequestPolicy();
      try {
        final response = await delegate.fetch(
          options,
          requestStream == null
              ? null
              : exchange.observe(requestStream, request: true),
          cancelFuture,
        );
        exchange.status = response.statusCode;
        exchange.responseHeaders = response.headers;
        exchange.statusMessage = response.statusMessage;
        exchange.redirects = [
          for (final redirect in response.redirects ?? const <RedirectRecord>[])
            {
              'status': redirect.statusCode,
              'method': redirect.method,
              'url': redirect.location.toString(),
              'body_available': false,
              'reason': 'adapter_followed_redirect',
            },
        ];
        exchange.applyResponsePolicy();
        response.stream = exchange.observe(response.stream, request: false);
        if (options.responseType == ResponseType.stream &&
            cancelFuture != null) {
          final weakExchange = WeakReference<_HttpExchange>(exchange);
          unawaited(
            cancelFuture
                .then<void>((_) {}, onError: (Object _, StackTrace _) {})
                .whenComplete(() async {
                  // 让上游流先有机会交付真实取消/错误，若响应流未被消费则兜底释放缓冲。
                  await Future<void>.value();
                  weakExchange.target?.abortOnAdapterClose(
                    reason: '响应流在请求取消时未完成，已释放未消费缓冲',
                    code: 'request_cancelled',
                  );
                }),
          );
        }
        return response;
      } catch (error, stackTrace) {
        await exchange.enqueueFinish(error: error, stackTrace: stackTrace);
        rethrow;
      }
    });
  }

  @override
  void close({bool force = false}) {
    if (force) {
      final pending = _activeExchanges.values
          .map((ref) => ref.target)
          .whereType<_HttpExchange>()
          .toList();
      _activeExchanges.clear();
      for (final exchange in pending) {
        exchange.abortOnAdapterClose();
      }
    }
    delegate.close(force: force);
  }
}

class _HttpExchange {
  _HttpExchange(
    this.options, {
    this.defaultPolicy = HttpBodyCapturePolicy.auto,
    this.defaultMetadataOnlyReason,
  }) : requestId = ++_requestSequence,
       span = AppLog.logger('http').startSpan();

  final RequestOptions options;
  final HttpBodyCapturePolicy defaultPolicy;
  final String? defaultMetadataOnlyReason;
  final int requestId;
  final AppLogSpan span;
  final Stopwatch watch = Stopwatch()..start();
  late final _target = options.extra[_targetKey] as Uri? ?? options.uri;
  late final HttpBodyCapturePolicy _effectivePolicy =
      options.extra[_policyKey] as HttpBodyCapturePolicy? ?? defaultPolicy;
  late final String? _explicitMetadataReason =
      options.extra[_policyReasonKey] as String? ?? defaultMetadataOnlyReason;
  late final _librarySearch =
      _target.host == CampusHosts.library &&
      options.method == 'POST' &&
      _target.path == '/meta-local/opac/search/';
  late final _libraryReader =
      _target.host == CampusHosts.library &&
      _target.path.startsWith('/meta-local/opac/users/');
  late final requestBytes = _BodyCapture(
    privateBufferLimit: _librarySearch ? _BodyCapture.inlineLimit : null,
  );
  late final responseBytes = _BodyCapture(
    privateBufferLimit: _libraryReader ? 0 : null,
  );
  final _bodyFiles = <String, DiagnosticBodyFile>{};
  Map<String, Object?> requestHeaders = {};
  Map<String, List<String>> responseHeaders = {};
  List<Map<String, Object?>> redirects = [];
  int? status;
  String? statusMessage;
  bool requestComplete = false;
  bool responseComplete = false;
  bool finished = false;
  int? _reservedSeq;
  Future<void>? _finishing;
  Map<String, Object?>? evidence;
  bool adapterReached = false;
  Object? interceptedResponse;
  Object? captureError;
  void Function()? onFinishEnqueued;

  void applyRequestPolicy() {
    if (_librarySearch) return;
    if (_effectivePolicy == HttpBodyCapturePolicy.metadataOnly) {
      requestBytes.markMetadataOnly(
        _explicitMetadataReason ?? 'policy_metadata_only',
      );
    }
  }

  void applyResponsePolicy() {
    if (_libraryReader) return;
    if (_effectivePolicy == HttpBodyCapturePolicy.metadataOnly) {
      responseBytes.markMetadataOnly(
        _explicitMetadataReason ?? 'policy_metadata_only',
      );
      return;
    }
    if (_effectivePolicy == HttpBodyCapturePolicy.auto) {
      final contentType = _responseHeaderValue(
        responseHeaders,
        Headers.contentTypeHeader,
      );
      final reason = _autoMetadataOnlyReason(
        contentType,
        _target,
        status: status,
      );
      if (reason != null) {
        responseBytes.markMetadataOnly(reason);
      }
    }
  }

  Stream<Uint8List> observe(Stream<Uint8List> source, {required bool request}) {
    late StreamController<Uint8List> controller;
    StreamSubscription<Uint8List>? subscription;
    var ended = false;
    var cancelled = false;
    Future<void>? terminalError;
    final capture = request ? requestBytes : responseBytes;

    controller = StreamController<Uint8List>(
      sync: true,
      onListen: () {
        subscription = source.listen(
          (bytes) {
            if (!cancelled) controller.add(bytes);
            if (!finished) {
              try {
                // 旁路采样永不 pause 真实业务流；超出水位直接止采并记录缺口。
                capture.enqueue(bytes);
              } catch (error) {
                captureError = error;
              }
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            final previous = terminalError;
            terminalError = () async {
              await previous;
              if (!request) {
                await enqueueFinish(error: error, stackTrace: stackTrace);
              }
              if (!cancelled) controller.addError(error, stackTrace);
            }();
          },
          onDone: () async {
            ended = true;
            // listen 不等待 async onError，关闭之前必须串行交付原始流错误。
            await terminalError;
            if (request) {
              requestComplete = true;
            } else {
              responseComplete = true;
              if (options.responseType == ResponseType.stream) {
                enqueueFinish();
              }
            }
            controller.close();
          },
          cancelOnError: false,
        );
      },
      onPause: () {
        if (!cancelled) subscription?.pause();
      },
      onResume: () {
        if (!cancelled) subscription?.resume();
      },
      onCancel: () async {
        cancelled = true;
        // 上游已发出 done 时无需再取消订阅，避免下游等待已结束的流。
        if (ended) return;
        try {
          await subscription?.cancel();
        } finally {
          if (!request) {
            // 下一微任务给 Dio 错误回调保留机会；cancel 完成前已收到的正文须入队持久化。
            await Future<void>.value();
            enqueueFinish(
              error: const DiagnosticException(
                '响应流在读完之前终止，已保存实际收到的内容',
                code: 'response_stream_incomplete',
                stage: 'response.read',
              ),
            );
          }
        }
      },
    );
    return controller.stream;
  }

  Map<String, Object?>? currentEvidence() {
    if (evidence != null) return evidence;
    if (finished) return _materializeEvidenceSync();
    return null;
  }

  Map<String, Object?> _buildExchangePayload(
    Map<String, Object?> requestBody,
    Map<String, Object?> responseBody,
  ) => <String, Object?>{
    'request_id': requestId,
    'method': options.method,
    'service': AppLog.serviceForHost(_target.host),
    'status_code': status,
    'duration_ms': watch.elapsedMilliseconds,
    'capture_source': adapterReached
        ? 'http_adapter_entity'
        : 'request_interceptor',
    'request': {
      'url': options.uri.toString(),
      'headers': requestHeaders,
      if (!_librarySearch &&
          !requestBytes.isMetadataOnly &&
          !requestComplete &&
          options.data != null)
        'logical_body': switch (options.data) {
          String() || Map() || List() => options.data,
          FormData data => {
            'fields': {for (final field in data.fields) field.key: field.value},
            'files': [
              for (final file in data.files)
                {
                  'field': file.key,
                  'filename': file.value.filename,
                  'length': file.value.length,
                },
            ],
          },
          _ => {'unavailable_reason': 'request_stream_not_consumed'},
        },
      ...requestBody,
    },
    'response': {
      'status': status,
      'status_message': statusMessage,
      'headers': responseHeaders,
      if (!_libraryReader && !adapterReached)
        'logical_body': interceptedResponse,
      ...responseBody,
      if (!responseComplete && !responseBody.containsKey('incomplete_reason'))
        'incomplete_reason': !adapterReached
            ? 'interceptor_response_without_transport'
            : status == null
            ? 'no_response_received'
            : 'consumer_did_not_read_to_end',
    },
    if (redirects.isNotEmpty) 'redirects': redirects,
    if (captureError != null) 'capture_error': captureError.toString(),
  };

  Map<String, Object?> _metadataOnlyPayload(
    _BodyCapture capture,
    String? contentType,
    bool streamComplete,
  ) => {
    'captured_bytes': 0,
    'byte_length': capture.length,
    'complete': false,
    'content_type': contentType,
    'capture_policy': 'metadata_only',
    'incomplete_reason': capture.metadataOnlyReason,
    'capture': {
      'complete': false,
      'reason': capture.metadataOnlyReason,
      'policy': 'metadata_only',
      'content_type': contentType,
      'byte_length': capture.length,
      'stream_complete': streamComplete,
    },
  };

  Map<String, Object?> _overflowMetadata(
    _BodyCapture capture,
    String? contentType,
  ) => {
    'byte_length': capture.length,
    'incomplete_reason': 'capture_buffer_overflow',
    'capture': {
      'complete': false,
      'reason': 'capture_buffer_overflow',
      'budget_scope': capture.overflowScope,
      'captured_bytes': capture.capturedBytes,
      'byte_length': capture.length,
      'content_type': contentType,
    },
  };

  Map<String, Object?> _describeCapturedSync(
    _BodyCapture capture,
    String? contentType,
    bool complete,
  ) {
    if (capture.isMetadataOnly) {
      return _metadataOnlyPayload(capture, contentType, complete);
    }
    if (capture.isDisposed && capture.length > 0) {
      return {
        'captured_bytes': 0,
        'byte_length': capture.length,
        'complete': false,
        'content_type': contentType,
        'incomplete_reason': captureError != null
            ? 'capture_serialization_failed'
            : 'capture_buffer_disposed',
      };
    }
    if (capture.useAttachment) {
      return {
        'body_attachment': true,
        'captured_bytes': capture.capturedBytes,
        'complete': complete && !capture.isOverflowed && captureError == null,
        'content_type': contentType,
        if (capture.isOverflowed) ..._overflowMetadata(capture, contentType),
      };
    }
    if (capture.isOverflowed && capture.capturedBytes == 0) {
      return {
        'captured_bytes': 0,
        'complete': false,
        'content_type': contentType,
        ..._overflowMetadata(capture, contentType),
      };
    }
    final described = describeDiagnosticBody(
      capture.peekBytes(),
      contentType,
      complete && !capture.isOverflowed && captureError == null,
    );
    if (capture.isOverflowed) {
      return {...described, ..._overflowMetadata(capture, contentType)};
    }
    return described;
  }

  Map<String, Object?> _materializeEvidenceSync() {
    if (evidence != null) return evidence!;
    final requestBody = _librarySearch
        ? _privateLibraryBody(
            requestBytes,
            requestComplete,
            logicalBody: options.data,
            search: true,
          )
        : _describeCapturedSync(
            requestBytes,
            options.contentType,
            requestComplete,
          );
    final responseBody = _libraryReader
        ? _privateLibraryBody(
            responseBytes,
            responseComplete,
            logicalBody: interceptedResponse,
          )
        : _describeCapturedSync(
            responseBytes,
            _responseHeaderValue(responseHeaders, Headers.contentTypeHeader),
            responseComplete,
          );
    final exchange = _buildExchangePayload(requestBody, responseBody);
    final cleaned = DiagnosticRedactor.value(exchange) as Map<String, Object?>;
    final ref = <String, Object?>{
      'session_id': AppLog.sessionId,
      'seq': _reservedSeq ?? AppLog.reserveSequence(),
    };
    return evidence = {'record_ref': ref, 'exchange': cleaned};
  }

  Map<String, Object?> _materializeTraceEvidenceEntry() {
    final snapshot = _materializeEvidenceSync();
    final ref = snapshot['record_ref']! as Map<String, Object?>;
    final details = snapshot['exchange']! as Map<String, Object?>;
    final identity = '${ref['session_id']}:${ref['seq']}';
    return {
      'id': identity,
      'label': 'http.exchange',
      'details': {'record_ref': ref, ...details},
    };
  }

  Future<Map<String, Object?>> _bodyAsync(
    _BodyCapture capture,
    String? contentType,
    bool complete,
  ) async {
    if (capture.isMetadataOnly) {
      return _metadataOnlyPayload(capture, contentType, complete);
    }
    if (capture.isDisposed && capture.length > 0) {
      return {
        'captured_bytes': 0,
        'byte_length': capture.length,
        'complete': false,
        'content_type': contentType,
        'incomplete_reason': captureError != null
            ? 'capture_serialization_failed'
            : 'capture_buffer_disposed',
      };
    }
    final intact = complete && !capture.isOverflowed && captureError == null;
    final attachmentBody = capture.buildAttachmentBody(
      contentType,
      complete && captureError == null,
      incompleteReason: captureError != null ? 'capture_error' : null,
    );
    if (attachmentBody != null) {
      final part = identical(capture, requestBytes) ? 'request' : 'response';
      _bodyFiles[part] = attachmentBody;
      return {
        'body_attachment': true,
        'captured_bytes': attachmentBody.length,
        'complete': attachmentBody.complete && captureError == null,
        'content_type': contentType,
        if (capture.isOverflowed) ..._overflowMetadata(capture, contentType),
      };
    }
    if (capture.isOverflowed && capture.capturedBytes == 0) {
      return {
        'captured_bytes': 0,
        'complete': false,
        'content_type': contentType,
        ..._overflowMetadata(capture, contentType),
      };
    }
    final bytes = capture.peekBytes();
    final described = bytes.length > 16 * 1024
        ? await _describeBodyInBackground(bytes, contentType, intact)
        : describeDiagnosticBody(bytes, contentType, intact);
    if (capture.isOverflowed) {
      return {...described, ..._overflowMetadata(capture, contentType)};
    }
    return described;
  }

  Map<String, Object?> _privateLibraryBody(
    _BodyCapture capture,
    bool complete, {
    Object? logicalBody,
    bool search = false,
  }) {
    final bytes = capture.peekBytes();
    final metadata = {
      'captured_bytes': capture.length,
      'complete': complete && captureError == null,
    };
    if (capture.length == 0 && logicalBody == null) return metadata;
    if (search && (bytes.isNotEmpty || capture.length == 0)) {
      try {
        final source = bytes.isEmpty ? logicalBody : utf8.decode(bytes);
        final json = source is String ? jsonDecode(source) : source;
        if (json is Map && json['queryFieldList'] is List) {
          final queryFields = json['queryFieldList'] as List;
          return {
            ...metadata,
            'body': jsonEncode({
              ...json,
              'queryFieldList': [
                for (final query in queryFields.cast<Map>())
                  {...query, 'values': DiagnosticRedactor.personal},
              ],
            }),
            'encoding': 'utf-8',
          };
        }
      } catch (_) {
        // 请求截断或变更格式时继续遮蔽原文。
      }
    }
    return {
      ...metadata,
      'body': DiagnosticRedactor.personal,
      'redaction_reason': search ? 'library_search_terms' : 'library_loans',
    };
  }

  void abortOnAdapterClose({
    String reason = 'HTTP 客户端在响应结束前强制关闭，已释放未消费缓冲',
    String code = 'http_adapter_closed',
  }) {
    if (finished) return;
    requestBytes.dispose();
    responseBytes.dispose();
    unawaited(
      enqueueFinish(
        error: DiagnosticException(reason, code: code, stage: 'response.read'),
      ),
    );
  }

  Future<void> enqueueFinish({Object? error, StackTrace? stackTrace}) {
    if (_finishing != null) return _finishing!;
    finished = true;
    onFinishEnqueued?.call();
    onFinishEnqueued = null;
    watch.stop();
    // 在入队后台整理之前固定 Trace、Span、单调序号与附件证据引用，
    // 保证并发整理或缓冲过载时缺口记录与证据关联不会错位或丢失。
    final seq = _reservedSeq ??= AppLog.reserveSequence();
    span.run(
      () => AppLog.registerLazyEvidence(
        '${AppLog.sessionId}:$seq',
        _materializeTraceEvidenceEntry,
      ),
    );
    late final Future<void> task;
    task = _finish(error: error, stackTrace: stackTrace).whenComplete(() {
      _inFlightFinishes.remove(task);
    });
    _inFlightFinishes.add(task);
    return _finishing = task;
  }

  Future<void> _finish({Object? error, StackTrace? stackTrace}) async {
    try {
      await diagnosticBeforePersistForTesting?.call();
      final requestBody = _librarySearch
          ? _privateLibraryBody(
              requestBytes,
              requestComplete,
              logicalBody: options.data,
              search: true,
            )
          : await _bodyAsync(
              requestBytes,
              options.contentType,
              requestComplete,
            );
      final responseBody = _libraryReader
          ? _privateLibraryBody(
              responseBytes,
              responseComplete,
              logicalBody: interceptedResponse,
            )
          : await _bodyAsync(
              responseBytes,
              _responseHeaderValue(responseHeaders, Headers.contentTypeHeader),
              responseComplete,
            );
      final exchange = _buildExchangePayload(requestBody, responseBody);
      evidence = await span.run(
        () => AppLog.recordHttpExchangeAsync(
          'http',
          exchange,
          error: error,
          stackTrace: stackTrace,
          bodyFiles: _bodyFiles.isEmpty ? null : _bodyFiles,
          reservedSequence: _reservedSeq,
        ),
      );
    } catch (error, stackTrace) {
      // 诊断失败本身必须可见，但不能改变请求返回值或吞掉业务原始错误。
      span.run(
        () => AppLog.logger('http').warning(
          'capture.failed',
          fields: {
            'request_id': requestId,
            'reason_code': 'capture_serialization_failed',
          },
          error: error,
          stackTrace: stackTrace,
        ),
      );
    } finally {
      requestBytes.dispose();
      responseBytes.dispose();
    }
  }
}
