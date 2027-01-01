# 架构说明

项目整体是「壳 + 注册表 + 小程序」三层结构。

壳负责底部导航、首页宫格、学习页容器、宽屏双栏适配、应用公告和更新；每个小程序是 `lib/mini_apps/` 下的独立目录，通过 `AppManifest` 声明自己的宫格入口、卡片和详情页，在注册表里登记一行即可接入。这样拆分是为了让不同同学可以各自开发自己的模块，合并时尽量少冲突。

## 目录结构

```text
lib/
├── app.dart                 # NuistApp：MaterialApp.router、主题监听、VPN 网络切换与生命周期
├── router.dart              # go_router 路由表与深链入口
├── core/                    # 壳与所有小程序共用（尽量少放，控制准入）
│   ├── auth/                # 统一门户登录（CAS、声明式鉴权、会话复用），见 portal-auth.md
│   ├── config/              # campus_config.dart（校内地址与密钥 hex）、api_endpoints.dart（社团自有接口）
│   ├── home/                # 首页布局持久化与 Schema v3 区块/宫格编排模型（HomeCardLayoutStore）
│   ├── layout/              # 宽屏/折叠屏双栏计算、安全区与自适应卡片网格
│   ├── logging/             # 结构化日志、Trace/Span、脱敏与本地轮转，见 logging.md
│   ├── navigation/          # 固定分支导航器、所属栏跳转与预测性返回协调
│   ├── network/             # 社团自有接口客户端、校园 VPN 状态机与 Rust FFI 封装
│   ├── privacy/             # 隐私政策同意状态、匿名标识与同意/撤回弹窗
│   ├── refresh/             # 刷新执行、网络重试、结果汇总与界面提示
│   ├── schedule/            # WeeklyClasses：跨小程序「本周课程」接口（课表提供，地图读取）
│   ├── ui/                  # miuix_dialog.dart（Miuix 弹窗）、app_bottom_sheet.dart（统一底部弹层）
│   ├── app_manifest.dart    # AppManifest 与 StudyCardContribution 定义
│   ├── app_registry.dart    # 注册校验、宫格/学习卡片/入口索引
│   ├── app_directories.dart # 应用文档/支持/缓存目录封装
│   ├── app_info.dart        # kAppName 等基础常量
│   ├── app_select.dart      # 通用选择组件
│   ├── app_snack_bar.dart   # 全局提示条封装
│   ├── colors.dart          # AppPalette 主题扩展与明暗基准色板
│   ├── radii.dart           # AppRadii 主题扩展与固定圆角常量
│   ├── adaptive_card_radius_setting.dart # Android 圆角自适应开关与持久化
│   ├── theme.dart           # appLightTheme() / appDarkTheme()
│   ├── theme_mode.dart      # 明暗模式选择与持久化
│   ├── html_table.dart      # 教务 HTML 表格解析
│   ├── pull_to_refresh.dart # 可取消的下拉刷新
│   ├── time_format.dart     # 时间格式化
│   └── wip.dart             # 「开发中」占位提示
├── shell/                   # 主应用壳（一般开发小程序不用改）
│   ├── root_page.dart       # 固定三分支容器、宽窄布局与底栏
│   ├── deferred_while_hidden.dart # 隐藏分支的卡片延迟构建，避免抢占首帧
│   ├── announcement/        # 应用公告
│   ├── update/              # 应用内检查、下载与安装更新
│   ├── home/                # 首页宫格、首页卡片与原地编辑（抖动/FLIP、拖拽协调、隐藏项底栏）
│   ├── study/               # 学习页卡片容器
│   ├── privacy/             # 隐私政策页（渲染内置 PRIVACY.md）
│   └── profile/             # 我的页（portal_bind/ 统一门户、settings/ 设置与多图标、about/ 关于与开源许可）
└── mini_apps/               # 所有业务小程序，每个一个目录
    ├── registry.dart        # 全量注册表（当前 13 个模块）
    └── …
```

## 路由与页面跳转

`lib/router.dart` 的 `buildRouter()` 定义了全部公开路径：

| 路径 | 用途 |
|---|---|
| `/`、`/study`、`/profile` | 三个固定 `StatefulShellRoute` 分支（首页、学习、我的）；宽屏下同时显示首页和学习 |
| `/apps/:appId` | 小程序公开入口；未知 id 或仅卡片模块显示「小程序不存在或已下线」。`/apps/timetable` 支持 `focus=tomorrow`、`week=next`、`open=widgetSettings` 查询参数 |
| `/today?focus=tomorrow` | 重定向到首页 `/` |
| `/portal-bind`、`/portal-bind/register` | 统一门户状态与绑定页 |
| `/portal-bind/export`、`/portal-bind/import`、`/portal-bind/import/scan` | Passkey 跨设备导出、导入与扫码导入 |
| `/place/:placeId` | 校园地图地物详情页（支持深链） |
| `/about`、`/settings`、`/settings/app-icon` | 关于页、设置页、应用图标设置页 |
| `/privacy`、`/licenses` | 隐私政策页、开源许可页（从关于页进入） |

