import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'diagnostic_redactor.dart';

/// 尚未进入日志附件的正文数据源；可为可信磁盘文件或内存分片（零拷贝移交 Worker）。
class DiagnosticBodyFile {
  const DiagnosticBodyFile({
    required String this.path,
    required this.length,
    required this.complete,
    this.contentType,
    this.deleteAfterRead = false,
    this.incompleteReason,
  }) : chunks = null,
       bytes = null;

  const DiagnosticBodyFile.memory({
    required List<Uint8List> this.chunks,
    required this.length,
    required this.complete,
    this.contentType,
    this.incompleteReason,
  }) : path = null,
       bytes = null,
       deleteAfterRead = false;

  const DiagnosticBodyFile._materialized({
    required Uint8List this.bytes,
    required this.length,
    required this.complete,
    this.contentType,
    this.incompleteReason,
  }) : path = null,
       chunks = null,
       deleteAfterRead = false;

  final String? path;
  final List<Uint8List>? chunks;
  final Uint8List? bytes;
  final int length;
  final bool complete;
  final String? contentType;
  final bool deleteAfterRead;
  final String? incompleteReason;
}

/// 预处理后的索引或附件记录，供日志存储与后台隔离区共享。
class PreparedLogRecord {
  const PreparedLogRecord(this.record, this.bytes, this.compressed);
  final Map<String, dynamic>? record;
  final List<int> bytes;
  final List<int>? compressed;
}

/// 将原始字节描述为可序列化的诊断正文摘要（文本或 base64）。
Map<String, Object?> describeDiagnosticBody(
  Uint8List bytes,
  String? contentType,
  bool complete,
) {
  final type = contentType?.toLowerCase() ?? '';
  final textual =
      type.isEmpty ||
      type.startsWith('text/') ||
      type.contains('json') ||
      type.contains('xml') ||
      type.contains('javascript') ||
      type.contains('x-www-form-urlencoded');
  if (textual) {
    final decoded = DiagnosticRedactor.decodeStrictUtf8(
      bytes,
      allowTruncatedTail: !complete,
    );
    if (decoded != null) {
      return {
        'body': decoded,
        'encoding': 'utf-8',
        'captured_bytes': bytes.length,
        'complete': complete,
      };
    }
    // 保留非 UTF-8 实体原始字节，避免损坏正文冒充有效文本。
  }
  return {
    'body_base64': base64Encode(bytes),
    'encoding': 'base64',
    'content_type': contentType,
    'captured_bytes': bytes.length,
    'complete': complete,
  };
}

Iterable<Uint8List> _bodyChunks(DiagnosticBodyFile body) sync* {
  if (body.bytes case final data?) {
    final limit = body.length < data.length ? body.length : data.length;
    for (var offset = 0; offset < limit; offset += 64 * 1024) {
      final end = offset + 64 * 1024 < limit ? offset + 64 * 1024 : limit;
      yield Uint8List.sublistView(data, offset, end);
    }
    return;
  }
  if (body.chunks case final chunks?) {
    var remaining = body.length;
    for (final chunk in chunks) {
      if (remaining <= 0) break;
      if (chunk.length <= remaining) {
        yield chunk;
        remaining -= chunk.length;
      } else {
        yield Uint8List.sublistView(chunk, 0, remaining);
        remaining = 0;
      }
    }
    return;
  }
  final file = File(body.path!).openSync();
  var remaining = body.length;
  try {
    while (remaining > 0) {
      final bytes = file.readSync(
        remaining < 64 * 1024 ? remaining : 64 * 1024,
      );
      if (bytes.isEmpty) throw const FormatException('诊断正文文件被截断');
      remaining -= bytes.length;
      yield bytes;
    }
  } finally {
    file.closeSync();
  }
}

class _AttachmentSink implements Sink<List<int>> {
  _AttachmentSink(this.file);
  final RandomAccessFile file;
  @override
  void add(List<int> bytes) => file.writeFromSync(bytes);
  @override
  void close() {}
}

