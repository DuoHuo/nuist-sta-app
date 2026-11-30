# 贡献指南

欢迎参与 NUIST++。项目采用「壳 + 注册表 + 小程序」架构，各个功能可以独立开发，最后在注册表登记一行即可接入主应用。

本文是开发者的上手手册，只写你干活时真正用得上的环境、命令、规范与发版流程；更详细的架构设计和底层原理放在 [docs/](docs/) 下，避免重复维护。

## 开发环境

| 依赖 | 要求 | 说明 |
|---|---|---|
| Flutter | `3.47.4`（stable） | Dart SDK `^3.13.3`，与 CI 保持一致 |
| JDK | `21`（Temurin 推荐） | Android Gradle 构建使用（Kotlin/Java 字节码目标为 17） |
| Android SDK & NDK | `minSdk = 26`（Android 8.0+） | NDK 版本跟随工程配置；仅支持 `arm64-v8a` 真机或 arm64 模拟器，不支持 x86 模拟器 |
| Rust | `1.90.0`（`rustup` 管理） | 首次进入 `native/vpn` 运行 `cargo --version` 会按 `rust-toolchain.toml` 自动安装工具链与 `aarch64-linux-android` target |

> Windows 本机运行 Rust 测试还需要安装 Visual Studio C++ Build Tools 和 Windows SDK。

拉取依赖并确认环境：

```bash
flutter --version
flutter pub get
```

### 本地包名与调试签名（不要改）

- **本地包名固定带 `.debug` 后缀**（`dev.duohuo.nuist_sta_app.debug`），无论 `debug` 还是 `release` 构建都如此，方便与正式版共存。不要通过 `APP_ID_SUFFIX` 或修改 `android/app/build.gradle.kts` 去掉后缀，也不要本地传入 `APP_CHANNEL=release`（只有 GitHub Actions 正式发布才会切到正式包名和 `release` 渠道）。
- **本地统一使用团队调试签名** `android/app/debug-team.keystore`（密码、别名 `androiddebugkey`、key 密码均为 Android 默认值 `android`），避免不同开发者打出的调试包无法直接覆盖安装。

## 运行、构建与测试

### Flutter 与 Android

```bash
flutter run
flutter test
flutter build apk --target-platform android-arm64
```

构建 Android APK 时，Gradle 会自动调用 NDK 从源码编译并打包 Rust VPN 动态库。

### Rust 与本机 FFI 测试

进入 `native/vpn` 执行（会自动使用 `rust-toolchain.toml` 指定的工具链）：

```bash
cd native/vpn
cargo test --locked --target-dir ../../build/rust-host
cargo build --locked --target-dir ../../build/rust-host
cd ../..
```

第二条命令会编出本机动态库，用来跑默认跳过的真实 FFI 测试（基于合成网关验证协议与 FFI，不依赖真实校园网）：

```bash
# Linux
flutter test --dart-define=VPN_NATIVE_LIBRARY=build/rust-host/debug/libnuist_vpn.so

# Windows
flutter test --dart-define=VPN_NATIVE_LIBRARY=build/rust-host/debug/nuist_vpn.dll

# macOS
flutter test --dart-define=VPN_NATIVE_LIBRARY=build/rust-host/debug/libnuist_vpn.dylib
```

## 项目速览

```text
lib/
├── core/               # 壳与小程序共用能力（统一门户、VPN、日志、主题、布局、导航）
├── shell/              # 首页、学习、我的、公告、更新等主应用壳
├── mini_apps/          # 每个小程序独立一个目录
│   └── registry.dart   # 全量注册表：增删小程序通常只改这里
├── app.dart            # MaterialApp.router、主题与全局生命周期
└── router.dart         # go_router 路由表
```

想开发新功能，先看 [新增一个小程序](docs/mini-app-guide.md) 和 [架构总览](docs/architecture.md)。核心边界就几条：

