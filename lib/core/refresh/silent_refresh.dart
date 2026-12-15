import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../auth/portal_exceptions.dart';
import '../logging/app_log.dart';
import '../logging/diagnostic_error.dart';

/// 一次刷新中各个数据来源的最终状态。
enum RefreshStatus { success, degraded, failure, skipped }

/// 同一操作的刷新结果，按任务声明顺序保留展示名称。
class RefreshBatch {
  RefreshBatch(Map<String, RefreshStatus> parts)
    : parts = Map.unmodifiable(parts);

  final Map<String, RefreshStatus> parts;

  bool get hasUpdated => parts.values.any(
    (s) => s == RefreshStatus.success || s == RefreshStatus.degraded,
  );
  bool get hasFailure => parts.containsValue(RefreshStatus.failure);
  bool get isEmpty => !hasUpdated && !hasFailure;
}

/// 负责执行刷新、重试和收集结果。只有发起操作的界面决定如何反馈。
class SilentRefresh {
  const SilentRefresh._();

  static final Object _executionKey = Object();
  static final Expando<_RefreshExecution> _trackedResults = Expando();

  /// 将真实刷新结果绑定到共享 Future，不依赖发起者是否位于批次 Zone。
  static Future<T> track<T>(Future<T> Function() action) {
    final execution = _RefreshExecution();
    final future = runZoned(() async {
      try {
        return await AppLog.captureOutcome<T>(
          action,
          onOutcome: (outcome, reason) =>
              execution.include(outcome, reason: reason),
        );
      } catch (_) {
        execution.include('failure');
        rethrow;
      }
    }, zoneValues: {_executionKey: execution});
    _trackedResults[future] = execution;
    return future;
  }

  /// 将在途任务最终结果回传给当前等待者，原样返回 Future 以保持刷新合流。
  static Future<T> join<T>(Future<T> future) {
    final parent = Zone.current[_executionKey] as _RefreshExecution?;
    final execution = _trackedResults[future];
    if (parent != null && execution != null && !identical(parent, execution)) {
      // 先登记结果回传，再由调用者 await；不会吞掉原 Future 的异常。
      unawaited(
        future.then<void>(
          (_) => parent.include(execution.outcome, reason: execution.reason),
          onError: (Object _, StackTrace _) => parent.include('failure'),
        ),
      );
    }
    return future;
  }

  /// 当前刷新已失效或不再需要执行；正常返回也不能再被记录为成功。
  static void skipCurrent({String reason = 'superseded'}) {
    final execution = Zone.current[_executionKey] as _RefreshExecution?;
    execution?.outcome = 'skipped';
    execution?.reason = reason;
  }

  /// 数据仍可使用，但缓存或可选步骤未完成。
  static void degradeCurrent({String reason = 'cache_write_failed'}) {
    final execution = Zone.current[_executionKey] as _RefreshExecution?;
    execution?.outcome = 'degraded';
    execution?.reason = reason;
  }

  /// 控制器已处理失败时，把真实结果回传给外层批量刷新。
  static void failCurrent({String reason = 'child_operation_failed'}) {
    final execution = Zone.current[_executionKey] as _RefreshExecution?;
    execution?.outcome = 'failure';
    execution?.reason = reason;
  }

