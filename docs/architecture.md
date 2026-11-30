# 架构总览

NUIST++ 整体分为三层：**「壳（Shell）+ 注册表（Registry）+ 小程序（Mini Apps）」**。

- **壳**负责底部导航、首页宫格、学习页容器、宽屏双栏适配、应用公告与更新等公共框架；
- **每个小程序**是 `lib/mini_apps/` 下的一个自包含目录；
- **注册表**把它们串起来：小程序通过 `AppManifest` 声明自己的宫格入口、首页卡片、学习卡片和全屏页面，在 `registry.dart` 登记一行就能接入主应用。

这样拆分的目的是让不同同学可以**各自独立开发、互不改同一个文件、随时增删模块**。

## 目录结构

```text
lib/
├── app.dart                 # NuistApp：MaterialApp.router、主题监听、VPN 网络切换与生命周期
├── router.dart              # go_router 路由表与深链入口
├── core/                    # 壳与所有小程序共用（严格控制准入，避免变成杂物间）
│   ├── auth/                # 统一门户登录（CAS、声明式鉴权、会话复用）—— 见 portal-auth.md
│   ├── config/              # campus_config.dart（校内地址与密钥 hex）& api_endpoints.dart（社团自有接口）
│   ├── layout/              # 宽屏/折叠屏双栏计算、安全区与自适应卡片网格
│   ├── logging/             # 结构化日志、Trace/Span、脱敏与本地轮转 —— 见 logging.md
│   ├── navigation/          # 固定分支导航器、所属栏跳转与预测性返回协调
│   ├── network/             # 社团自有接口客户端；校园 VPN 状态机与 Rust FFI 封装
│   ├── privacy/             # 隐私政策同意状态、匿名标识与同意/撤回弹窗
│   ├── refresh/             # silent_refresh.dart：静默自动刷新、失败重试与防重提示
│   ├── schedule/            # WeeklyClasses：跨小程序「本周课程」接口（课表提供，地图读取）
│   ├── ui/                  # miuix_dialog.dart（Miuix 弹窗）与 app_bottom_sheet.dart（统一底部弹层）
│   ├── app_manifest.dart    # AppManifest 与 StudyCardContribution 定义
│   ├── app_registry.dart    # 注册校验、宫格/学习卡片/入口索引
│   ├── app_directories.dart # 应用文档/支持/缓存目录封装
│   ├── app_info.dart        # kAppName 等基础常量
│   ├── app_select.dart      # 通用选择组件
│   ├── app_snack_bar.dart   # 全局提示条封装
│   ├── colors.dart          # AppPalette 主题扩展与明暗基准色板
│   ├── theme.dart           # appLightTheme() / appDarkTheme()
│   ├── theme_mode.dart      # 明暗模式选择与持久化
│   ├── html_table.dart      # 教务 HTML 表格解析工具
│   ├── pull_to_refresh.dart # 可取消的下拉刷新组件
│   ├── time_format.dart     # 时间格式化工具
│   └── wip.dart             # 「开发中」占位提示
├── shell/                   # 主应用壳（一般开发小程序不需要改动）
│   ├── root_page.dart       # 固定三分支容器、宽窄布局切换与底栏
│   ├── deferred_while_hidden.dart # 隐藏分支卡片延迟构建，避免抢占首帧
│   ├── announcement/        # 应用公告（拉取社团自有服务）
│   ├── update/              # 应用内检查、下载与安装更新
│   ├── home/                # 首页宫格与首页卡片
│   ├── study/               # 学习页卡片容器
│   ├── privacy/             # 隐私政策页（渲染内置 PRIVACY.md）
│   └── profile/             # 我的页（portal_bind/ 统一门户、settings/ 设置与多图标、about/ 关于与开源许可）
└── mini_apps/               # 所有业务小程序，每个一个目录
    ├── registry.dart        # ★ 全量注册表（当前 13 个模块）
    └── …
```

## 路由与页面跳转

`lib/router.dart` 的 `buildRouter()` 定义了全量公开路径：