class _CountingSink implements Sink<List<int>> {
  _CountingSink(this.output);
  final Sink<List<int>> output;
  int length = 0;
  @override
  void add(List<int> bytes) {
    length += bytes.length;
    output.add(bytes);
  }

  @override
  void close() => output.close();
}

class _BodyEncodingSink implements Sink<List<int>> {
  _BodyEncodingSink(this.output);
  final Sink<List<int>> output;
  @override
  void add(List<int> bytes) => output.add(bytes);
  @override
  void close() {}
}

class _TextCounter implements StringSink {
  _TextCounter(this.consume);
  final void Function(String) consume;
  @override
  void write(Object? object) => consume('$object');
  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      write(objects.join(separator));
  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));
  @override
  void writeln([Object? object = '']) => write('$object\n');
}

({String? encoding, String? decodedText}) _detectBodyText(
  DiagnosticBodyFile body,
) {
  if (body.bytes case final raw?) {
    final bytes = raw.length == body.length
        ? raw
        : Uint8List.sublistView(
            raw,
            0,
            body.length < raw.length ? body.length : raw.length,
          );
    final decoded = DiagnosticRedactor.decodeStrictUtf8(
      bytes,
      allowTruncatedTail: !body.complete,
    );
    if (decoded != null) {
      var controls = 0;
      for (var i = 0; i < decoded.length; i++) {
        final u = decoded.codeUnitAt(i);
        if ((u < 32 && u != 9 && u != 10 && u != 13) || u == 127) {
          controls++;
        }
      }
      if (decoded.isEmpty || controls / decoded.length < 0.05) {
        return (encoding: 'utf-8', decodedText: decoded);
      }
    }
    var printable = 0;
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      if ((b >= 32 && b <= 126) || b == 9 || b == 10 || b == 13) {
        printable++;
      }
    }
    if (bytes.isEmpty || printable / bytes.length >= 0.85) {
      return (encoding: 'latin1', decodedText: latin1.decode(bytes));
    }
    return (encoding: null, decodedText: null);
  }

  var printable = 0;
  var controls = 0;
  var units = 0;
  var validUtf8 = true;
  final decoder = utf8.decoder.startChunkedConversion(
    StringConversionSink.fromStringSink(
      _TextCounter((text) {
        units += text.length;
        for (var i = 0; i < text.length; i++) {
          final u = text.codeUnitAt(i);
          if ((u < 32 && u != 9 && u != 10 && u != 13) || u == 127) {
            controls++;
          }
        }
      }),
    ),
  );
  for (final bytes in _bodyChunks(body)) {
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      if ((b >= 32 && b <= 126) || b == 9 || b == 10 || b == 13) {
        printable++;
      }
    }
    if (validUtf8) {
      try {
        decoder.add(bytes);
      } on FormatException {
        validUtf8 = false;
      }
    }
  }
  if (validUtf8) {
    try {
      decoder.close();
    } on FormatException {
      // 仅当正文本身未完整采集且所有前序分片均为严格合法 UTF-8 时，
      // 允许忽略末尾 1–3 字节被截断的残缺多字节序列，避免敏感文本退化为未脱敏 base64。
      if (body.complete) validUtf8 = false;
    }
  }
  if (validUtf8 && (units == 0 || controls / units < .05)) {
    return (encoding: 'utf-8', decodedText: null);
  }
  if (body.length == 0 || printable / body.length >= .85) {
    return (encoding: 'latin1', decodedText: null);
  }
  return (encoding: null, decodedText: null);
}

