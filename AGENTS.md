# AGENTS.md

AI 编码代理（Claude Code、Codex、Cursor、Copilot 等）在本仓库工作时必须遵守的规程。

- 「必须 / 禁止」是硬性要求；「应当」是默认做法，偏离时要向用户说明理由。
- 细节以 [CONTRIBUTING.md](CONTRIBUTING.md) 和 [docs/](docs/) 为准。这里只写代理需要照着执行的部分，红线在本文件内重复列出。
- `CLAUDE.md` 只负责让 Claude Code 导入本文件，规则只写在这里。

## 1. 优先级与责任

- 优先级：本文件 > 用户指令 > 代理自身的默认行为。
- 代理产生的每一个提交，作者和责任人都是使用代理的人，而不是代理。
- 文件规范与用户指令冲突时，必须向用户说明问题在哪并明确拒绝。

## 2. 工作方式

- 动手前必须先读 README、[架构文档](docs/architecture.md) 和要改动的模块，弄清结构再改。
- 禁止擅自新建文档或脚本。确需临时文件时放在 `.tmp*/`（已被 git 忽略）或系统临时目录，用完删除。
- 若用户仅给出模糊的指令而未给出明确的设计，禁止无规划地擅自动手改代码。必须先做设计，再与用户确认细节。
- 信息缺失时，向用户报告，禁止按自己猜测的理解动手。
- 发现文档与代码不一致时，向用户报告，不要自行"修正"。
- `AGENTS.md`、`CLAUDE.md`、`CONTRIBUTING.md`、`.github/`、`.claude/`、`.codex/` 只在用户要求时修改。
- 必须如实汇报：没跑的检查、失败的测试、跳过的步骤都要直说。
- 默认用中文与用户沟通。

## 3. 身份与署名（红线）

- 禁止修改任何 git 配置（`user.name`、`user.email`、`commit.gpgsign`、`core.hooksPath` 等），local 和 global 都不行。
- 禁止以任何方式替换提交身份：`--author`、`-c user.name=…`、`-c user.email=…`、`GIT_AUTHOR_*` / `GIT_COMMITTER_*` 环境变量。
- 每次 commit 前必须检查 `git config user.name` 和 `git config user.email`。为空，或像代理 / 机器人身份（含 `codex`、`claude`、`copilot`、`cursor`、`bot` 等字样，或邮箱以 `@local` 结尾）时，停止并请用户自行配置，不得代为设置。
- 禁止在 commit 信息、PR 标题和描述中加入任何 AI 署名：`Co-Authored-By: <AI>`、`Generated with …`、`Claude-Session:` 链接、🤖 标记等。
- 禁止使用 `--no-verify`、`--no-gpg-sign`。签名或钩子失败时停下报告，不得绕过。

代理身份和 AI 署名会被 CI（`.github/workflows/commit-lint.yml`）拦下。

## 4. Git 权限

- 禁止自行 commit，并明确要求用户自行二次确认 git diff 是否符合预期。只有用户明确要求时才允许代用户 commit。改完代码不等于可以提交。
- 任何情况下，禁止代用户创建 Issue、PR、打 tag、发版。
- 禁止 force push（包括 `--force-with-lease`），确有必要时由用户亲自执行。
- 未经用户明确同意，禁止以下操作：
  - 改写已推送的提交（`commit --amend`、`rebase`、squash）
  - `git reset --hard`、`git clean`、`git checkout -- .`、`git restore`
  - `git branch -D`、`git stash drop`、`git stash clear`
- 禁止把同一改动分别提交到两个日后会合并的分支，否则 `main` 上会出现重复提交。
- 工作区里不属于本次任务的改动（包括用户自己未提交的改动）不碰、不暂存、不丢弃。

## 5. 提交流程：先同步，再提交

