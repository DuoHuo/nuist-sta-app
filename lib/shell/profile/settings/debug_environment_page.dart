import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_snack_bar.dart';
import '../../../core/colors.dart';
import '../../../core/debug/debug_environment.dart';
import '../../../core/debug/debug_server_client.dart';
import '../../../core/debug/debug_tools.dart';
import '../../../core/radii.dart';
import '../../../mini_apps/timetable/timetable_notify_bridge.dart';

const _modes = {DebugMode.real: '真实环境', DebugMode.server: '调试服务器'};
const _scenarios = {
  DebugScenario.normal: '正常',
  DebugScenario.empty: '空数据',
  DebugScenario.expired: '会话过期',
  DebugScenario.offline: '断网',
  DebugScenario.failure: '服务错误',
};

/// 仅通过 Debug 路由打开。编辑中的数据不会改变当前引擎的服务或缓存。
class DebugEnvironmentPage extends StatefulWidget {
  const DebugEnvironmentPage({super.key});

  @override
  State<DebugEnvironmentPage> createState() => _DebugEnvironmentPageState();
}

class _DebugEnvironmentPageState extends State<DebugEnvironmentPage> {
  DebugSettings _draft = DebugEnvironment.settings;
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _server = DebugEnvironment.configured ? DebugEnvironment.server : null;
  late final _delay = TextEditingController(text: _draft.delayMs.toString());
  var _notification = DebugNotification.classReminder;
  final _title = TextEditingController();
  final _body = TextEditingController();
  DebugSnapshot? _snapshot = DebugEnvironment.snapshot;
  bool _busy = false;

  bool get _remote => _draft.anyServer;
  bool get _connected => _snapshot != null;
  bool get _admin => _server?.loggedIn.value == true;
  bool get _dirty {
    final previous = _snapshot?.settings;
    return previous != null &&
        _remote &&
        (previous.bound != _draft.bound ||
            previous.scenario != _draft.scenario ||
            !mapEquals(previous.overrides, _draft.overrides) ||
            previous.delayMs != int.tryParse(_delay.text));
  }

  @override
  void initState() {
    super.initState();
    _server?.loggedIn.addListener(_onAdminChange);
  }

