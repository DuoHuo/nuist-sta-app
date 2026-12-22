import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_directories.dart';
import 'logging/app_log.dart';
import 'logging/diagnostic_error.dart';

/// 用户的培养层次 / 教务模式。
///
/// 决定教务类小程序走本科生还是研究生数据通道，以及首页与学习页的默认模块显示策略。
enum AcademicTrack {
  /// 本科生模式（默认）。
  undergraduate('本科生'),

  /// 研究生模式。
  graduate('研究生');

  const AcademicTrack(this.label);

  /// 设置项与提示中展示的中文名称。
  final String label;

  /// 本科生与研究生均适用。
  static const Set<AcademicTrack> all = {undergraduate, graduate};

  /// 仅本科生适用（切换至研究生时自动隐藏，切回本科生时按记录恢复）。
  static const Set<AcademicTrack> undergraduateOnly = {undergraduate};
}

/// 目标教务模式下的功能或接口尚未适配时抛出的统一异常。
///
/// 不属于网络或门户凭据错误，调用方不应按断网重试，也不应误判为登录失效。
class AcademicTrackNotImplementedException extends DiagnosticException {
  const AcademicTrackNotImplementedException(
    super.message, {
    required this.feature,
    this.track = AcademicTrack.graduate,
  }) : super(
         code: 'academic_track_not_implemented',
         stage: 'academic_track.dispatch',
       );

  /// 所属模块或功能标识（如 `timetable`、`score`、`free_classroom`）。
  final String feature;

  /// 尚未适配的教务模式。
  final AcademicTrack track;

  @override
  Map<String, Object?> get context => {
    'feature': feature,
    'academic_track': track.name,
  };
}

/// App 级培养层次 / 教务模式设置：本科生 / 研究生。
///
/// 全局单例，选择持久化在应用支持目录的 `settings/academic_track`，
/// 内容为 [AcademicTrack.name]。数据不敏感，不占安全存储，读写异常时静默降级为本科生。
class AppAcademicTrack extends ValueNotifier<AcademicTrack> {
  AppAcademicTrack({
    Future<File?> Function()? fileProvider,
    AcademicTrack initialTrack = AcademicTrack.undergraduate,
  }) : _fileProvider = fileProvider ?? _defaultFile,
       super(initialTrack);

  static final instance = AppAcademicTrack();
  static final _log = AppLog.logger('core.academic_track');

  static const _fileName = 'academic_track';

  final Future<File?> Function() _fileProvider;
  Future<void>? _loading;
  Future<void> _writeChain = Future<void>.value();

  /// 当前是否处于研究生模式。
  bool get isGraduate => value == AcademicTrack.graduate;

  static Future<File?> _defaultFile() async {
    try {
      final base = await AppDirectories.applicationSupport();
      return File(
        '${base.path}${Platform.pathSeparator}settings${Platform.pathSeparator}$_fileName',
      );
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  static Future<void> _write(File file, String content) async {
    try {
      await file.writeAsString(content);
    } on PathNotFoundException {
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    }
  }

  /// 冷启动读一次本地选择；读不到或文件损坏时保持本科生模式。重复调用共用同一次读取。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _fileProvider();
    if (file == null) return;
    try {
      final name = (await file.readAsString()).trim();
      value = AcademicTrack.values.firstWhere(
        (t) => t.name == name,
        orElse: () => AcademicTrack.undergraduate,
      );
    } on PathNotFoundException {
      // 尚未落盘过配置，保持默认。
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 切换并串行落盘。界面先变，写盘失败不回滚。
  Future<void> set(AcademicTrack track) {
    if (track == value) return _writeChain;
    value = track;
    final payload = track.name;
    _writeChain = _writeChain.then((_) async {
      final file = await _fileProvider();
      if (file == null) return;
      try {
        await _write(file, payload);
      } catch (error, stackTrace) {
        _log.warning('save_failed', error: error, stackTrace: stackTrace);
      }
    });
    return _writeChain;
  }

  /// 仅测试用：重置内存状态与加载门控。
  @visibleForTesting
  void resetForTest({AcademicTrack track = AcademicTrack.undergraduate}) {
    _loading = null;
    _writeChain = Future<void>.value();
    value = track;
  }
}