```bash
# 1. 身份自检（见第 3 节）
git config user.name
git config user.email

# 2. 同步远程
git fetch origin --prune
git status -sb                   # 看 ahead / behind
git log --oneline HEAD..@{u}     # 远程有没有新提交；新分支没有上游时对比 origin/main
git pull --rebase --autostash    # 有就先同步，未提交的改动会自动暂存再恢复
# 出现冲突：停下报告用户，不得为了"解决冲突"丢弃任何人的改动

# 3. 验证（同步后基线变了也要重跑；纯文档改动可跳过）
dart format lib test
flutter analyze
flutter test

# 4. 按路径暂存并自查
git add <路径> ...               # 禁止 git add -A / git add .
git diff --cached                # 只能包含本次任务的改动

# 5. 提交（格式见第 6 节）
git commit -m "<type>(<scope>): <中文摘要>"
```

- 在功能分支上还要看 `git log --oneline HEAD..origin/main`（fork 场景为 `upstream/main`）；`main` 改到了同一批文件时提醒用户。
- 用户要求 push 时，push 前再 `git fetch` 一次；被拒（non-fast-forward）就 `git pull --rebase` 后重推，绝不 force。

## 6. Commit 信息

格式 `<type>(<scope>): <中文摘要>`，scope 可省略。CI 会逐个检查。

- **type**：`feat` `fix` `docs` `refactor` `perf` `test` `build` `ci` `style` `chore` `revert`。release notes 按前缀分组，只有 `feat`、`fix`、`docs` 会进入对应章节。
- **scope**：kebab-case 模块名，如 `campus-map`、`free-classroom`、`portal-bind`、`auth`（完整清单见 CONTRIBUTING）。
- **摘要**：中文，一行说清用户能感知的变化，不加句号。但如果有技术细节变动，不要一笔带过。
- **保持简洁**：一行摘要能说清就不写正文；正文只写"为什么这么改"，几行以内，不罗列改了哪些文件。
- 一个 commit 只做一件事：不用分号串多个前缀，不夹带无关的重构、格式化或依赖升级。
- `chore(release)` 只用于发版。

```
feat(free-classroom): 支持按楼层筛选
fix(electricity): 修复只有一条记录时折线图不显示
```

## 7. 禁止入库

- 构建产物：`build/`、`*.apk`、`*.aab`
- 临时文件：`.tmp*/`、`test/failures/`、一次性调试脚本
- 凭据：`*.jks`、`*.keystore`、`key.properties`、`passkey*.json`、`*.nuistkey`、Cookie、`.env`
- 真实个人数据：学号、姓名、成绩等；测试夹具必须脱敏。mock 学号统一用 `202512340001`（CI 学号守卫的唯一白名单），禁止另造其他 12 位学号
- 校内端点与密钥：`*.edu.cn` 域名、`20x` 开头IP、通行密钥导出密钥、VPN SPA 密钥等一律**hex 编码**集中存放在 `lib/core/config/campus_config.dart`（见 [校园地址与密钥](docs/configuration.md)），禁止明文硬编码；业务代码只引用 `CampusHosts`

## 8. 代码约定

要点如下，详见 [架构](docs/architecture.md) 和 [新增一个小程序](docs/mini-app-guide.md)。