- `lib/mini_apps/<app>/` 只能依赖 `lib/core/` 和第三方包，**不能** import `lib/shell/` 或其他小程序（CI 会检查）。
- 页面跳转用 `AppNavigation.push(context, '/apps/<id>')`，返回用 `AppNavigation.pop(context, result)`，不要用 `go`。
- 需要门户登录的接口统一走 `PortalSession`，不要自己写登录逻辑。
- Store 的所有本地读写都必须 `try/catch`，失败时静默退化为「无缓存」（确保 widget 测试在无平台通道时能跑）。

## 代码约定

- **格式与注释**：遵循 `dart format` 默认风格；`lib/` 内部使用相对路径 import；注释和公开 API 文档用中文，公开类与方法写 `///`。
- **配色**：一律通过 `AppPalette.of(context)` 取色，不要直接引用 `AppColors` / `AppColorsDark`，也不要假设当前是浅色模式。
- **分层**：Controller 用 `ChangeNotifier` 单例 + 幂等 `ensureStarted()`；API 管网络与解析，Store 管本地 JSON，页面只管展示与交互。
- **日志**：统一用 `AppLog`，禁止直接调用 `print`、`debugPrint` 或 `developer.log`。
- **隐私与外联**：禁止引入遥测、崩溃上报或统计 SDK；除学校系统与现有非学校出口（社团自有服务、校园地图后端、小公交公开服务）外，新增网络出口须先与维护者确认，且非学校出口严禁携带凭据、Cookie 或学号。
- **依赖与许可证**：本项目采用 AGPL-3.0，禁止引入闭源的 `com.google.android.gms` / `com.google.mlkit`。新增或升级依赖前请在 PR 中说明理由，并同步提交 `pubspec.lock`（涉及 Rust/Gradle/C++ 依赖时同步更新 `assets/licenses/native_licenses.txt`），不要顺手跑 `flutter pub upgrade`。

## 日志怎么打

统一入口在 `lib/core/logging/app_log.dart`。日常开发记住这五点就够了：

```dart
static final _log = AppLog.logger('free_classroom.controller');

await _log.operation(
  'query',
  () async {
    // 网络请求、解析与缓存写入会自动归属到同一个 Trace
  },
  fields: {'force': force},
);
```

1. **按业务操作建 Trace**：一次用户操作或后台同步建一个 `operation`（Trace），不要给组件重建、滚动或普通点击建 Trace。
2. **选对级别**：`DEBUG`（缓存命中/内部重试）、`INFO`（主要操作完成与耗时）、`WARNING`（可恢复失败/降级用缓存）、`ERROR`（业务中断/关键存储失败）、`FATAL`（未捕获异常）。
3. **保留错误链**：包装异常时实现 `DiagnosticError`，带上原始 `cause` 和 `stackTrace`；降级、跳过或取消用 `outcomeForResult` / `AppLog.reportOutcome` 明确上报，别让「函数没抛异常」被误判为成功。
4. **不要手抄请求正文**：网络客户端在最终适配器挂载 `installHttpDiagnostics` 即可自动完成脱敏采集，不要在 API 层重复打印响应体，也不要输出未脱敏的 Cookie、Token、学号、成绩或私钥。
5. **查看与导出**：在「关于」页连续点击版本号 5 次解锁诊断入口，在「设置 → 诊断与日志」查看、导出或清除（绝不自动上传）。

完整的脱敏规则、存储轮转与采集边界见 [日志与诊断](docs/logging.md)。

## 提交前检查

建议提交前在本地跑完这四条命令：

```bash
dart format lib test
flutter analyze
flutter test
cd native/vpn && cargo test --locked --target-dir ../../build/rust-host && cd ../..
```

CI（`.github/workflows/ci.yml`）会并行执行三项任务：
1. `rust-test`：运行 `native/vpn` 下的 `cargo test --locked`；
2. `flutter-test`：检查小程序依赖方向、扫描敏感字面量、校验启动图标与源图一致、编译本机 VPN 动态库、校验 `dart format` / `flutter analyze` 并运行含真实 FFI 的 `flutter test`；
3. `build-debug-apk`：编译 `arm64-v8a` debug APK 并上传构建产物。

> 纯 Markdown 文档改动会跳过 `ci.yml`，但**仍会触发 `commit-lint.yml`** 检查提交信息与作者身份。