| 路径 | 用途 |
|---|---|
| `/`、`/study`、`/profile` | 三个固定 `StatefulShellRoute` 分支（首页 / 学习 / 我的）；宽屏下同时展示首页与学习 |
| `/apps/:appId` | 小程序公开入口；未知 ID 或仅卡片模块显示「小程序不存在或已下线」。`/apps/timetable` 支持 `focus=tomorrow`、`week=next`、`open=widgetSettings` 查询参数 |
| `/today?focus=tomorrow` | 快捷重定向到首页 `/` |
| `/portal-bind`、`/portal-bind/register` | 统一门户状态与绑定页 |
| `/portal-bind/export`、`/portal-bind/import`、`/portal-bind/import/scan` | Passkey 跨设备导出、导入与扫码导入 |
| `/place/:placeId` | 校园地图地物详情页（支持深链） |
| `/about`、`/settings`、`/settings/app-icon` | 关于页、设置页、应用图标设置页 |
| `/privacy`、`/licenses` | 隐私政策页、开源许可页（从关于页进入） |

### 写页面时必看的 4 条规则

1. **进详情用 `AppNavigation.push`，返回用 `AppNavigation.pop`**：
   - 不要直接调 `context.go`（会清掉来源栈），也尽量不要绕过包装器直接调全局路由（双栏下无法判断归属哪一栏）。
   - `AppNavigation.push<T>(context, '/apps/<id>', extra: ...)` 会自动识别当前所在栏并压入对应的内部详情栈（`/home/`、`/study/`、`/profile/`）；在没有 `AppNavigationScope` 的独立测试宿主打底时会自动退化为普通 `context.push/pop`。
2. **弹窗放对层级**：
   - 业务普通对话框调用 `showDialog(..., useRootNavigator: false)`，底部弹层统一用 `showAppModalBottomSheet`（`lib/core/ui/app_bottom_sheet.dart`），这样弹窗只遮住当前所属栏。
   - 只有应用公告、更新弹窗和全局提示条走根导航器覆盖整个窗口。
3. **Android 不要乱设 `fullscreenDialog: true`**：
   - `fullscreenDialog: true` 会关闭 Android 预测性返回手势。Android 全屏表单请用普通路由 + 顶栏关闭按钮；如果 iOS 需要模态语义，按平台区分。
4. **拦截返回只用 `PopScope`**：
   - 提前根据当前状态设好 `canPop`（未保存内容、关键写入中、网页有历史、地图有选中面板时才拦截），条件一消失立刻放开；禁止使用已废弃的 `WillPopScope`，也不要为了省事长期 `canPop: false`。

### 宽屏与预测性返回原理速览

- **宽屏双栏（`AppPaneLayout`）**：只看扣除安全区后的逻辑宽度，不看机型或横竖屏。宽度达到 **656 dp** 起自动左右双栏（左首页、右学习，每栏至少 320 dp，间距 16 dp）；折叠屏有竖向铰链且两侧都够宽时分居铰链两侧，展开后的平面折痕不裁剪窗口。「我的」页及其详情始终铺满全屏。
- **状态保留**：三个分支固定在同一个 `Stack` 里，切换宽窄屏时只改布局矩形和显隐，**不重建路由树**，滚动位置与表单输入不会丢。
- **预测性返回**：由 `AndroidManifest.xml`（`enableOnBackInvokedCallback="true"`）和 `lib/core/theme.dart`（`PredictiveBackPageTransitionsBuilder`）全局开启。系统返回按「全局弹层 → 最近操作栏 → 另一可见栏 → 系统退出」顺序分发；手势进行中会冻结目标，避免半途错乱或窄屏退场时底栏提前重排。
- **路由/返回改动测试要求**：必须通过真实入口进入页面验证手势跟随、取消、完成及明暗主题；未做真机手势验证时须在 PR 中说明。

## AppManifest 与注册表

每个小程序用 `AppManifest`（`lib/core/app_manifest.dart`）向主壳自我介绍：