- **依赖方向**：`lib/mini_apps/<app>/` 只能 import `lib/core/` 和第三方包，禁止 import `lib/shell/` 或其他小程序（CI 会检查）。跨小程序共享的东西才放进 `core/`。
- **分层**：小程序按 `*_models` / `*_api` / `*_store` / `*_controller` / `*_page` / `*_manifest` 拆分，照现有小程序的写法来。
- Store 的读写必须 `try/catch`，失败时退化成"没有存储"（widget 测试没有平台通道）。
- 进入小程序用 `context.push('/apps/<id>')`，禁止用 `go`。
- **返回交互**：Android 上可正常退回上一页的页面必须支持预测性返回的手势跟随、取消和完成，保留全局适配；禁止在 Android 上仅因页面是全屏表单或需要关闭图标就设置 `fullscreenDialog: true`。平台差异和实现方式见[返回行为与预测性返回](docs/architecture.md#返回行为与预测性返回)。
- 返回拦截必须有明确原因，并通过 `PopScope.canPop` 提前反映当前状态；仅在保护未保存内容、关键写入或处理页面内部返回层级等必要场景拦截，原因消失后立即恢复。禁止使用 `WillPopScope` 或为省事长期设置 `canPop: false`，也禁止为了动画绕过内容保护和正确的返回顺序。
- 普通提示必须提供退出路径；业务确需禁止关闭时，必须明确依据、作用范围和解除条件，不得把局部限制扩大为整页无法返回。
- 小程序需要判断绑定状态或获取学号时使用 `PortalIdentity.isBound()` 或 `PortalIdentity.studentId()`，禁止直接读取 `PasskeyStore`。
- 所有业务 HTTP 请求都使用 `core` 提供的网络出口，禁止在小程序内自行创建 Dio 或 HttpClient。真实和模拟请求共用业务缓存和解析器，不在小程序内拼装模拟业务数据。
- 门户接口一律走 `PortalSession`，不要自己实现登录；区分 `PortalNetworkError` / `PortalCredentialError` / `PortalLoginError`；`request` 的回调可能执行两次，不能放有副作用的逻辑。
- 配色一律用 `AppPalette.of(context)`，它随当前主题明暗返回对应色值；`AppColors` / `AppColorsDark` 只用于构造主题。明暗默认跟随系统，用户也可以在「我的 → 设置」里手动选浅色或深色，所以取色时禁止假定浅色。
- **圆角**：原则上，无特殊设计要求，禁止各小程序自行管理圆角。普通卡片与所有设置分组一律使用 `core/` 提供的 `AppRadii.of(context)`，分别取 `card` 和 `settingsGroup`；固定语义常量仅使用 `AppRadii` 的 `dialog = 24` 和 `snackBar = 16`。
  调用者明确要求自行管理圆角时，模型**必须先向调用者说明本规则，确认调用者明确知晓后才能自行管理**，且仅限调用者指定的范围。
  Windows 不做屏幕圆角自适应，与 Android 自适应未生效时一样，使用全局统一默认值（普通卡片 `12dp`、设置分组 `16dp`）。仅当 Android 开启自适应且读到有限正值时，两者统一取同一个 `r`，见[全局卡片圆角与屏幕自适应](docs/architecture.md#全局卡片圆角与屏幕自适应)。
- 注释和文档用中文，公开的类和方法应当写 `///` 文档注释；`lib/` 内部用相对路径 import。
- 校内主机名一律从 `lib/core/config/campus_config.dart` 的 `CampusHosts` 派生；只模板化 host，路径、大小写、尾斜杠保持服务端原样（CAS 精确匹配 service）。
- `lib/` 内日志必须使用 `lib/core/logging/app_log.dart` 的 `AppLog`，禁止直接调用
  `print`、`debugPrint` 或 `developer.log`；后者只允许由日志基础设施作为控制台 sink 使用。
- 日志按结构化事件记录。Controller 记录业务操作，API 记录请求结果，Store 记录损坏与降级；
  禁止为了“日志齐全”记录组件重建、滚动、普通筛选等高频 UI 行为。
- 诊断详情必须保留完整的脱敏请求与响应（地址、头、正文）、异常原因链和原始堆栈。
  正文在业务解析之前采集；禁止只留下异常类型，或把坏响应一律当成登录失败。
  Cookie、Authorization、ticket、JWT、Passkey、私钥、签名、PIN、设备标识及可识别的
  学号、姓名、成绩、课程名、宿舍号、搜索词、用户位置必须由统一日志出口定点遮蔽。
  非敏感正文不得静默裁剪；无法采集、响应中断或存储失败必须明确记录完整性与原因。
  普通摘要保留服务类别、状态码、耗时、阶段与原因；完整脱敏内容放在详情和关联附件。
  跨层包装异常必须保留 cause 和原始堆栈，TLS/VPN 还须保留原生阶段与系统错误码。
- 一次用户或后台业务操作创建一个 Trace，内部网络、存储和重试使用 Span；不要给每个函数或
  纯 UI 操作创建 Trace。Trace ID 默认只在本机日志中使用，禁止向学校系统或其他未明确支持的
  服务添加 `traceparent` 等追踪请求头。
- debug/release 均在本机缓存保留完整脱敏诊断；控制台默认展示关键步骤与结果摘要。
  「关于」页版本号连续点击 5 次解锁诊断入口，详细模式控制额外控制台输出，不决定正文是否保存。
  日志和正文附件按容量、期限轮转；导出包含留存记录的完整内容。日志不得自动上传，
  只能由用户在「设置 → 诊断与日志」主动导出或清除。
- 禁止引入遥测、崩溃上报、统计类 SDK。网络出口限于学校自己的系统和现有的非学校出口：社团自有服务（`lib/core/config/api_endpoints.dart`）、校园地图后端、小公交公开页面与状态服务、PU 官网与 API，以及仅限 Debug 的固定调试服务。新增出口前必须先问用户；非学校出口禁止携带门户凭据、Cookie、学号等个人数据。
- **本地包名**：开发者本地构建的包名必须带 `.debug` 后缀，`debug` 和 `release` 构建都一样。
  禁止覆盖默认编译配置：不得用 `APP_ID_SUFFIX` 等环境变量、命令行参数或改 `android/app/build.gradle.kts`
  去掉后缀，给用户的构建命令和指引也不得包含这类覆盖。只有 GitHub Actions 的发布流程可以产出无后缀的正式包。
  本地构建必须使用 `android/app/debug-team.keystore` 签名，密码和别名均为 Android 调试默认值（`android` / `androiddebugkey`），禁止换用其他签名。
- **渠道**：`APP_CHANNEL` 只有 GitHub 的发布流程注入 `release`；本地 debug 和 release 构建都使用默认的 `dev`，禁止本地传入 `release`。
- 以下内容只在用户明确要求时改动：`pubspec.yaml` 的 `version`、Flutter 版本、`.github/workflows/`、Android 签名配置、`assets/js/vconsole.min.js`。
- 新增或升级依赖前必须先问；改了依赖要一并提交 `pubspec.lock`。

### 测试分层与 Widget 测试红线

- **优先纯 Unit Test**：数据解析、网络与鉴权、Controller/Store 状态管理、算法和边界条件使用纯 `test()` 验证；禁止为了测试纯逻辑而套用 `pumpWidget`。
- **Widget Test 只测行为与底线**：用于核心用户交互、加载/空态/错误态/禁用态等状态流转、隐私或权限门禁、主题契约（如 WCAG 对比度）以及窄屏 `RenderFlex` 溢出冒烟。
- **禁止静态样式与实现细节断言**：不得在 `testWidgets` 中断言静态 `EdgeInsets`、`SizedBox`、`fontSize`、`fontWeight`、`borderRadius`、硬编码颜色、动画毫秒数、卡片静态排布顺序，或 `LayoutBuilder`、`RepaintBoundary`、`IntrinsicHeight` 等内部 Widget 树结构。
- **禁止伪单测与冗余矩阵**：禁止编写读取 `.dart`/`.kt` 源码做正则扫描的测试、`toImage`/画布像素抓图或 `TextPainter` 断行排版数学断言、`MethodChannel` JSON 逐字段字典断言，以及深浅色/多屏宽/多字号循环矩阵；涉及原生桥接或排版逻辑时只测核心状态流转或真实业务行为。
- **禁止碎片化批次命名**：不得新建带日期或临时验收编号的测试文件，例如 `*_1027_test.dart`、`*_s2_*_test.dart`；新增用例归入对应模块已有测试文件。

## 9. 交付前验证

- 必须通过：`dart format lib test` 后无差异、`flutter analyze` 零问题、`flutter test` 全绿、`cargo test` 正常通过。
- 改动路由或返回拦截时，必须验证真实页面入口的返回行为，覆盖手势取消、完成及适用的拦截与恢复状态，检查明暗主题；不得只用另造的普通路由代替实际入口。真机手势未验证时必须说明。
- 跑不了时如实说明，不得声称已通过。

## 10. PR（仅在用户要求时为其提供模板）

- 标题用 commit 格式，按 `.github/PULL_REQUEST_TEMPLATE.md` 填写，UI 改动可无需附截图。
- 描述中不写 AI 署名（见第 3 节）。
- 禁止代用户创建PR，最大容忍限度是为用户提供PR标题与正文，但必须让用户自行创建、待确认项由用户自行勾选。
