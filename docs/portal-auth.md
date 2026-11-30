# 统一门户登录

学校各业务系统（教务、一卡通、信息门户、双创、劳动、图书馆）都挂在统一的 CAS 门户后面。`lib/core/auth/` 的目标只有一件事：**用本机保存的 Passkey 在纯网络层完成登录，并把可用的会话安全地共享给所有小程序。**

## 整体分层

登录与鉴权按职责拆为四层，业务代码通常只需要调用最上层的 `PortalSession`：

| 组件 | 所在文件 | 职责 |
|---|---|---|
| **`PortalSession`** | `portal_session.dart` | 全局单例门面，对外提供 `request()`、`clientFor()`、`ensureLoggedIn()`、`executor`、`verifyCredential()` 等方法 |
| **`SessionExecutor`** | `session_executor.dart` | 会话调度核心：按业务规范驱动登录与业务请求，负责单飞刷新（并发只登一次）、修订号去重、多域主机锁，以及非幂等首跳不盲目重放 |
| **`ServiceAuthSpec`** | `service_auth_spec.dart` | 声明式业务鉴权契约（`JwxtAppSpec`、`IportalSpec`、`IcardSpec`、`LibrarySpec`、`InnovationSpec`、`LaborSpec`），描述每个子系统怎么建会话、怎么判断登录失效 |
| **`CasSession` + `CampusTransport`** | `cas_session.dart`、`campus_transport.dart` | 底层通信：串行与 CAS 交互取票（ST）、自动走内置 VPN 准备拦截器（`VpnPreparationInterceptor`）、AIA 证书链补全（`AiaTrustInterceptor`）与专用 Cookie 管理（`PortalCookieManager`） |

## 凭据存储

绑定完成后，凭据以 `PasskeyBundle`（`passkey_bundle.dart`）存在 **`flutter_secure_storage`**（Android Keystore / iOS Keychain），键名为 `nuist_portal_passkey`：

| 字段 | 含义 |
|---|---|
| `rpId` | 门户 CAS 主机名（从 `CampusHosts.authserver` 派生） |
| `credentialId` | 凭据 ID |
| `privateKeyPkcs8Pem` | P-256 私钥（PKCS#8 PEM） |
| `userId` | 学号的 Base64URL 编码 |
| `anonbiometricsd` | 服务端下发的匿名生物识别标识 |
| `deviceName` | 绑定设备名，如 `NUIST++ (Android)` |
| `createdAt` | 绑定时间 |

- JSON 序列化格式的前五个字段与 Python 参考实现的 `passkey.local.json` 兼容。
- `studentId` 直接在本地从 `userId` 解码得到（校验匹配 6–20 位数字），不联网。
- WebView 注册绑定细节见 `lib/shell/profile/portal_bind/` 和 `assets/js/portal_passkey.js`。

## PortalSession 常用接口

全局单例 `PortalSession.instance`，所有小程序共用：

| 成员 | 用途 |
|---|---|
| `request(service, send)` | **最常用**。带会话发请求；如果响应被拦回登录页，会自动强制重登并重放一次 |
| `executor` | 暴露 `SessionExecutor`，配合 `ServiceAuthSpec` 做声明式会话管理与失效恢复 |
| `ensureLoggedIn(service, {force, trustRestored, onStage})` | 确保某服务已登录并返回落地 URL（`force: true` 无视缓存强制重登；`trustRestored: false` 不采信冷启动磁盘缓存） |
| `ensureLoggedInWithEvidence(...)` | 同上，额外返回诊断日志引用以便排查 |
| `clientFor(service, {force})` | 确保登录后返回带会话 Cookie 的客户端 |
| `syncToWebView(urls)` | 把会话 Cookie 同步到 WebView（供 H5 小程序使用） |
| `clear({includeWebView})` | 清空本地会话（不清进行中的 `_pending`） |
| `verifyCredential({service, onStage})` | 先清缓存再强制走 Passkey 登录，用于「测试登录」检验凭据是否被吊销 |
| `credentialError` | `ValueNotifier<PortalCredentialError?>`，UI 监听它展示「凭据已失效」提示 |
| `debugCookieNames(url)` | 仅调试用，只返回 Cookie 名称和域名，不返回值 |

> ⚠️ **注意**：`request()` 的 `send` 回调在会话失效时可能会被调用两次，**不要在回调里放有副作用的逻辑**。另外，「测试登录」必须调 `verifyCredential` 而不是普通登录——否则命中 CAS 票根快路径时根本不会碰 Passkey，测不出凭据是否已被吊销。

## 会话复用与避坑细节