| 字段 | 类型 | 必填 | 含义 |
|---|---|---|---|
| `id` | `String` | ✅ | 全局唯一，决定 `/apps/<id>` 路由 |
| `label` | `String` | ✅ | 模块名称（不能与已有模块重名） |
| `color` | `Color?` | 普通构造必填 | 图标底色；`cardOnly` 固定为 `null` |
| `iconWidget` | `WidgetBuilder?` | | 自定义图形图标，**优先级最高** |
| `glyph` | `String?` | | 底色上的单字（如「图」），优先级次于 `iconWidget` |
| `icon` | `IconData?` | | Material 图标，优先级最低 |
| `entry` | `WidgetBuilder?` | 普通构造二选一 | 原生 Flutter 入口页 |
| `url` | `String?` | 普通构造二选一 | H5 小程序地址 |
| `requiresPortal` | `bool` | | 仅对 H5 有效（为 `true` 时 `url` 必填），默认 `false` |
| `showInHomeGrid` | `bool` | | 是否出现在首页宫格，普通构造默认 `true` |
| `homeCard` | `WidgetBuilder?` | | 首页宫格上方的常驻卡片 |
| `onHomeRefresh` | `Future<void> Function()?` | | 首页下拉刷新回调 |
| `studyCard` | `StudyCardContribution?` | `cardOnly` 必填 | 学习页卡片（含 `builder`、升序 `order`、可选 `onRefresh`） |
| `onPortalBindingChanged` | `void Function(bool bound)?` | | 门户绑定或解绑时的统一通知回调 |

- **普通小程序**用 `AppManifest(...)`：`entry` 和 `url` 必须恰好二选一。
- **纯学习卡片模块**（如「本学期」「学业概览」）用 `AppManifest.cardOnly(...)`，不占首页宫格，也不用写空占位页。
- **全量注册表**在 `lib/mini_apps/registry.dart`（`AppRegistry` 会在构造时拦截重复 `id`）。

### 一个小程序能接入的四种 UI 面

| UI 面 | 配置方式 | 要改壳吗 |
|---|---|---|
| 首页宫格图标 | 注册并保持 `showInHomeGrid: true` | 不用，只改自己的 manifest + `registry.dart` |
| 首页常驻卡片 | 提供 `homeCard`（+ 可选 `onHomeRefresh`） | 不用 |
| 学习页常驻卡片 | 提供 `studyCard`（含 `order` 与 `onRefresh`） | 不用 |
| 全屏详情页 | 提供 `entry` 或 `url`，自动挂到 `/apps/<id>` | 不用 |

首页与学习页的卡片外层统一包了 `DeferredWhileHidden`：前台可见时立即构建，不可见时（如后台预加载的学习页、小组件直达课表时压在底下的首页）延后分批构建，避免首帧卡顿。

### 静默刷新（`lib/core/refresh/silent_refresh.dart`）

- **后台自动刷新静默**：首次进入、回到前台或绑定变化触发的刷新不转圈、不弹错误提示，只记 `WARNING` 日志。
- **手动下拉有反馈**：保留下拉转圈；失败时展示友好提示，不把原始异常抛给界面；只有在真正成功时才提示「已更新」（400ms 去重）。
- **自动重试与凭据例外**：网络超时/断连自动退避重试 2 次（1s、3s）；但凭据失效必须上抛提示用户重绑，不能静默吞掉。

## 依赖方向

**理想规则**：
- `mini_apps/*` 只能 import `core/*` 和第三方包，**禁止** import `shell/*` 或兄弟小程序（CI 自动拦截）；
- `shell/*` 尽量只通过 `core/*` 和 `mini_apps/registry.dart` 交互，不直接耦合具体小程序。

