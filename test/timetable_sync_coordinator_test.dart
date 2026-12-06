import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_api.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_sync_coordinator.dart';

void main() {
  group('classifySyncError & TimetableSyncCoordinator.isOffline', () {
    test('classifies session, network, server, and unknown errors', () {
      expect(
        classifySyncError(const JwxtSessionExpiredError('expired')),
        TimetableSyncFailure.sessionExpired,
      );
      expect(
        classifySyncError(const PortalCredentialError('expired')),
        TimetableSyncFailure.sessionExpired,
      );
      expect(
        classifySyncError(
          const PortalLoginError('msg', code: 'returned_to_login'),
        ),
        TimetableSyncFailure.sessionExpired,
      );
      expect(
        classifySyncError(
          const PortalLoginError('msg', context: {'status_code': 502}),
        ),
        TimetableSyncFailure.server,
      );
      expect(
        classifySyncError(const PortalNetworkError('offline')),
        TimetableSyncFailure.network,
      );
      expect(
        classifySyncError(TimeoutException('slow')),
        TimetableSyncFailure.network,
      );
      expect(
        classifySyncError(
          DioException(
            requestOptions: RequestOptions(path: '/'),
            type: DioExceptionType.connectionError,
          ),
        ),
        TimetableSyncFailure.network,
      );
      expect(
        classifySyncError(const JwxtHttpError('unavailable', 503)),
        TimetableSyncFailure.server,
      );
      expect(
        classifySyncError(StateError('unexpected')),
        TimetableSyncFailure.unknown,
      );
    });

    test('isOffline distinguishes connection loss from timeouts and 5xx', () {
      expect(
        TimetableSyncCoordinator.isOffline(const SocketException('down')),
        isTrue,
      );
      expect(
        TimetableSyncCoordinator.isOffline(const PortalNetworkError('down')),
        isTrue,
      );
      expect(
        TimetableSyncCoordinator.isOffline(
          DioException(
            requestOptions: RequestOptions(path: '/'),
            type: DioExceptionType.connectionError,
          ),
        ),
        isTrue,
      );
      expect(
        TimetableSyncCoordinator.isOffline(TimeoutException('timeout')),
        isFalse,
      );
      expect(
        TimetableSyncCoordinator.isOffline(const JwxtHttpError('err', 500)),
        isFalse,
      );
    });
  });

  group('TimetableSyncCoordinator throttling & retry', () {
    test('elapsedSinceSuccess and automaticAttemptDue respect clock', () {
      var now = DateTime(2026, 9, 7, 8, 0);
      final coord = TimetableSyncCoordinator(clock: () => now);

      expect(
        coord.elapsedSinceSuccess(TimetableSyncCoordinator.autoSyncInterval),
        isTrue,
      );
      expect(coord.automaticAttemptDue(), isTrue);

      coord.lastSyncSuccessAt = now;
      coord.lastAutomaticAttemptAt = now;
      expect(
        coord.elapsedSinceSuccess(TimetableSyncCoordinator.autoSyncInterval),
        isFalse,
      );
      expect(coord.automaticAttemptDue(), isFalse);

      now = now.add(const Duration(minutes: 89));
      expect(
        coord.elapsedSinceSuccess(TimetableSyncCoordinator.autoSyncInterval),
        isFalse,
      );
      expect(coord.automaticAttemptDue(), isFalse);

      now = now.add(const Duration(minutes: 1));
      expect(
        coord.elapsedSinceSuccess(TimetableSyncCoordinator.autoSyncInterval),
        isTrue,
      );
      expect(coord.automaticAttemptDue(), isTrue);
    });

    test(
      'trigger throttles automatic retries and arms offline retry once',
      () async {
        var now = DateTime(2026, 9, 7, 8, 0);
        final coord = TimetableSyncCoordinator(clock: () => now);
        var syncCalls = 0;
        var status = TimetableSyncStatus.idle;

        Future<bool> runAuto({
          bool backoff = true,
          bool armOfflineRetry = true,
        }) => coord.trigger(
          ensureStarted: () async {},
          isLoading: () => false,
          refreshPortalBound: () async => true,
          isPortalBound: () => true,
          recordAttempt: () => coord.recordAutomaticAttempt((_) async {}),
          syncFromJwxt: () async {
            syncCalls++;
            status = TimetableSyncStatus.failure;
            coord.lastFailureOffline = true;
          },
          getSyncStatus: () => status,
          armOfflineRetry: armOfflineRetry,
          automatic: true,
          automaticBackoff: backoff,
        );

        expect(await runAuto(), isTrue);
        expect(syncCalls, 1);
        expect(coord.offlineRetryPending, isTrue);

        // Within 90m, normal automatic trigger is throttled.
        now = now.add(const Duration(minutes: 10));
        expect(await runAuto(), isFalse);
        expect(syncCalls, 1);

        // Network restored bypasses 90m backoff once and clears pending flag.
        expect(
          await coord.onNetworkRestored(
            () => runAuto(backoff: false, armOfflineRetry: false),
          ),
          isTrue,
        );
        expect(syncCalls, 2);
        expect(coord.offlineRetryPending, isFalse);

        // Second network restore does nothing.
        expect(
          await coord.onNetworkRestored(
            () => runAuto(backoff: false, armOfflineRetry: false),
          ),
          isFalse,
        );
        expect(syncCalls, 2);
      },
    );

    test('enqueueBindingChange supersedes stale binding transitions', () async {
      final coord = TimetableSyncCoordinator();
      final events = <String>[];
      final checkGate = Completer<bool>();

      final first = coord.enqueueBindingChange(
        true,
        setPortalBoundImmediate: (b) => events.add('imm:$b'),
        ensureStarted: () async {},
        clearSessionExpired: () async {},
        bindingCheck: () => checkGate.future,
        applyVerifiedBound: (b) => events.add('verified:$b'),
        syncFromJwxt: () async => events.add('sync'),
        handleLogout: () async => events.add('logout'),
      );

      final second = coord.enqueueBindingChange(
        false,
        setPortalBoundImmediate: (b) => events.add('imm:$b'),
        ensureStarted: () async {},
        clearSessionExpired: () async {},
        bindingCheck: () async => false,
        applyVerifiedBound: (b) => events.add('verified:$b'),
        syncFromJwxt: () async => events.add('sync'),
        handleLogout: () async => events.add('logout'),
      );

      checkGate.complete(true);
      await Future.wait([first, second]);

      expect(events, ['imm:true', 'imm:false', 'logout']);
    });
  });
}