/// 同步流式读取正文数据并直接写入脱敏压缩附件，返回未压缩记录字节数。
int writeBodyAttachmentSync(
  String path,
  Map<String, Object?> record,
  Map<String, DiagnosticBodyFile> bodies,
) {
  final output = File(path).openSync(mode: FileMode.write);
  final compressed = gzip.encoder.startChunkedConversion(
    _AttachmentSink(output),
  );
  final sink = _CountingSink(compressed);
  final attrs = record['attrs'];
  final details = attrs is Map ? attrs['details'] : null;
  final request = details is Map ? details['request'] : null;
  final url = request is Map ? request['url'] : null;
  final requestPath = url is String
      ? Uri.tryParse(url)?.path.toLowerCase()
      : null;
  final credentials = const {
    '/authserver/startassertion',
    '/authserver/finishassertion',
    '/authserver/startregister',
    '/authserver/finishregister',
  }.contains(requestPath);
  void write(String value) => sink.add(utf8.encode(value));
  void json(Object? value, List<String> route) {
    final part =
        route.length == 3 && route[0] == 'attrs' && route[1] == 'details'
        ? bodies[route[2]]
        : null;
    if (part != null && value is Map) {
      final detected = _detectBodyText(part);
      final encoding = detected.encoding;
      final metadata = Map<String, Object?>.from(value)
        ..remove('body_attachment');
      metadata['encoding'] = encoding ?? 'base64';
      metadata['captured_bytes'] = part.length;
      metadata['complete'] = part.complete;
      if (part.incompleteReason != null) {
        metadata['incomplete_reason'] = part.incompleteReason;
      }
      final prefix = jsonEncode(metadata);
      write(prefix.substring(0, prefix.length - 1));
      write(',');
      if (encoding != null) {
        final String rawText;
        if (detected.decodedText != null) {
          rawText = detected.decodedText!;
        } else {
          final buffer = StringBuffer();
          final converter =
              (encoding == 'utf-8' ? utf8.decoder : latin1.decoder)
                  .startChunkedConversion(
                    StringConversionSink.fromStringSink(buffer),
                  );
          for (final chunk in _bodyChunks(part)) {
            converter.add(chunk);
          }
          try {
            converter.close();
          } on FormatException {
            if (part.complete) rethrow;
          }
          rawText = buffer.toString();
        }
        final text = DiagnosticRedactor.text(
          rawText,
          credentialContext: credentials,
        );
        write('"body":${jsonEncode(text)}}');
      } else {
        write('"body_base64":"');
        final encoder = base64.encoder
            .fuse(ascii.encoder)
            .startChunkedConversion(_BodyEncodingSink(sink));
        for (final chunk in _bodyChunks(part)) {
          encoder.add(chunk);
        }
        // 使用不关闭总输出的 sink，正文结束后还要写 JSON 的其余字段。
        encoder.close();
        write('"}');
      }
    } else if (value is Map) {
      write('{');
      var first = true;
      for (final entry in value.entries) {
        if (!first) write(',');
        first = false;
        write('${jsonEncode(entry.key.toString())}:');
        json(entry.value, [...route, entry.key.toString()]);
      }
      write('}');
    } else if (value is Iterable) {
      write('[');
      var first = true;
      for (final item in value) {
        if (!first) write(',');
        first = false;
        json(item, const []);
      }
      write(']');
    } else {
      write(jsonEncode(value));
    }
  }

  try {
    json(record, const []);
    write('\n');
    sink.close();
    output.flushSync();
    return sink.length;
  } finally {
    output.closeSync();
    for (final body in bodies.values) {
      if (body.deleteAfterRead && body.path != null) {
        try {
          File(body.path!).deleteSync();
        } catch (_) {}
      }
    }
  }
}

/// 标记存储缺口或超限元信息。
Map<String, dynamic> markDiagnosticStorage(
  Map<String, dynamic> record,
  Map<String, Object?> values,
) {
  final attrs = record['attrs'] is Map ? record['attrs'] as Map : const {};
  final detail = attrs['details'];
  final details = detail is Map
      ? detail
      : <String, Object?>{'original_details': ?detail};
  return {
    ...record,
    'attrs': {
      ...attrs,
      'details': {
        ...details,
        'storage': {
          ...?(details['storage'] is Map ? details['storage'] as Map : null),
          ...values,
        },
      },
    },
  };
}