**当前壳侧的三处显式例外**（均已可控）：
1. `shell/profile/portal_bind/portal_status_page.dart` 导入了 `student_info` 的模型与存储，用于展示已绑定的学生信息（绑定/解绑事件广播已统一收口到 `appRegistry.notifyPortalBindingChanged`）；
2. `router.dart` 直接导入了校园地图地物详情页、课表特殊入口与通用 H5 承载页；
3. `app.dart` 导入了 `student_info_academic_source.dart`（登记学业信息源）以及课表的 `TimetableWeeklyClasses`、`TimetableLifecycleScope`、`TimetableController`、`TimetableChangeAlert` 和 `TimetableNotifyBridge`（用于跨模块本周课表与系统提醒桥接）。

## 状态管理

不引入 Provider / Riverpod / Bloc，全项目坚持三层极简约定：

- **Controller（`*_controller.dart`）**：`ChangeNotifier` 单例（暴露 `instance`），用幂等的 `ensureStarted()` 启动，页面通过 `ListenableBuilder` 订阅；跨页面（如首页卡片和详情页）天然共享同一份状态。课表还提供 `ensureLocalReady()`，本地读完即可先渲染，不阻塞在安全存储读取上。
- **Store（`*_store.dart`）**：全 `static` 方法，JSON 存在 `getApplicationDocumentsDirectory()/<模块名>/`。**所有读写必须 `try/catch` 退化为「无缓存」**，保证测试环境无平台通道时不会崩溃。
- **Api（`*_api.dart`）**：全 `static` 方法，通过 `PortalSession` 发请求，抛出 `PortalException` 子类，不碰 UI。

## 主题与色板

- 开启 Material 3，明暗模式默认跟随系统，也可在「我的 → 设置」手动切换（由 `AppThemeMode` 持久化）。
- **业务代码取色一律用 `AppPalette.of(context)`**（`lib/core/colors.dart`），不要直接用 `AppColors` / `AppColorsDark`。
- 小程序私有色板同样按明暗取值：`TimetableTheme.colorsOf(context)`、`ElecColors.of(palette)`、`ClassroomFillColors`、`MapPalette.of(context)`。
- 少数刻意不随深色模式反色的区域（都在源码注释里写了原因）：品牌色实心块上的白字、Passkey 导出二维码（需浅底深码）、扫码取景框、电费折线图 tooltip、校园地图浅色底图（外围面板仍跟随主题），以及学校原始 WebView 网页。

## 自有服务与隐私同意

公告、应用更新（`kUpdateEndpoint`）、贡献者名单和课表 WakeUp 分享通过 `lib/core/network/owned_api_client.dart` 的 `createOwnedApiDio()` 访问 `api_endpoints.dart` 中配置的 HTTPS 端点，**绝不复用门户 Cookie**。

- **隐私同意（`lib/core/privacy/privacy_consent.dart`）**：首次启动弹出同意框（基于 `flutter_miuix`），也可在设置页撤回（带 10 秒倒计时）或重新同意；`PRIVACY.md` 收集范围变更时递增 `kPrivacyPolicyVersion` 触发重新询问。
- **请求头随用户选择变化**：

| 用户选择 | `X-Client-ID` 标识 | Android 版本 / SDK | 厂商系统（ROM） |
|---|---|---|---|
| 同意 | SSAID 派生的 `ssaid_sha256_v1` | 真实值 | 真实值（含鸿蒙 ANCO 兼容层识别） |
| 拒绝 | 本地随机 UUID（`random_uuid_v1`） | `anonymous`（不发 SDK） | `anonymous` |
| 未选择 | 不发送 | 不发送 | 不发送 |

- 应用版本、包名和构建渠道（`APP_CHANNEL`，本地固定为 `dev`）在三种状态下都会发送，以保证公告按 `versionCode` 正常筛选。详细说明见 [隐私说明](../PRIVACY.md)。

## 校园 VPN（Rust FFI）

校内接口统一使用 `lib/core/network/vpn_dio.dart` 的 `vpnDio()`（或配合统一门户的 `CampusTransport`），不要手动管理隧道或修改全局 Dio：

```dart
final client = vpnDio(
  options: BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
  ),
);
try {
  final response = await client.get<Map<String, dynamic>>(url);
} finally {
  client.close(force: true);
}
```