  /// 每次重试前的等待时间，长度即最多重试次数（1s、3s 指数退避）。
  static const List<Duration> retryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 3),
  ];

  /// 复合任务将实际数据来源交给外层批次，避免把多个来源算作一张卡片。
  static void reportParts(RefreshBatch batch) {
    final execution = Zone.current[_executionKey] as _RefreshExecution?;
    if (execution == null) return;
    execution.parts = batch.parts;
    execution.outcome = batch.isEmpty
        ? 'skipped'
        : !batch.hasUpdated
        ? 'failure'
        : batch.hasFailure || batch.parts.containsValue(RefreshStatus.degraded)
        ? 'degraded'
        : 'success';
  }

  /// 单独的手动刷新也要等待控制器返回真实结果，包括合流中的请求。
  static Future<bool> runSingle(Future<void> Function() action) async {
    final task = track(action);
    await task;
    final outcome = _trackedResults[task]!.outcome;
    return outcome == 'success' || outcome == 'degraded';
  }

  /// 判断失败是否属于「可安全重试」的网络层失败：超时、连不上、连接被重置。
  ///
  /// 只看错误类型不看文案；[DioException] 会带上 inner error，逐层判断（最多 3 层）。
  static bool isNetworkFailure(Object error, [int depth = 0]) {
    if (error is PortalNetworkError) return true;
    if (error is PortalCredentialError || error is PortalLoginError) {
      return false;
    }
    if (error is TimeoutException || error is SocketException) return true;
    if (error is DiagnosticError && depth < 3 && error.cause != null) {
      return isNetworkFailure(error.cause!, depth + 1);
    }
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          return true;
        case DioExceptionType.unknown:
          final inner = error.error;
          return depth < 3 &&
              inner != null &&
              isNetworkFailure(inner, depth + 1);
        default:
          return false;
      }
    }
    return false;
  }

  /// 在 [scope] 下静默执行一次刷新 [action]。
  ///
  /// 网络类失败按 [delays]（默认 [retryDelays]）自动重试并在每次重试前记 DEBUG；重试耗尽返回
  /// false 并记 WARNING。非网络类失败记 WARNING 后原样抛出，由调用方决定是否
  /// 提示用户（例如凭据失效）。成功记 INFO，带尝试次数与耗时。
  static Future<bool> run(
    String scope, {
    required Future<void> Function() action,
    Map<String, Object?> fields = const {},
    bool userInitiated = false,
    bool rethrowNonNetwork = true,
    List<Duration> delays = retryDelays,
    String? trigger,
  }) => AppLog.logger(scope).startSpan().run(() async {
    final log = AppLog.logger(scope);
    final parent = Zone.current[_executionKey] as _RefreshExecution?;
    final totalWatch = Stopwatch()..start();
    final common = <String, Object?>{
      ...fields,
      'trigger': trigger ?? (userInitiated ? 'manual' : 'automatic'),
    };
    log.debug('refresh.started', fields: common);
    for (var attempt = 1; ; attempt++) {
      final watch = Stopwatch()..start();
      final execution = _RefreshExecution();
      try {
        await log.startSpan().run(
          () => runZoned(action, zoneValues: {_executionKey: execution}),
        );
        watch.stop();
        final outcome = execution.outcome;
        AppLog.reportOutcome(outcome, reason: execution.reason);
        parent?.include(outcome);
        final resultFields = {
          ...common,
          'attempt': attempt,
          'retry_count': attempt - 1,
          'duration_ms': totalWatch.elapsedMilliseconds,
          'attempt_duration_ms': watch.elapsedMilliseconds,
          'outcome': outcome,
          if (execution.reason != null) 'reason': execution.reason,
        };
        if (outcome == 'failure' || outcome == 'degraded') {
          log.warning(
            outcome == 'failure' ? 'refresh.failed' : 'refresh.completed',
            fields: resultFields,
          );
        } else if (outcome == 'skipped') {
          log.debug('refresh.skipped', fields: resultFields);
        } else {
          log.info('refresh.completed', fields: resultFields);
        }
        return outcome == 'success' || outcome == 'degraded';
      } catch (error, stackTrace) {
        watch.stop();
        final network = isNetworkFailure(error);
        if (network && attempt <= delays.length) {
          final wait = delays[attempt - 1];
          log.debug(
            'refresh.retrying',
            fields: {
              ...common,
              'attempt': attempt,
              'wait_ms': wait.inMilliseconds,
              'attempt_duration_ms': watch.elapsedMilliseconds,
              'duration_ms': totalWatch.elapsedMilliseconds,
              'retryable': true,
            },
            error: error,
            stackTrace: stackTrace,
          );
          await Future<void>.delayed(wait);
          continue;
        }
        parent?.include('failure');
        AppLog.reportOutcome('failure');
        log.warning(
          'refresh.failed',
          fields: {
            ...common,
            'attempt': attempt,
            'retry_count': attempt - 1,
            'duration_ms': totalWatch.elapsedMilliseconds,
            'attempt_duration_ms': watch.elapsedMilliseconds,
            'retryable': network,
            'outcome': 'failure',
          },
          error: error,
          stackTrace: stackTrace,
        );
        if (network || !rethrowNonNetwork) return false;
        rethrow;
      }
    }
  });

  /// 等待所有任务（含重试）结束，日志沿用模块 id，界面使用模块名称。
  static Future<RefreshBatch> runAll(
    String scope,
    Map<String, Future<void> Function()> tasks, {
    Map<String, String> labels = const {},
  }) => AppLog.logger(scope).startSpan().run(() async {
    final log = AppLog.logger(scope);
    final watch = Stopwatch()..start();
    final results = await Future.wait([
      for (final entry in tasks.entries)
        log.startSpan().run(() async {
          final execution = _RefreshExecution();
          for (var attempt = 1; ; attempt++) {
            try {
              await runZoned(
                () => AppLog.captureOutcome<void>(
                  entry.value,
                  onOutcome: (outcome, reason) =>
                      execution.include(outcome, reason: reason),
                ),
                zoneValues: {_executionKey: execution},
              );
              break;
            } catch (error, stackTrace) {
              // 未使用模块刷新包装的回调仍保留原有网络重试。
              if (isNetworkFailure(error) && attempt <= retryDelays.length) {
                final wait = retryDelays[attempt - 1];
                log.debug(
                  'refresh.dispatch_retrying',
                  fields: {
                    'app_id': entry.key,
                    'attempt': attempt,
                    'wait_ms': wait.inMilliseconds,
                    'retryable': true,
                  },
                  error: error,
                  stackTrace: stackTrace,
                );
                await Future<void>.delayed(wait);
                execution.outcome = 'success';
                execution.reason = null;
                continue;
              }
              // 内层刷新已经记录根因时，壳仅汇总，避免重复异常。
              if (execution.outcome != 'failure') {
                log.warning(
                  'refresh.dispatch_failed',
                  fields: {
                    'app_id': entry.key,
                    'attempt': attempt,
                    'outcome': 'failure',
                  },
                  error: error,
                  stackTrace: stackTrace,
                );
              }
              execution.outcome = 'failure';
              break;
            }
          }
          return (id: entry.key, execution: execution);
        }),
    ]);
    final successCount = results
        .where((value) => value.execution.outcome == 'success')
        .length;
    final degradedCount = results
        .where((value) => value.execution.outcome == 'degraded')
        .length;
    final failureCount = results
        .where((value) => value.execution.outcome == 'failure')
        .length;
    final fields = {
      'count': tasks.length,
      'success_count': successCount,
      'failure_count': failureCount,
      'partial_failure_count': degradedCount,
      'skipped_count': results
          .where((value) => value.execution.outcome == 'skipped')
          .length,
      'duration_ms': watch.elapsedMilliseconds,
      'outcome': failureCount == tasks.length && failureCount > 0
          ? 'failure'
          : failureCount > 0 || degradedCount > 0
          ? 'partial'
          : successCount == 0
          ? 'skipped'
          : 'success',
    };
    if (failureCount > 0 || degradedCount > 0) {
      log.warning('refresh.batch_completed', fields: fields);
    } else {
      log.info('refresh.batch_completed', fields: fields);
    }
    return RefreshBatch({
      for (final result in results)
        if (result.execution.parts case final parts?)
          ...parts
        else
          labels[result.id] ?? result.id: RefreshStatus.values.byName(
            result.execution.outcome,
          ),
    });
  });
}

class _RefreshExecution {
  Map<String, RefreshStatus>? parts;
  String outcome = 'success';
  String? reason;

  void include(String child, {String? reason}) {
    child = switch (child) {
      'failed' || 'error' || 'rejected' => 'failure',
      'partial' => 'degraded',
      'cancelled' || 'stale' => 'skipped',
      _ => child,
    };
    if (child == 'failure' || outcome == 'failure') {
      outcome = 'failure';
      this.reason = reason ?? 'child_operation_failed';
    } else if (child == 'degraded' || outcome == 'degraded') {
      outcome = 'degraded';
      this.reason = reason ?? this.reason;
    } else if (child == 'skipped') {
      outcome = 'skipped';
      this.reason = reason ?? this.reason;
    }
  }
}