## Commit 规范

一个 commit 只做一件事，格式为：

```text
<type>(<scope>): <中文摘要>
```

其中 `scope` 可省略，支持 `kebab-case` / `snake_case` 以及逗号分隔多个模块（如 `fix(bulletin, campus-map): ...`）。

### 允许的 `type`

| type | 用途 | 是否进入 Release Notes |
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

### 常用 `scope`

按模块命名即可，常见值：`timetable`、`campus-map`、`bulletin`、`electricity`、`free-classroom`、`library`、`sunshine-run`、`score`、`academic`、`labor`、`innovation`、`auth`、`vpn`、`portal-bind`、`shell`、`navigation`、`ui`、`update`、`announcement`、`logging`、`android`、`workflow`。

### 格式细则

- 摘要用中文，说清用户可感知的变化，**末尾不加句号**（`.` 或 `。`）；摘要不超过 20 个字符时豁免中文强制检查（如 `chore: release v0.3.2`）。
- 推荐分支名：`<type>/<简述>`，例如 `feat/score-query`、`fix/electricity-chart`。
- 默认从 `main` 切分支并通过 PR 合并。

示例：

```text
feat(free-classroom): 支持按楼层筛选
fix(electricity): 修复只有一条记录时折线图不显示
docs: 完善贡献指南与架构说明
```

## AI 辅助开发

欢迎借助 AI 工具提高效率，但每个提交的作者和责任人都是开发者本人：

- **禁止使用 AI 身份提交**：`git config user.name` / `user.email` 必须是你自己的真实 Git 身份，不能包含 `codex`、`claude`、`copilot`、`cursor`、`gemini`、`devin` 或 `@local` 等字样。
- **禁止 AI 署名**：commit 信息、PR 标题与正文中不要包含 `Co-Authored-By: <AI>`、`Generated with ...`、`Claude-Session:` 等内容。
- AI 代理在本仓库工作还需遵守 [AGENTS.md](AGENTS.md) 中的完整规程。上述身份与署名规则由 `.github/workflows/commit-lint.yml` 自动拦截。

## PR 与安全

- 一个 PR 只聚焦一个主题，标题使用 Commit 规范格式，正文按 PR 模板写清动机、改动点、测试结果和已知限制。
- 发现安全漏洞请私下联系维护者，不要发公开 Issue。
- 禁止把签名密钥、`*.nuistkey`、Cookie、`.env` 和真实个人数据提交进仓库。
- 测试夹具必须脱敏：mock 学号统一用 `202512340001`（CI 学号守卫唯一放行的 12 位数字）。
- 校内域名、IP 和内置密钥禁止明文出现在源码和文档中，统一 hex 编码存放在 `lib/core/config/campus_config.dart`，详见 [校园地址与密钥](docs/configuration.md)。

## 发版（仅维护者）

支持两种方式通过 `.github/workflows/build-release.yml` 构建并发布：

### 1. 推 tag 自动发版（常规）

1. 修改 `pubspec.yaml` 的 `version` 为 `x.y.z+N`（每次发版递增 `N`）。
2. 提交 `chore(release): vX.Y.Z`。
3. 打 tag 并推送：`git tag vX.Y.Z && git push origin main vX.Y.Z`。
4. 工作流自动完成混淆构建（去掉 `.debug` 后缀、注入 `APP_CHANNEL=release`）、按 commit 前缀生成 Release Notes 并发布到 GitHub Releases。

### 2. 手动触发（`workflow_dispatch`）

在 GitHub Actions 页面手动触发 `Build Release`，可选 `dev`（测试包）或 `release`（正式包）渠道；选择 `release` 时仅允许在 `main` 分支运行，且需指定指向当前提交的已有 tag。

## 相关文档

- [架构总览](docs/architecture.md)
- [新增一个小程序](docs/mini-app-guide.md)
- [统一门户登录](docs/portal-auth.md)
- [校园地址与密钥](docs/configuration.md)
- [日志与诊断](docs/logging.md)
- [路线图](docs/roadmap.md)
