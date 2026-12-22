# 统一门户登录

学校各业务系统（教务、一卡通、信息门户、双创、劳动、图书馆）都挂在统一的 CAS 门户后面。`lib/core/auth/` 负责用本机保存的 Passkey 在纯网络层完成登录，并把会话共享给所有小程序。

## 模块分层

| 组件 | 文件 | 职责 |
|---|---|---|
| `PortalSession` | `portal_session.dart` | 全局单例门面，对外提供 `request()`、`clientFor()`、`ensureLoggedIn()`、`executor`、`verifyCredential()` 等方法 |
| `SessionExecutor` | `session_executor.dart` | 会话调度核心，负责单飞刷新（并发只登一次）、修订号去重、多域主机锁，以及非幂等首跳不盲目重放 |
| `ServiceAuthSpec` | `service_auth_spec.dart` | 声明式业务鉴权契约（`JwxtAppSpec`、`IportalSpec`、`IcardSpec`、`LibrarySpec`、`InnovationSpec`、`LaborSpec`），描述各子系统如何建会话和判定失效 |
| `CasSession` / `CampusTransport` | `cas_session.dart`、`campus_transport.dart` | 串行与 CAS 交互取 ST，挂载 VPN 准备拦截器（`VpnPreparationInterceptor`）、AIA 补证书拦截器（`AiaTrustInterceptor`）与 `PortalCookieManager` |

一般业务代码直接调 `PortalSession` 即可。

## 凭据

绑定后，凭据以 `PasskeyBundle`（`passkey_bundle.dart`）存在 `flutter_secure_storage`（Android Keystore / iOS Keychain）中，键名为 `nuist_portal_passkey`：

| 字段 | 含义 |
|---|---|
| `rpId` | 门户 CAS 主机名（来自 `CampusHosts.authserver`） |
| `credentialId` | 凭据 ID |
| `privateKeyPkcs8Pem` | P-256 私钥（PKCS#8 PEM） |
| `userId` | 学号的 Base64URL 编码 |
| `anonbiometricsd` | 服务端下发的匿名生物识别标识 |
| `deviceName` | 绑定设备名，形如 `NUIST++ (Android)` |
| `createdAt` | 绑定时间 |

JSON 的前五个字段与 Python 参考实现的 `passkey.local.json` 一致，两边可互换。`studentId` 由 `userId` 本地 Base64URL 解码得到（校验匹配 6–20 位数字），不联网。WebView 注册绑定流程见 `lib/shell/profile/portal_bind/` 和 `assets/js/portal_passkey.js`。

## PortalSession 接口

全局单例 `PortalSession.instance`，所有小程序共用：

| 成员 | 说明 |
|---|---|
| `request(service, send)` | 最常用：带会话发请求，响应被拦回登录页时自动强制重登并重放一次 |
| `executor` | 暴露 `SessionExecutor`，配合 `ServiceAuthSpec` 做声明式会话管理 |
| `ensureLoggedIn(service, {force, trustRestored, onStage})` | 确保服务已登录并返回落地 URL（`force: true` 无视缓存重登；`trustRestored: false` 不采信磁盘恢复缓存） |
| `ensureLoggedInWithEvidence(...)` | 同上，额外返回诊断日志引用 |
| `clientFor(service, {force})` | 确保登录后返回带会话 Cookie 的客户端 |
| `syncToWebView(urls)` | 把会话 Cookie 灌进 WebView（H5 小程序用） |
| `clear({includeWebView})` | 清空会话（不清进行中的 `_pending`） |
| `verifyCredential({service, onStage})` | 先清缓存再强制重登，用于「测试登录」检验凭据是否被吊销；未传 `service` 时本科生默认走 `jwxt`，研究生默认走 `iportal` |
| `credentialError` | `ValueNotifier<PortalCredentialError?>`，UI 监听它显示「已失效」 |
| `debugCookieNames(url)` | 仅调试用，只返回 Cookie 名和域，不返回值 |

两点注意：

- `request()` 的 `send` 回调在会话失效时可能执行两次，不要在回调里放有副作用的逻辑。
- 「测试登录」要调 `verifyCredential` 而不是普通登录，因为票根还有效时普通登录会走 SSO 快路径、不会碰 Passkey，测不出凭据是否已被吊销。

## 会话复用与边界处理

