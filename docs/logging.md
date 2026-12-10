# 日志与诊断

debug 和 release 构建都会在本机保留脱敏后的诊断日志，方便排查网络、教务解析、VPN 和桌面小组件问题。日志不自动上传，也不接入遥测或崩溃上报 SDK。

## 业务代码日志规范

入口在 `lib/core/logging/app_log.dart`，业务代码不要直接调用 `print`、`debugPrint` 或 `developer.log`。

```dart
static final _log = AppLog.logger('free_classroom.controller');

await _log.operation(
  'query',
  () async {
    // 内部的 API、Store 和重试会自动继承同一个 Trace
  },
  fields: {'force': force},
);
```

- 分工：Controller 记录业务操作和最终结果，API 记录请求阶段和协议判定，Store 记录存储损坏和降级。不要给组件重建、滚动、普通筛选这类高频 UI 行为写业务日志。
- Trace 与 Span：一次用户操作或后台同步建一个 `operation`（Trace），子步骤走 Span。Trace ID 只在本机日志里用，不能放进 HTTP 请求头（如 `traceparent`）发给学校或其他服务。
- 级别：`DEBUG` 记缓存命中、重试和内部阶段（本地会存，控制台默认不展开）；`INFO` 记刷新、同步、导入导出等主要操作的完成和耗时；`WARNING` 记可恢复失败、沿用旧缓存、存储损坏或降级；`ERROR` 记业务中断和关键保存失败；`FATAL` 记未捕获异常。
- 异常与结果：函数正常返回不代表业务成功，降级、取消、跳过用 `outcomeForResult` 或 `AppLog.reportOutcome` 记录。跨层包装异常时实现 `DiagnosticError`，保留原始 `cause`、`causeStackTrace`、原因码和阶段；TLS / VPN 异常一并保留原生阶段和系统错误码。

## 自动采集范围与限制

| 来源 | 实现 | 采集内容 | 限制 |
|---|---|---|---|
| HTTP 请求 | `lib/core/logging/http_diagnostics.dart` | 在最终 Dio 适配器旁路复制请求/响应流（JSON 解码前），保存地址、头、状态和正文（文本保留原文，二进制 base64），挂在同次业务的 Span 下 | 拿到的是 HTTP 客户端处理后的实体，不是 TLS 抓包；流中断、取消或自动重定向的中间正文不可见，会在日志里注明原因 |
| 门户落地缓存 | `lib/core/auth/` | 缓存只存原登录响应的日志引用，不把正文写进凭据存储；需要原文时按引用回查 | 旧缓存没有引用或附件已轮转删除时明确标注缺失，不用其他响应替代 |
| WebView | `lib/core/network/web_diagnostics.dart` | 记录页面加载终态和脚本注入后可见的 `fetch` / `XHR` | 受平台限制，看不到主文档正文、注入前请求、跨域 iframe 和 worker 请求，会在日志中标出覆盖缺口 |
| WebView 校园 VPN | `lib/core/network/campus_web_vpn.dart` | 走 VPN 页面的准备操作（`prepare`）、代理下发与清除、隧道失效后的重连与失败原因 | 不逐条记录经 SOCKS5 的连接；单条连接失败只体现在 WebView 加载结果和 Rust 引擎的超时计数中 |
| 原生广播队列 | Android 原生日志队列 | 记录提醒和小组件后台广播异常（最多 64 条、保留 7 天），启动、回前台或导出前并入主日志 | 入队前先清洗系统报错和 JSON 解析消息，避免带出课程内容；用户清除日志时一起清空 |
| 应用内更新 / AIA | 更新与补证书出口 | 单独接诊断出口，下载完成后从文件读快照 | 原生更新在没有 Flutter 监听时会记录采集缺口，任务状态照常持久化 |

业务失败的详情会自动关联当前 Span 子树里的 HTTP 原始交互，排查时不用再单独翻 HTTP 日志；共享登录只把对应的登录证据交给等待方，不混入其他业务的正文。

## 脱敏规则

所有日志在写入、展示和导出前都会经过 `lib/core/logging/diagnostic_redactor.dart` 做定点遮蔽：

- 遮蔽对象包括 Cookie、`Authorization`、ticket、JWT、Passkey、私钥、签名、PIN、设备标识，以及可识别的学号、姓名、成绩、课程名、宿舍号、搜索词和用户位置。
- 对 JSON（含嵌套字符串）、表单、URL 参数和 HTML 表格/控件分别处理，非敏感正文不做长度截断。涉及私钥的异常标记 `secret_context`，只保留类型、阶段和堆栈，不输出密钥文本。
- 读取旧日志和导出时会再检查一次脱敏。

## 本地存储与查看导出

事件索引存为 JSON Lines，单文件上限 512 KiB，最多 4 个文件（约 2 MiB）。超过 64 KiB 的单条记录另存为压缩附件，索引只留引用；附件按未压缩大小计入 64 MiB 预算，超限时按关联操作清理旧记录（如果最新单条本身超过预算，完整保留该条并标明超限）。所有记录最长保留 7 天，索引轮转时同步清理孤立附件。

在「我的 → 关于」页连续点击版本号 5 次可以解锁诊断入口，也可开启 30 分钟的控制台详细输出（是否开启不影响本地正文留存）。在「我的 → 设置 → 诊断与日志」可以按模块和级别筛选最近 300 条记录、串联查看同一次操作的跨模块阶段、导出包含附件的单文件快照（导出副本最多保留 3 份、最长 1 天），或清空全部日志与原生队列。