  void _onAdminChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _server?.loggedIn.removeListener(_onAdminChange);
    for (final field in [_user, _password, _delay, _title, _body]) {
      field.dispose();
    }
    super.dispose();
  }

  void _message(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        AppSnackBar(
          content: Text(message),
          tone: error ? AppSnackBarTone.error : AppSnackBarTone.success,
        ),
      );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _message(switch (error) {
        FormatException() => error.message,
        StateError() => error.message,
        DioException() => '无法连接云端调试服务，请检查网络和服务状态',
        FileSystemException() => '无法保存调试配置，请检查应用存储',
        PlatformException() => error.message ?? 'Android 未能完成操作',
        MissingPluginException() => '当前设备未提供调试通道',
        _ => '操作未完成，请检查调试设置',
      }, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  int _number(TextEditingController input, int min, int max, String label) {
    final value = int.tryParse(input.text);
    if (value == null || value < min || value > max) {
      throw FormatException('$label 应在 $min 至 $max 之间');
    }
    return value;
  }

  Future<void> _login() => _run(() async {
    final password = _password.text;
    _password.clear();
    await _server!.login(_user.text.trim(), password);
    if (!mounted) return;
    _user.clear();
    _message('已登录调试管理员，重启后需重新登录');
  });

  void _setRemote(DebugSettings next) {
    setState(() {
      _draft = _draft.withRemote(next);
      _delay.text = next.delayMs.toString();
    });
  }

  void _setSources(DebugSettings next) {
    final wasRemote = _remote;
    setState(() => _draft = next);
    if (!_remote) _password.clear();
    if (!wasRemote && _remote && _server != null && !_connected) _read();
  }

  Future<void> _read() => _run(() async {
    final snapshot = await _server!.read();
    if (!mounted) return;
    _snapshot = snapshot;
    _setRemote(snapshot.settings);
    _message('已读取云端设置，重启后应用到此设备');
  });

  Future<void> _save() async {
    if (!_dirty) return;
    final next = _draft.copyWith(delayMs: _number(_delay, 0, 30000, '延迟'));
    final snapshot = await _server!.write(next, _snapshot!.etag);
    if (!mounted) return;
    _snapshot = snapshot;
    _setRemote(snapshot.settings);
  }

  Future<void> _apply() => _run(() async {
    await _save();
    if (!mounted) return;
    await DebugEnvironment.saveForNextLaunch(_draft);
    if (Platform.isAndroid) {
      await DebugTools.restart();
    } else {
      _message('已保存，请重新启动 App');
    }
  });

  Future<void> _send() => _run(() async {
    final type = _notification;
    if (!await DebugTools.canNotify(type)) {
      throw StateError('请检查应用及「${type.label}」的通知权限');
    }
    if (type == DebugNotification.custom) {
      await DebugTools.custom(_title.text.trim(), _body.text.trim());
    } else {
      await DebugTools.trigger(type);
    }
    _message('已在本机发送「${type.label}」');
  });

  Future<void> _permission() => _run(() async {
    final bridge = TimetableNotifyBridge.instance;
    if (!await DebugTools.canNotify(_notification)) {
      await bridge.requestNotificationPermission();
    }
    if (await DebugTools.canNotify(_notification)) {
      _message('已开启测试通知');
    } else if (!await bridge.openNotificationSettings()) {
      throw StateError('请在系统设置中开启应用与所选渠道的通知权限');
    }
  });

  Widget _card(String heading, List<Widget> children) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).settingsGroup),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  heading,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 10),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: AppPalette.of(context).labelText),
    ),
  );

  Widget _choices<T>(
    Map<T, String> entries,
    T selected,
    ValueChanged<T> change,
  ) => Wrap(
    spacing: 8,
    runSpacing: 3,
    children: [
      for (final entry in entries.entries)
        ChoiceChip(
          label: Text(entry.value),
          selected: entry.key == selected,
          showCheckmark: false,
          onSelected: (_) => change(entry.key),
        ),
    ],
  );

  Widget _integer(
    TextEditingController field,
    String label, {
    ValueChanged<String>? onChanged,
  }) => TextField(
    controller: field,
    onChanged: onChanged,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(5),
    ],
    decoration: InputDecoration(labelText: label),
  );

  Widget _moduleChoice<T>(
    DebugModule module,
    Map<T, String> choices,
    T? selected,
    ValueChanged<T?> onChanged,
  ) => Row(
    children: [
      Expanded(child: Text(module.label)),
      const SizedBox(width: 8),
      Expanded(
        child: Semantics(
          label: module.label,
          child: DropdownButton<T>(
            isExpanded: true,
            borderRadius: BorderRadius.circular(
              AppRadii.of(context).settingsGroup,
            ),
            value: selected,
            items: [
              const DropdownMenuItem(child: Text('跟随默认')),
              for (final choice in choices.entries)
                DropdownMenuItem(value: choice.key, child: Text(choice.value)),
            ],
            onChanged: onChanged,
          ),
        ),
      ),
    ],
  );

  Widget _environment() => _card('数据来源', [
    _note('本机默认来源。单独指定的模块不随默认值切换，重启后生效。真实和模拟共用业务缓存，切换后可能先显示上次的数据。'),
    _choices(
      _modes,
      _draft.mode,
      (mode) => _setSources(_draft.copyWith(mode: mode)),
    ),
    ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('按模块选择来源'),
      subtitle: Text('已单独设置 ${_draft.sources.length} 个模块'),
      children: [
        for (final module in DebugModule.routable)
          _moduleChoice(
            module,
            _modes,
            _draft.sources[module],
            (source) => _setSources(_draft.withSource(module, source)),
          ),
        TextButton(
          onPressed: _draft.sources.isEmpty
              ? null
              : () => _setSources(_draft.copyWith(sources: const {})),
          child: const Text('全部跟随默认'),
        ),
      ],
    ),
    if (_draft.mixed)
      _note(
        '混合环境。以下模块将访问真实服务\n${DebugModule.routable.where((m) => !_draft.usesServer(m)).map((m) => m.label).join('、')}',
      ),
    if (DebugModule.portal.any(_draft.usesServer))
      _note('重启后将按模拟绑定状态覆盖或清除本地门户凭据。所有门户模块共用同一身份。'),
    if (_draft.usesServer(DebugModule.pu)) _note('重启后将用模拟账号覆盖本地 PU 登录态。'),
    if (!_remote)
      _note('重启后访问真实服务，原登录态不会自动恢复。')
    else if (_server == null)
      _note('此调试包未配置有效的固定 HTTPS 域名。可保存来源，模拟模块将无法加载。')
    else ...[
      SelectableText(_server.origin),
      _note('场景由云端统一管理。编辑业务数据请在浏览器打开上方地址。'),
      OutlinedButton.icon(
        onPressed: _read,
        icon: const Icon(Icons.sync),
        label: Text(
          _dirty
              ? '放弃编辑并重新读取'
              : _connected
              ? '重新读取服务器设置'
              : '读取服务器设置',
        ),
      ),
      if (_connected) ...[
        _note(
          '${_draft.bound ? '门户已绑定' : '门户未绑定'} · ${_scenarios[_draft.scenario]} · ${_draft.delayMs} 毫秒',
        ),
        if (!_admin)
          for (final item in _draft.overrides.entries)
            _note('${item.key.label} · ${_scenarios[item.value]}'),
      ],
    ],
  ]);

  Widget _account() => _card('调试管理员', [
    if (_admin) ...[
      _note('已登录。保存后会影响共用此服务的设备，重启后需重新登录。'),
      OutlinedButton(
        onPressed: () {
          _server!.logout();
          if (_snapshot != null) _setRemote(_snapshot!.settings);
        },
        child: const Text('退出调试账号'),
      ),
    ] else ...[
      _note('读取和应用设置无需登录。修改场景需要独立调试账号，请勿输入校园账号。'),
      TextField(
        controller: _user,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: null,
        decoration: const InputDecoration(labelText: '调试账号'),
      ),
      TextField(
        controller: _password,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: null,
        onSubmitted: (_) => _login(),
        decoration: const InputDecoration(labelText: '调试密码'),
      ),
      const SizedBox(height: 12),
      OutlinedButton(onPressed: _login, child: const Text('登录调试管理员')),
    ],
  ]);

  Widget _simulation() => _card('模拟场景', [
    SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text('模拟门户已绑定'),
      value: _draft.bound,
      onChanged: (value) =>
          setState(() => _draft = _draft.copyWith(bound: value)),
    ),
    _choices(
      _scenarios,
      _draft.scenario,
      (value) => setState(() => _draft = _draft.copyWith(scenario: value)),
    ),
    _integer(_delay, '延迟毫秒数（0 至 30000）', onChanged: (_) => setState(() {})),
    ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('按模块覆盖'),
      subtitle: Text('已单独设置 ${_draft.overrides.length} 个模块'),
      children: [
        for (final module in DebugModule.values)
          _moduleChoice(module, _scenarios, _draft.overrides[module], (value) {
            final overrides = {..._draft.overrides};
            if (value == null) {
              overrides.remove(module);
            } else {
              overrides[module] = value;
            }
            setState(() => _draft = _draft.copyWith(overrides: overrides));
          }),
        _note('天气、首页公告、贡献者、课表口令与应用更新默认继承自有服务的场景。'),
      ],
    ),
    TextButton(
      onPressed: () => _setRemote(DebugSettings(frozenAt: _draft.frozenAt)),
      child: const Text('恢复默认场景'),
    ),
    OutlinedButton(
      onPressed: _dirty
          ? () => _run(() async {
              await _save();
              _message('已保存至云端，重启后应用到此设备');
            })
          : null,
      child: const Text('仅保存到服务器'),
    ),
  ]);

  Widget _notifications() => _card('测试通知', [
    DropdownButton<DebugNotification>(
      isExpanded: true,
      borderRadius: BorderRadius.circular(AppRadii.of(context).settingsGroup),
      value: _notification,
      items: [
        for (final type in DebugNotification.values)
          DropdownMenuItem(value: type, child: Text(type.label)),
      ],
      onChanged: (type) {
        if (type != null) setState(() => _notification = type);
      },
    ),
    _note(switch (_notification) {
      DebugNotification.classReminder => '立即发送下一条已排定的上课提醒，不改变原提醒时间。',
      DebugNotification.tomorrow ||
      DebugNotification.tomorrowFree => '按当前课表发送匹配的明日提醒，包含已设置的天气提示，不影响今晚的提醒。',
      DebugNotification.updateProgress ||
      DebugNotification.updateReady => '仅预览更新通知，不会下载、取消任务或安装应用。',
      DebugNotification.custom => '仅在本机发送，点击打开课表。标题和正文不会上传。',
    }),
    if (_notification == DebugNotification.custom) ...[
      TextField(
        controller: _title,
        maxLength: 60,
        decoration: const InputDecoration(labelText: '标题'),
      ),
      TextField(
        controller: _body,
        maxLength: 240,
        minLines: 1,
        maxLines: 4,
        decoration: const InputDecoration(labelText: '正文'),
      ),
    ],
    Wrap(
      spacing: 8,
      children: [
        OutlinedButton(onPressed: _send, child: const Text('在本机发送')),
        TextButton(onPressed: _permission, child: const Text('检查通知权限')),
      ],
    ),
  ]);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('调试环境')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            _note(
              '当前环境 · ${DebugEnvironment.mixed
                  ? '混合环境'
                  : DebugEnvironment.enabled
                  ? '调试服务器'
                  : '真实环境'}',
            ),
            if (DebugEnvironment.startupError case final message?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(message, style: TextStyle(color: palette.danger)),
              ),
            _environment(),
            if (_remote && _connected) ...[
              _account(),
              if (_admin) _simulation(),
            ],
            if (defaultTargetPlatform == TargetPlatform.android)
              _notifications(),
          ],
        ),
      ),
      bottomNavigationBar: Material(
        color: palette.surface,
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: FilledButton(
            onPressed: _busy || (_dirty && !_admin) ? null : _apply,
            child: Text(
              _busy
                  ? '处理中…'
                  : _dirty
                  ? '保存到服务器并重启'
                  : _draft.mixed
                  ? '应用混合环境并重启'
                  : _remote
                  ? '使用调试服务器并重启'
                  : '使用真实环境并重启',
            ),
          ),
        ),
      ),
    );
  }
}
