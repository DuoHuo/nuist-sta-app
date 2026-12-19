import 'dart:async';
import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../logging/app_log.dart';
import '../network/vpn_log.dart';

/// [SecureCookieStorage] 的底层键值安全存储抽象，便于纯单元测试注入假实现。
abstract interface class SecureCookieBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _FlutterSecureCookieBackend implements SecureCookieBackend {
  const _FlutterSecureCookieBackend();

  static const _storage = FlutterSecureStorage();
  static const _timeout = Duration(seconds: 5);

  @override
  Future<String?> read(String key) => _storage.read(key: key).timeout(_timeout);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value).timeout(_timeout);

  @override
  Future<void> delete(String key) =>
      _storage.delete(key: key).timeout(_timeout);
}

/// 支持进程内内存热缓存、带代次令牌的合并落盘与同步清理屏障的存储协议。
abstract interface class BufferedCookieStorage implements Storage {
  /// 同步递增清理代次并取消所有尚未落盘的防抖写入，防止旧快照在登出/重绑后回写。
  void discardPendingWrites();

  /// 立即冲刷当前全部待落盘快照并等待底层串行 I/O 队列排空。
  Future<void> flushPending();
}

/// 把 cookie_jar 的持久化接到 [FlutterSecureStorage]，并叠加进程内内存热缓存与安全保序 Write-Behind。
///
/// 设计要点：
/// 1. **内存权威与冷启动并发预热**：[init] 阶段并发预读 `.domains`、`.index` 及索引中记录的
///    host 键（严格限定 `portal_cookie_` 前缀，绝不触碰 `nuist_portal_passkey` 私钥）；
///    热身后所有 [read] 均为 O(1) 内存返回，零 MethodChannel、零 Keystore 加解密。
/// 2. **带代次令牌的合并写盘（Write-Behind）**：[write] 立即更新内存并合入脏表，在短窗口内
///    合并为单次批量异步落盘；每条底层写入前同时校验全局清理代次（`_writeEpoch`）、单键删除代次
///    （`_keyEpochs`）与当前内存值，彻底杜绝旧快照覆盖已清理或已更新的会话。
/// 3. **同步清理与关键落盘屏障**：[delete] / [deleteAll] / [discardPendingWrites] 同步更新内存
///    并作废未落盘快照，底层删除严格排入串行 `_ioQueue` 执行；关键登录完成点通过 [flushPending]
///    立即落盘，防止进程被强杀后丢失新凭据。
class SecureCookieStorage implements BufferedCookieStorage {
  SecureCookieStorage({
    SecureCookieBackend? backend,
    this.writeDebounce = defaultWriteDebounce,
  }) : _backend = backend ?? const _FlutterSecureCookieBackend();

  static final _log = AppLog.logger('core.auth.secure_cookie_storage');

  /// 与 [PasskeyStore] 共用一套安全存储，靠前缀区分命名空间。
  static const _prefix = 'portal_cookie_';
  static const _indexKey = '.index';
  static const _domainsKey = '.domains';

  /// 普通业务 `Set-Cookie` 续期的合并落盘窗口。
  static const defaultWriteDebounce = Duration(milliseconds: 500);

  final SecureCookieBackend _backend;

  /// 普通写盘防抖合并窗口时长。
  final Duration writeDebounce;

  /// 进程内内存热缓存；key 存在且值为 null 表示已确认底层无该键。
  final Map<String, String?> _cache = {};

  /// 已观测到存在或写入过的全部键（不含前缀），供全量清理兜底删除。
  final Set<String> _knownKeys = {};

  /// 同键并发读单飞表。
  final Map<String, Future<String?>> _inflightReads = {};

  /// 已被本进程内存写入或删除过的键，防止滞后的冷启动读盘覆盖最新内存态。
  final Set<String> _mutatedKeys = {};

  /// 尚未提交到底层串行 I/O 队列的脏写入表。
  final Map<String, String> _dirtyWrites = {};