页面内打开详情统一用 `AppNavigation.push<T>(context, '/apps/<id>', extra: ...)`，返回用 `AppNavigation.pop<T>(context, result)`，不要用 `context.go`。包装器会先确认来源栏，再压入对应分支的内部详情栈（`/home/`、`/study/`、`/profile/`）；在没有 `AppNavigationScope` 的独立测试环境里会自动退化成普通的 `context.push` / `context.pop`。

普通业务对话框请传 `useRootNavigator: false`，底部弹层统一用 `showAppModalBottomSheet`（`lib/core/ui/app_bottom_sheet.dart`），这样弹层只盖住当前所属栏。应用公告、更新弹窗和全局提示条才走根导航器覆盖整个窗口。

## 宽屏、桌面端与返回行为

`AppPaneLayout` 将**平台形态（`desktopChrome`）**与**双栏几何（`wide`）**拆成两个正交维度：

- `desktopChrome` 由桌面平台能力决定（Windows 下始终为 `true`，不随窗口缩窄回落到移动端底栏）；桌面顶栏（`DesktopToolbar`）在双栏时展示「概览 / 我的」，缩窄为单栏时平滑切换为「首页 / 学习 / 我的」，并在详情页展示显式返回按钮。
- `wide` 按扣除安全区后的逻辑宽度决定：Android 平板与折叠屏从 `656 dp` 起左右分栏（每栏至少 `320 dp`，中间间距 `16 dp`），竖向铰链两侧够宽时分居两侧，展开后的平面折痕不裁剪窗口；桌面端从 `840 dp` 起启用 3:2 左右双栏（确保 1920 屏幕半屏 960 px 保持双栏，窄于 840 dp 时平滑收为桌面单栏），超宽窗口居中并限制在 `1440 dp` 内。
- 「我的」与设置类窄列表页使用 `CenteredListScope`（`AppContentWidth.narrowMaxWidth = 680`）随容器宽度居中收敛；学习页按 `StudyCardGroup` 分组并通过 `StudyCardDensityScope` 向卡片注入紧凑密度，不硬编码模块 ID。「我的」页及其详情始终占满主内容区。三个分支固定在同一个 `Stack` 里，切换宽窄时只改布局和显隐，不重建路由树，滚动位置和表单输入都会保留。

屏幕圆角自适应与 `desktopChrome`、`wide` 正交。`AppPaneLayout.mediaForRect` 将分栏内的屏幕圆角清零，仅用于预测性返回的页面裁切，卡片不从这里取值。Windows 无论窗口宽窄都不做屏幕圆角自适应，始终使用全局默认圆角。

Android 预测性返回由 `AndroidManifest.xml`（`enableOnBackInvokedCallback="true"`）和 `lib/core/theme.dart`（`lib/core/navigation/app_page_transitions.dart` 的 `AppPageTransitionsBuilder`）全局开启，侧滑时当前页跟随手指缩放移动。用户可在「我的 → 设置 → 返回手势」关闭（`lib/core/predictive_back_setting.dart` 的 `AppPredictiveBack`），关闭后仅保留普通短距进出转场、不再跟手，松手按普通系统返回处理，返回拦截与顺序不变；系统层的返回桌面预览由 Manifest 决定，不受此开关影响。同一分组下的「动画速率」（`AppBackAnimationSpeed`）按 Material 3 时长令牌提供优雅 800ms（`extralong2`，默认）、均衡 600ms（`long4`）、快速 400ms（`medium4`），作用于 Android 页面（含系统入口直接打开的页面）的进入、返回与手势收尾，与开关无关。底部半屏弹层（`showAppModalBottomSheet`）统一不接入预测性返回手势，系统返回按标准路径直接收起弹层，并在内部对三指截屏、系统浮层失焦和上层遮挡导致的拖拽中断做触点取消与动画恢复保护。写页面时注意两点：

- 在 Android 上不要为全屏表单设置 `fullscreenDialog: true`，否则会禁用预测性返回手势；如需关闭按钮直接在顶栏配置即可，iOS 的模态语义按平台单独处理。
- 需要拦截返回时用 `PopScope`，提前用状态算好 `canPop`（比如有未保存内容、正在写入、网页有历史、地图开着选中面板），条件消失就立刻放开；不要用已废弃的 `WillPopScope`，也不要一直把 `canPop` 设为 `false`。

