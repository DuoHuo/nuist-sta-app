# 贡献指南

欢迎参与 NUIST++。项目采用「壳 + 注册表 + 小程序」的结构，各个功能模块可以独立开发，最后在注册表登记一行就能接入主应用。

本文主要写本地开发、测试、提交和发版会用到的约定，架构设计和底层细节放在 [docs/](docs/) 下。

## 环境要求

- Flutter `3.47.4`（stable），Dart SDK `^3.13.3`
- JDK `21`（推荐 Temurin；Android Gradle 构建用，Kotlin/Java 字节码目标为 17）
- Android SDK 与 NDK，`minSdk = 26`（Android 8.0+），NDK 版本跟随工程配置；仅支持 `arm64-v8a` 真机或 arm64 模拟器，不支持 x86 模拟器
- Rust `1.90.0`，通过 `rustup` 安装（首次进入 `native/vpn` 运行 `cargo --version` 时会按 `rust-toolchain.toml` 自动安装对应工具链和 `aarch64-linux-android` target）
- Windows 本机跑 Rust 测试还需要 Visual Studio C++ Build Tools 和 Windows SDK

拉取依赖并检查版本：

```bash
flutter --version
flutter pub get
```

### 本地包名与调试签名

本地构建的包名固定带 `.debug` 后缀（`dev.duohuo.nuist_sta_app.debug`），`debug` 和 `release` 都一样，方便和正式版共存。不要通过 `APP_ID_SUFFIX` 或改 `android/app/build.gradle.kts` 去掉后缀，也不要在本地传 `APP_CHANNEL=release`——正式包名和 `release` 渠道只由 GitHub Actions 发版流程注入。

本地统一用仓库里的团队调试签名 `android/app/debug-team.keystore`（keystore 密码、别名 `androiddebugkey`、key 密码都是 Android 默认值 `android`）。不要换成个人签名，否则同设备上的调试包无法直接覆盖安装。

## 运行、构建与测试

```bash
flutter run
flutter test
flutter build apk --target-platform android-arm64
```

构建 Android APK 时，Gradle 会自动调用 NDK 从源码编译并打包校园 VPN 动态库。

### Rust 与 FFI 测试

进入 `native/vpn` 执行 Rust 命令，确保用到 `rust-toolchain.toml` 固定的版本：

```bash
cd native/vpn
cargo test --locked --target-dir ../../build/rust-host
cargo build --locked --target-dir ../../build/rust-host
cd ../..
```

第二条命令会编出宿主机动态库，用来跑默认跳过的真实 FFI 测试（连的是本地合成网关，只验证协议和 FFI，不依赖学校真实 VPN）：

```bash
# Linux
flutter test --dart-define=VPN_NATIVE_LIBRARY=build/rust-host/debug/libnuist_vpn.so

# Windows
flutter test --dart-define=VPN_NATIVE_LIBRARY=build/rust-host/debug/nuist_vpn.dll

# macOS
flutter test --dart-define=VPN_NATIVE_LIBRARY=build/rust-host/debug/libnuist_vpn.dylib
```

## 项目结构

```text
lib/
├── core/               # 壳与小程序共用的能力（统一门户、VPN、日志、主题、布局、导航）
├── shell/              # 首页、学习、我的、公告、更新等主壳
├── mini_apps/          # 每个小程序一个目录
│   └── registry.dart   # 全量注册表，增删模块通常只改这里
├── app.dart            # MaterialApp.router、主题和全局生命周期
└── router.dart         # go_router 路由表
```

开发新模块先看 [新增一个小程序](docs/mini-app-guide.md) 和 [架构说明](docs/architecture.md)。几条基本边界：

- `lib/mini_apps/<app>/` 只能依赖 `lib/core/` 和第三方包，不能 import `lib/shell/` 或其他小程序（CI 会检查）。
- 页面跳转用 `AppNavigation.push(context, '/apps/<id>')`，返回用 `AppNavigation.pop(context, result)`，不要用 `go`。
- 需要登录的接口统一走 `PortalSession`，不要自己写登录流程。
- Store 的读写都必须 `try/catch`，失败时退化为没有缓存，避免无平台通道的 widget 测试报错。