/// 同步准备待写日志记录（编码、缺口标记与可选 gzip 压缩）。
PreparedLogRecord prepareLogRecordSync(
  String? line,
  Map<String, Object?>? input,
  Set<String> evictedTraces,
  bool attachmentsEnabled,
) {
  Map<String, dynamic>? record;
  if (input != null) {
    record = Map<String, dynamic>.from(input);
  } else {
    try {
      final decoded = jsonDecode(line!);
      if (decoded is Map<String, dynamic>) record = decoded;
    } catch (_) {
      /* 兼容无结构化清洗器的普通行存储。 */
    }
  }
  if (record != null) {
    final trace = record['trace_id'];
    final group = trace is String && trace.isNotEmpty
        ? '${record['session_id'] ?? ''}:$trace'
        : null;
    if (evictedTraces.contains(group)) {
      record = markDiagnosticStorage(record, {
        'history_missing': true,
        'reason': 'operation_history_evicted',
      });
      line = null;
    }
  }
  final encoded = utf8.encode('${line ?? jsonEncode(record)}\n');
  final compressed = attachmentsEnabled && encoded.length > 64 * 1024
      ? gzip.encode(encoded)
      : null;
  return PreparedLogRecord(record, encoded, compressed);
}

typedef _WireBodyDescriptor = (
  String? path,
  TransferableTypedData? data,
  int length,
  bool complete,
  String? contentType,
  bool deleteAfterRead,
  String? incompleteReason,
);

void _workerEntry(SendPort replyPort) {
  final commands = ReceivePort();
  replyPort.send(commands.sendPort);

  void sendOk(int reqId, Object? payload) =>
      replyPort.send((reqId, true, payload));

  void sendErr(int reqId, Object error, [StackTrace? stackTrace]) {
    final message = error is FormatException
        ? ('format', error.message)
        : error is FileSystemException
        ? ('fs', error.message, error.path)
        : ('error', error.toString());
    replyPort.send((reqId, false, message));
  }

  commands.listen((Object? message) {
    if (message is! (String, int, Object?)) return;
    final (op, reqId, arg) = message;
    try {
      switch (op) {
        case 'describe_body':
          final (data, contentType, complete) =
              arg! as (TransferableTypedData, String?, bool);
          final bytes = data.materialize().asUint8List();
          sendOk(reqId, describeDiagnosticBody(bytes, contentType, complete));
        case 'redact_value':
          sendOk(reqId, DiagnosticRedactor.value(arg));
        case 'redact_write':
          final (details, errorChain, stackTrace) =
              arg! as (Object?, List<Map<String, Object?>>?, String?);
          final cleanedDetails = details == null
              ? null
              : DiagnosticRedactor.value(details);
          final cleanedChain = errorChain == null
              ? null
              : DiagnosticRedactor.value(errorChain);
          final cleanedStack = stackTrace == null
              ? null
              : DiagnosticRedactor.text(stackTrace);
          sendOk(reqId, (cleanedDetails, cleanedChain, cleanedStack));
        case 'write_body_attachment':
          final (path, record, wireBodies) =
              arg!
                  as (
                    String,
                    Map<String, Object?>,
                    Map<String, _WireBodyDescriptor>,
                  );
          final bodies = <String, DiagnosticBodyFile>{
            for (final entry in wireBodies.entries)
              entry.key: entry.value.$2 != null
                  ? DiagnosticBodyFile._materialized(
                      bytes: entry.value.$2!.materialize().asUint8List(),
                      length: entry.value.$3,
                      complete: entry.value.$4,
                      contentType: entry.value.$5,
                      incompleteReason: entry.value.$7,
                    )
                  : DiagnosticBodyFile(
                      path: entry.value.$1!,
                      length: entry.value.$3,
                      complete: entry.value.$4,
                      contentType: entry.value.$5,
                      deleteAfterRead: entry.value.$6,
                      incompleteReason: entry.value.$7,
                    ),
          };
          sendOk(reqId, writeBodyAttachmentSync(path, record, bodies));
        case 'prepare_record':
          final (line, input, evictedTraces, attachmentsEnabled) =
              arg! as (String?, Map<String, Object?>?, Set<String>, bool);
          final prepared = prepareLogRecordSync(
            line,
            input,
            evictedTraces,
            attachmentsEnabled,
          );
          final bytesData = TransferableTypedData.fromList([
            Uint8List.fromList(prepared.bytes),
          ]);
          final compressedData = prepared.compressed == null
              ? null
              : TransferableTypedData.fromList([
                  Uint8List.fromList(prepared.compressed!),
                ]);
          sendOk(reqId, (prepared.record, bytesData, compressedData));
        case 'shutdown':
          sendOk(reqId, null);
          commands.close();
      }
    } catch (error, stackTrace) {
      sendErr(reqId, error, stackTrace);
    }
  });
}