系统返回会依次交给全局弹层、最近操作栏、另一可见栏，最后才交给系统退出；手势开始后会冻结目标，避免半途切栏或窄屏退场时底栏提前重排。如果改动了路由或返回拦截，测试要从真实入口进页面，覆盖手势跟随、取消、完成和明暗主题；没做真机手势验证要在 PR 里写明。

## AppManifest 与注册表

小程序通过 `AppManifest`（`lib/core/app_manifest.dart`）向主壳声明自己的信息：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `id` | `String` | 是 | 全局唯一，决定 `/apps/<id>` 路由 |
| `label` | `String` | 是 | 模块名称，不能和已有模块重名 |
| `color` | `Color?` | 普通构造必填 | 图标底色；`cardOnly` 固定为 `null` |
| `iconWidget` | `WidgetBuilder?` | 否 | 自定义图形图标，优先级最高 |
| `glyph` | `String?` | 否 | 底色上的单字（如「图」），次于 `iconWidget` |
| `icon` | `IconData?` | 否 | Material 图标，优先级最低 |
| `entry` | `WidgetBuilder?` | 普通构造二选一 | 原生 Flutter 入口页 |
| `url` | `String?` | 普通构造二选一 | H5 小程序地址 |
| `desktopUrl` | `String?` | 否 | 仅对 H5 有效，桌面端（Windows）专用地址；未填时回落到 `url` |
| `requiresPortal` | `bool` | 否 | 仅对 H5 有效（为 `true` 时 `url` 必填），默认 `false` |
| `useCampusVpn` | `bool` | 否 | 仅对 H5 有效，网页经内置校园 VPN 访问网络，默认 `false`，见 [WebView 与校园 VPN](#webview-与校园-vpn) |
| `showAppBar` | `bool` | 否 | 仅对 H5 有效，是否显示顶栏，默认 `true` |
| `backNavigatesWebHistory` | `bool` | 否 | 仅对 H5 有效，系统返回是否先回退网页历史，默认 `true` |
| `showInHomeGrid` | `bool` | 否 | 是否显示在首页宫格，普通构造默认 `true` |
| `homeCard` | `WidgetBuilder?` | 否 | 首页宫格上方的常驻卡片 |
| `onHomeRefresh` | `Future<void> Function()?` | 否 | 首页下拉刷新回调 |
| `studyCard` | `StudyCardContribution?` | `cardOnly` 必填 | 学习页卡片（含 `builder`、升序 `order`、语义分组 `group`、可选 `onRefresh`） |
| `onPortalBindingChanged` | `void Function(bool bound)?` | 否 | 门户绑定或解绑时的通知回调 |

普通小程序用 `AppManifest(...)`，`entry` 和 `url` 必须恰好填一个；只有学习卡片、没有详情页的模块用 `AppManifest.cardOnly(...)`，不用补占位页。所有模块都在 `lib/mini_apps/registry.dart` 登记，`AppRegistry` 构造时会拦截重复 `id`。

一个小程序可以接入四个 UI 位置：首页宫格图标、首页常驻卡片、学习页常驻卡片和 `/apps/<id>` 全屏详情页，都只需要改自己的 manifest 和 `registry.dart`，不用动壳。首页和学习页的卡片外层包了 `DeferredWhileHidden`：前台可见时直接构建，不可见时（如后台预加载的学习页、从小组件直达课表时压在底下的首页）延后分批构建，避免和首帧抢主线程。

首页布局由 `HomeCardLayoutStore`（Schema v3，向下兼容 v1/v2 存档迁移）按显式区块列表（校园天气区块、全宽卡片区块、半宽双槽行区块、小程序宫格区块）保存；默认顺序自上而下为校园天气、信息公告、电费与考试安排半宽并排、今日课表及小程序宫格。卡片支持全宽（100%）和半宽（50%）两档，50% 卡片按所在行宽度严格锁定 1:1 比例；单张半宽卡片可自由放在该行左侧或右侧，另一侧在非编辑态保持留白，在编辑态显示圆角虚线占位框（存在可放入的隐藏卡片时居中显示虚线圆加号，点击从底部弹层选择后直接放入该空位）。通过底部添加入口或右下角 `+` 恢复隐藏的卡片或天气区块时，会优先放回其默认位置（若默认半宽搭档旁边恰好空缺，则自动重新配对）。首页宫格的小程序顺序、隐藏状态以及宫格整体相对卡片区块的位置也随布局一并保存。长按卡片、天气、宫格或点击底部「整理首页」进入原地编辑（保持当前滚动位置不回顶）：卡片和宫格图标以多频微幅抖动并暂停常规点击，右上角提供边缘悬浮、跟随卡片同步摇晃的圆形操作钮（卡片圆角统一取 `AppRadii.of(context).card`，操作钮以卡片未倒圆角时的右上角为固定锚点，外悬间距 `kHomeEditBadgeBleed` 不随圆角变化；删除钮位于右上角、放大/缩小钮位于其左侧上边缘；天气卡片仅支持上下拖动与移除，不提供伸缩按钮；宫格容器仅在左上角叠加拖动图标，不改变内部边距、不提供缩放/删除按钮，内部单个小程序右上角采用同样边缘比例与风格的删除角标并支持独立拖拽排序）。拖拽预览基于起拖快照实时避让并附带 FLIP 补间与松手飞回；若后续离开目标或拖回原位解除避让，被避让的卡片会平滑退回原位。编辑态顶栏右侧提供「恢复默认」，存在隐藏卡片/天气/小程序时页面底部显示整行虚线添加占位框，右下角提供「添加」与「保存并应用」双圆形浮钮。所有修改先留在内存草稿预览，点击「保存并应用」才落盘生效；存在未保存更改时退出或触发系统返回由 `PopScope` 拦截并经 `showMiuixConfirmDialog` 二次确认。

## 刷新与结果提示

`lib/core/refresh/silent_refresh.dart` 负责执行任务、重试和汇总结果。网络超时或断连默认最多重试两次，分别等待 1 秒和 3 秒。凭据失效不做网络重试，交由业务层处理。后台自动刷新（包括 PU）不弹刷新结果提示。

手动刷新时，发起操作的页面等本批任务和重试全部结束，再通过 `lib/core/refresh/refresh_feedback.dart` 的 `showRefreshBatch` 展示一次结果。页面已退出或不可见时不提示。提示靠近屏幕底部安全区，仅在有可见底栏时为底栏留出空间。

- 首页和学习页用 `PullToRefresh.batch` 接收 `SilentRefresh.runAll` 返回的 `RefreshBatch`。首页并行刷新天气和首页卡片，学习页并行刷新已注册回调的学习卡片。单项失败不打断其他任务。
- 课表页的 `manualSync` 先同步课程再拉取考试安排，PU 与这两个步骤并行。三项分别计入结果，考试失败不改变课程的同步结果。首页由考试卡片上报这三项，课表卡片成功重读本地数据不算一次远程更新。

汇总时忽略跳过项（`skipped`）。成功（`success`）和数据仍可用的降级结果（`degraded`）都算已更新。

| 本批结果 | 页面提示 |
| --- | --- |
| 全部跳过或没有任务 | 不提示 |
| 有更新且没有失败 | 已更新 |
| 有更新，仅一项失败 | 只显示失败项，如「第二课堂 PU 更新失败」 |
| 有更新，两项或以上失败 | 只显示失败数量，如「有 2 项数据更新失败」 |
| 所有参与更新的项都失败 | 「更新失败，请稍后再试」，点「重试」重新执行原操作 |

部分失败时不列出成功项，也不提供「查看详情」。课表页优先处理登录过期，其次展示待通知的课表变动摘要，两种情况都不再叠加刷新结果提示。

## 依赖方向

约定是 `mini_apps/*` 只能 import `core/*` 和第三方包，不能 import `shell/*` 或兄弟小程序（CI 自动检查）；`shell/*` 尽量只通过 `core/*` 和 `mini_apps/registry.dart` 交互。

目前壳侧保留三处显式例外：

1. `shell/profile/portal_bind/portal_status_page.dart` 导入了 `student_info` 的模型和存储来展示学生信息（绑定/解绑通知已统一走 `appRegistry.notifyPortalBindingChanged`）。
2. `router.dart` 直接导入了校园地图地物详情页、课表特殊入口和通用 H5 承载页。
3. `app.dart` 导入了 `student_info_academic_source.dart` 以及课表的 `TimetableWeeklyClasses`、`TimetableLifecycleScope`、`TimetableController`、`TimetableChangeAlert` 和 `TimetableNotifyBridge`。

## 状态管理

项目没有引入 Provider / Riverpod / Bloc，全量按三层约定来写：

- Controller（`*_controller.dart`）：`ChangeNotifier` 单例（暴露 `instance`），通过幂等的 `ensureStarted()` 启动，页面用 `ListenableBuilder` 订阅；首页卡片和详情页共享同一个实例。课表额外提供 `ensureLocalReady()`，本地读完就能先渲染，不必等安全存储读完。
- Store（`*_store.dart`）：全 `static` 方法，JSON 存在 `getApplicationDocumentsDirectory()/<模块名>/`。所有读写必须 `try/catch` 退化成无缓存，确保没有平台通道的 widget 测试能正常跑。
- Api（`*_api.dart`）：全 `static` 方法，走 `PortalSession` 发请求，抛 `PortalException` 子类，不碰 UI。

## 主题与色板

项目启用 Material 3，明暗模式默认跟随系统，也可在「我的 → 设置」手动切换（`AppThemeMode` 持久化）。业务代码取色一律用 `AppPalette.of(context)`，不要直接引用 `AppColors` / `AppColorsDark`。课表、电费、空教室和校园地图各自也按明暗取值。

少数区域刻意不随深色模式反色，都在源码里写了注释：品牌色实心块上的白字、Passkey 导出二维码（需要浅底深码）、扫码取景框、电费折线图 tooltip、校园地图浅色底图（外围面板仍跟随主题），以及学校原始 WebView 页面。

## 全局卡片圆角与屏幕自适应

`lib/core/radii.dart` 中的 `AppRadii` 是 `ThemeExtension<AppRadii>`。业务代码统一通过 `AppRadii.of(context)` 取值，主题缺少该扩展时回退到 `AppRadii.defaults`。Windows 始终使用以下默认值；Android 在开关关闭、读不到屏幕圆角或读数中没有有限正值（包括四角全零）时也使用这些默认值：

- 普通卡片用 `card`，统一为 **`12dp`**，包括 `AppCard`、`AppNoticeBanner` 顶部横幅和阳光跑总览大卡（`_RunSummary`）。
- 全局所有设置分组容器用 `settingsGroup`，统一为 **`16dp`**，包括设置主页、调试环境、课表设置与表单、考试设置、PU 账户设置、公告订阅开关和电费宿舍绑定等分组。

「圆角自适应」开关仅在 Android 显示，位于「我的 → 设置 → 外观」分组的「深色模式」下方，默认开启，无副标题。开启时复用 Flutter 3.47.4 的 `MediaQuery.displayCornerRadiiOf(context)` 读取当前窗口的屏幕圆角，不改原生代码，不新增插件或平台通道。

只保留有限且大于零的读数。若至少有一个有效值，取这些值的中位数并限制在 `[12, 24]dp`，即 `r = clamp(medianPositive(corners), 12, 24)`。此时 **`card = settingsGroup = r`**，普通卡片与所有设置分组共用这一个值。

在 `MaterialApp.router(builder: ...)` 内层的 `Theme` 注入 `AppRadii`，位置在 `Navigator`、根 `Overlay` 和分栏局部 `MediaQuery` 清零逻辑之上，保留原有主题缓存键。Windows 不读取屏幕圆角、不创建通道、不注册监听、不加载圆角偏好，也不显示开关。

`AppRadii` 的固定语义常量仅有弹窗的 `dialog = 24` 和提示条的 `snackBar = 16`，不随屏幕圆角变化。小公交拓扑图的轨道、胶囊和车身，地图几何、HUD 和工具按钮，课表周视图的 `cellRadius` 与桌面小组件预览，宫格图标、图标裁剪预览、图表分段与 Tooltip、底栏与顶栏、WebView、整页预测性返回裁切均不套用卡片圆角。

无特殊设计要求，禁止各小程序自行管理圆角。小程序只从 `core/` 获取圆角，不得为此引入 `shell/` 或其他小程序。保留 `MiuixSquircleBorder`、`DecoratedSliver`、`MapSurface` 等原有组件和几何轮廓，只替换圆角数值来源。

## 统一门户身份接口

小程序只通过 `core/auth/portal_identity.dart` 的 `PortalIdentity` 查询当前身份。仅判断绑定调用 `isBound()`，获取学号调用 `studentId()`，同时需要两者时调用 `read()`。接口复用 `PasskeyStore` 的缓存和并发读取，不维护另一份状态。凭据只在认证层使用。

## 调试环境与网络 Mock

Debug 包首次启动时，可切换的业务默认使用固定的 HTTPS 调试服务 `https://app-dev.duohuo.org.cn`。在「我的 → 设置 → 调试环境」选择全局来源和单个模块的覆盖来源，应用并重启后生效。来源只保存在本机。服务端管理模拟绑定、故障、延迟和各模块的合成数据。服务不可用时模拟请求报错，不切到真实接口。非 Debug 构建只访问真实业务。

- 客户端沿用系统时间。调试服务返回的日期仅作为业务数据，教务当前学期在服务端单独选择。
- 启动时只要有一个门户模块使用 Mock，就按服务端绑定状态写入或删除本地 Passkey。合成账号使用测试学号，不含有效私钥。PU 选择 Mock 时写入本地 PU 会话。登录态会覆盖原值，切换来源不会还原。混合模式下各门户模块使用同一身份，访问真实服务需要有效登录态。
- 所有业务 HTTP 请求从核心层发出。门户接口在建立会话前选择来源，公开校园请求走 `CampusTransport.stateless`（底层基于 `vpnDio`），图书馆借阅经 `PortalSession`（`CampusTransport.authenticated`）使用同一校园传输；PU、小公交与第三方图书封面使用 `direct_dio.dart` 中各自的公网直连工厂。首页公告等自有服务使用 `createOwnedApiDio`。校园地图沿用原有调试限制，体测、学习通保留原 WebView。
- 模拟请求只转交必要的查询参数，调试服务按原解析器所需的 JSON 或 HTML 返回。真实与模拟共用缓存目录、键名、刷新节流和课表联动。切换来源后可能先看到上一来源的数据，成功刷新后再更新。模拟请求不携带真实账号凭据。测试通知仅由本机手动触发。

## 自有服务与隐私同意

应用公告、应用更新（`kUpdateEndpoint`）、贡献者名单和课表 WakeUp 分享通过 `lib/core/network/owned_api_client.dart` 的 `createOwnedApiDio()` 访问 `api_endpoints.dart` 配置的 HTTPS 端点，不复用门户 Cookie。

首次启动会由 `PrivacyConsent`（`lib/core/privacy/privacy_consent.dart`）弹出隐私政策同意框，设置页里支持撤回（带 10 秒倒计时）和重新同意；`PRIVACY.md` 收集范围变动时递增 `kPrivacyPolicyVersion` 重新询问（v1→v2 仅扩展 Windows 端采集范围，Android 端跳过本次提示并静默升至 v2）。协议版本为 `X-Client-Metadata-Version: 2`，不同选择下发往社团自有服务的请求头如下：

| 用户选择 | `X-Client-ID` / `X-Client-ID-Type` | 系统版本 / 构建号（`X-OS-Version` / `X-OS-Build`） | 厂商系统（仅 Android） |
|---|---|---|---|
| 同意 | Android 为 SSAID 派生的 `ssaid_sha256_v1`；Windows 为注册表 `MachineGuid` 派生的 `machine_guid_sha256_v1` | 真实值（Android 为系统版本与 SDK；Windows 为系统版本与 NT Build） | 真实值（含鸿蒙 ANCO 兼容层识别） |
| 拒绝 | 本地随机 UUID（`random_uuid_v1`） | `anonymous`（不发 `X-OS-Build`） | `anonymous` |
| 未选择 | 不发送 | 不发送 | 不发送 |

应用版本、渠道（`APP_CHANNEL`，本地默认为 `dev`）以及 Android 包名（Windows 不发送 `X-App-Package`）在三种状态下都会发送，用于公告按 `versionCode` 筛选；仅在同意后才调用原生通道采集设备标识与系统信息。具体说明见 [隐私说明](../PRIVACY.md)。

## 校园 VPN 与连接池

访问校内接口优先使用 `lib/core/auth/campus_transport.dart` 的 `CampusTransport.stateless()`（无门户 Cookie，自动装配 70 秒 `VpnPreparationInterceptor` 与 `AiaTrustInterceptor` 证书补链）或经 `PortalSession` 使用 `CampusTransport.authenticated()`；仅底层或特殊场景直接使用 `lib/core/network/vpn_dio.dart` 的 `vpnDio()`，不要自己管理隧道或改全局 Dio：

```dart
final transport = CampusTransport.stateless(
  options: BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 20),
  ),
);
try {
  final response = await transport.get(Uri.parse(url));
} finally {
  transport.close(force: true);
}
```

`vpnDio()` 区分短时传输建连超时（`BaseOptions.connectTimeout`）与隧道冷启动/恢复准备超时（`preparationTimeout`，默认 70 秒），避免短 `connectTimeout` 提前截断 VPN 启动。自己创建的 `CampusTransport` / `vpnDio` 用完要 `close()`，外部注入的不要在内部关闭。

### 传输连接池隔离（`CoreHttpPools`）

`lib/core/network/shared_http_pool.dart` 的 `CoreHttpPools` 按信任域与安全边界维护五个进程级底层连接池，只共享 TCP/TLS 连接池，各业务仍保留独立的 `Dio`、拦截器、CookieJar、超时与关闭生命周期（关闭单个客户端仅释放自身句柄，不误杀同池其他业务）：

- `ownedApi`：社团自有服务（天气/公告/更新/贡献者/头像/课表分享），系统根证书，无门户 Cookie；
- `directPublic`：直连公网外部出口（PU/小公交/第三方图书封面），系统根证书，与自有服务及校园 VPN 隔离；
- `campusBootstrap`：CAS 与 VPN 控制器直连引导出口，共用 `AiaTrust.shared` 证书上下文；
- `campusVpnDefault`：默认 `vpnDio()` 校园通道（系统默认根证书）；
- `campusVpnTrusted`：`CampusTransport` 校园通道（共用 `AiaTrust.shared` 证书上下文）。

### 校内直连探测与无感重放

全局已启用 `CampusNetworkProbe`（`lib/core/network/campus_network_probe.dart`）校内直连探测：

- 通过 150ms HTTP 探针识别校园网（仅移动数据 0ms 短路为校外，同一网络世代内缓存 60 秒并单飞合流）；确认在校时校验门户绑定后直连，校外或未知时走 VPN。
- `app.dart` 监听网络切换与前后台切换：切网或回前台时立即递增网络世代、作废探针缓存并关闭旧直连连接池，经 400ms 防抖驱动 `VpnGateway.networkChanged()` 自动探活或恢复；切回校内且无活跃在途 VPN 请求时由 `VpnGateway.stopForDirect()` 主动释放空闲隧道。
- `VpnIdempotentRetryInterceptor` 默认对未显式标 `idempotent: false` 且非流式请求重放一次（支持 `FormData.clone()`）。`CampusTransport.get()` / `PortalHttp.get()` 默认 `idempotent: true`，而一次性 CAS/子系统票据落地、`CampusTransport.options()`、`PortalHttp.options()` 及 `post()` 均保守默认 `idempotent: false`。
- 直连传输失败时立即作废探针缓存、按代次摘除旧直连池并自动切 VPN 重放；非强制 VPN 传输失败时先作废旧隧道，重放前按最新探针选路决定直接走校内直连还是重建新隧道（切回校内时不二次拉起隧道）。
- 客户端级 `forceVpn: true` 或单次请求 `Options(extra: {forceVpnKey: true})` 在准备、预补链、传输与重放阶段均强制走 VPN，绝不降级直连。

底层由 `VpnGateway`（`vpn_gateway.dart`）维护连接状态机（`VpnDisconnected` / `VpnConnecting` / `VpnReady` / `VpnDraining`）。首次真正需要隧道时才加载 Rust 动态库并用本机 Passkey 认证，因此前提是已绑定统一门户。

Rust 引擎每次建立隧道时在 `127.0.0.1` 随机端口开一个本机代理，同一端口按首字节区分协议：`0x05` 走 SOCKS5（无认证、仅 CONNECT，支持域名和 IPv4，域名经隧道内 DNS 解析），其余按 HTTP CONNECT。代理不设口令，完全信任本机。隧道内最多同时 128 条目标连接，名额用尽时按各自协议答复（HTTP 503 / SOCKS5 REP 0x01）；尚未发出请求的握手连接另限 32 条、5 秒超时。

### WebView 与校园 VPN

WebView 不经过 Dio，要走 VPN 需由 `lib/core/network/campus_web_vpn.dart` 的 `CampusWebVpn` 把 Android WebView 代理（`ProxyController`，由 `WebProxyPlugin.kt` 桥接）指向上述本机 SOCKS5 端口。该代理对整个进程生效，因此按栈顶为准：

- 每个 WebView 页面打开时 `register`，加载前 `await prepare()`，销毁时 `release()`。栈顶页面要求访问校内资源（`useCampusVpn: true`）时，先由 `CampusNetworkProbe` 探测网络：确认在校且已绑定统一门户时清除代理走校内直连，并调用 `VpnGateway.stopForDirect()` 释放不再需要的空闲隧道；校外或未知时拉起隧道并下发本机 SOCKS5 代理。出栈后按新栈顶重新同步代理设置。
- 订阅 `CampusNetworkProbe.onEpochChanged` 实现切网/回前台双向切换：离校切至校外时自动重新拉起隧道并下发 SOCKS5 代理，回到校内时校验绑定后切回直连并释放空闲隧道。
- 不走校园通道的页面也必须登记，否则会沿用下层页面的代理。门户绑定页固定直连：VPN 认证依赖门户绑定，绑定页走 VPN 会互相卡死。
- 当前登记：H5 小程序按 `useCampusVpn`，公告详情的 WebView 兜底走校园通道，公告外链页和门户绑定页直连；校园地图三维模型页只访问本机回环代理，不登记。
- 代理设置在单条队列中串行执行；隧道重建后端口变化会自动重新下发。前台的可恢复失效（引擎退出、探活失败、网络恢复、回到前台）由协调器以遵守后台退避的方式重连；断网和解绑等主动停止不重连，页面显示错误页和「重试」。
- 走 VPN 时页面内全部请求（含第三方资源）都经隧道发出；非校内环境下隧道失效期间保留旧代理设置，请求直接失败，不会悄悄改走直连。直连页出栈恢复下层校园页时若仍需隧道且已失效，前台自动重连，处于后台或此前主动停止时显示错误页；校园页不在栈顶时调用 `prepare()` 会报错而不是按直连加载。
- 上层直连页位于栈顶期间，下层未销毁的 VPN 页的后台请求会临时走直连（Android 进程级代理的固有限制）。系统 WebView 不支持代理覆盖时显示错误页；iOS 尚未实现原生桥接，同样按不支持处理。
- **Windows WebView2 隔离与单端口回环中继**：Windows 端不动态创建 `campus-<port>` 目录，而是由进程级单端口回环 SOCKS5 中继（`lib/core/network/windows_web_proxy_relay.dart` 的 `WindowsWebProxyRelay`）固定监听 `127.0.0.1:<relayPort>`，校园通道的 `campus` Profile 环境永久指向该固定端口。路由状态采用三态 `CampusWebRoute`（`Blocked` / `Direct` / `Proxy(port)`）：未就绪、VPN 断连、切网探测窗口或权限撤销时立即切为 `Blocked` 并断开存量连接，端口热切换时同样断开旧连接并切到新端口，严格 fail-closed；页面未离 `Blocked` 前由门控阻止启动 WebView2。各业务页面的 Profile、JS Bridge 源白名单、导航白名单与 DevTools 策略统一由调用方通过 `WindowsWebViewPolicy` 搭配 `WindowsWebViewPlatform.bindCampus(...)` 或 `configure(...)` 声明（核心层仅保留登出清 Cookie 所需的默认可清理 Profile 清单）。
- **WebView 原样呈现原则**：所有 WebView（H5 小程序、公告、门户登录、PU、校园地图等）必须按原样提供，禁止向第三方或校内网页注入 CSS 或脚本改写网页样式与 DOM。

## 日志与诊断

debug 和 release 构建都在本机留存完整脱敏诊断日志，不自动上传。业务写法、自动采集范围、脱敏规则与存储轮转见 [日志与诊断](logging.md)。

## 许可证与依赖

项目按 AGPL-3.0 发布，不能打包闭源的 Google Play Services（`com.google.android.gms`）和 ML Kit（`com.google.mlkit`）：扫码用 `flutter_zxing`，定位用原生 `LocationManager`（`DeviceLocationPlugin.kt`），`android/gradle.properties` 关闭了 `maplibre_gl.playServicesLocation`，`android/app/build.gradle.kts` 全局排除了上述两个 group。

「开源许可」页由 Flutter 自动汇总 Dart 依赖的 LICENSE；Rust（`native/vpn`）、Android Gradle 依赖以及 Flutter 插件内置原生库的许可证在 Android 构建期由 Gradle 自动生成到 APK 的 `assets/native_licenses.txt`，无需手工维护。

## 测试

`test/` 下现有 60 多个测试文件，主要分三类：

- 纯单元测试（`test()`）：覆盖课表解析/合并/diff/调课/提醒、统一门户登录与会话复用（`portal_session_test.dart`、`portal_cookie_manager_test.dart`、`portal_binding_test.dart`、`mini_apps_auth_recovery_test.dart`）、宽屏布局计算（`wide_layout_test.dart`）、学习卡片注册与刷新分发（`study_models_test.dart`）、校园地图代理与逻辑、日志脱敏与轮转等。
- Widget 测试（`testWidgets()`）：覆盖核心交互、状态流转、隐私与权限门禁、主题对比度以及窄屏溢出（如 `widget_test.dart`、`dark_theme_test.dart`、`study_pages_test.dart`）。
- Rust 与 FFI 测试：`native/vpn` 下的 `cargo test` 以及加载宿主机 `libnuist_vpn` 动态库的 `vpn_dio_test.dart` 等。

注意 `test/widget_test.dart` 用 `findsOneWidget` 断言了页面上的模块名称，新增小程序时 `label` 不要和已有模块重名。

## 已知架构债

1. 依赖方向目前只用 CI 强制检查了 `mini_apps/*` 一侧，`shell/*` 的解耦和 `core/` 准入仍靠人工 review。
2. `PasskeyTransfer` 等少量鉴权辅助类还缺单元测试（`PortalSession`、`NuistLogin`、`PortalCookieManager` 等主链路已补齐）。

## 相关文档

- [新增一个小程序](mini-app-guide.md)
- [统一门户登录](portal-auth.md)
- [校园地址与密钥](configuration.md)
- [日志与诊断](logging.md)
- [路线图](roadmap.md)
