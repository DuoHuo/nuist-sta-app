import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/academic_mode.dart';
import '../../core/auth/portal_exceptions.dart';
import '../../core/refresh/silent_refresh.dart';
import 'timetable_api.dart';

/// 教务同步状态。
enum TimetableSyncStatus { idle, syncing, success, failure }

/// 最近一次同步失败原因。
enum TimetableSyncFailure {
  none,
  network,
  server,
  sessionExpired,
  unsupported,
  unknown,
}

/// 将同步异常归类为 [TimetableSyncFailure]。
TimetableSyncFailure classifySyncError(Object e) {
  if (e is AcademicTrackNotImplementedException) {
    return TimetableSyncFailure.unsupported;
  }
  if (e is JwxtSessionExpiredError) return TimetableSyncFailure.sessionExpired;
  if (e is PortalNetworkError) return TimetableSyncFailure.network;
  if (e is PortalCredentialError) return TimetableSyncFailure.sessionExpired;
  if (e is PortalLoginError) {
    final status = e.context['status_code'];
    if (status is int && status >= 500) return TimetableSyncFailure.server;
    if (status == 401 ||
        status == 403 ||
        const {
          'returned_to_login',
          'service_returned_to_login',
          'reauthentication_exhausted',
          'session_generation_changed',
          'service_cookie_revision_changed',
        }.contains(e.code)) {
      return TimetableSyncFailure.sessionExpired;
    }
  }
  if (e is TimeoutException || e is SocketException || e is HttpException) {
    return TimetableSyncFailure.network;
  }
  if (e is JwxtHttpError) {
    if (e.status == 401 || e.status == 403) {
      return TimetableSyncFailure.sessionExpired;
    }
    return e.status >= 500
        ? TimetableSyncFailure.server
        : TimetableSyncFailure.unknown;
  }
  if (e is DioException) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return TimetableSyncFailure.network;
      case DioExceptionType.badResponse:
        final code = e.response?.statusCode ?? 0;
        if (code >= 500) return TimetableSyncFailure.server;
        if (code == 401 || code == 403) {
          return TimetableSyncFailure.sessionExpired;
        }
        return TimetableSyncFailure.unknown;
      default:
        final inner = e.error;
        if (inner is SocketException ||
            inner is TimeoutException ||
            inner is HttpException ||
            inner is PortalNetworkError) {
          return TimetableSyncFailure.network;
        }
        return TimetableSyncFailure.unknown;
    }
  }
  return TimetableSyncFailure.unknown;
}

/// 一次同步（任意来源）结束后的结果。
@immutable
class TimetableSyncOutcome {
  const TimetableSyncOutcome._({
    required this.success,
    required this.automatic,
    this.failure = TimetableSyncFailure.none,
    this.offline = false,
    this.exams = RefreshStatus.skipped,
  });

  const TimetableSyncOutcome.success({
    required bool automatic,
    required RefreshStatus exams,
  }) : this._(success: true, automatic: automatic, exams: exams);

  const TimetableSyncOutcome.failure({
    required bool automatic,
    required TimetableSyncFailure failure,
    required bool offline,
  }) : this._(
         success: false,
         automatic: automatic,
         failure: failure,
         offline: offline,
       );

  final bool success;

  /// 考试失败保留旧数据，不改变课程的同步时间和重试策略。
  final RefreshStatus exams;

  /// 是否自动触发（冷启动 / 网络恢复 / 打开课表页 / 回前台超 6 小时的静默补同步）。
  /// 手动同步图标、登录成功后的同步为 false；回前台的本地刷新本身不产生同步结果。
  final bool automatic;

  /// 失败原因；成功为 [TimetableSyncFailure.none]。
  final TimetableSyncFailure failure;

  /// 失败且属于「网络不可用」（断网 / DNS / 连不上；与网络恢复补同步同一判定）。
  /// [failure] 为 [TimetableSyncFailure.network] 而 [offline] 为 false 即超时类。
  final bool offline;
}