/// 常驻后台诊断 Isolate 通道，复用单一工作线程执行脱敏、压缩与编解码。
class DiagnosticWorker {
  DiagnosticWorker._();

  static Isolate? _isolate;
  static SendPort? _commands;
  static ReceivePort? _responses;
  static ReceivePort? _exitPort;
  static Future<SendPort>? _starting;
  static int _nextRequestId = 0;
  static final Map<int, Completer<Object?>> _pending =
      HashMap<int, Completer<Object?>>();

  /// 仅测试中校验常驻 Worker 只会按需启动一次。
  @visibleForTesting
  static int get spawnCountForTesting => _spawnCount;
  static int _spawnCount = 0;

  static Future<SendPort> _ensureStarted() {
    final existing = _commands;
    if (existing != null) return Future.value(existing);
    return _starting ??= _start();
  }

  static Future<SendPort> _start() async {
    final responses = ReceivePort();
    final exitPort = ReceivePort();
    final ready = Completer<SendPort>();
    Isolate? isolate;
    try {
      _spawnCount++;
      isolate = await Isolate.spawn(
        _workerEntry,
        responses.sendPort,
        onExit: exitPort.sendPort,
        debugName: 'nuist-diagnostic-worker',
      );
      _isolate = isolate;
      _responses = responses;
      _exitPort = exitPort;
      exitPort.listen((_) {
        if (!ready.isCompleted) {
          ready.completeError(const FileSystemException('诊断后台 Worker 提前退出'));
        }
        _handleExit(responses, exitPort);
      });
      responses.listen((Object? message) {
        if (message is SendPort) {
          _commands = message;
          if (!ready.isCompleted) ready.complete(message);
          return;
        }
        if (message is (int, bool, Object?)) {
          final (reqId, ok, payload) = message;
          final completer = _pending.remove(reqId);
          if (completer == null || completer.isCompleted) return;
          if (ok) {
            completer.complete(payload);
          } else {
            completer.completeError(_decodeWorkerError(payload));
          }
        }
      });
      return await ready.future;
    } catch (error) {
      _handleExit(responses, exitPort);
      isolate?.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      _starting = null;
    }
  }

  static Object _decodeWorkerError(Object? payload) {
    if (payload is (String, String, String?)) {
      final (kind, message, path) = payload;
      if (kind == 'fs') return FileSystemException(message, path);
      return StateError(message);
    }
    if (payload is (String, String)) {
      final (kind, message) = payload;
      if (kind == 'format') return FormatException(message);
      return StateError(message);
    }
    return StateError('$payload');
  }

  static void _handleExit(ReceivePort responses, ReceivePort exitPort) {
    if (identical(_responses, responses)) {
      _isolate = null;
      _commands = null;
      _responses = null;
      _exitPort = null;
      final pending = Map<int, Completer<Object?>>.of(_pending);
      _pending.clear();
      for (final completer in pending.values) {
        if (!completer.isCompleted) {
          completer.completeError(const FileSystemException('诊断正文后台处理已结束'));
        }
      }
    }
    responses.close();
    exitPort.close();
  }