  /// 单键删除代次，防止针对某 host 的旧快照覆盖单域清理结果。
  final Map<String, int> _keyEpochs = {};

  /// 全局清理代次；解绑/全清时递增，立即可作废所有未执行或执行中的旧快照。
  int _writeEpoch = 0;

  Timer? _flushTimer;
  Future<void>? _prewarmFuture;
  Future<void> _ioQueue = Future<void>.value();

  /// 仅供测试断言是否存在尚未冲刷的脏写或定时器。
  @visibleForTesting
  bool get hasPendingFlush => _flushTimer != null || _dirtyWrites.isNotEmpty;

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) =>
      _prewarmFuture ??= _prewarm();

  static List<String> _parseIndexHosts(String? rawIndex) {
    if (rawIndex == null || rawIndex.isEmpty) return const [];
    try {
      final decoded = jsonDecode(rawIndex);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is String) item,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _prewarm() async {
    final startEpoch = _writeEpoch;
    final initial = await Future.wait([read(_domainsKey), read(_indexKey)]);
    if (startEpoch != _writeEpoch) return;
    final hosts = _parseIndexHosts(initial[1]);
    if (hosts.isEmpty || startEpoch != _writeEpoch) return;
    await Future.wait([for (final host in hosts.toSet()) read(host)]);
  }

  @override
  Future<String?> read(String key) {
    if (_cache.containsKey(key)) return Future<String?>.value(_cache[key]);
    return _inflightReads[key] ??= _readFromBackend(key).whenComplete(() {
      _inflightReads.remove(key);
    });
  }

  Future<String?> _readFromBackend(String key) => _log.inSpan(() async {
    final startEpoch = _writeEpoch;
    final startKeyEpoch = _keyEpochs[key] ?? 0;
    try {
      final value = await _backend.read('$_prefix$key');
      // 即使读取途中发生解绑/清理，仍记录观测到的持久化键，确保随后的 deleteAll 不漏删旧 host。
      if (value != null) {
        _knownKeys.add(key);
        if (key == _indexKey) {
          _knownKeys.addAll(_parseIndexHosts(value));
        }
      }
      if (startEpoch != _writeEpoch ||
          startKeyEpoch != (_keyEpochs[key] ?? 0) ||
          _mutatedKeys.contains(key)) {
        return _cache[key];
      }
      _cache[key] = value;
      return value;
    } catch (error, stackTrace) {
      _log.warning(
        'read_failed',
        fields: {'stage': 'session.cookie.read', 'outcome': 'cache_fallback'},
        error: error,
        stackTrace: stackTrace,
        errorKind: vpnErrorKind(error),
      );
      return _cache[key];
    }
  });

  // 写失败只影响「下次启动免登录」，当前会话仍在内存里可用，所以静默降级，
  // 不把异常抛给正在跑登录流程的调用方。widget 测试环境没有平台通道，走的
  // 也是这条路。
  @override
  Future<void> write(String key, String value) {
    _mutatedKeys.add(key);
    _cache[key] = value;
    _knownKeys.add(key);
    _dirtyWrites[key] = value;
    if (writeDebounce <= Duration.zero) {
      return _enqueueFlush();
    }
    _scheduleFlush();
    return Future<void>.value();
  }

  void _scheduleFlush() {
    if (_flushTimer != null) return;
    final scheduledEpoch = _writeEpoch;
    _flushTimer = Timer(writeDebounce, () {
      _flushTimer = null;
      if (scheduledEpoch != _writeEpoch) return;
      unawaited(_enqueueFlush(expectedEpoch: scheduledEpoch));
    });
  }

  Future<void> _enqueueFlush({int? expectedEpoch}) {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (expectedEpoch != null && expectedEpoch != _writeEpoch) {
      return _ioQueue;
    }
    if (_dirtyWrites.isEmpty) return _ioQueue;
    final snapshot = Map<String, String>.of(_dirtyWrites);
    final capturedKeyEpochs = <String, int>{
      for (final key in snapshot.keys) key: _keyEpochs[key] ?? 0,
    };
    final capturedEpoch = _writeEpoch;
    _dirtyWrites.clear();
    return _enqueueIo(() async {
      for (final entry in snapshot.entries) {
        // 每条写入前做三重令牌校验：
        // 1. 全局清理代次变化 -> 账号已解绑/清空，立即放弃整批旧快照；
        // 2. 单键删除代次变化 -> 该域已清理，跳过旧快照；
        // 3. 内存已有更新值 -> 跳过旧值，由后续快照落盘最新状态。
        if (capturedEpoch != _writeEpoch) return;
        if ((_keyEpochs[entry.key] ?? 0) != capturedKeyEpochs[entry.key]) {
          continue;
        }
        if (_cache[entry.key] != entry.value) continue;
        await _writeSingle(entry.key, entry.value);
      }
    });
  }

  Future<void> _writeSingle(String key, String value) => _log.inSpan(() async {
    try {
      await _backend.write('$_prefix$key', value);
    } catch (error, stackTrace) {
      _log.warning(
        'write_failed_using_memory',
        fields: {'stage': 'session.cookie.write', 'outcome': 'memory_fallback'},
        error: error,
        stackTrace: stackTrace,
        errorKind: vpnErrorKind(error),
      );
    }
  });

  @override
  void discardPendingWrites() {
    _writeEpoch++;
    _flushTimer?.cancel();
    _flushTimer = null;
    _dirtyWrites.clear();
  }

  @override
  Future<void> flushPending() => _enqueueFlush();

  @override
  Future<void> delete(String key) {
    _mutatedKeys.add(key);
    final deleteKeyEpoch = (_keyEpochs[key] ?? 0) + 1;
    _keyEpochs[key] = deleteKeyEpoch;
    _cache[key] = null;
    _dirtyWrites.remove(key);
    return _enqueueIo(() async {
      final deleted = await _deleteSingle(key);
      if (deleted &&
          (_keyEpochs[key] ?? 0) == deleteKeyEpoch &&
          _cache[key] == null) {
        _knownKeys.remove(key);
      }
    });
  }

  Future<bool> _deleteSingle(String key) => _log.inSpan(() async {
    try {
      await _backend.delete('$_prefix$key');
      return true;
    } catch (error, stackTrace) {
      _log.warning(
        'delete_failed',
        fields: {'stage': 'session.cookie.delete', 'outcome': 'failure'},
        error: error,
        stackTrace: stackTrace,
        errorKind: vpnErrorKind(error),
      );
      return false;
    }
  });

  @override
  Future<void> deleteAll(List<String> keys) {
    _writeEpoch++;
    _flushTimer?.cancel();
    _flushTimer = null;
    _dirtyWrites.clear();
    final targets = <String>{
      ...keys,
      ..._knownKeys,
      for (final entry in _cache.entries)
        if (entry.value != null) entry.key,
    };
    final targetKeyEpochs = <String, int>{};
    for (final key in targets) {
      _mutatedKeys.add(key);
      final nextEpoch = (_keyEpochs[key] ?? 0) + 1;
      _keyEpochs[key] = nextEpoch;
      targetKeyEpochs[key] = nextEpoch;
      _cache[key] = null;
    }
    for (final key in _cache.keys.toList()) {
      _cache[key] = null;
    }
    return _enqueueIo(() async {
      // 严禁调用 FlutterSecureStorage.deleteAll()，避免误删同库存储的 Passkey。
      for (final key in targets) {
        final deleted = await _deleteSingle(key);
        if (deleted &&
            (_keyEpochs[key] ?? 0) == targetKeyEpochs[key] &&
            _cache[key] == null) {
          _knownKeys.remove(key);
        }
      }
    });
  }

  Future<void> _enqueueIo(Future<void> Function() action) {
    final result = _ioQueue.then((_) => action());
    _ioQueue = result.then((_) {}, onError: (_) {});
    return result;
  }
}