- **自动选路**：当前未启用全局校内直连探测，默认走 VPN；如需强制单次请求走 VPN，可在 `Options.extra` 中设置 `forceVpnKey: true`。
- **连接池与生命周期**：自己 `vpnDio()` 创建的客户端用完必须 `close()`；通过构造函数外部注入的 `Dio` 不要由内部关闭。
- **状态机与自动恢复**：底层由 `VpnGateway`（`vpn_gateway.dart`）维护有限状态机（`VpnDisconnected` / `VpnConnecting` / `VpnReady` / `VpnDraining`），`app.dart` 监听网络切换（400ms 防抖）与前后台恢复，断线后自动探活重建，不再需要重启 App。
- **凭据前提**：首次真正发起 VPN 请求时才加载 Rust 动态库并复用本机 Passkey 认证，因此需先绑定统一门户；VPN 失败不会静默降级为直连，也不会重放非幂等请求体。

## 日志与诊断

debug 和 release 构建均在本机留存完整脱敏诊断日志，不自动上传。业务代码统一走 `AppLog`，HTTP、WebView 和原生广播异常均已接入自动脱敏采集。

完整的打日志规范、脱敏规则、存储轮转和查看导出方式见 **[日志与诊断](logging.md)**。

## 许可证与依赖红线

项目按 **AGPL-3.0** 开源，**严禁打包闭源的 Google Play Services（`com.google.android.gms`）和 ML Kit（`com.google.mlkit`）**：

- 扫码用 `flutter_zxing`（zxing-cpp），不用 `mobile_scanner`；
- 定位用原生 `LocationManager`（`DeviceLocationPlugin.kt`），不用 `geolocator`；
- `android/gradle.properties` 关闭了 `maplibre_gl.playServicesLocation`，`android/app/build.gradle.kts` 全局排除了 `com.google.android.gms` 与 `com.google.mlkit`。

「开源许可」页由 Flutter 自动汇总 Dart 包 LICENSE；Rust（`native/vpn`）、Android Gradle 与 C++ 原生库的许可证集中在 `assets/licenses/native_licenses.txt`，增删或升级对应依赖时需同步更新。

## 测试概览

`test/` 目前有 60+ 个测试文件，按三层组织：

- **纯单元测试（`test()`，主力）**：覆盖课表解析/合并/diff/调课/提醒、统一门户登录与会话复用（`portal_session_test.dart`、`portal_cookie_manager_test.dart`、`portal_binding_test.dart`、`mini_apps_auth_recovery_test.dart`）、宽屏布局算法（`wide_layout_test.dart`）、学习卡片注册与刷新分发（`study_models_test.dart`）、校园地图代理与逻辑、日志脱敏与轮转等。
- **Widget 测试（`testWidgets()`）**：聚焦核心交互、状态流转、权限/隐私门禁、主题对比度与窄屏溢出（如 `widget_test.dart`、`dark_theme_test.dart`、`study_pages_test.dart`）。
- **Rust 与真实 FFI 测试**：`native/vpn` 下的 `cargo test` 以及加载宿主机 `libnuist_vpn` 动态库的 `vpn_dio_test.dart` 等。

> 小提醒：`test/widget_test.dart` 会用 `findsOneWidget` 断言页面上的模块名称，新增小程序时 `label` 不要与已有模块重名。

## 已知架构债

如实记录，留待后续偿还：

1. **依赖方向仅小程序侧有 CI 强制**：`shell/*` 侧的解耦和 `core/` 准入仍依赖 Code Review。
2. **`PasskeyTransfer` 等少量鉴权辅助类仍缺少单元测试**：`PortalSession`、`NuistLogin`、`PortalCookieManager` 等主链路单测已补齐。

## 相关文档

- [新增一个小程序](mini-app-guide.md)
- [统一门户登录](portal-auth.md)
- [校园地址与密钥](configuration.md)
- [日志与诊断](logging.md)
- [路线图](roadmap.md)