  static Future<T> _call<T>(String op, Object? arg) async {
    final port = await _ensureStarted();
    final reqId = ++_nextRequestId;
    final completer = Completer<Object?>();
    _pending[reqId] = completer;
    try {
      port.send((op, reqId, arg));
    } catch (error) {
      _pending.remove(reqId);
      rethrow;
    }
    final result = await completer.future;
    return result as T;
  }

  /// 在后台描述 16 KiB–64 KiB 内存正文。
  static Future<Map<String, Object?>> describeBody(
    Uint8List bytes,
    String? contentType,
    bool complete,
  ) => _call<Map<String, Object?>>('describe_body', (
    TransferableTypedData.fromList([bytes]),
    contentType,
    complete,
  ));

  /// 在后台对完整交流结构做定点脱敏。
  static Future<Map<String, Object?>> redactValue(
    Map<String, Object?> value,
  ) async =>
      await _call<Object?>('redact_value', value) as Map<String, Object?>;

  /// 在后台一次性完成日志写入载荷的详情、异常链与堆栈脱敏。
  static Future<(Object?, Object?, String?)> redactWritePayload({
    Object? details,
    List<Map<String, Object?>>? errorChain,
    String? stackTrace,
  }) => _call<(Object?, Object?, String?)>('redact_write', (
    details,
    errorChain,
    stackTrace,
  ));

  /// 在后台将内存分片（零拷贝）或磁盘文件脱敏并流式压缩写入附件文件。
  static Future<int> writeBodyAttachment(
    String path,
    Map<String, Object?> record,
    Map<String, DiagnosticBodyFile> bodies,
  ) {
    final wireBodies = <String, _WireBodyDescriptor>{
      for (final entry in bodies.entries)
        entry.key: (
          entry.value.path,
          entry.value.chunks != null
              ? TransferableTypedData.fromList(entry.value.chunks!)
              : entry.value.bytes != null
              ? TransferableTypedData.fromList([entry.value.bytes!])
              : null,
          entry.value.length,
          entry.value.complete,
          entry.value.contentType,
          entry.value.deleteAfterRead,
          entry.value.incompleteReason,
        ),
    };
    return _call<int>('write_body_attachment', (path, record, wireBodies));
  }

  /// 在后台准备日志记录并完成 UTF-8 编码与可选 gzip 压缩。
  static Future<PreparedLogRecord> prepareRecord(
    String? line,
    Map<String, Object?>? record,
    Set<String> evictedTraces,
    bool attachmentsEnabled,
  ) async {
    final (preparedRecord, bytesData, compressedData) =
        await _call<
          (Map<String, dynamic>?, TransferableTypedData, TransferableTypedData?)
        >('prepare_record', (line, record, evictedTraces, attachmentsEnabled));
    return PreparedLogRecord(
      preparedRecord,
      bytesData.materialize().asUint8List(),
      compressedData?.materialize().asUint8List(),
    );
  }

  /// 优雅关闭常驻 Worker，供测试清理或进程退出前调用。
  static Future<void> shutdown() async {
    final starting = _starting;
    if (starting != null) {
      try {
        await starting;
      } catch (_) {}
    }
    final isolate = _isolate;
    final commands = _commands;
    final responses = _responses;
    final exitPort = _exitPort;
    if (isolate == null) return;
    if (commands != null) {
      try {
        await _call<void>('shutdown', null).timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (identical(_isolate, isolate)) {
      _isolate = null;
      _commands = null;
      _responses = null;
      _exitPort = null;
      final pending = Map<int, Completer<Object?>>.of(_pending);
      _pending.clear();
      for (final completer in pending.values) {
        if (!completer.isCompleted) {
          completer.completeError(const FileSystemException('诊断正文后台处理已关闭'));
        }
      }
      responses?.close();
      exitPort?.close();
      isolate.kill(priority: Isolate.immediate);
    }
  }

  /// 供测试重置时同时清空启动计数（内部方法，供 AppLog.resetForTesting 调用）。
  static Future<void> resetForTesting() async {
    await shutdown();
    _spawnCount = 0;
  }
}