## 代码约定

- 格式遵循 `dart format` 默认风格；`lib/` 内部用相对路径 import；注释和公开 API 文档写中文，公开类与方法加 `///`。
- 取色一律用 `AppPalette.of(context)`，不要直接引用 `AppColors` / `AppColorsDark`，也不要假定界面一定是浅色。
- 普通卡片与设置分组分别取 `AppRadii.of(context)` 的 `card` 和 `settingsGroup`（默认 `12dp`、`16dp`，Windows 始终用默认值）。Android 自适应生效时两者取同一值。固定语义常量只用 `AppRadii.dialog` 和 `AppRadii.snackBar`。无特殊设计要求不得自行管理圆角，见[全局卡片圆角与屏幕自适应](docs/architecture.md#全局卡片圆角与屏幕自适应)。
- Controller 用 `ChangeNotifier` 单例和幂等的 `ensureStarted()`；API 层管网络和解析，Store 层管本地 JSON，页面层只管展示和交互。
- 日志统一用 `AppLog`，不要直接调 `print`、`debugPrint` 或 `developer.log`。
- 不引入遥测、崩溃上报或统计 SDK；除学校系统和现有非学校出口（社团自有服务、校园地图后端、小公交公开服务）外，新增外联先和维护者确认，且非学校出口不能带凭据、Cookie 或学号。
- 项目采用 AGPL-3.0，不能引入闭源的 `com.google.android.gms` 和 `com.google.mlkit`。增删或升级依赖前在 PR 里说明理由，并一并提交 `pubspec.lock`（Rust/Gradle/插件内置原生库的许可证在 Android 构建期自动生成，无需手工维护），不要顺手跑 `flutter pub upgrade`。

## 日志写法

入口在 `lib/core/logging/app_log.dart`：

```dart
static final _log = AppLog.logger('free_classroom.controller');

await _log.operation(
  'query',
  () async {
    // 内部的 API、Store 和重试会自动归到同一个 Trace 下
  },
  fields: {'force': force},
);
```

日常写业务代码注意几件事：

- 一次用户操作或后台同步建一个 `operation`（Trace），不要给组件重建、滚动或普通点击建 Trace。
- 按语义选级别：`DEBUG` 记缓存命中和内部重试，`INFO` 记主要操作完成和耗时，`WARNING` 记可恢复失败或降级，`ERROR` 记业务中断和关键保存失败，`FATAL` 留给未捕获异常。
- 跨层包装异常时实现 `DiagnosticError`，带上原始 `cause` 和 `stackTrace`；降级、跳过或取消用 `outcomeForResult` / `AppLog.reportOutcome` 显式上报。
- 网络客户端挂载 `installHttpDiagnostics` 后会自动做脱敏采集，API 层不用再手动打印响应体，也不要输出未脱敏的 Cookie、Token、学号、成绩或私钥。
- 在「关于」页连续点击 5 次版本号可以解锁诊断入口，在「设置 → 诊断与日志」中查看、导出或清除（不会自动上传）。

脱敏规则、存储轮转和采集边界见 [日志与诊断](docs/logging.md)。

## 提交前检查

本地提交前建议跑完这几条：

```bash
dart format lib test
flutter analyze
flutter test
cd native/vpn && cargo test --locked --target-dir ../../build/rust-host && cd ../..
```

CI（`.github/workflows/ci.yml`）会并行跑三个任务：`rust-test`、`flutter-test`（含依赖方向检查、敏感字面量扫描、图标一致性校验、本机 VPN 动态库编译、格式化、静态分析与 FFI 测试）和 `build-debug-apk`。

纯 Markdown 改动会跳过 `ci.yml`，但仍会走 `commit-lint.yml` 检查提交格式和身份。

## Commit 规范

一个 commit 只做一件事，格式为：

```text
<type>(<scope>): <中文摘要>
```

`scope` 可省略，用 `kebab-case` 或 `snake_case`，涉及多个模块时用逗号加空格分隔（例如 `fix(bulletin, campus-map): ...`）。

### 允许的 `type`

| type | 用途 | 进入 Release Notes |
|---|---|---|
| `feat` | 新功能或用户可感知的改进 | 是 |
| `fix` | 修复问题 | 是 |
| `docs` | 只改文档 | 是 |
| `refactor` | 不改变行为的重构 | 否 |
| `perf` | 性能优化 | 否 |
| `test` | 只改测试 | 否 |
| `style` | 格式化等不影响逻辑的改动 | 否 |
| `build` / `ci` | 构建、依赖或 CI 配置 | 否 |
| `chore` | 其他维护工作（`chore(release)` 仅发版用） | 否 |
| `revert` | 回滚提交 | 否 |

常用 `scope` 按模块取名即可，例如 `timetable`、`campus-map`、`bulletin`、`electricity`、`free-classroom`、`library`、`sunshine-run`、`score`、`academic`、`labor`、`innovation`、`auth`、`vpn`、`portal-bind`、`shell`、`navigation`、`ui`、`update`、`announcement`、`logging`、`android`、`workflow`。

摘要用中文说清变化，末尾不加句号（`.` 或 `。`）；长度不超过 20 个字符时不强制中文（例如 `chore: release v0.3.2`）。分支名建议用 `<type>/<简述>`，默认从 `main` 切出并通过 PR 合并。

```text
feat(free-classroom): 支持按楼层筛选
fix(electricity): 修复只有一条记录时折线图不显示
docs: 更新贡献指南与架构说明
```

## AI 辅助开发

可以使用 AI 工具辅助写代码，但提交的作者和责任人始终是开发者本人：

- `git config user.name` 和 `user.email` 必须使用个人真实身份，不能包含 `codex`、`claude`、`copilot`、`cursor`、`gemini`、`devin` 或 `@local` 等字样。
- commit 信息、PR 标题与正文不要加 `Co-Authored-By: <AI>`、`Generated with ...`、`Claude-Session:` 等署名。
- AI 代理在本仓库工作的完整约束见 [AGENTS.md](AGENTS.md)。以上身份和署名规则由 `.github/workflows/commit-lint.yml` 自动检查。

## PR 与安全

- 一个 PR 只处理一个主题，标题按 Commit 规范填写，正文写清动机、改动点、测试结果和已知限制。
- 发现安全漏洞请私下联系维护者，不要发公开 Issue。
- 不要把签名密钥、`*.nuistkey`、Cookie、`.env` 或真实个人数据提交到仓库。
- 测试夹具必须脱敏，mock 学号统一用 `202512340001`（CI 学号守卫唯一放行的 12 位数字）。
- 校内域名、IP 和内置密钥禁止明文写入源码或文档，统一 hex 编码放在 `lib/core/config/campus_config.dart`，见 [校园地址与密钥](docs/configuration.md)。

## 发版

仅维护者操作，由 `.github/workflows/build-release.yml` 完成：

1. **推 tag 自动发版**：把 `pubspec.yaml` 的 `version` 改为 `x.y.z+N`（递增 `N`），提交 `chore(release): vX.Y.Z`，再打 tag 推送：`git tag vX.Y.Z && git push origin main vX.Y.Z`。工作流会自动去掉 `.debug` 后缀、注入 `APP_CHANNEL=release` 做混淆构建，并按 commit 前缀生成 Release Notes 发布。
2. **手动触发（`workflow_dispatch`）**：在 GitHub Actions 页面手动运行 `Build Release`，可选 `dev` 或 `release` 渠道；选 `release` 时只能在 `main` 分支执行，且要填指向当前提交的已有 tag。

## 相关文档

- [架构说明](docs/architecture.md)
- [新增一个小程序](docs/mini-app-guide.md)
- [统一门户登录](docs/portal-auth.md)
- [校园地址与密钥](docs/configuration.md)
- [日志与诊断](docs/logging.md)
- [路线图](docs/roadmap.md)
