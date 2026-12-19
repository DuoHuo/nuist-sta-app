import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_directories.dart';
import '../config/campus_config.dart';
import '../config/api_endpoints.dart';
import 'diagnostic_error.dart';
import 'diagnostic_redactor.dart';
import 'diagnostic_worker.dart';
import 'log_store.dart';

/// 应用日志级别。所有级别均本地留存，控制台默认显示关键结果。
enum AppLogLevel { debug, info, warning, error, fatal }

/// 统一日志入口。业务代码应通过 [logger] 获取带作用域的 [AppLogger]。
class AppLog {
  AppLog._();

  static const formatVersion = 2;
  static final String _sessionId = _randomHex(8);

  /// 供诊断拦截器与序列化逻辑读取当前进程会话标识。
  static String get sessionId => _sessionId;

  static final RegExp _hex16Pattern = RegExp(r'^[a-f0-9]{16}$');
  static final RegExp _hex32Pattern = RegExp(r'^[a-f0-9]{32}$');
  static final RegExp _appVersionPattern = RegExp(
    r'^\d{1,3}(?:\.\d{1,3}){1,3}(?:[-+][A-Za-z0-9_.-]{1,32})?$',
  );
  static final RegExp _buildNumberPattern = RegExp(r'^\d{1,9}$');
  static final RegExp _localePattern = RegExp(
    r'^[a-zA-Z]{2,3}(?:[_-][a-zA-Z0-9]{2,8}){0,3}$',
  );
  static final RegExp _leadingLevelPattern = RegExp(r'^[A-Z]+\s+');
  static final RegExp _upperMethodPattern = RegExp(r'^[A-Z]+$');
  static final RegExp _scopePrefixPattern = RegExp(r'^(?:core|shell)\.');
  static final RegExp _lineBreakPattern = RegExp(r'[\r\n]+');
  static final RegExp _whitespacePattern = RegExp(r'\s');
  static final RegExp _invalidNameCharsPattern = RegExp(r'[^a-z0-9_.-]+');
  static final RegExp _multiUnderscorePattern = RegExp(r'_+');
  static final RegExp _digits6To20Pattern = RegExp(r'\d{6,20}');
  static final RegExp _hostAliasPattern = RegExp(r'^host_(?:\d{1,3}|other)$');
  static final RegExp _attachmentNamePattern = RegExp(
    r'^[a-f0-9-]+\.json\.gz$',
  );
  static final RegExp _scriptCodePattern = RegExp(
    r'(?: -> code |recheck code )(-?\d{1,5})(?!\d)',
  );
  static final RegExp _identifierLowerPattern = RegExp(
    r'^[a-zA-Z][a-zA-Z0-9_.-]{0,95}$',
  );
  static final RegExp _identifierUpperPattern = RegExp(
    r'^[A-Za-z][A-Za-z0-9_.-]{0,95}$',
  );
  static final RegExp _hostForbiddenCharsPattern = RegExp(r'[\s/@?#]');
  static final RegExp _typeNamePattern = RegExp(
    r'^[A-Za-z_$][A-Za-z0-9_$]{0,79}$',
  );
  static final RegExp _appIdPattern = RegExp(r'^[a-z][a-z_-]{0,63}$');
  static final RegExp _pemBlockPattern = RegExp(
    r'-----BEGIN [^-]+-----.*?-----END [^-]+-----',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _jwtPattern = RegExp(
    r'\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b',
  );
  static final RegExp _authHeaderPattern = RegExp(
    r'\b(?:authorization|proxy-authorization|(?:set-)?cookie)\s*[:=][^\r\n]*',
    caseSensitive: false,
  );
  static final RegExp _authSchemePattern = RegExp(
    r'\b(?:bearer|basic)\s+[^\s,;]+',
    caseSensitive: false,
  );
  static final RegExp _kvSecretPattern = RegExp(
    r'\b(authorization|cookie|ticket|token|password|secret|signature|pin)\s*[:=]\s*[^\s,;]+',
    caseSensitive: false,
  );
  static final RegExp _standaloneDigits6To20Pattern = RegExp(
    r'(?<!\d)\d{6,20}(?!\d)',
  );
  static final RegExp _httpUrlPattern = RegExp(
    r'''https?://[^\s<>"']+''',
    caseSensitive: false,
  );
  static final RegExp _ipv4Pattern = RegExp(
    r'\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b',
  );
  static final RegExp _domainPattern = RegExp(
    r'(?<![a-zA-Z0-9_-])(?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}(?::\d+)?',
  );
  static final RegExp _crlfTabPattern = RegExp(r'[\r\n\t]+');

  /// 本次运行是否已通过版本号五连击显示日志入口，不影响日志记录级别。
  static final ValueNotifier<bool> diagnosticsVisible = ValueNotifier(false);
  static final ValueNotifier<bool> verboseEnabled = ValueNotifier(false);
  static final ValueNotifier<DateTime?> verboseExpiresAt = ValueNotifier(null);
  static final ValueNotifier<bool> storageAvailable = ValueNotifier(false);
  static final Object _contextKey = Object();
  static final Object _outcomeKey = Object();

  /// 显式报告当前操作的降级、跳过或取消，不把正常返回误记为完全成功。
  static void reportOutcome(String outcome, {String? reason}) {
    final result = Zone.current[_outcomeKey] as _OperationOutcome?;
    if (result == null) return;
    result.outcome = outcome;
    result.reason = reason;
  }

  /// 收集一项业务任务的最终结果，供共享 Future 的每位等待者复用。
  ///
  /// 只收集此作用域的直接操作；内部步骤失败是否影响整体由其业务操作决定。
  static Future<T> captureOutcome<T>(
    Future<T> Function() body, {
    required void Function(String outcome, String? reason) onOutcome,
  }) {
    final result = _OperationOutcome(capture: true);
    return runZoned(() async {
      try {
        return await body();
      } catch (_) {
        result.outcome = 'failed';
        rethrow;
      } finally {
        try {
          onOutcome(result.outcome, result.reason);
        } catch (error, stackTrace) {
          logger('app.logging').warning(
            'outcome.observer_failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
    }, zoneValues: {_outcomeKey: result});
  }

  /// 当前业务操作的本地关联标识，不发送到任何服务器。
  static String? get currentTraceId =>
      (Zone.current[_contextKey] as _LogContext?)?.traceId;

  /// 当前诊断阶段的本地关联标识。
  static String? get currentSpanId =>
      (Zone.current[_contextKey] as _LogContext?)?.spanId;

  static RotatingLogStore? _store;
  static DateTime? _verboseUntil;
  static Timer? _verboseTimer;
  static Timer? _maintenanceTimer;
  static Future<void>? _initialization;
  static Future<void>? _nativeCollection;
  static bool _clearingLogs = false;
  static int _sequence = 0;
  static int _evidenceSequence = 0;
  static int _hostSequence = 0;
  static final Map<String, String> _hostAliases = {};
  static bool _initialized = false;
  static bool _writingFallback = false;
  static bool _nativeConsoleAvailable = true;
  static final _startupRecords = <Map<String, Object?>>[];
  static int _startupRecordBytes = 0;
  static int _startupDropped = 0;
  static const _consoleChannel = MethodChannel('nuist/diagnostic_logging');
  static final bool _inFlutterTest = Platform.environment.containsKey(
    'FLUTTER_TEST',
  );

  @visibleForTesting
  static ValueChanged<Map<String, Object?>>? recordListenerForTesting;

  @visibleForTesting
  static bool consoleEnabledForTesting = false;

  /// 测试中覆盖批处理刷盘间隔；为 null 时在测试环境默认立即写盘以避免悬挂定时器。
  @visibleForTesting
  static Duration? flushIntervalForTesting;

  /// 测试中强制启用 _write 的后台 Worker 异步脱敏路径，验证固定元数据与缺口兜底。
  @visibleForTesting
  static bool forceAsyncRedactionForTesting = false;

  /// 测试中覆盖异步脱敏失败兜底时的堆栈清洗函数，用于验证二次异常回退与 persistence 不悬空。
  @visibleForTesting
  static String Function(String rawStack)? asyncFallbackStackRedactorForTesting;

  static final Set<Future<void> Function()> _pendingBarriers = {};
  static final Set<Future<void>> _pendingAsyncWrites = <Future<void>>{};

  /// 注册异步诊断管线屏障；导出、精确查证或测试重置前会等待所有在途写入落盘。
  static void registerPendingBarrier(Future<void> Function() barrier) {
    _pendingBarriers.add(barrier);
  }

  static Future<void> _waitPendingBarriers() async {
    for (final barrier in List<Future<void> Function()>.of(_pendingBarriers)) {
      await barrier();
    }
    while (_pendingAsyncWrites.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_pendingAsyncWrites));
    }
  }

  /// 为异步入队的 HTTP 诊断预先分配单调序号，保证缓存引用与最终落盘记录一致。
  static int reserveSequence() => ++_sequence;

  /// 在当前操作上下文内登记延迟构造的证据，避免正常成功路径提前做同步脱敏。
  static void registerLazyEvidence(
    String identity,
    Map<String, Object?> Function() supplier,
  ) {
    final context = Zone.current[_contextKey] as _LogContext?;
    final collection = context?.evidence;
    if (context == null || collection == null) return;
    collection.addLazy(identity, context, supplier);
  }

  /// 初始化缓存目录中的轮转日志。失败时退化为开发控制台日志。
  static Future<void> initialize({Directory? directory}) {
    if (_initialized) return Future.value();
    return _initialization ??= _initialize(directory);
  }

  static Future<void> _initialize(Directory? directory) async {
    try {
      final base = directory ?? await AppDirectories.temporary();
      final store = RotatingLogStore(
        Directory(
          '${base.path}${Platform.pathSeparator}nuist_sta_app'
          '${Platform.pathSeparator}logs',
        ),
        exportDirectory: Directory(
          '${base.path}${Platform.pathSeparator}nuist_sta_app'
          '${Platform.pathSeparator}exports',
        ),
        sanitizeRecord: _sanitizePersistedRecord,
        flushInterval:
            flushIntervalForTesting ??
            (_inFlutterTest ? null : const Duration(milliseconds: 250)),
      );
      await store.initialize();
      _store = store;
      for (final record in _startupRecords) {
        unawaited(
          store
              .appendRecord(record, background: _hasLargeDiagnostic(record))
              .catchError(_handleWriteError),
        );
      }
      _startupRecords.clear();
      _startupRecordBytes = 0;
      storageAvailable.value = true;
      if (kDebugMode) {
        verboseEnabled.value = false;
        await store.writeVerboseUntil(null);
      } else {
        final until = await store.readVerboseUntil();
        if (until != null && until.isAfter(DateTime.now().toUtc())) {
          _setVerboseUntil(until, persist: false);
        } else if (until != null) {
          await store.writeVerboseUntil(null);
        }
      }
      _initialized = true;
      if (_startupDropped > 0) {
        final dropped = _startupDropped;
        _startupDropped = 0;
        logger('app.logging').warning(
          'startup.records_evicted',
          fields: {
            'count': dropped,
            'details': {
              'capture': {
                'complete': false,
                'reason': 'startup_buffer_capacity',
              },
            },
          },
        );
      }
      if (!_inFlutterTest) {
        _maintenanceTimer = Timer.periodic(const Duration(hours: 1), (_) {
          unawaited(store.maintain().catchError(_handleWriteError));
        });
      }
      final environment = <String, Object?>{
        'platform': Platform.operatingSystem,
        'platform_version': Platform.operatingSystemVersion,
        'build_mode': kReleaseMode
            ? 'release'
            : kProfileMode
            ? 'profile'
            : 'debug',
      };
      if (!_inFlutterTest) {
        try {
          final info = await PackageInfo.fromPlatform();
          environment.addAll({
            'app_version': info.version,
            'build_number': info.buildNumber,
          });
        } catch (error) {
          environment['version_unavailable'] = error.runtimeType.toString();
        }
      }
      logger('app').info(
        'session.started',
        fields: {
          'log_format_version': formatVersion,
          'details': {'environment': environment},
        },
      );
      await collectNativeDiagnostics();
    } catch (error) {
      storageAvailable.value = false;
      _consoleFallback('日志初始化失败', error);
    } finally {
      if (!_initialized) _initialization = null;
    }
  }

  /// 接管全局错误出口，异常对象不再交给 Flutter 的原始文本展示器。
  static void installErrorHandlers() {
    final log = logger('app.errors');
    FlutterError.onError = (details) => log.error(
      'flutter.unhandled',
      error: details.exception,
      stackTrace: details.stack,
      errorKind: 'flutter_framework',
      fields: {
        'framework_error': _frameworkErrorKind(details.exception),
        'framework_library': _frameworkLibrary(details.library),
        'silent': details.silent,
      },
    );
    PlatformDispatcher.instance.onError = (error, stackTrace) {
      log.fatal(
        'platform.unhandled',
        error: error,
        stackTrace: stackTrace,
        errorKind: 'uncaught_async',
      );
      return true;
    };
  }

  /// 获取固定作用域的日志器，例如 `free_classroom.controller`。
  static AppLogger logger(String scope) => AppLogger._(scope);

  static String _frameworkLibrary(String? library) => switch (library) {
    'rendering library' => 'rendering',
    'widgets library' => 'widgets',
    'animation library' => 'animation',
    'scheduler library' => 'scheduler',
    'services library' => 'services',
    'gestures library' => 'gestures',
    'painting library' => 'painting',
    'image resource service' => 'image',
    _ => 'other',
  };

  static String _frameworkErrorKind(Object error) {
    if (error is! FlutterError) return 'exception';
    // 仅匹配框架已知的固定摘要，不记录诊断对象、组件内容或原始异常正文。
    try {
      for (final summary in error.diagnostics.whereType<ErrorSummary>()) {
        final text = summary.toDescription();
        for (final entry in const {
          'A RenderFlex overflowed': 'flex_overflow',
          'Incorrect use of ParentDataWidget': 'invalid_parent_data',
          'setState() called after dispose': 'set_state_after_dispose',
          'setState() or markNeedsBuild() called during build':
              'build_during_build',
          'RenderBox was not laid out': 'render_box_not_laid_out',
          'Vertical viewport was given unbounded height': 'unbounded_viewport',
          'Horizontal viewport was given unbounded width': 'unbounded_viewport',
          'BoxConstraints forces an infinite': 'infinite_constraints',
          'RenderFlex children have non-zero flex': 'unbounded_flex',
          'A GlobalKey was used multiple times': 'duplicate_global_key',
          'Duplicate GlobalKey': 'duplicate_global_key',
        }.entries) {
          if (text.startsWith(entry.key)) return entry.value;
        }
      }
    } catch (_) {
      // 诊断节点本身损坏时也不能让全局错误出口再次抛错。
    }
    return 'unclassified';
  }

  /// 将已知出口映射为安全服务类别，不输出真实主机名或 URL。
  static String serviceForHost(String host) =>
      _serviceCategories[host.toLowerCase()] ?? 'external';

  static final Map<String?, String> _serviceCategories = {
    CampusHosts.authserver: 'cas',
    CampusHosts.jwxt: 'jwxt',
    CampusHosts.icard: 'icard',
    CampusHosts.iportal: 'portal',
    CampusHosts.library: 'library',
    'apis.pocketuni.net': 'pu',
    CampusHosts.bulletin: 'bulletin',
    // CAS service 要求原样大写，查表键与 serviceForHost 的小写输入对齐。
    CampusHosts.labor.toLowerCase(): 'labor',
    CampusHosts.cxcyjy: 'innovation',
    CampusHosts.cxxf: 'innovation',
    CampusHosts.vpnController: 'vpn',
    CampusHosts.shuttleApi: 'shuttle',
    Uri.tryParse(kCampusMapBaseUrl)?.host: 'campus_map',
    Uri.tryParse(kCampusShuttlePageUrl)?.host: 'shuttle',
    Uri.tryParse(kContributorsEndpoint)?.host: 'community',
  };

  /// 错误分类只依赖类型和网络枚举，不求值异常正文。
  static String errorKindFor(Object error) =>
      _errorFields(error)['error_kind']! as String;

  static Map<String, Object?> _errorFields(Object error, [int depth = 0]) {
    final socketCode = error is SocketException
        ? error.osError?.errorCode
        : null;
    if (error is DiagnosticError) {
      final cause = error.cause;
      return {
        'error_kind': switch (error) {
          SocketException() => 'connection_error',
          _ => switch (error.runtimeType.toString()) {
            'PortalCredentialError' => 'portal_credential',
            'PortalNetworkError' => 'portal_network',
            'PortalLoginError' => 'portal_login',
            'TimetablePersistenceException' => 'storage_write',
            _ => 'unexpected',
          },
        },
        if (cause != null && !identical(cause, error) && depth < 16)
          ..._errorFields(cause, depth + 1),
        ...error.diagnosticContext,
        'os_code': ?socketCode,
      };
    }
    if (error is DioException) {
      final cause = error.error;
      return {
        'error_kind': 'network',
        if (cause != null && !identical(cause, error) && depth < 3)
          ..._errorFields(cause, depth + 1),
        'dio_type': error.type.name,
        'status_code': error.response?.statusCode,
      };
    }
    return {
      'error_kind': switch (error) {
        TimeoutException() => 'timeout',
        HandshakeException() => 'tls_handshake',
        SocketException() => 'connection_error',
        FileSystemException() => 'storage_io',
        FormatException() => 'invalid_format',
        MissingPluginException() => 'platform_unavailable',
        PlatformException() => 'platform_error',
        _ => switch (error.runtimeType.toString()) {
          'PortalCredentialError' => 'portal_credential',
          'PortalNetworkError' => 'portal_network',
          'PortalLoginError' || 'JwxtSessionExpiredError' => 'portal_login',
          'TimetablePersistenceException' => 'storage_write',
          _ => 'unexpected',
        },
      },
      if (error is SocketException && error.osError?.errorCode != null)
        'os_code': error.osError!.errorCode,
      if (error is FileSystemException && error.osError?.errorCode != null)
        'os_code': error.osError!.errorCode,
      if (error is PlatformException) 'reason_code': error.code,
    };
  }

  static List<Map<String, Object?>> _errorChain(
    Object error,
    StackTrace? stackTrace, {
    bool secretContext = false,
    bool sanitize = true,
  }) {
    final chain = <Map<String, Object?>>[];
    final seen = Set<Object>.identity();
    Object? current = error;
    var stack = stackTrace;
    while (current != null && seen.add(current)) {
      if (current is DioException && stack == null) stack = current.stackTrace;
      if (current is DiagnosticError &&
          current.diagnosticContext['secret_context'] == true) {
        secretContext = true;
      }
      String message;
      try {
        // Dio 的 toString 会自行展开内层异常；逐层记录可避免重复并保留关联。
        message = switch (current) {
          DioException() => current.message ?? current.type.name,
          FormatException() => current.message,
          _ => current.toString(),
        };
        if (secretContext &&
            current is! DiagnosticError &&
            current is! FormatException) {
          message = '[REDACTED_SECRET_CONTEXT]';
        }
      } catch (_) {
        message = '异常对象无法生成描述';
      }
      chain.add({
        'type': current.runtimeType.toString(),
        'message': sanitize ? DiagnosticRedactor.text(message) : message,
        if (current is FormatException) 'offset': current.offset,
        if (stack != null)
          'stack_trace': sanitize
              ? DiagnosticRedactor.text(stack.toString())
              : stack.toString(),
        if (current is DiagnosticError)
          'context': sanitize
              ? DiagnosticRedactor.value(current.diagnosticContext)
              : current.diagnosticContext,
        if (current is PlatformException) ...{
          'code': current.code,
          'details': sanitize
              ? DiagnosticRedactor.value(current.details)
              : current.details,
          if (current.stacktrace != null)
            'native_stack': sanitize
                ? DiagnosticRedactor.text(current.stacktrace!)
                : current.stacktrace,
        },
        if (current is SocketException && current.osError != null)
          'os_error': {
            'code': current.osError!.errorCode,
            'message': sanitize
                ? DiagnosticRedactor.text(current.osError!.message)
                : current.osError!.message,
          },
      });
      if (current is DiagnosticError) {
        stack = current.causeStackTrace;
        current = current.cause;
      } else if (current is DioException) {
        stack = current.stackTrace;
        current = current.error;
      } else {
        current = null;
      }
    }
    if (current != null) chain.add({'message': '异常原因链包含循环引用'});
    return chain;
  }

  /// 大正文在后台脱敏；完成后才交付证据，避免解析失败时丢失原始交流。
  static Future<Map<String, Object?>?> recordHttpExchangeAsync(
    String scope,
    Map<String, Object?> exchange, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, DiagnosticBodyFile>? bodyFiles,
    int? reservedSequence,
  }) async {
    try {
      // 门户跳转页、JSON 接口逐条脱敏要跑十余轮正则，几 KiB 的正文在手机上
      // 也会占用数帧；真机除极小交流外都在常驻后台 Worker 处理。widget 测试的
      // FakeAsync 不推进 isolate，仍按原阈值同步处理。
      final background = _inFlutterTest
          ? _hasLargeDiagnostic(exchange)
          : _diagnosticSize(exchange, limit: 1024) >= 1024;
      final cleaned = background
          ? await DiagnosticWorker.redactValue(exchange)
          : DiagnosticRedactor.value(exchange) as Map<String, Object?>;
      // 文件正文必须先持久化附件，返回时才允许采集器释放临时文件。
      if (bodyFiles != null) await initialize();
      final persisted = bodyFiles == null ? null : Completer<bool>();
      final result = _recordHttpExchange(
        scope,
        cleaned,
        error: error,
        stackTrace: stackTrace,
        sanitized: true,
        bodyFiles: bodyFiles,
        persistence: persisted,
        reservedSequence: reservedSequence,
      );
      final saved = await persisted?.future;
      if (bodyFiles != null && saved != true) {
        logger(scope).warning(
          'capture.attachment_failed',
          fields: {
            'details': {
              'capture': {
                'complete': false,
                'reason': 'body_attachment_storage_failed',
              },
            },
          },
        );
      }
      return result;
    } catch (captureError, captureStack) {
      // 不能把采集故障变成业务失败，也不能把未脱敏原文交给备用出口。
      logger(scope).warning(
        'capture.failed',
        error: captureError,
        stackTrace: captureStack,
        fields: {
          'details': {
            'capture': {
              'complete': false,
              'reason': 'diagnostic_processing_failed',
            },
          },
        },
      );
      return null;
    }
  }

  // 只计到阈值，判断过程不复制正文或提前进行 JSON 编码。
  static bool _hasLargeDiagnostic(Object? value) =>
      _diagnosticSize(value) >= 16 * 1024;

  static int _diagnosticSize(Object? value, {int limit = 16 * 1024}) {
    var remaining = limit;
    bool visit(Object? item) {
      if (item is String) {
        remaining -= item.length;
      } else if (item is Map) {
        for (final entry in item.entries) {
          if (visit(entry.key) || visit(entry.value)) return true;
        }
      } else if (item is Iterable) {
        for (final child in item) {
          if (visit(child)) return true;
        }
      } else {
        remaining -= 8;
      }
      return remaining <= 0;
    }

    visit(value);
    return limit - remaining;
  }

  /// 保存网络交流的完整脱敏内容；解码前采集器、WebView 与原生桥共用。
  static Map<String, Object?>? recordHttpExchange(
    String scope,
    Map<String, Object?> exchange, {
    Object? error,
    StackTrace? stackTrace,
  }) => _recordHttpExchange(
    scope,
    exchange,
    error: error,
    stackTrace: stackTrace,
  );

  static Map<String, Object?>? _recordHttpExchange(
    String scope,
    Map<String, Object?> exchange, {
    Object? error,
    StackTrace? stackTrace,
    bool sanitized = false,
    Map<String, DiagnosticBodyFile>? bodyFiles,
    Completer<bool>? persistence,
    int? reservedSequence,
  }) {
    Map<String, Object?>? evidence;
    _write(
      scope,
      error == null ? AppLogLevel.info : AppLogLevel.warning,
      error == null ? 'http.exchange' : 'http.exchange_failed',
      fields: {
        for (final key in [
          'request_id',
          'method',
          'service',
          'status_code',
          'duration_ms',
        ])
          if (exchange[key] != null) key: exchange[key],
        'details': exchange,
      },
      error: error,
      stackTrace: stackTrace,
      sanitizedDetails: sanitized,
      bodyFiles: bodyFiles,
      persistence: persistence,
      reservedSequence: reservedSequence,
      onRecord: (record) {
        final reference = <String, Object?>{
          'session_id': record['session_id'],
          'seq': record['seq'],
        };
        final details =
            (record['attrs'] as Map)['details'] as Map<String, Object?>;
        evidence = {'record_ref': reference, 'exchange': details};
        _addEvidence('http.exchange', {
          'record_ref': reference,
          ...details,
        }, sanitized: true);
      },
    );
    return evidence;
  }

  /// 将实际输入或缓存/网络证据挂到当前操作，保留不可变的脱敏快照。
  static void addEvidence(String label, Map<String, Object?> details) {
    _addEvidence(label, details);
  }

  static void _addEvidence(
    String label,
    Map<String, Object?> details, {
    bool sanitized = false,
  }) {
    final context = Zone.current[_contextKey] as _LogContext?;
    final collection = context?.evidence;
    if (context == null || collection == null) return;
    final cleaned = sanitized
        ? details
        : DiagnosticRedactor.value(details) as Map<String, Object?>;
    final reference = cleaned['record_ref'];
    final responseEntity =
        label == 'http.exchange' ||
        cleaned.keys.every((key) => key == 'record_ref' || key == 'exchange');
    final identity =
        reference is Map &&
            reference['session_id'] != null &&
            reference['seq'] != null
        ? '${reference['session_id']}:${reference['seq']}${responseEntity ? '' : ':${_sanitizeName(label)}:${context.spanId}'}'
        : '$_sessionId:e${++_evidenceSequence}';
    collection.add(identity, context, {
      'id': identity,
      'label': _sanitizeName(label),
      'details': cleaned,
    });
  }

  /// 只按确切记录引用恢复历史证据，不用“最近一次响应”猜测缓存来源。
  static Future<Map<String, Object?>?> readRecord(
    Map<String, Object?> reference, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final session = reference['session_id'];
    final sequence = reference['seq'];
    if (session is! String ||
        !_hex16Pattern.hasMatch(session) ||
        sequence is! int ||
        sequence < 0) {
      return null;
    }
    Future<Map<String, Object?>?> read() async {
      await _waitPendingBarriers();
      return _store?.findRecord(session, sequence);
    }

    return read().timeout(timeout);
  }

  /// 从可信原生下载结果保留文件快照；网页消息不能触发本机文件读取。
  static Future<void> recordHttpFileExchange(
    String scope,
    Map<String, Object?> exchange,
    File file, {
    int? capturedBytes,
    bool complete = true,
    Object? error,
    StackTrace? stackTrace,
  }) async {
    try {
      final length = await file.length();
      final expected = capturedBytes ?? length;
      if (expected > 64 * 1024) {
        await recordHttpExchangeAsync(
          scope,
          {
            ...exchange,
            'response': {
              ...?(exchange['response'] as Map?),
              'body_attachment': true,
              'captured_bytes': min(expected, length),
              'complete': complete && expected == length,
              if (expected != length)
                'incomplete_reason': 'source_file_size_changed',
            },
          },
          error: error,
          stackTrace: stackTrace,
          bodyFiles: {
            'response': DiagnosticBodyFile(
              path: file.path,
              length: min(expected, length),
              complete: complete && expected == length,
            ),
          },
        );
        return;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.openRead(0, min(expected, length))) {
        bytes.add(chunk);
      }
      await recordHttpExchangeAsync(
        scope,
        {
          ...exchange,
          'response': {
            ...?(exchange['response'] as Map?),
            'body_base64': base64Encode(bytes.takeBytes()),
            'encoding': 'base64',
            'captured_bytes': min(expected, length),
            'complete': complete && expected == length,
            if (expected != length)
              'incomplete_reason': 'source_file_size_changed',
          },
        },
        error: error,
        stackTrace: stackTrace,
      );
    } catch (captureError, captureStack) {
      await recordHttpExchangeAsync(
        scope,
        {
          ...exchange,
          'response': {
            ...?(exchange['response'] as Map?),
            'complete': false,
            'incomplete_reason': 'source_file_unavailable',
          },
        },
        error: error ?? captureError,
        stackTrace: stackTrace ?? captureStack,
      );
    }
  }

  /// 临时开启详细控制台，默认三十分钟后关闭；不影响完整诊断的本地留存。
  static Future<void> enableVerbose({
    Duration duration = const Duration(minutes: 30),
  }) async {
    final until = DateTime.now().toUtc().add(duration);
    _setVerboseUntil(until, persist: true);
    logger(
      'app.logging',
    ).info('verbose.enabled', fields: {'duration_minutes': duration.inMinutes});
  }

  /// 立即关闭详细日志。
  static Future<void> disableVerbose() async {
    if (!verboseEnabled.value && _verboseUntil == null) return;
    logger('app.logging').info('verbose.disabled');
    _verboseTimer?.cancel();
    _verboseTimer = null;
    _verboseUntil = null;
    verboseExpiresAt.value = null;
    verboseEnabled.value = false;
    await _store?.writeVerboseUntil(null);
  }

  static void _setVerboseUntil(DateTime until, {required bool persist}) {
    _verboseTimer?.cancel();
    _verboseUntil = until.toUtc();
    verboseExpiresAt.value = _verboseUntil;
    verboseEnabled.value = true;
    final delay = until.difference(DateTime.now().toUtc());
    _verboseTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      unawaited(disableVerbose());
    });
    if (persist) unawaited(_store?.writeVerboseUntil(until) ?? Future.value());
  }

  /// 当前日志占用。
  static Future<LogStoreStats> stats() async {
    await _waitPendingBarriers();
    return (await _store?.stats()) ??
        const LogStoreStats(bytes: 0, fileCount: 0);
  }

  /// 生成一致的日志快照。
  static Future<LogSnapshot> snapshot({bool expandAttachments = true}) async {
    await _waitPendingBarriers();
    await collectNativeDiagnostics();
    return await _store?.snapshot(expandAttachments: expandAttachments) ??
        const LogSnapshot(
          content: '',
          stats: LogStoreStats(bytes: 0, fileCount: 0),
        );
  }

  /// 清除本地日志。
  static Future<void> clear() async {
    _clearingLogs = true;
    try {
      await _waitPendingBarriers();
      await _nativeCollection;
      Object? failure;
      StackTrace? failureStack;
      if (Platform.isAndroid && !_inFlutterTest) {
        try {
          await _consoleChannel.invokeMethod<void>('clearNativeDiagnostics');
        } catch (error, stackTrace) {
          failure = error;
          failureStack = stackTrace;
        }
      }
      try {
        await _store?.clear();
      } catch (error, stackTrace) {
        failure ??= error;
        failureStack ??= stackTrace;
      }
      if (failure != null) Error.throwWithStackTrace(failure, failureStack!);
    } finally {
      _clearingLogs = false;
    }
  }

  /// 将系统广播期间暂存的原生诊断导入本机日志，写入成功后再确认删除。
  static Future<void> collectNativeDiagnostics() {
    if (!Platform.isAndroid ||
        _inFlutterTest ||
        _store == null ||
        _clearingLogs) {
      return Future.value();
    }
    return _nativeCollection ??= _collectNativeDiagnostics().whenComplete(() {
      _nativeCollection = null;
    });
  }

  @visibleForTesting
  static Future<void> collectNativeDiagnosticsForTesting() =>
      _collectNativeDiagnostics();

  static Future<void> _collectNativeDiagnostics() async {
    if (_store == null) return;
    try {
      final entries = await _consoleChannel.invokeListMethod<Object?>(
        'readNativeDiagnostics',
      );
      final acknowledged = <String>[];
      for (final entry in entries ?? const []) {
        if (entry is! Map || entry['id'] is! String || entry['ts'] is! int) {
          continue;
        }
        final id = entry['id'] as String;
        final at = DateTime.fromMillisecondsSinceEpoch(
          entry['ts'] as int,
          isUtc: true,
        );
        if (at.isBefore(
          DateTime.now().toUtc().subtract(const Duration(days: 7)),
        )) {
          acknowledged.add(id);
          continue;
        }
        final native = entry['details'] is Map
            ? Map<String, Object?>.from(entry['details'] as Map)
            : <String, Object?>{};
        // 原生系统事件仅允许已接入的模块，旧队列没有 scope 时沿用课表来源。
        final scope = entry['scope'] == 'app_icon.native_background'
            ? 'app_icon.native_background'
            : 'timetable.native_background';
        final persisted = Completer<bool>();
        logger(scope).startSpan().run(
          () => _write(
            scope,
            entry['event'] == 'background.failed'
                ? AppLogLevel.error
                : AppLogLevel.warning,
            entry['event'] == 'background.failed'
                ? 'background.failed'
                : 'background.degraded',
            fields: {
              'stage': native['stage'],
              'reason_code': native['reason_code'],
              'details': {'native_event_id': id, ...native},
            },
            recordedAt: at,
            persistence: persisted,
          ),
        );
        if (await persisted.future) acknowledged.add(id);
      }
      if (acknowledged.isNotEmpty) {
        await _consoleChannel.invokeMethod<void>(
          'acknowledgeNativeDiagnostics',
          {'ids': acknowledged},
        );
      }
    } catch (error, stackTrace) {
      logger(
        'app.logging',
      ).warning('native.import_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 将安全元信息与日志快照写入受限的导出缓存。
  static Future<File> createExport(Map<String, Object?> metadata) async {
    await initialize();
    await _waitPendingBarriers();
    await collectNativeDiagnostics();
    final store = _store;
    if (store == null) throw StateError('诊断日志存储暂不可用');
    return store.createExport(_sanitizeMetadata(metadata));
  }

  static Map<String, Object?> _sanitizeMetadata(Map<String, Object?> metadata) {
    final result = <String, Object?>{
      'record_type': 'diagnostics_metadata',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'log_format_version': formatVersion,
    };
    for (final key in [
      'app_version',
      'build_number',
      'platform',
      'platform_version',
      'locale',
    ]) {
      final value = metadata[key];
      if (value is! String) continue;
      final allowed = switch (key) {
        'app_version' => _appVersionPattern.hasMatch(value),
        'build_number' => _buildNumberPattern.hasMatch(value),
        'platform' => const {
          'android',
          'ios',
          'windows',
          'linux',
          'macos',
          'fuchsia',
        }.contains(value),
        'locale' => _localePattern.hasMatch(value),
        _ => true,
      };
      if (allowed) {
        result[key] = key == 'platform_version' ? _sanitizeText(value) : value;
      }
    }
    return result;
  }

  static bool _isEnabled(AppLogLevel level) {
    // 完整诊断始终本地留存，详细模式只控制控制台过程信息。
    return true;
  }

  static void _write(
    String scope,
    AppLogLevel level,
    String event, {
    Map<String, Object?>? fields,
    Object? error,
    StackTrace? stackTrace,
    String? errorKind,
    DateTime? recordedAt,
    Completer<bool>? persistence,
    void Function(Map<String, Object?> record)? onRecord,
    bool sanitizedDetails = false,
    Map<String, DiagnosticBodyFile>? bodyFiles,
    int? reservedSequence,
  }) {
    if (!_isEnabled(level)) return;
    try {
      stackTrace ??= switch (error) {
        DioException() => error.stackTrace,
        DiagnosticError() => error.causeStackTrace,
        _ => null,
      };
      final now = recordedAt?.toUtc() ?? DateTime.now().toUtc();
      final context = Zone.current[_contextKey] as _LogContext?;
      final diagnosticFields = error == null
          ? const <String, Object?>{}
          : _errorFields(error);
      final evidence =
          level.index >= AppLogLevel.warning.index &&
              !event.startsWith('http.exchange')
          ? (context?.evidence?.forContext(context) ??
                const <Map<String, Object?>>[])
          : const <Map<String, Object?>>[];
      final hasExplicitDetails = fields?['details'] != null;
      final rawDetails = hasExplicitDetails
          ? fields!['details']
          : diagnosticFields['details'];
      final detailsAlreadySanitized = hasExplicitDetails && sanitizedDetails;
      final rawStack = stackTrace?.toString();
      final canOffload =
          onRecord == null &&
          recordListenerForTesting == null &&
          (!_inFlutterTest || forceAsyncRedactionForTesting);
      final needsOffload =
          canOffload &&
          ((!detailsAlreadySanitized &&
                  rawDetails != null &&
                  _diagnosticSize(rawDetails, limit: 4096) >= 4096) ||
              (rawStack != null && rawStack.length >= 4096) ||
              (forceAsyncRedactionForTesting &&
                  (rawDetails != null || error != null || rawStack != null)));
      if (needsOffload) {
        // 入队前同步固定全部追踪上下文、单调序号与时间戳，防止异步脱敏后丢失或错位。
        final fixedSeq = reservedSequence ?? ++_sequence;
        final fixedScope = _sanitizeName(scope);
        final fixedEvent = _sanitizeName(event);
        final fixedSession = _sessionId;
        final fixedTraceId = context?.traceId;
        final fixedSpanId = context?.spanId;
        final fixedParentSpanId = context?.parentSpanId;
        final lightFields = <String, Object?>{
          if (fields != null)
            for (final entry in fields.entries)
              if (entry.key != 'details') entry.key: entry.value,
          for (final entry in diagnosticFields.entries)
            if (entry.value != null && entry.key != 'details')
              entry.key: entry.value,
          if (error != null) 'error_type': error.runtimeType.toString(),
          'error_kind': ?errorKind,
        };
        final baseAttrs = _sanitizeFields(lightFields);
        final rawErrorChain = error == null
            ? null
            : _errorChain(
                error,
                stackTrace,
                secretContext: fields?['secret_context'] == true,
                sanitize: false,
              );
        final detailsToRedact = detailsAlreadySanitized ? null : rawDetails;
        final preSanitizedDetails = detailsAlreadySanitized ? rawDetails : null;
        late final Future<void> task;
        task =
            _completeAsyncWrite(
              ts: now.toIso8601String(),
              seq: fixedSeq,
              level: level,
              scope: fixedScope,
              event: fixedEvent,
              sessionId: fixedSession,
              traceId: fixedTraceId,
              spanId: fixedSpanId,
              parentSpanId: fixedParentSpanId,
              baseAttrs: baseAttrs,
              preSanitizedDetails: preSanitizedDetails,
              detailsToRedact: detailsToRedact,
              rawErrorChain: rawErrorChain,
              rawStack: rawStack,
              evidence: evidence,
              bodyFiles: bodyFiles,
              persistence: persistence,
            ).whenComplete(() {
              _pendingAsyncWrites.remove(task);
            });
        _pendingAsyncWrites.add(task);
        return;
      }
      final attrs = _sanitizeFields(
        {
          ...?fields,
          for (final entry in diagnosticFields.entries)
            if (entry.value != null) entry.key: entry.value,
          // 故障上下文已在原因链中完整保留，不能覆盖同一条记录的请求/响应原文。
          'details': ?rawDetails,
          if (error != null) 'error_type': error.runtimeType.toString(),
          if (error != null)
            'error_chain': _errorChain(
              error,
              stackTrace,
              secretContext: fields?['secret_context'] == true,
            ),
          'error_kind': ?errorKind,
        },
        sanitizedDetails: detailsAlreadySanitized,
        sanitizedErrorChain: error != null,
      );
      if (evidence.isNotEmpty) {
        final details = attrs['details'];
        attrs['details'] = {
          if (details is Map) ...details,
          if (details != null && details is! Map) 'original_details': details,
          'evidence': evidence,
        };
      }
      if (rawStack != null) {
        // 原样保留堆栈，避免丢失 AOT、原生帧和完整的代码定位信息。
        attrs['stack_trace'] = DiagnosticRedactor.text(rawStack);
      }
      final record = <String, Object?>{
        'ts': now.toIso8601String(),
        'seq': reservedSequence ?? ++_sequence,
        'level': level.name.toUpperCase(),
        'scope': _sanitizeName(scope),
        'event': _sanitizeName(event),
        'session_id': _sessionId,
        if (context != null) 'trace_id': context.traceId,
        if (context != null) 'span_id': context.spanId,
        if (context?.parentSpanId != null)
          'parent_span_id': context!.parentSpanId,
        if (attrs.isNotEmpty) 'attrs': attrs,
      };
      recordListenerForTesting?.call(Map.unmodifiable(record));
      onRecord?.call(record);
      _finalizeRecord(
        record,
        level,
        bodyFiles: bodyFiles,
        persistence: persistence,
      );
    } catch (writeError) {
      if (persistence?.isCompleted == false) persistence!.complete(false);
      _consoleFallback('日志编码失败', writeError);
    }
  }

  static Future<void> _completeAsyncWrite({
    required String ts,
    required int seq,
    required AppLogLevel level,
    required String scope,
    required String event,
    required String sessionId,
    required String? traceId,
    required String? spanId,
    required String? parentSpanId,
    required Map<String, Object?> baseAttrs,
    required Object? preSanitizedDetails,
    required Object? detailsToRedact,
    required List<Map<String, Object?>>? rawErrorChain,
    required String? rawStack,
    required List<Map<String, Object?>> evidence,
    required Map<String, DiagnosticBodyFile>? bodyFiles,
    required Completer<bool>? persistence,
  }) async {
    var finalized = false;
    try {
      final (
        cleanedDetails,
        cleanedChain,
        cleanedStack,
      ) = await DiagnosticWorker.redactWritePayload(
        details: detailsToRedact,
        errorChain: rawErrorChain,
        stackTrace: rawStack,
      );
      final attrs = Map<String, Object?>.of(baseAttrs);
      final resolvedDetails = preSanitizedDetails ?? cleanedDetails;
      if (resolvedDetails != null) attrs['details'] = resolvedDetails;
      if (cleanedChain != null) attrs['error_chain'] = cleanedChain;
      if (evidence.isNotEmpty) {
        final details = attrs['details'];
        attrs['details'] = {
          if (details is Map) ...details,
          if (details != null && details is! Map) 'original_details': details,
          'evidence': evidence,
        };
      }
      if (cleanedStack != null) attrs['stack_trace'] = cleanedStack;
      final record = <String, Object?>{
        'ts': ts,
        'seq': seq,
        'level': level.name.toUpperCase(),
        'scope': scope,
        'event': event,
        'session_id': sessionId,
        'trace_id': ?traceId,
        'span_id': ?spanId,
        'parent_span_id': ?parentSpanId,
        if (attrs.isNotEmpty) 'attrs': attrs,
      };
      _finalizeRecord(
        record,
        level,
        bodyFiles: bodyFiles,
        persistence: persistence,
      );
      finalized = true;
    } catch (workerError) {
      // 后台脱敏失败（如不可跨 isolate 传输的对象或 Worker 异常）时，保留已固定的
      // Trace/Span/序号写入明确缺口记录，绝不静默丢弃或泄露原文。
      try {
        final attrs = Map<String, Object?>.of(baseAttrs);
        attrs['details'] = {
          'capture': {
            'complete': false,
            'reason': 'async_redaction_failed',
            'error_type': workerError.runtimeType.toString(),
          },
          if (evidence.isNotEmpty) 'evidence': evidence,
        };
        if (rawStack != null) {
          attrs['stack_trace'] =
              (asyncFallbackStackRedactorForTesting ?? DiagnosticRedactor.text)(
                rawStack,
              );
        }
        final gapRecord = <String, Object?>{
          'ts': ts,
          'seq': seq,
          'level': level.name.toUpperCase(),
          'scope': scope,
          'event': event,
          'session_id': sessionId,
          'trace_id': ?traceId,
          'span_id': ?spanId,
          'parent_span_id': ?parentSpanId,
          'attrs': attrs,
        };
        _finalizeRecord(gapRecord, level, persistence: persistence);
        finalized = true;
      } catch (_) {
        // 兜底逻辑本身发生二次异常时，回退为不含 rawStack 的最小缺口记录，
        // 避免向 _pendingAsyncWrites 抛出 rejected Future。
        try {
          final minimalAttrs = Map<String, Object?>.of(baseAttrs);
          minimalAttrs['details'] = {
            'capture': {'complete': false, 'reason': 'async_redaction_failed'},
          };
          final minimalGapRecord = <String, Object?>{
            'ts': ts,
            'seq': seq,
            'level': level.name.toUpperCase(),
            'scope': scope,
            'event': event,
            'session_id': sessionId,
            'trace_id': ?traceId,
            'span_id': ?spanId,
            'parent_span_id': ?parentSpanId,
            'attrs': minimalAttrs,
          };
          _finalizeRecord(minimalGapRecord, level, persistence: persistence);
          finalized = true;
        } catch (minimalError) {
          _consoleFallback('异步脱敏兜底记录写入失败', minimalError);
        }
      }
    } finally {
      if (!finalized && persistence != null && !persistence.isCompleted) {
        persistence.complete(false);
      }
    }
  }

  static void _finalizeRecord(
    Map<String, Object?> record,
    AppLogLevel level, {
    Map<String, DiagnosticBodyFile>? bodyFiles,
    Completer<bool>? persistence,
  }) {
    if ((!kReleaseMode || verboseEnabled.value) &&
        (level != AppLogLevel.debug || verboseEnabled.value) &&
        (!_inFlutterTest || consoleEnabledForTesting)) {
      final summary = formatSummary(
        record,
        includeScope: true,
        includeLevel: true,
      );
      _emitConsole(summary, level, record);
    }
    if (_store == null) {
      // 启动日志只短暂留存；主界面不等待磁盘维护，仍有明确容量和缺口记录。
      final size = _diagnosticSize(record, limit: 64 * 1024);
      if (size >= 64 * 1024) {
        unawaited(
          () async {
            await initialize();
            final store = _store;
            if (store == null) {
              _startupDropped++;
              return;
            }
            // 复用已经脱敏的原始记录及 seq，已有证据引用才能精确找到正文。
            await store.appendRecord(record, background: true);
          }().catchError(_handleWriteError),
        );
        persistence?.complete(false);
        return;
      }
      while (_startupRecords.isNotEmpty &&
          (_startupRecords.length >= 128 ||
              _startupRecordBytes + size > 2 * 1024 * 1024)) {
        final removed = _startupRecords.removeAt(0);
        _startupRecordBytes -= _diagnosticSize(removed, limit: 64 * 1024);
        _startupDropped++;
      }
      _startupRecords.add(record);
      _startupRecordBytes += size;
      persistence?.complete(false);
      return;
    }
    final immediateFlush =
        level.index >= AppLogLevel.warning.index ||
        persistence != null ||
        bodyFiles != null;
    unawaited(
      _store
              ?.appendRecord(
                record,
                background: _hasLargeDiagnostic(record),
                bodyFiles: bodyFiles,
                immediateFlush: immediateFlush,
              )
              .then((_) {
                storageAvailable.value = true;
                persistence?.complete(true);
              })
              .catchError((Object error, StackTrace stack) {
                _handleWriteError(error);
                if (bodyFiles != null) {
                  logger('app.logging').warning(
                    'attachment.write_failed',
                    error: error,
                    stackTrace: stack,
                  );
                }
                persistence?.complete(false);
              }) ??
          Future.value(),
    );
  }

  static void _handleWriteError(Object error) {
    storageAvailable.value = false;
    _consoleFallback('日志写入失败', error);
  }

  static void _emitConsole(
    String message,
    AppLogLevel level,
    Map<String, Object?> record,
  ) {
    final large = _hasLargeDiagnostic(record);
    final consoleRecord = large ? _consoleAttachmentReference(record) : record;
    if ((!_inFlutterTest || consoleEnabledForTesting) && !kReleaseMode) {
      developer.log(
        formatConsoleMessage(consoleRecord),
        name: record['scope']! as String,
        level: switch (level) {
          AppLogLevel.debug => 500,
          AppLogLevel.info => 800,
          AppLogLevel.warning => 900,
          AppLogLevel.error => 1000,
          AppLogLevel.fatal => 1200,
        },
        sequenceNumber: record['seq']! as int,
      );
    }
    if (level.index >= AppLogLevel.warning.index) {
      message = formatConsoleMessage(
        consoleRecord,
        includeScope: true,
        includeLevel: true,
      );
    }
    if (Platform.isAndroid && !_inFlutterTest && _nativeConsoleAvailable) {
      unawaited(
        _consoleChannel
            .invokeMethod<void>('write', {
              'level': level.index,
              // logcat 已有级别列；原生标签同时兼容独立 flutter logs。
              'message': message.replaceFirst(_leadingLevelPattern, ''),
            })
            .catchError((Object _) {
              _nativeConsoleAvailable = false;
              debugPrint(message, wrapWidth: 1024);
            }),
      );
    } else {
      debugPrint(message, wrapWidth: 1024);
    }
  }

  static Map<String, Object?> _consoleAttachmentReference(
    Map<String, Object?> record,
  ) {
    final attrs = record['attrs'] as Map?;
    return {
      ...record,
      'attrs': {
        if (attrs != null)
          for (final key in [
            'request_id',
            'service',
            'method',
            'status_code',
            'duration_ms',
            'error_type',
            'error_kind',
            'reason_code',
            'stage',
            'outcome',
            'stack_trace',
          ])
            if (attrs[key] != null) key: attrs[key],
        'details': {
          'record_ref': {
            'session_id': record['session_id'],
            'seq': record['seq'],
          },
          'content': '完整脱敏正文保存在本机诊断附件，可在诊断页展开或导出',
        },
      },
    };
  }

  static void _consoleFallback(String message, Object error) {
    if (kReleaseMode ||
        _writingFallback ||
        (_inFlutterTest && !consoleEnabledForTesting)) {
      return;
    }
    _writingFallback = true;
    try {
      String cause;
      try {
        cause = DiagnosticRedactor.text(error.toString());
      } catch (_) {
        cause = '异常描述不可读取（${error.runtimeType}）';
      }
      debugPrint(
        'ERROR [app.logging] internal.failure | '
        'message=${jsonEncode(_sanitizeText(message))} '
        'error_type=${error.runtimeType} '
        'cause=${jsonEncode(cause)}',
        wrapWidth: 1024,
      );
    } finally {
      _writingFallback = false;
    }
  }

  /// 首行只展示动作、结果和排障所需字段；完整记录通过详情查看。
  static String formatSummary(
    Map<String, Object?> record, {
    bool includeScope = false,
    bool includeLevel = false,
  }) {
    final attrs = (record['attrs'] as Map?)?.cast<String, Object?>() ?? {};
    final parts = <String>[_eventLabel(record, attrs)];
    final request = <String>[];
    for (final entry in const {
      'request_id': 'R',
      'connection_id': 'C',
      'attempt': '第',
      'stage_id': 'P',
    }.entries) {
      if (attrs[entry.key] case final value?) {
        request.add(
          entry.key == 'attempt' ? '尝试 $value' : '${entry.value}$value',
        );
      }
    }
    if (attrs['method'] case final String method
        when _upperMethodPattern.hasMatch(method)) {
      request.add(method);
    }
    if (attrs['service'] case final service?) {
      request.add(_label(service));
    }
    if (request.isNotEmpty) parts.add(request.join(' '));
    if (attrs['status_code'] case final status?) {
      final redirect = attrs['redirect_service'];
      parts.add(
        'HTTP $status${redirect == null ? '' : ' → ${_label(redirect)}'}',
      );
    }
    final failure = _failureLabel(attrs);
    if (failure != null) parts.add(failure);
    for (final entry in const {
      'native_stage': '阶段',
      'route': '出口',
      'file_kind': '文件',
      'reason': '原因',
      'reason_code': '原因码',
      'endpoint': '接口',
      'stage': '步骤',
      'trigger': '触发',
      'os_code': '系统码',
      'course_count': '课程数',
      'exam_count': '考试数',
      'count': '条目数',
      'vehicle_count': '车辆数',
      'topic_count': '订阅项数',
      'app_id': '小程序',
      'state': '状态',
      'response_type': '响应类型',
      'response_code': '返回码',
    }.entries) {
      if (attrs[entry.key] case final value?) {
        parts.add('${entry.value} ${_label(value)}');
      }
    }
    if (attrs['connection_types'] case final Iterable types) {
      parts.add('网络 ${types.map(_label).join('、')}');
    }
    if (attrs['cache'] case final cache?) parts.add(_label(cache));
    if (attrs['outcome'] case final outcome?
        when !const {
          'success',
          'failure',
          'failed',
          'error',
        }.contains(outcome)) {
      final label = _label(outcome);
      if (!parts.first.contains(label)) parts.add(label);
    }
    if (attrs['offline'] == true && failure != '当前离线') parts.add('当前离线');
    if (attrs['force'] == true || attrs['force_refresh'] == true) {
      parts.add('强制刷新');
    }
    if (attrs['not_modified'] == true) parts.add('数据未变化');
    for (final entry in const {
      'enabled': ('已开启', '已关闭'),
      'alive': ('运行中', '已停止'),
      'healthy': ('隧道正常', '隧道异常'),
      'recovering': ('恢复中', null),
      'cancelled': ('已取消', null),
    }.entries) {
      final value = attrs[entry.key];
      final label = value == true
          ? entry.value.$1
          : value == false
          ? entry.value.$2
          : null;
      if (label != null) parts.add(label);
    }
    for (final key in ['preparation_ms', 'stage_elapsed_ms', 'duration_ms']) {
      if (attrs[key] case final value?) {
        final label = switch (key) {
          'preparation_ms' => '准备',
          'stage_elapsed_ms' => '本阶段',
          _ => '耗时',
        };
        parts.add('$label ${_formatDuration(value)}');
      }
    }
    if (attrs['native_timeout_ms'] ?? attrs['timeout_ms'] case final timeout?) {
      parts.add('期限 ${_formatDuration(timeout)}');
    }
    final scope = '${record['scope']}'.replaceFirst(_scopePrefixPattern, '');
    final sequence = '${record['seq']}'.padLeft(6, '0');
    final trace = record['trace_id'];
    final context = (includeScope || includeLevel) && trace is String
        ? ' trace=${trace.substring(0, min(8, trace.length))}'
        : '';
    return '${includeLevel ? '${record['level']} ' : ''}'
        '${includeScope ? '[$scope] ' : ''}${parts.join(' · ')}'
        '${includeScope || includeLevel ? ' #$sequence' : ''}$context';
  }

  static String _eventLabel(
    Map<String, Object?> record,
    Map<String, Object?> attrs,
  ) {
    final event = '${record['event']}';
    if (_labels[event] case final label?) return label;
    for (final entry in const {
      '.failed_using_cache': '失败，沿用缓存',
      '_failed_using_cache': '失败，沿用缓存',
      '_failed_using_memory': '失败，沿用内存数据',
      '.started': '开始',
      '.completed': '完成',
      '.failed': '失败',
      '_failed': '失败',
      '.waiting': '仍在等待',
      '.progress': '进行中',
      '.ready': '就绪',
      '.cancelled': '已取消',
    }.entries) {
      if (!event.endsWith(entry.key)) continue;
      final base = event.substring(0, event.length - entry.key.length);
      var label = base == 'stage'
          ? _label(attrs['stage'] ?? '内部阶段')
          : _labels[base];
      if (base == 'refresh') {
        final module = '${record['scope']}'
            .replaceFirst(_scopePrefixPattern, '')
            .split('.')
            .first;
        if (_labels[module] case final moduleLabel?) label = '$moduleLabel刷新';
      }
      if (base == 'sync' || base == 'sync.run') {
        label = switch (attrs['automatic']) {
          true => '自动同步课表',
          false => '手动同步课表',
          _ => '课表同步',
        };
      }
      if (label == null) return event;
      final failedResult = const {
        'failure',
        'failed',
        'error',
      }.contains(attrs['outcome']);
      return '$label${entry.key == '.completed' && failedResult ? '失败' : entry.value}';
    }
    return event;
  }

  static String? _failureLabel(Map<String, Object?> attrs) {
    final failure = attrs['failure_kind'];
    final framework = attrs['framework_error'];
    final error = attrs['error_kind'];
    final dio = attrs['dio_type'];
    final kind =
        framework != null &&
            framework != 'exception' &&
            framework != 'unclassified'
        ? framework
        : failure != null &&
              !const {'none', 'unknown', 'network'}.contains(failure)
        ? failure
        : (error == null || error == 'network') &&
              dio != null &&
              dio != 'unknown'
        ? dio
        : error ?? (failure == 'none' ? null : failure);
    final type = attrs['error_type'];
    if (kind == null) return type == null ? null : '异常类型 $type';
    final chain = attrs['error_chain'];
    final cause = chain is List && chain.isNotEmpty ? chain.last : null;
    final message = cause is Map ? cause['message'] : null;
    final description = message is String
        ? message.replaceAll(_lineBreakPattern, ' ').trim()
        : '';
    return '${_label(kind)}'
        '${type != null && const {'unexpected', 'flutter_framework', 'uncaught_async', 'unknown'}.contains(kind) ? '（$type）' : ''}'
        '${description.isEmpty ? '' : '：${description.length > 180 ? '${description.substring(0, 180)}…' : description}'}';
  }

  static String _label(Object? value) =>
      _labels[value] ?? _formatConsoleValue(value);

  // 只翻译固定事件和安全枚举；原始事件、字段及标识仍保留在详情和 JSON 中。
  static const _labels = {
    'http': 'HTTP 请求',
    'background.failed': '后台提醒失败',
    'background.degraded': '后台提醒已降级',
    'http.exchange': 'HTTP 诊断详情',
    'http.exchange_failed': 'HTTP 请求失败',
    'service.login': '业务登录',
    'service.request': '业务请求',
    'refresh': '刷新数据',
    'query': '查询空教室',
    'buildings.refresh': '刷新教学楼列表',
    'category.load': '加载公告列表',
    'category.load_more': '加载更多公告',
    'feed.refresh': '刷新订阅公告',
    'sync': '同步课表',
    'sync.run': '同步课表',
    'room.bind': '绑定电费宿舍',
    'bind': '绑定门户',
    'unbind': '解绑门户',
    'open': '打开小程序网页',
    'export': '导出',
    'share': '分享',
    'edit.persist': '保存课表修改',
    'preview.read': '读取诊断日志',
    'preview.refresh': '刷新诊断日志',
    'read': '读取本地数据',
    'write': '保存本地数据',
    'delete': '删除本地数据',
    'json.read': '读取缓存文件',
    'json.write': '保存缓存文件',
    'start': 'VPN 建连',
    'start.cancel': '取消 VPN 建连',
    'start.native_ready': 'VPN 原生库就绪',
    'start.authenticated': 'VPN 认证通过',
    'start.native_completed': 'VPN 原生握手完成',
    'connection': '目标连接',
    'connection.retry': '目标连接失败，重建 VPN 后重试',
    'connection.status': '查询 VPN 隧道状态',
    'tcp': 'TCP 连接',
    'tls': 'TLS 握手',
    'tunnel.status': 'VPN 隧道状态',
    'tunnel.health': 'VPN 健康检查',
    'tunnel.stop': '停止 VPN 隧道',
    'tunnel.invalidated': 'VPN 隧道失效',
    'tunnel.network_changed': '网络变化，重建 VPN 隧道',
    'clients.reset': '重建 HTTP 连接池',
    'clients.session_changed': '隧道变化，更新 HTTP 连接池',
    'certificate.repaired_retry': '证书链已补全，重试 HTTP 请求',
    'session.started': '应用启动',
    'session.expired': '门户会话已过期',
    'session.login_timeout': '门户登录超时',
    'session.restored': '门户会话已恢复',
    'storage.unavailable': '本地存储不可用',
    'session.reset': '清理 VPN 会话',
    'session.cleared': 'VPN 会话已清理',
    'flutter.unhandled': 'Flutter 未捕获异常',
    'platform.unhandled': '平台未捕获异常',
    'first_grid_frame': '课表首帧绘制完成',
    'subscription.updated': '公告订阅已更新',
    'network.changed': '网络出口变化',
    'state.changed': '应用状态变化',
    'verbose.enabled': '详细日志已开启',
    'verbose.disabled': '详细日志已关闭',
    'export.created': '诊断日志已导出',
    'occupation_names.failed_using_builtin': '占用字典获取失败，使用内置配置',
    'exams.fetch_failed_using_existing': '考试获取失败，保留现有安排',
    'exams.save_failed_using_existing': '考试保存失败，保留现有安排',
    'academic': '学业进度',
    'student_info': '学生信息',
    'score': '成绩',
    'innovation_credit': '双创学分',
    'labor_score': '劳动积分',
    'electricity': '电费',
    'announcement': '应用公告',
    'contributors': '贡献者名单',
    'cas': '统一认证',
    'jwxt': '教务',
    'icard': '校园卡',
    'portal': '门户',
    'bulletin': '学校公告',
    'library': '图书馆',
    'pu': 'PU',
    'labor': '劳动教育',
    'innovation': '双创',
    'vpn': '校园 VPN',
    'shuttle': '小公交',
    'campus_map': '校园地图',
    'community': '社团服务',
    'external': '外部服务',
    'request.prepare': '请求准备',
    'vpn.authenticate': 'VPN 认证',
    'vpn.clear': '清理 VPN 凭据',
    'cas.preload': '统一认证证书准备',
    'cas.credential': '读取门户凭据',
    'cas.login': '统一认证登录',
    'vpn.credential': '读取 VPN 凭据',
    'service.preload': '业务证书准备',
    'map.prepare': '地图请求准备',
    'native.version': '检查 VPN 原生库',
    'native.prepareStart': '准备 VPN 原生建连',
    'native.start': 'VPN 原生握手',
    'native.startStatus': '查询 VPN 建连进度',
    'native.cancelStart': '取消 VPN 原生建连',
    'native.stop': '停止 VPN 原生隧道',
    'native.open': 'VPN 目标连接',
    'native.status': '查询 VPN 原生状态',
    'native.probe': '检查 VPN 空闲连接活性',
    'config': '读取配置',
    'dns': 'DNS 查询',
    'protocol_auth': '协议鉴权',
    'loopback_auth': '本地回环鉴权',
    'waiting': '等待调用',
    'done': '完成',
    'network': '网络错误',
    'timeout': '等待超时',
    'connection_error': '连接失败',
    'tls_handshake': 'TLS 握手失败',
    'portal_credential': '门户凭据不可用',
    'portal_network': '认证网络错误',
    'portal_login': '门户登录失败',
    'storage_io': '存储读写失败',
    'storage_write': '保存失败',
    'invalid_format': '数据格式异常',
    'platform_unavailable': '平台能力不可用',
    'platform_error': '平台调用失败',
    'unexpected': '未分类异常',
    'flutter_framework': '框架错误',
    'uncaught_async': '未捕获异步异常',
    'offline': '当前离线',
    'credential': '门户凭据不可用',
    'sessionExpired': '教务会话过期',
    'unbound': '门户尚未绑定',
    'storage': '存储失败',
    'format': '数据格式异常',
    'connectionTimeout': '连接超时',
    'sendTimeout': '发送超时',
    'receiveTimeout': '响应超时',
    'badCertificate': '证书校验失败',
    'badResponse': 'HTTP 响应异常',
    'connectionError': '连接失败',
    'cancel': '请求已取消',
    'flex_overflow': '布局溢出',
    'invalid_parent_data': '组件父级不匹配',
    'set_state_after_dispose': '组件销毁后仍更新状态',
    'build_during_build': '构建期间更新状态',
    'render_box_not_laid_out': '组件未完成布局',
    'unbounded_viewport': '滚动区域缺少边界',
    'infinite_constraints': '布局尺寸无限',
    'unbounded_flex': '弹性布局缺少边界',
    'duplicate_global_key': 'GlobalKey 重复',
    'hit': '缓存命中',
    'miss': '未命中缓存',
    'cache_fallback': '沿用缓存',
    'memory_fallback': '沿用内存数据',
    'cancelled': '已取消',
    'skipped': '已跳过',
    'updated': '有更新',
    'unchanged': '数据未变化',
    'upToDate': '已是最新',
    'worker_stopped': 'VPN 进程已停止',
    'receive_idle': '长时间未收到数据',
    'network_changed': '网络出口变化',
    'resumed': '前台',
    'inactive': '暂不活跃',
    'hidden': '已隐藏',
    'paused': '后台',
    'detached': '界面已分离',
    'wifi': 'Wi-Fi',
    'mobile': '移动网络',
    'ethernet': '有线网络',
    'none': '无网络',
    'unknown': '未知原因',
    'degraded': '部分降级',
    'partial': '部分成功',
    'rejected': '操作被拒绝',
    'stale': '过期结果已丢弃',
    'manual': '手动操作',
    'automatic': '自动操作',
  };

  /// 应用内展开内容保留原始事件、全部安全字段及完整 Trace／Span。
  static String formatDetails(Map<String, Object?> record) {
    final attrs = (record['attrs'] as Map?)?.cast<String, Object?>() ?? {};
    final keys = attrs.keys.where((key) => key != 'stack_trace').toList()
      ..sort();
    return [
      for (final key in ['ts', 'level', 'scope', 'event'])
        if (record[key] case final value?) '$key: $value',
      for (final key in keys) ..._detailLines(key, attrs[key]),
      for (final key in [
        'seq',
        'session_id',
        'trace_id',
        'span_id',
        'parent_span_id',
      ])
        if (record[key] case final value?) '$key: $value',
    ].join('\n');
  }

  /// DevTools 只使用单一文本载荷，避免将普通详情塞入 VM 的异常/堆栈对象字段。
  static String formatConsoleMessage(
    Map<String, Object?> record, {
    bool includeScope = false,
    bool includeLevel = false,
  }) {
    final attrs = record['attrs'];
    final stack = attrs is Map ? attrs['stack_trace'] : null;
    return [
      formatSummary(
        record,
        includeScope: includeScope,
        includeLevel: includeLevel,
      ),
      '',
      formatDetails(record),
      if (stack is String && stack.isNotEmpty) '调用堆栈:\n$stack',
    ].join('\n');
  }

  /// 追溯共享登录的生产者，使等待者的失败能找到另一条 Trace 中的认证原文。
  static Set<String> relatedTraceIds(
    Iterable<Map<String, Object?>> records,
    String trace,
  ) {
    final byTrace = <String, List<Map<String, Object?>>>{};
    final loginOwners = <String, Set<String>>{};
    for (final record in records) {
      final id = record['trace_id'];
      if (id is! String) continue;
      byTrace.putIfAbsent(id, () => []).add(record);
      final attrs = record['attrs'];
      final login = attrs is Map ? attrs['login_id'] : null;
      if (login != null) {
        loginOwners
            .putIfAbsent('${record['session_id']}:$login', () => {})
            .add(id);
      }
    }
    final related = <String>{trace};
    final pending = <String>[trace];
    while (pending.isNotEmpty) {
      for (final record
          in byTrace[pending.removeLast()] ?? const <Map<String, Object?>>[]) {
        final attrs = record['attrs'];
        final shared = attrs is Map ? attrs['shared_login_id'] : null;
        if (shared == null) continue;
        for (final owner
            in loginOwners['${record['session_id']}:$shared'] ??
                const <String>{}) {
          if (related.add(owner)) pending.add(owner);
        }
      }
    }
    return related;
  }

  static String _formatDuration(Object value) {
    if (value is! num) return '$value';
    if (value < 1000) return '${value.toInt()}ms';
    if (value < 60000) return '${(value / 1000).toStringAsFixed(2)}s';
    return '${value ~/ 60000}m${((value % 60000) / 1000).toStringAsFixed(1)}s';
  }

  static Iterable<String> _detailLines(
    String key,
    Object? value, [
    String indent = '',
  ]) sync* {
    if (value is Map) {
      yield '$indent$key:';
      for (final entry in value.entries) {
        yield* _detailLines('${entry.key}', entry.value, '$indent  ');
      }
    } else if (value is Iterable) {
      yield '$indent$key:';
      var index = 0;
      for (final item in value) {
        yield* _detailLines('[${index++}]', item, '$indent  ');
      }
    } else if (value is String && value.contains('\n')) {
      yield '$indent$key:';
      for (final line in value.split('\n')) {
        yield '$indent  $line';
      }
    } else {
      yield '$indent$key: ${value ?? '未提供'}';
    }
  }

  static String _formatConsoleValue(Object? value) => switch (value) {
    String() when _whitespacePattern.hasMatch(value) => jsonEncode(value),
    String() => value,
    Iterable() => jsonEncode(value.toList()),
    _ => '$value',
  };

  static String _randomHex(int bytes) {
    final random = Random.secure();
    final values = List<int>.generate(bytes, (_) => random.nextInt(256));
    if (values.every((value) => value == 0)) values[0] = 1;
    return values
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String _sanitizeName(String value) {
    final cleaned = value
        .toLowerCase()
        .replaceAll(_invalidNameCharsPattern, '_')
        .replaceAll(_multiUnderscorePattern, '_');
    return cleaned.length <= 80 ? cleaned : cleaned.substring(0, 80);
  }

  static Map<String, Object?> _sanitizeFields(
    Map<String, Object?>? fields, {
    bool sanitizedDetails = false,
    bool sanitizedErrorChain = false,
  }) {
    if (fields == null || fields.isEmpty) return <String, Object?>{};
    final result = <String, Object?>{};
    final discarded = <String>[];
    for (final entry in fields.entries) {
      final key = _sanitizeName(entry.key);
      final value =
          (key == 'details' && sanitizedDetails) ||
              (key == 'error_chain' && sanitizedErrorChain)
          ? entry.value
          : _sanitizeField(key, entry.value);
      if (value != null) result[key] = value;
      if (value == null && entry.value != null) {
        discarded.add(key.replaceAll(_digits6To20Pattern, 'id'));
      }
    }
    for (final entry in const {
      'host': 'service',
      'redirect_host': 'redirect_service',
    }.entries) {
      final host = fields[entry.key];
      if (result[entry.key] != null &&
          !result.containsKey(entry.value) &&
          host is String &&
          !_hostAliasPattern.hasMatch(host)) {
        result[entry.value] = serviceForHost(host);
      }
    }
    if (discarded.isNotEmpty) {
      result['field_validation'] = {
        'discarded_fields': discarded,
        'reason': 'unknown_field_or_invalid_type',
      };
    }
    return result;
  }

  static Map<String, Object?>? _sanitizePersistedRecord(
    Map<String, Object?> record,
  ) {
    final at = record['ts'];
    final sequence = record['seq'];
    final scope = record['scope'];
    final event = record['event'];
    final level = record['level'];
    if (at is! String ||
        DateTime.tryParse(at) == null ||
        sequence is! int ||
        sequence < 0 ||
        sequence > 0x7fffffff ||
        scope is! String ||
        event is! String ||
        !const {'DEBUG', 'INFO', 'WARNING', 'ERROR', 'FATAL'}.contains(level)) {
      return null;
    }
    final originalAttrs = record['attrs'];
    final attrs = _sanitizeFields(
      originalAttrs is Map<String, dynamic> ? originalAttrs : null,
    );
    if (originalAttrs is Map && originalAttrs['stack_trace'] is String) {
      attrs['stack_trace'] = DiagnosticRedactor.text(
        originalAttrs['stack_trace'] as String,
      );
    }
    return {
      'ts': DateTime.parse(at).toUtc().toIso8601String(),
      'seq': sequence,
      'level': level,
      'scope': _sanitizeName(scope).replaceAll(_digits6To20Pattern, 'id'),
      'event': _sanitizeName(event).replaceAll(_digits6To20Pattern, 'id'),
      if (record['record_attachment'] case final String attachment
          when _attachmentNamePattern.hasMatch(attachment))
        'record_attachment': attachment,
      if (record['record_attachment_bytes'] case final int bytes
          when bytes >= 0)
        'record_attachment_bytes': bytes,
      if (record['session_id'] case final String id
          when _hex16Pattern.hasMatch(id))
        'session_id': id,
      if (record['trace_id'] case final String id
          when _hex32Pattern.hasMatch(id))
        'trace_id': id,
      if (record['span_id'] case final String id
          when _hex16Pattern.hasMatch(id))
        'span_id': id,
      if (record['parent_span_id'] case final String id
          when _hex16Pattern.hasMatch(id))
        'parent_span_id': id,
      if (attrs.isNotEmpty) 'attrs': attrs,
    };
  }

  // 白名单同时限定字段语义、类型和范围，未知业务字段不进入日志。
  static const _booleanFields = {
    'secret_context',
    'retryable',
    'cache_saved',
    'complete',
    'applied',
    'automatic',
    'force',
    'force_refresh',
    'enabled',
    'has_cache',
    'offline',
    'not_modified',
    'alive',
    'healthy',
    'recovering',
    'cancelled',
    'silent',
  };
  static const _countFields = {
    'retry_count',
    'partial_failure_count',
    'failed_count',
    'success_count',
    'failure_count',
    'count',
    'course_count',
    'exam_count',
    'other_count',
    'skipped_count',
    'topic_count',
    'vehicle_count',
    'field_count',
    'waiters',
    'heartbeats',
    'dns_timeouts',
    'tcp_timeouts',
    'log_format_version',
    'duration_minutes',
    'recovered_files',
    'unreadable_files',
  };
  static const _idFields = {
    'login_id',
    'shared_login_id',
    'request_id',
    'connection_id',
    'stage_id',
    'attempt',
    'native_start_id',
    'vpn_session_id',
  };
  static const _durationFields = {
    'wait_ms',
    'queued_ms',
    'attempt_duration_ms',
    'duration_ms',
    'preparation_ms',
    'timeout_ms',
    'stage_elapsed_ms',
    'loop_idle_ms',
    'rx_idle_ms',
    'config_ms',
    'dns_ms',
    'tcp_ms',
    'tls_ms',
    'protocol_auth_ms',
    'waiting_ms',
    'native_timeout_ms',
  };
  static const _connectionTypes = {
    'wifi',
    'mobile',
    'ethernet',
    'bluetooth',
    'vpn',
    'other',
    'none',
    'satellite',
  };
  static const _codeFields = {
    'service': {
      'cas',
      'jwxt',
      'icard',
      'portal',
      'library',
      'pu',
      'bulletin',
      'labor',
      'innovation',
      'vpn',
      'shuttle',
      'campus_map',
      'community',
      'external',
    },
    'redirect_service': {
      'cas',
      'jwxt',
      'icard',
      'portal',
      'library',
      'pu',
      'bulletin',
      'labor',
      'innovation',
      'vpn',
      'shuttle',
      'campus_map',
      'community',
      'external',
    },
    'route': {'VPN', '直连', '请求准备'},
    'state': {'resumed', 'inactive', 'hidden', 'paused', 'detached'},
    'method': {
      'GET',
      'POST',
      'PUT',
      'PATCH',
      'DELETE',
      'HEAD',
      'OPTIONS',
      'CONNECT',
      'TRACE',
      'version',
      'prepareStart',
      'start',
      'startStatus',
      'cancelStart',
      'stop',
      'open',
      'status',
      'probe',
      'prepareOpen',
      'cancelOpen',
      'releaseOpen',
    },
    'dio_type': {
      'connectionTimeout',
      'sendTimeout',
      'receiveTimeout',
      'transformTimeout',
      'badCertificate',
      'badResponse',
      'cancel',
      'connectionError',
      'unknown',
    },
    'error_kind': {
      'network',
      'timeout',
      'tls_handshake',
      'connection_error',
      'storage_io',
      'invalid_format',
      'platform_unavailable',
      'platform_error',
      'portal_credential',
      'portal_network',
      'portal_login',
      'storage_write',
      'unexpected',
      'flutter_framework',
      'uncaught_async',
    },
    'framework_library': {
      'rendering',
      'widgets',
      'animation',
      'scheduler',
      'services',
      'gestures',
      'painting',
      'image',
      'other',
    },
    'framework_error': {
      'exception',
      'flex_overflow',
      'invalid_parent_data',
      'set_state_after_dispose',
      'build_during_build',
      'render_box_not_laid_out',
      'unbounded_viewport',
      'infinite_constraints',
      'unbounded_flex',
      'duplicate_global_key',
      'unclassified',
    },
    'cache': {'hit', 'miss'},
    'stage': {
      'request.prepare',
      'vpn.authenticate',
      'vpn.clear',
      'cas.preload',
      'cas.credential',
      'cas.login',
      'vpn.credential',
      'vpn.clear_controller',
      'vpn.read_controller',
      'service.preload',
      'map.prepare',
      'opening',
      'sso_reused',
      'asserting',
      'submitting',
      'done',
      'native.version',
      'native.prepareStart',
      'native.start',
      'native.startStatus',
      'native.cancelStart',
      'native.stop',
      'native.open',
      'native.status',
      'native.probe',
      'native.prepareOpen',
      'native.cancelOpen',
      'native.releaseOpen',
    },
    'native_stage': {
      'config',
      'dns',
      'tcp',
      'tls',
      'protocol_auth',
      'done',
      'waiting',
      'loopback_auth',
      'unknown',
    },
    'outcome': {
      'success',
      'failure',
      'cache_fallback',
      'memory_fallback',
      'cancelled',
      'skipped',
      'idle',
      'syncing',
      'synced',
      'failed',
      'error',
      'upToDate',
      'updated',
      'unchanged',
      'initial',
      'notBound',
      'bound',
      'never',
      'successWithChanges',
      'successNoChanges',
      'dismissed',
      'unavailable',
    },
    'failure_kind': {
      'none',
      'offline',
      'network',
      'credential',
      'login',
      'format',
      'storage',
      'unknown',
      'sessionExpired',
      'unbound',
      'other',
      'server',
    },
    'reason': {
      'unknown',
      'worker_stopped',
      'receive_idle',
      'network_changed',
      'cancelled',
      'NotFound',
      'PermissionDenied',
      'ConnectionRefused',
      'ConnectionReset',
      'HostUnreachable',
      'NetworkUnreachable',
      'ConnectionAborted',
      'NotConnected',
      'AddrInUse',
      'AddrNotAvailable',
      'NetworkDown',
      'BrokenPipe',
      'AlreadyExists',
      'WouldBlock',
      'InvalidInput',
      'InvalidData',
      'TimedOut',
      'WriteZero',
      'Interrupted',
      'UnexpectedEof',
      'Unsupported',
      'OutOfMemory',
      'Other',
    },
    'script_event': {
      'injected',
      'request',
      'response',
      'device_check',
      'registration_blocked',
      'authenticator_check',
      'credential_create',
      'credential_get',
      'iframe_ignored',
      'iframe_patched',
      'patch_failed',
      'navigation',
      'form_submit',
      'environment',
      'bind_modal',
      'bind_button',
      'biometrics_tab',
      'biometrics_switch',
      'recheck_skipped',
      'verify_started',
      'verified',
      'unknown',
    },
  };

  /// 脚本日志只保留白名单事件和短返回码，丢弃地址、参数与原始消息。
  static Map<String, Object?> scriptEventFields(String message) {
    final text = message.length > 512 ? message.substring(0, 512) : message;
    var event = 'unknown';
    for (final entry in const {
      'injected at ': 'injected',
      'intercepted isDeviceBinded': 'device_check',
      'blocked page register': 'registration_blocked',
      'page asked isUserVerifyingPlatformAuthenticatorAvailable':
          'authenticator_check',
      'page called credentials.create': 'credential_create',
      'page called credentials.get': 'credential_get',
      'cross-origin iframe ignored': 'iframe_ignored',
      'same-origin iframe patched': 'iframe_patched',
      'reinstall patches failed': 'patch_failed',
      'page hash ->': 'navigation',
      'page history.': 'navigation',
      'page form submit ->': 'form_submit',
      'env ': 'environment',
      'signal: isDeviceBinded': 'device_check',
      'signal: bind modal': 'bind_modal',
      'bind button found': 'bind_button',
      'click biometrics tab': 'biometrics_tab',
      'click biometrics switch': 'biometrics_switch',
      'recheck not necessary': 'recheck_skipped',
      'click bind button to trigger verification': 'verify_started',
      'verified': 'verified',
    }.entries) {
      if (text.startsWith(entry.key)) {
        event = entry.value;
        break;
      }
    }
    if (text.contains(' -> code ')) event = 'response';
    final code = _scriptCodePattern.firstMatch(text)?.group(1);
    return {
      'script_event': event,
      'response_code': ?(code == null ? null : int.tryParse(code)),
    };
  }

  static Object? _sanitizeField(String key, Object? value) {
    if (value == null) return null;
    if (const {'details', 'error_chain', 'field_validation'}.contains(key)) {
      return DiagnosticRedactor.value(value);
    }
    if (const {
      'reason_code',
      'endpoint',
      'trigger',
      'cache_source',
      'stage',
      'outcome',
    }.contains(key)) {
      final name = value is Enum ? value.name : value;
      return name is String && _identifierLowerPattern.hasMatch(name)
          ? name
          : null;
    }
    if (key == 'route' && value is String) {
      return const {'VPN', '直连', '请求准备', 'VPN（强制）', '选路中'}.contains(value)
          ? value
          : null;
    }
    if (key == 'reason' &&
        value is String &&
        _identifierUpperPattern.hasMatch(value)) {
      return value;
    }
    if (_booleanFields.contains(key)) return value is bool ? value : null;
    if (key == 'connection_types' && value is Iterable) {
      return value
          .take(20)
          .map((item) => item is Enum ? item.name : item)
          .whereType<String>()
          .where(_connectionTypes.contains)
          .toList();
    }
    final limit = _countFields.contains(key)
        ? 999999
        : _idFields.contains(key)
        ? 0x7fffffff
        : _durationFields.contains(key)
        ? 7 * 24 * 60 * 60 * 1000
        : {'bytes', 'received_bytes'}.contains(key)
        ? 64 * 1024 * 1024 * 1024
        : key == 'output_chars'
        ? 10 * 1024 * 1024
        : {'port', 'redirect_port'}.contains(key)
        ? 65535
        : key == 'status_code'
        ? 599
        : key == 'os_code'
        ? 0x7fffffff
        : key == 'response_code'
        ? 99999
        : null;
    if (limit != null) {
      final number = key == 'response_code' && value is String
          ? int.tryParse(value)
          : value;
      if (number is! num ||
          !number.isFinite ||
          number != number.truncateToDouble()) {
        return null;
      }
      final minimum = key == 'os_code'
          ? -0x80000000
          : key == 'response_code'
          ? -99999
          : 0;
      if (number < minimum || number > limit) {
        return null;
      }
      if (key == 'status_code' && number < 100) return null;
      return number.toInt();
    }
    final text = value is Enum
        ? value.name
        : value is String
        ? value
        : null;
    if (text == null) return null;
    if (key == 'host' || key == 'redirect_host') {
      if (text.isEmpty ||
          text.length > 253 ||
          _hostForbiddenCharsPattern.hasMatch(text)) {
        return null;
      }
      if (_hostAliasPattern.hasMatch(text)) return text;
      final normalized = text.toLowerCase();
      return _hostAliases[normalized] ??
          (_hostAliases.length >= 128
              ? 'host_other'
              : _hostAliases.putIfAbsent(
                  normalized,
                  () => 'host_${++_hostSequence}',
                ));
    }
    if (key == 'error_type' || key == 'response_type') {
      final type = text.split('<').first;
      return _typeNamePattern.hasMatch(type) ? type : null;
    }
    if (key == 'app_id') {
      return _appIdPattern.hasMatch(text) ? text : null;
    }
    if (key == 'file_kind') {
      return const {
            'summary.json',
            'room.json',
            'history.json',
            'profile.json',
            'report.json',
            'credit.json',
            'prefs.json',
            'buildings.json',
            'snapshot.json',
            'settings.json',
            'manual.json',
            'manual_courses.json',
            'schedule_events.json',
            'course_edits.json',
            'overrides.json',
            'course_colors.json',
            'exam_overrides.json',
            'sync_state.json',
            'day_swaps.json',
            'schedules_index.json',
            'timetable_changes.json',
          }.contains(text)
          ? text
          : null;
    }
    return _codeFields[key]?.contains(text) == true ? text : null;
  }

  static String _sanitizeText(String input) {
    var value = input;
    value = value.replaceAll(_pemBlockPattern, '[REDACTED_SECRET]');
    value = value.replaceAll(_jwtPattern, '[REDACTED_TOKEN]');
    value = value.replaceAll(_authHeaderPattern, '[REDACTED_SECRET]');
    value = value.replaceAll(_authSchemePattern, '[REDACTED_SECRET]');
    value = value.replaceAll(_kvSecretPattern, '[REDACTED_SECRET]');
    value = value.replaceAll(_standaloneDigits6To20Pattern, '[REDACTED_ID]');
    value = value.replaceAll(_httpUrlPattern, '[REDACTED_URL]');
    value = value.replaceAll(_ipv4Pattern, '[REDACTED_HOST]');
    value = value.replaceAll(_domainPattern, '[REDACTED_HOST]');
    value = value.replaceAll(_crlfTabPattern, ' ').trim();
    return value.length <= 256 ? value : '${value.substring(0, 253)}...';
  }

  @visibleForTesting
  static String sanitizeTextForTesting(String value) => _sanitizeText(value);

  /// 仅测试中调用内部写入入口，覆盖 sanitizedDetails 与 persistence 边界。
  @visibleForTesting
  static void writeForTesting(
    String scope,
    AppLogLevel level,
    String event, {
    Map<String, Object?>? fields,
    Object? error,
    StackTrace? stackTrace,
    Completer<bool>? persistence,
    bool sanitizedDetails = false,
  }) => _write(
    scope,
    level,
    event,
    fields: fields,
    error: error,
    stackTrace: stackTrace,
    persistence: persistence,
    sanitizedDetails: sanitizedDetails,
  );

  @visibleForTesting
  static Future<void> resetForTesting() async {
    await _waitPendingBarriers();
    await _store?.close();
    await DiagnosticWorker.resetForTesting();
    flushIntervalForTesting = null;
    _maintenanceTimer?.cancel();
    _maintenanceTimer = null;
    _verboseTimer?.cancel();
    _verboseTimer = null;
    _verboseUntil = null;
    verboseExpiresAt.value = null;
    storageAvailable.value = false;
    diagnosticsVisible.value = false;
    verboseEnabled.value = false;
    _store = null;
    _sequence = 0;
    _hostSequence = 0;
    _hostAliases.clear();
    _initialized = false;
    _initialization = null;
    _nativeCollection = null;
    _clearingLogs = false;
    _nativeConsoleAvailable = true;
    _startupRecords.clear();
    _startupRecordBytes = 0;
    _startupDropped = 0;
    recordListenerForTesting = null;
    consoleEnabledForTesting = false;
    forceAsyncRedactionForTesting = false;
    asyncFallbackStackRedactorForTesting = null;
  }
}

/// 绑定业务作用域的日志器。
class AppLogger {
  const AppLogger._(this.scope);

  final String scope;

  /// 创建可跨异步回调绑定的本机 Span，不写入任何请求头。
  AppLogSpan startSpan({bool collectEvidence = false}) {
    final parent = Zone.current[AppLog._contextKey] as _LogContext?;
    return AppLogSpan._(
      _LogContext(
        traceId: parent?.traceId ?? AppLog._randomHex(16),
        spanId: AppLog._randomHex(8),
        parentSpanId: parent?.spanId,
        parent: parent,
        evidence:
            parent?.evidence ??
            (collectEvidence || Zone.current[AppLog._outcomeKey] != null
                ? _TraceEvidence()
                : null),
      ),
    );
  }

  /// 为已有业务 Trace 的一次内部 I/O 建立子 Span，不额外输出事件。
  Future<T> inSpan<T>(Future<T> Function() body) {
    if (Zone.current[AppLog._contextKey] == null) return body();
    return startSpan().run(body);
  }

  void debug(
    String event, {
    Map<String, Object?>? fields,
    Object? error,
    StackTrace? stackTrace,
    String? errorKind,
  }) => AppLog._write(
    scope,
    AppLogLevel.debug,
    event,
    fields: fields,
    error: error,
    stackTrace: stackTrace,
    errorKind: errorKind,
  );

  void info(String event, {Map<String, Object?>? fields}) =>
      AppLog._write(scope, AppLogLevel.info, event, fields: fields);

  void warning(
    String event, {
    Map<String, Object?>? fields,
    Object? error,
    StackTrace? stackTrace,
    String? errorKind,
  }) => AppLog._write(
    scope,
    AppLogLevel.warning,
    event,
    fields: fields,
    error: error,
    stackTrace: stackTrace,
    errorKind: errorKind,
  );

  void error(
    String event, {
    Map<String, Object?>? fields,
    Object? error,
    StackTrace? stackTrace,
    String? errorKind,
  }) => AppLog._write(
    scope,
    AppLogLevel.error,
    event,
    fields: fields,
    error: error,
    stackTrace: stackTrace,
    errorKind: errorKind,
  );

  void fatal(
    String event, {
    Map<String, Object?>? fields,
    Object? error,
    StackTrace? stackTrace,
    String? errorKind,
  }) => AppLog._write(
    scope,
    AppLogLevel.fatal,
    event,
    fields: fields,
    error: error,
    stackTrace: stackTrace,
    errorKind: errorKind,
  );

  /// 在新的 Span 中执行异步业务操作；顶层操作同时创建 Trace。
  Future<T> operation<T>(
    String event,
    Future<T> Function() body, {
    Map<String, Object?>? fields,
    Map<String, Object?> Function(T result)? resultFields,
    String Function(T result)? outcomeForResult,
    Map<String, Object?> Function(Object error)? errorFields,
    String? failureEvent,
    AppLogLevel successLevel = AppLogLevel.info,
    AppLogLevel failureLevel = AppLogLevel.warning,
    AppLogLevel Function(Object error)? failureLevelForError,
  }) {
    final operationOutcome = _OperationOutcome();
    final parentOutcome =
        Zone.current[AppLog._outcomeKey] as _OperationOutcome?;
    return startSpan(collectEvidence: true).run(
      () => runZoned(() async {
        final watch = Stopwatch()..start();
        debug('$event.started', fields: fields);
        try {
          final result = await body();
          watch.stop();
          final completed = <String, Object?>{
            ...?fields,
            'duration_ms': watch.elapsedMilliseconds,
            'outcome': operationOutcome.outcome,
            if (operationOutcome.reason != null)
              'reason': operationOutcome.reason,
          };
          if (outcomeForResult != null) {
            try {
              completed['outcome'] = outcomeForResult(result);
            } catch (error, stackTrace) {
              warning(
                'diagnostic.outcome_failed',
                error: error,
                stackTrace: stackTrace,
              );
            }
          }
          if (resultFields != null) {
            try {
              completed.addAll(resultFields(result));
            } catch (_) {
              // 结果字段只用于诊断，不能影响业务返回值。
            }
          }
          final outcome = completed['outcome'];
          if (parentOutcome?.capture == true) {
            parentOutcome!.outcome = outcome is String ? outcome : 'unknown';
            parentOutcome.reason = completed['reason'] is String
                ? completed['reason'] as String
                : null;
          }
          final suffix = switch (outcome) {
            'failure' || 'failed' || 'error' || 'rejected' => 'failed',
            'cancelled' => 'cancelled',
            'skipped' || 'stale' => 'skipped',
            _ => 'completed',
          };
          AppLog._write(
            scope,
            const {
                  'failure',
                  'failed',
                  'error',
                  'rejected',
                  'degraded',
                  'partial',
                }.contains(outcome)
                ? failureLevel
                : successLevel,
            '$event.$suffix',
            fields: completed,
          );
          return result;
        } catch (error, stackTrace) {
          watch.stop();
          final failed = <String, Object?>{
            ...?fields,
            'duration_ms': watch.elapsedMilliseconds,
          };
          var level = failureLevel;
          try {
            failed.addAll(errorFields?.call(error) ?? const {});
            level = failureLevelForError?.call(error) ?? failureLevel;
          } catch (_) {
            // 日志补充字段或级别选择不能改变原始业务异常。
          }
          AppLog._write(
            scope,
            level,
            failureEvent ?? '$event.failed',
            fields: failed,
            error: error,
            stackTrace: stackTrace,
          );
          if (parentOutcome?.capture == true) {
            parentOutcome!.outcome = 'failed';
            parentOutcome.reason = failed['reason'] is String
                ? failed['reason'] as String
                : null;
          }
          rethrow;
        }
      }, zoneValues: {AppLog._outcomeKey: operationOutcome}),
    );
  }
}

class _OperationOutcome {
  _OperationOutcome({this.capture = false});
  final bool capture;
  String outcome = 'success';
  String? reason;
}

/// 保留本机追踪上下文的 Span，供网络回调、队列与重试复用。
class AppLogSpan {
  const AppLogSpan._(this._context);
  final _LogContext _context;

  /// 该阶段所属业务操作。
  String get traceId => _context.traceId;

  /// 该阶段标识，用于关联合流任务和跨平台回调。
  String get spanId => _context.spanId;

  /// 在该 Span 内执行同步或异步回调。
  T run<T>(T Function() body) =>
      runZoned(body, zoneValues: {AppLog._contextKey: _context});
}

class _LogContext {
  const _LogContext({
    required this.traceId,
    required this.spanId,
    this.parentSpanId,
    this.parent,
    this.evidence,
  });

  final String traceId;
  final String spanId;
  final String? parentSpanId;
  final _LogContext? parent;
  final _TraceEvidence? evidence;

  bool isWithin(_LogContext ancestor) {
    for (_LogContext? cursor = this; cursor != null; cursor = cursor.parent) {
      if (identical(cursor, ancestor)) return true;
    }
    return false;
  }
}

class _TraceEvidence {
  final _items = <String, _TraceEvidenceEntry>{};

  void add(String id, _LogContext owner, Map<String, Object?> value) {
    final entry = _items.putIfAbsent(id, () => _TraceEvidenceEntry());
    entry.owners.add(owner);
    entry.value = value;
    entry.supplier = null;
  }

  void addLazy(
    String id,
    _LogContext owner,
    Map<String, Object?> Function() supplier,
  ) {
    final entry = _items.putIfAbsent(id, () => _TraceEvidenceEntry());
    entry.owners.add(owner);
    if (entry.value == null) {
      entry.supplier = supplier;
    }
  }

  List<Map<String, Object?>> forContext(_LogContext context) {
    final result = <Map<String, Object?>>[];
    for (final item in _items.values) {
      if (!item.owners.any(
        (owner) => owner.isWithin(context) || context.isWithin(owner),
      )) {
        continue;
      }
      final resolved = item.resolve();
      if (resolved != null) result.add(resolved);
    }
    return result;
  }
}

class _TraceEvidenceEntry {
  final owners = Set<_LogContext>.identity();
  Map<String, Object?>? value;
  Map<String, Object?> Function()? supplier;

  Map<String, Object?>? resolve() {
    if (value != null) return value;
    final fn = supplier;
    if (fn == null) return null;
    supplier = null;
    return value = fn();
  }
}
