import 'package:flutter/foundation.dart';

import '../config/api_endpoints.dart';

/// 固定 HTTPS 源。服务端不能下发替代地址，App 也不接收外部地址。
const debugServerOrigin = 'https://app-dev.duohuo.org.cn';

/// 与调试服务约定的唯一合成学号。
const debugStudentId = '202512340001';

/// 只接受标准 HTTPS 原点，不接受本机、IP、端口、路径、用户信息或查询。
bool isDebugOrigin(String value) {
  if (!value.startsWith('https://') || value == Uri.parse(kApiBase).origin) {
    return false;
  }
  final host = value.substring('https://'.length);
  if (host.length > 253 ||
      host.endsWith('.localhost') ||
      host.endsWith('.local')) {
    return false;
  }
  final labels = host.split('.');
  return labels.length > 1 &&
      RegExp(r'^[a-z]{2,63}$').hasMatch(labels.last) &&
      labels.every(
        (part) =>
            RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(part),
      );
}

/// 仅 Debug 包可选调试服务器。
enum DebugMode { real, server }

/// 模块覆盖优先于全局场景。
enum DebugScenario { normal, empty, expired, offline, failure }

/// 名称同时是调试服务协议的模块标识。考试安排与课表共用同一份数据。
enum DebugModule {
  timetable('课表与考试'),
  score('成绩查询'),
  studentInfo('学籍信息'),
  academic('学业进度'),
  innovationCredit('双创学分'),
  laborScore('劳动积分'),
  electricity('宿舍电费'),
  freeClassroom('空教室'),
  library('图书馆'),
  pu('PU 口袋校园'),
  bulletin('信息公告'),
  weather('校园天气'),
  announcement('首页公告'),
  contributors('贡献者'),
  timetableShare('课表口令导入与分享'),
  updates('应用更新'),
  owned('自有服务');

  const DebugModule(this.label);
  final String label;

  /// 自有服务是场景分组。所有实际业务可分别选择来源。
  static final routable = values
      .where((item) => item != owned)
      .toList(growable: false);
  static const portal = {
    studentInfo,
    academic,
    score,
    innovationCredit,
    laborScore,
    electricity,
    freeClassroom,
    library,
    timetable,
  };
}

/// 每次引擎启动只应用一份设置，避免在途请求写进另一个环境。
@immutable
class DebugSettings {
  const DebugSettings({
    this.mode = DebugMode.real,
    this.sources = const {},
    this.bound = true,
    this.scenario = DebugScenario.normal,
    this.overrides = const {},
    this.frozenAt,
    this.delayMs = 0,
  });

  final DebugMode mode;

  /// 本机来源覆盖，仅在下次启动生效，绝不上传到共享控制台。
  final Map<DebugModule, DebugMode> sources;

  /// 选择跟随默认时才移除覆盖。显式选择与当前默认相同的来源也应保留。
  DebugSettings withSource(DebugModule module, DebugMode? source) {
    if (module == DebugModule.owned) throw ArgumentError.value(module);
    final next = {...sources};
    if (source == null) {
      next.remove(module);
    } else {
      next[module] = source;
    }
    return copyWith(sources: Map.unmodifiable(next));
  }

  /// 替换云端部分时，保留本机全局选择和所有模块来源。
  DebugSettings withRemote(DebugSettings remote) =>
      remote.copyWith(mode: mode, sources: sources);

  bool usesServer(DebugModule module) =>
      (sources[module] ?? mode) == DebugMode.server;
  bool get anyServer => sources.isEmpty
      ? mode == DebugMode.server
      : DebugModule.routable.any(usesServer);
  bool get mixed =>
      sources.isNotEmpty &&
      anyServer &&
      DebugModule.routable.any((module) => !usesServer(module));

  Map<String, Object> toDevice() => {
    'mode': mode.name,
    'sources': {
      for (final entry in sources.entries) entry.key.name: entry.value.name,
    },
  };

  factory DebugSettings.fromDevice(Object? input) {
    if (input case {'mode': final String mode, 'sources': final Map sources}
        when input.length == 2) {
      return DebugSettings(
        mode: _enum(DebugMode.values, mode),
        sources: Map.unmodifiable({
          for (final entry in sources.entries)
            _enum(DebugModule.routable, entry.key): _enum(
              DebugMode.values,
              entry.value,
            ),
        }),
      );
    }
    throw const FormatException('无法识别本机调试环境');
  }
  final bool bound;
  final DebugScenario scenario;
  final Map<DebugModule, DebugScenario> overrides;

  /// 原样保留服务端快照字段，客户端不使用它计算业务时间。
  final DateTime? frozenAt;
  final int delayMs;

  DebugSettings copyWith({
    DebugMode? mode,
    Map<DebugModule, DebugMode>? sources,
    bool? bound,
    DebugScenario? scenario,
    Map<DebugModule, DebugScenario>? overrides,
    int? delayMs,
  }) => DebugSettings(
    mode: mode ?? this.mode,
    sources: sources ?? this.sources,
    bound: bound ?? this.bound,
    scenario: scenario ?? this.scenario,
    overrides: overrides ?? this.overrides,
    frozenAt: frozenAt,
    delayMs: delayMs ?? this.delayMs,
  );

  /// 协议中的日期是上海本地日历时间，固定到秒，拒绝自动进位和时区转换。
  static DateTime parseTime(String input) {
    final parsed = DateTime.tryParse(input);
    if (parsed == null ||
        parsed.isUtc ||
        parsed.year < 2000 ||
        parsed.year > 2099 ||
        formatTime(parsed) != input) {
      throw const FormatException('请输入有效的日期时间，年份范围为 2000 至 2099');
    }
    return parsed;
  }

  static String formatTime(DateTime value) =>
      value.toIso8601String().substring(0, 19);

  /// 真实与调试环境由本机选择，禁止随服务端状态读写。
  Map<String, Object?> toState() => {
    'bound': bound,
    'scenario': scenario.name,
    'overrides': {
      for (final entry in overrides.entries) entry.key.name: entry.value.name,
    },
    'delayMs': delayMs,
    'frozenAt': frozenAt == null ? null : formatTime(frozenAt!),
  };

  static T _enum<T extends Enum>(List<T> values, Object? raw) =>
      values.where((value) => value.name == raw).firstOrNull ??
      (throw const FormatException('未知的调试配置项'));

  /// 严格校验整份快照。未知模块、模式和损坏的字段不能静默变成正常场景。
  DebugSettings withState(Object? raw) {
    if (raw
        case {
          'bound': final bool bound,
          'scenario': final String scenario,
          'overrides': final Map overrides,
          'delayMs': final int delay,
          'frozenAt': final Object? time,
        }
        when raw.length == 5 &&
            delay >= 0 &&
            delay <= 30000 &&
            (time == null || time is String)) {
      return DebugSettings(
        mode: mode,
        sources: sources,
        bound: bound,
        scenario: _enum(DebugScenario.values, scenario),
        overrides: Map.unmodifiable({
          for (final entry in overrides.entries)
            _enum(DebugModule.values, entry.key): _enum(
              DebugScenario.values,
              entry.value,
            ),
        }),
        frozenAt: time == null ? null : parseTime(time as String),
        delayMs: delay,
      );
    }
    throw const FormatException('调试服务状态格式无效');
  }
}