/// 课表自动同步节流、离线重试与门户绑定序列协调器。
class TimetableSyncCoordinator {
  TimetableSyncCoordinator({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  /// 自动同步最短间隔（成功或失败尝试后均限流）。
  static const autoSyncInterval = Duration(minutes: 90);

  /// 回前台静默补拉教务的阈值：距上次**成功**远程同步超过此时长才补一次。
  static const resumeRemoteSyncInterval = Duration(hours: 6);

  final DateTime Function() _clock;

  DateTime? lastSyncSuccessAt;
  DateTime? lastAutomaticAttemptAt;
  bool lastFailureOffline = false;
  bool offlineRetryPending = false;
  bool triggerBusy = false;
  Future<TimetableSyncOutcome?>? syncInFlight;
  int portalBindingRevision = 0;
  Future<void> portalBindingChange = Future.value();
  bool nextSyncAuto = false;

  /// 重置进程内同步协调状态。
  void reset() {
    lastSyncSuccessAt = null;
    lastAutomaticAttemptAt = null;
    lastFailureOffline = false;
    offlineRetryPending = false;
    triggerBusy = false;
    nextSyncAuto = false;
    syncInFlight = null;
    portalBindingRevision = 0;
    portalBindingChange = Future.value();
  }

  /// 距上次成功同步是否已达到或超过 [d]（从未成功过返回 true）。
  bool elapsedSinceSuccess(Duration d) {
    final last = lastSyncSuccessAt;
    if (last == null) return true;
    return _clock().difference(last) >= d;
  }

  /// 自动同步尝试节流是否已到期。
  bool automaticAttemptDue() {
    final last = lastAutomaticAttemptAt;
    return last == null || _clock().difference(last) >= autoSyncInterval;
  }

  /// 是否「网络不可用」（断网/DNS/连不上）；超时、5xx 不算。
  static bool isOffline(Object e) {
    if (e is SocketException) return true;
    if (e is PortalNetworkError) return true;
    if (e is DioException) {
      return e.type == DioExceptionType.connectionError ||
          e.error is SocketException;
    }
    return false;
  }

  /// 记录本次自动同步尝试时间戳并交由调用方持久化。
  Future<void> recordAutomaticAttempt(
    Future<void> Function(DateTime at) persistAttempt,
  ) async {
    final at = _clock();
    lastAutomaticAttemptAt = at;
    await persistAttempt(at);
  }

  /// 统一同步触发入口。同步进行中（或另一触发尚在判断中）时忽略并返回 false。
  Future<bool> trigger({
    required Future<void> Function() ensureStarted,
    required bool Function() isLoading,
    required Future<bool> Function() refreshPortalBound,
    required bool Function() isPortalBound,
    required Future<void> Function() recordAttempt,
    required Future<void> Function() syncFromJwxt,
    required TimetableSyncStatus Function() getSyncStatus,
    bool Function()? due,
    bool armOfflineRetry = true,
    bool automatic = false,
    bool automaticBackoff = true,
  }) async {
    if (triggerBusy || syncInFlight != null || isLoading()) return false;
    triggerBusy = true;
    try {
      await ensureStarted();
      if (syncInFlight != null || isLoading()) return false;
      if (due != null && !due()) return false;
      if (automatic && automaticBackoff && !automaticAttemptDue()) {
        return false;
      }
      if (!await refreshPortalBound()) return false;
      if (syncInFlight != null || isLoading()) return false;
      final bindingRevision = portalBindingRevision;
      if (automatic) await recordAttempt();
      if (syncInFlight != null ||
          isLoading() ||
          !isPortalBound() ||
          bindingRevision != portalBindingRevision) {
        return false;
      }
      nextSyncAuto = automatic;
      await syncFromJwxt();
      if (armOfflineRetry) {
        offlineRetryPending =
            getSyncStatus() == TimetableSyncStatus.failure &&
            lastFailureOffline;
      }
      return true;
    } finally {
      triggerBusy = false;
    }
  }

  /// 串联门户绑定/解绑变更：等待旧同步收尾后执行最新状态，连续变更只处理最后一次。
  Future<void> enqueueBindingChange(
    bool bound, {
    required void Function(bool bound) setPortalBoundImmediate,
    required Future<void> Function() ensureStarted,
    required Future<void> Function() clearSessionExpired,
    required Future<bool> Function() bindingCheck,
    required void Function(bool bound) applyVerifiedBound,
    required Future<void> Function() syncFromJwxt,
    required Future<void> Function() handleLogout,
  }) {
    final revision = ++portalBindingRevision;
    setPortalBoundImmediate(bound);
    final change = portalBindingChange.then((_) async {
      await ensureStarted();
      if (revision != portalBindingRevision) return;
      await syncInFlight;
      if (revision != portalBindingRevision) return;
      if (bound) {
        offlineRetryPending = false;
        await clearSessionExpired();
        if (revision != portalBindingRevision) return;
        final stillBound = await bindingCheck();
        if (revision != portalBindingRevision) return;
        applyVerifiedBound(stillBound);
        if (stillBound) await syncFromJwxt();
      } else {
        await handleLogout();
      }
    });
    portalBindingChange = change.then<void>((_) {}, onError: (Object _) {});
    return change;
  }

  /// 网络恢复时触发一次离线重试；仅当上次自动同步因断网失败且当前空闲时生效。
  Future<bool> onNetworkRestored(Future<bool> Function() runTrigger) {
    if (!offlineRetryPending || triggerBusy || syncInFlight != null) {
      return Future.value(false);
    }
    offlineRetryPending = false;
    return runTrigger();
  }
}