1. **Cookie 持久化**：用 `PersistCookieJar` 存在系统安全存储中，必须同时开启 `persistSession: true` 和 `ignoreExpires: true`（`CASTGC` 和 `JSESSIONID` 都是无 `expires` 的会话 Cookie）。
2. **自定义 `PortalCookieManager`**：门户会话与 VPN 认证共用。解决了两个经典坑：
   - 默认 `dio_cookie_manager` 会把重定向响应的 Cookie 错存到 `Location` 目标域，容易触发偶发无限重定向；`PortalCookieManager` 严格按每一跳的来源保存。
   - 个别学校系统（如劳动教育）在 HTTPS 下返回 `SameSite=None` 却漏了 `Secure`，标准解析会直接报错丢掉整批 Cookie；这里会剥离非法属性并单条容错。
3. **落地 URL 缓存（`EstablishedStore`）**：把 `service → 落地 URL` 一并落盘（例如一卡通的落地 URL 里带 JWT），信任期 12 小时（`establishedTtl`），冷启动可直接复用。
4. **CAS 票根快路径 + 并发合流**：
   - 第一个服务走完整 Passkey 签名拿到 `CASTGC`；之后切其他服务时直接走服务端 SSO 放行，不需要重复签名。
   - 同一服务的并发请求合流到同一个 `Future`，全局登录请求串行排队，避免三个卡片同时启动把门户登三遍；单次失败不会卡死队列。

## 异常体系

`PortalException` 是 `sealed class`，业务层务必按类型区分处理：

| 异常类型 | 含义 | UI 应该怎么做 |
|---|---|---|
| `PortalNetworkError` | 网络超时、断连、证书校验失败等，**不代表凭据失效** | 提示「重试」 |
| `PortalCredentialError` | 凭据被吊销、未绑定或解析失败（常见特征：`startAssertion` 返回 HTTP 200 且 `message` 为「未查询到设备信息」） | 引导用户重新绑定 |
| `PortalLoginError` | 其他登录失败（响应格式异常、service 不匹配、重登后仍跳回登录页） | 提示「稍后再试」 |

> 千万不要把网络故障说成「凭据失效」，否则会让用户白跑一趟去重绑。

## 服务白名单（`PortalServices`）

目前定义了 **6 个**服务常量：教务 `jwxt`、一卡通 `icard`、信息门户 `iportal`、双创平台 `cxcyjy`、劳动教育 `labor`、图书馆 `library`。

**CAS 按字符串精确匹配 `service`，差一个字符就会登录后又跳回 `/authserver/login`**：
- 主机名统一从 `CampusHosts`（`lib/core/config/campus_config.dart`）派生，不要随手改大小写或尾斜杠——特别注意 `CampusHosts.labor` 需保持首字母大写（`Labor.<根域>`）以通过 CAS 严格校验；
- URL 编码复刻 Python 的 `quote(service, safe=':/')`，保留协议和路径斜杠不转义。

## 安全边界

- **私钥默认不出设备**：所有签名都在本地完成，出网仅发送 WebAuthn 断言字段。唯一例外是用户在「统一门户」页主动导出通行密钥（`PasskeyTransfer`）。
- **导出的安全强度取决于 6 位 PIN**：导出文件/二维码/剪贴板格式为 `nuistkey1:` + Base45(密文)，使用内置密钥叠加 6 位 PIN 做 AES-128-CFB（固定零 IV），无密钥拉伸。内置密钥随 APK 公开，只防随手偷看，真正门槛只有 6 位 PIN，因此界面会提醒用户导出物等同登录凭据、传完即删。
- **Cookie 与私钥同级保护**：门户会话 Cookie 存入 `FlutterSecureStorage`，不写明文文件。
- **外联隔离**：门户链路只连接学校域名（外加补证书链所需的 CA Issuers）。社团自有服务（公告、更新、贡献者名单、课表分享、校园地图）与小公交服务均不携带门户凭据或会话。
- **日志脱敏**：debug 与 release 均在本地留存脱敏诊断日志，URL 认证参数、Cookie、ticket、JWT、Passkey 与私钥上下文由统一脱敏器定点遮蔽，不自动上传，详见 [日志与诊断](logging.md)。

## 已知缺口

- **不做 webvpn 兼容**：校外访问统一由内置 Rust VPN 承担（见 [架构总览 § 校园 VPN](architecture.md#校园-vpnrust-ffi)）。
- **单测现状**：`PortalSession`、`NuistLogin`、`PortalCookieManager`、门户绑定与多模块鉴权恢复均已有完整单元测试；`PasskeyTransfer` 等少量辅助类仍待补充。
