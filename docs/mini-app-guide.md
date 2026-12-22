# 新增一个小程序

小程序有两条接入路线：原生 Flutter（体验统一、可做离线缓存）和 H5（任意 Web 技术栈，用通用 WebView 承载）。

动手前建议先阅读 [架构说明](architecture.md#appmanifest-与注册表)，首页宫格、首页卡片、学习页卡片和全屏详情页都由 `AppManifest` 声明，在注册表加一行就能接进去。

## 方式一：最小原生小程序

最小形态只需要两个文件，加上注册表一行登记。

1. 新建页面 `lib/mini_apps/<name>/<name>_page.dart`：

```dart
import 'package:flutter/material.dart';

class MyPage extends StatelessWidget {
  const MyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我的小程序')),
      body: const Center(child: Text('建设中')),
    );
  }
}
```

2. 新建 manifest `lib/mini_apps/<name>/<name>_manifest.dart`：

```dart
import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'my_page.dart';

/// 我的小程序的注册信息。
const myManifest = AppManifest(
  id: 'my-app',                    // 全注册表唯一，对应 /apps/my-app
  label: '我的小程序',              // 宫格文字，不要与已有小程序重名
  color: Color(0xFF0082EF),        // 图标底色
  glyph: '我',                      // 底色上的单字；也可用 iconWidget 或 icon
  entry: _myEntry,
);

// 用私有顶层函数包一层，保证 AppManifest 可以是 const。
Widget _myEntry(BuildContext context) => const MyPage();
```

图标优先级从高到低为 `iconWidget`、`glyph`、`icon`。如果需要监听门户绑定或解绑事件，可以传入 `onPortalBindingChanged`。

3. 在 `lib/mini_apps/registry.dart` 登记：

```dart
final appRegistry = AppRegistry([
  // ...现有小程序
  myManifest,
]);
```

首页宫格就会多出一个图标。

## 方式二：带网络请求和缓存的完整结构

可以参考 `lib/mini_apps/electricity/` 或 `lib/mini_apps/free_classroom/`，按职责拆文件：

| 顺序 | 文件 | 职责 |
|---|---|---|
| 1 | `<name>_models.dart` | 纯数据类和 `fromJson` / `toJson`，不依赖 Flutter |
| 2 | `<name>_api.dart` | `class XxxApi`，全 `static`，发请求、解析响应、抛 `PortalException` |
| 3 | `<name>_store.dart` | `class XxxStore`，全 `static`，本地 JSON 缓存 |
| 4 | `<name>_controller.dart` | `ChangeNotifier` 单例 + 幂等 `ensureStarted()`，串起 Store 和 Api |
| 5 | `<name>_page.dart` | 详情页，用 `ListenableBuilder` 订阅 Controller |
| 6 | `<name>_manifest.dart` | `AppManifest` 常量 |
| 7 | `registry.dart` | 登记一行 |

Controller 的常见写法：

```dart
class MyController extends ChangeNotifier {
  MyController._();
  static final MyController instance = MyController._();

  bool _started = false;
  Future<void>? _starting;

  /// 幂等启动，重复调用合流到同一次流程。
  Future<void> ensureStarted() {
    if (_started) return _starting ?? Future.value();
    _started = true;
    return _starting = _start();
  }
}
```

Store 的所有读写都要 `try/catch` 退化成没有存储，否则在没有平台通道的 widget 测试环境中会失败。

## 方式三：H5 小程序

通用承载页是 `lib/mini_apps/web/mini_web_view_page.dart`，可参考已上线的 `lib/mini_apps/chaoxing_work/`（学习通作业）。遇到问题欢迎提 Issue。

在 `AppManifest` 里把 `entry` 换成 `url` 即可：

```dart
const demoWebManifest = AppManifest(
  id: 'demo-web',
  label: '网页示例',
  color: Color(0xFF8B5CF6),
  glyph: '网',
  url: 'https://example.com',
  // desktopUrl: 'https://example.com/desktop', // 桌面端（Windows）需要打开不同原生页面时填写
  // requiresPortal: true, // 需要门户登录态时打开
  // useCampusVpn: true, // 网页只能在校园网内访问时打开
);
```

目前只支持 `url`、`desktopUrl`（可选，桌面端打开对应网页版本，未填时回落到 `url`）、`label`、`requiresPortal`、`useCampusVpn`（设为 `true` 时网页经内置校园 VPN 访问网络，含第三方资源；VPN 不可用时显示错误页和「重试」，见 [架构说明 § WebView 与校园 VPN](architecture.md#webview-与校园-vpn)）、`showAppBar`（设为 `false` 时不显示顶栏）和 `backNavigatesWebHistory`（默认系统返回先回退网页历史、再退出小程序；设为 `false` 时返回直接退出小程序），没有自定义 UA、JS 注入白名单或 Native Bridge。

> **红线：所有 WebView 必须按原样提供**。禁止向任何第三方或校内网页注入 CSS 或脚本以改写页面样式、排版或 DOM；桌面端需要展示不同页面形态时，只允许通过官方公开的 `desktopUrl`（如学习通桌面作业列表）切换目标地址。

## 方式四：学习页卡片

在 manifest 中填好 `studyCard` 并在 `registry.dart` 登记即可，不需要改学习页或路由表：

- 有详情页时（如 `lib/mini_apps/score/score_manifest.dart`）用普通 `AppManifest`，不想出现在首页宫格就设 `showInHomeGrid: false`。卡片内用 `AppNavigation.push(context, '/apps/scores')` 进详情。
- 只有卡片、没有详情页时（如 `student_info`、`academic`）用 `AppManifest.cardOnly(...)`，不用补占位页。

`order` 越小越靠前，同值按 `id` 排序；`group`（`StudyCardGroup.header` / `academicSummary` / `standard`）用于声明语义分组，供桌面壳按分组组合卡片而无需硬编码模块 ID。卡片按页面可见性启动 Controller，隐藏时只预加载缓存。

### 为 Windows 提供独立页面和卡片

每个模块只在 `registry.dart` 登记一次。移动端原生页面使用 `entry`，桌面页面使用 `AppManifest.windowsBuilder`。首页和学习页分别在其贡献对象中声明自己的 `windowsBuilder`，参数与对应的 `builder` 一致。原生模块缺省时保留兼容回退，仓库内置模块要提供独立视图。网页型模块由路由选择平台容器，沿用原有的登录、校园网络策略和官方网页。

以成绩模块为例，两端通过同一个 `ScoreController` 获取数据。以下是注册项的关键字段。

```dart
entry: (_) => const ScorePage(),
windowsBuilder: (_) => const WindowsScorePage(),
studyCard: StudyCardContribution(
  order: 30,
  group: StudyCardGroup.academicSummary,
  builder: (_) => const ScoreCard(),
  windowsBuilder: (_) => const WindowsScoreCard(),
  onRefresh: _studyRefresh,
),
```

页面库 `score_page.dart` 保存共用的输入和事件。移动端和桌面端的视图分别在 `mobile/score_page.dart`、`windows/score_page.dart` 中绘制。使用 `part of` 的视图从所属库导入类型。独立卡片直接导入本模块的 Controller，避免一个平台的卡片包裹另一个平台的卡片。

- 首页卡片可设置 `windowsPosition`。默认 `normal` 放在校园服务之后，`agenda` 放在之前，`sidebar` 用于双栏概览右侧。仅默认可见、整行并已提供 Windows 构建器的卡片会移入右侧。
- 服务入口可在 `AppManifest` 设置 `windowsTile`，例如 `(order: 20, icon: Icons.menu_book_outlined, color: Color(0xFF11BCB2))`。未配置的入口沿用通用图标。
- 继续使用同一 Controller 和刷新回调。检查未绑定、空数据、加载失败、重试及窗口缩放。移动端半宽卡片仍须适应正方形约束。
- Windows 在可伸展的高度约束下调用整行构建器。用 `LayoutBuilder` 读取实际宽度，避免在纵向无界的 `Column` 里放置 `Expanded`。仅提供正方形视图的兼容卡片仍会获得有限高度。支持更窄布局的模块可在 `HomeCardContribution` 声明 `windowsQuarter: true`，参见电费与考试安排。
- 点击顶栏的「整理卡片」或页尾的「整理首页」。拖动标题跨栏排序，拖动右下角改变尺寸，双击手柄恢复这张卡片的默认大小。百分比菜单可以指定宽度或移到另一栏。调整时检查窗口缩放后内容仍可读、放宽后首选宽度恢复、取消编辑不写入配置。

### 接入刷新

- 首页卡片注册 `AppManifest.onHomeRefresh`，学习页卡片注册 `StudyCardContribution.onRefresh`。回调要等实际刷新结束，卡片和 Controller 都不要在回调里弹提示。壳并发执行各回调，整批结束后由发起页按[刷新与结果提示](architecture.md#刷新与结果提示)统一反馈。单项失败时会用 manifest 的 `label`，例如「第二课堂 PU 更新失败」。
- 如果 Controller 已在内部处理异常，用 `SilentRefresh.failCurrent()` 报告失败。任务失效或无需刷新时用 `skipCurrent()`，数据可用但缓存写入等步骤失败时用 `degradeCurrent()`。复用进行中的请求时，用 `SilentRefresh.track` 记录原任务的结果，用 `SilentRefresh.join` 把结果传给等待者。
- 一个回调刷新多个来源时，用 `SilentRefresh.reportParts` 上报各来源的名称和状态，参考 `timetable_exams_manifest.dart`。各来源名称在同一批次内应当唯一。
- 单独点击卡片刷新或在详情页手动刷新时，可在操作入口用 `refreshWithFeedback` 展示成功提示，失败沿用页面已有的处理。自动刷新直接调用 Controller，保持静默。

## 网络出口

- 在核心网络层登记模块与接口。校园公开接口用 `vpnDio`，门户请求用 `PortalSession`，自有服务用 `createOwnedApiDio`。其他已批准的直连业务使用专用工厂。小程序内禁止新建裸 Dio 或 HttpClient。
- 在独立调试服务实现合成响应。真实与模拟走同一业务解析、缓存和刷新流程。验证全局选择、模块覆盖、共用缓存与错误场景。

## 使用统一门户登录态

小程序用 `await PortalIdentity.isBound()` 判断绑定，用 `await PortalIdentity.studentId()` 获取学号，不直接读取 `PasskeyStore`。

需要登录的校内接口直接走 `PortalSession`，不要自己写登录流程（细节见 [统一门户登录](portal-auth.md)）：

```dart
final response = await PortalSession.instance.request(
  PortalServices.jwxt,
  (http) => http.get(Uri.parse('https://${CampusHosts.jwxt}/...')),
);
```

- 校内主机名从 `CampusHosts` 派生，不要硬编码域名。
- `request()` 的回调在会话失效重登后可能执行两次，不要在里面放有副作用的逻辑。
- H5 小程序打开 `requiresPortal: true` 后，承载页会先把会话 Cookie 灌进 WebView 再加载页面。
- 业务层按 `PortalNetworkError`、`PortalCredentialError`、`PortalLoginError` 区分错误，避免将网络故障误报为凭据失效。

## 提交前自查

- [ ] `id` 在注册表里唯一（含 `cardOnly` 模块），`label` 不与已有小程序重名
- [ ] 普通 manifest 的 `entry` 和 `url` 恰好提供一个；纯卡片模块用 `AppManifest.cardOnly`
- [ ] `lib/mini_apps/<name>/` 没有 import `lib/shell/` 或兄弟小程序
- [ ] 页面内跳转用 `AppNavigation.push(context, '/apps/<id>')`
- [ ] Store 读写都有 `try/catch` 兜底
- [ ] 取色使用 `AppPalette.of(context)`，适配深浅色模式
- [ ] 所有 WebView 页面按原样提供，未注入 CSS 或脚本改写网页样式与 DOM
- [ ] 解析和业务逻辑已补单元测试