- Cookie 用 `PersistCookieJar` 存在系统安全存储里，必须同时开 `persistSession: true` 和 `ignoreExpires: true`（`CASTGC` 和 `JSESSIONID` 都没有 `expires`）。
- 门户和 VPN 共用自定义的 `PortalCookieManager`。默认的 `dio_cookie_manager` 会把重定向响应的 Cookie 存到 `Location` 目标上，容易引发偶发无限重定向；另外个别学校系统（如劳动教育）在 HTTPS 下返回 `SameSite=None` 却漏了 `Secure`，标准解析会抛错丢掉整批 Cookie。`PortalCookieManager` 改为每跳按响应来源保存，并剥离非法的 `SameSite` 属性做单条容错。
- `service → 落地 URL` 表经 `EstablishedStore` 落到同一安全存储（例如一卡通落地 URL 带 JWT），信任期 12 小时，冷启动可直接复用。
- 第一个服务走完 Passkey 签名拿到 `CASTGC` 后，切其他服务直接走服务端 SSO 放行，不用再签名。同一服务的并发请求合流到同一个 `Future`，不同服务的登录排在全局单队列里串行执行，单次失败不会卡死队列。

## 异常分类

`PortalException` 是 `sealed class`，业务层务必按类型区分：

| 类型 | 含义 | UI 处理 |
|---|---|---|
| `PortalNetworkError` | 超时、断网、证书校验失败，不能推断凭据失效 | 提示重试 |
| `PortalCredentialError` | 凭据被吊销、未绑定或解析失败（常见特征：`startAssertion` 返回 HTTP 200 且 `message` 为「未查询到设备信息」） | 引导重新绑定 |
| `PortalLoginError` | 响应结构异常、service 不匹配、重登后仍跳回登录页 | 提示稍后再试 |

避免将网络故障误报为凭据失效，否则会误导用户进行不必要的重新绑定。

## 服务白名单

`PortalServices` 定义了 6 个服务常量：教务 `jwxt`、一卡通 `icard`、信息门户 `iportal`、双创平台 `cxcyjy`、劳动教育 `labor`、图书馆 `library`。

CAS 按字符串精确匹配 `service`，差一个字符就会登录后跳回 `/authserver/login`：主机名统一从 `CampusHosts` 派生，路径、大小写和尾斜杠保持服务端原样（注意 `CampusHosts.labor` 需保持首字母大写 `Labor.<根域>`）；URL 编码复刻 Python 的 `quote(service, safe=':/')`。

`JwxtAppSpec` 仅适用于本科生教务系统（`jwxt`）；研究生教务系统待明确正式域名与会话协议后，在 `CampusHosts` 与 `service_auth_spec.dart` 中另行定义独立主机常量与 `ServiceAuthSpec` 子类，不与 `JwxtAppSpec` 混用。

## 安全边界

- 私钥默认不离开设备，签名在本地完成，出网只发 WebAuthn 断言字段。唯一例外是用户在「统一门户」页主动导出通行密钥（`PasskeyTransfer`）。
- 导出物格式为 `nuistkey1:` + Base45(密文)，用内置密钥叠加 6 位 PIN 做 AES-128-CFB（固定全零 IV），没有密钥拉伸。内置密钥随 APK 公开，实际门槛只有 6 位 PIN，因此界面会提醒导出物等同登录凭据、传完即删。
- 门户会话 Cookie 与私钥一样存在 `FlutterSecureStorage`，不写明文文件。
- 门户登录链路只访问学校域名（外加补证书链所需的 CA Issuers）。社团自有服务（应用公告、应用更新、贡献者名单、课表分享、校园地图）和小公交服务都不带门户凭据或会话。
- 诊断日志在 debug 和 release 构建中均本地脱敏留存，不自动上传，URL 认证参数、Cookie、ticket、JWT、Passkey 与私钥上下文由统一脱敏器遮蔽，见 [日志与诊断](logging.md)。

## 已知缺口

- 不计划移植 webvpn 模式，校外访问统一由内置 Rust VPN 承担（见 [架构说明 § 校园 VPN](architecture.md#校园-vpn)）。
- `PortalSession`、`NuistLogin`、`PortalCookieManager`、门户绑定与多模块鉴权恢复均已有单元测试；`PasskeyTransfer` 等少量辅助类仍待补齐。
