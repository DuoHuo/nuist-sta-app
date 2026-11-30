# 新增一个小程序

NUIST++ 支持两种小程序接入方式：
- **原生 Flutter**：适合需要统一交互、复杂状态或离线缓存的功能；
- **H5**：适合用 Web 技术栈快速开发的功能，由通用 WebView 承载。

动手前建议先看一眼 [架构总览](architecture.md#一个小程序能接入的四种-ui-面) 里的「四种 UI 面」——首页宫格、首页卡片、学习页卡片和全屏详情页都由 `AppManifest` 声明，在注册表登记一行即可接入。

## 方式一：最小原生小程序（2 个文件起步）

**1. 新建页面** `lib/mini_apps/<name>/<name>_page.dart`：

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

**2. 新建 manifest** `lib/mini_apps/<name>/<name>_manifest.dart`：

```dart
import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'my_page.dart';

/// 我的小程序的注册信息。
const myManifest = AppManifest(
  id: 'my-app',                    // 全注册表唯一，对应 /apps/my-app
  label: '我的小程序',              // 宫格名称，不能与已有小程序重名
  color: Color(0xFF0082EF),        // 图标底色
  glyph: '我',                      // 底色上的单字；也可用 iconWidget 或 icon
  entry: _myEntry,
);

// 用私有顶层函数包一层，保证 AppManifest 可以是 const。
Widget _myEntry(BuildContext context) => const MyPage();
```

> 图标优先级：`iconWidget`（自定义图形）> `glyph`（单字）> `icon`（Material 图标）。如需监听门户绑定/解绑事件，可在 manifest 中提供 `onPortalBindingChanged`。

**3. 登记到注册表** `lib/mini_apps/registry.dart`：

```dart
final appRegistry = AppRegistry([
  // ...现有小程序
  myManifest,
]);
```

完成这三步，首页宫格就会自动多出一个图标。

## 方式二：带网络请求与缓存的标准分层

参考 `lib/mini_apps/electricity/` 或 `lib/mini_apps/free_classroom/`，按职责拆分文件：

| 顺序 | 文件 | 职责 |
|---|---|---|
| 1 | `<name>_models.dart` | 纯数据模型 + `fromJson` / `toJson`，不依赖 Flutter |
| 2 | `<name>_api.dart` | `class XxxApi`，全 `static`，负责发请求、解析数据并抛 `PortalException` |
| 3 | `<name>_store.dart` | `class XxxStore`，全 `static`，JSON 落盘缓存 |
| 4 | `<name>_controller.dart` | `ChangeNotifier` 单例 + 幂等 `ensureStarted()`，串联 Store 与 Api |
| 5 | `<name>_page.dart` | 详情页（用 `ListenableBuilder` 订阅 Controller） |
| 6 | `<name>_manifest.dart` | `AppManifest` 声明 |
| 7 | `registry.dart` | 登记一行 |

Controller 标准骨架：

```dart
class MyController extends ChangeNotifier {
  MyController._();
  static final MyController instance = MyController._();

  bool _started = false;
  Future<void>? _starting;

  /// 幂等启动：重复调用会合流到同一次启动流程。
  Future<void> ensureStarted() {
    if (_started) return _starting ?? Future.value();
    _started = true;
    return _starting = _start();
  }
}
```

> **重要**：Store 的所有读写都必须 `try/catch`，失败时静默退化为「无缓存」，否则无平台通道的 widget 测试会直接报错。

## 方式三：H5 小程序

> ⚠️ 目前注册表里还没有真实上线的 H5 实例，通用承载页（`lib/mini_apps/web/mini_web_view_page.dart`）已就绪但缺少真实项目验证，欢迎踩坑反馈。

只需要在 `AppManifest` 里把 `entry` 换成 `url`：

```dart
const demoWebManifest = AppManifest(
  id: 'demo-web',
  label: '网页示例',
  color: Color(0xFF8B5CF6),
  glyph: '网',
  url: 'https://example.com',
  // requiresPortal: true, // 需要门户登录态时打开
);
```

当前支持的配置项为 `url`、`label` 和 `requiresPortal`（不含自定义 UA、JS 注入或 Native Bridge）。

## 方式四：接入学习页卡片

在自己的 manifest 中配置 `studyCard` 并在 `registry.dart` 登记即可，不需要改学习页或路由表：

- **有详情页**（如 `lib/mini_apps/score/score_manifest.dart`）：用普通 `AppManifest`，如果不需要出现在首页宫格就设 `showInHomeGrid: false`。卡片内部用 `AppNavigation.push(context, '/apps/scores')` 打开详情页。
- **只有卡片、没有详情页**（如 `student_info`、`academic`）：用 `AppManifest.cardOnly(id: ..., label: ..., studyCard: ...)`，无需占位页。

学习卡片约定：
- `order` 越小越靠前（现有五张卡为 `10 / 20 / 30 / 40 / 50`，方便插队），同值按 `id` 排序；
- 卡片挂载时自行调用 Controller 的 `ensureStarted()`；
- 下拉刷新由壳并发触发所有卡片的 `onRefresh`，单项报错不会拖垮其余卡片。

## 使用统一门户登录态

需要登录的校内接口**一律走 `PortalSession`**，不要自己实现登录（细节见 [统一门户登录](portal-auth.md)）：

```dart
final response = await PortalSession.instance.request(
  PortalServices.jwxt,
  (http) => http.get(Uri.parse('https://${CampusHosts.jwxt}/...')),
);
```

- 校内主机名一律从 `CampusHosts`（`lib/core/config/campus_config.dart`）派生，禁止写死明文域名。
- `request()` 的回调在会话过期重登后**可能执行两次**，不要在回调里放有副作用的逻辑。
- H5 小程序设置 `requiresPortal: true` 后，承载页会自动把会话 Cookie 同步进 WebView。
- 业务层务必区分 `PortalNetworkError`（网络问题，提示重试）、`PortalCredentialError`（凭据失效，引导重绑）和 `PortalLoginError`（其他登录失败），不要把断网错报成需要重绑。

## 提交前检查清单

- [ ] `id` 全局唯一（含 `cardOnly` 模块），`label` 不与已有小程序重名
- [ ] 普通 manifest 的 `entry` 与 `url` 恰好提供一个；纯卡片模块使用 `AppManifest.cardOnly`
- [ ] `lib/mini_apps/<name>/` 没有 import `lib/shell/` 或其他小程序
- [ ] 页面内跳转使用 `AppNavigation.push(context, '/apps/<id>')`
- [ ] Store 读写均有 `try/catch` 兜底
- [ ] 取色使用 `AppPalette.of(context)`，适配深浅色模式
- [ ] 解析和业务逻辑已补充纯单元测试（`test/`）
