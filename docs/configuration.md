# 校园地址与密钥的存储方式

仓库源码和文档中不能出现校内域名、校园 IP 和内置密钥的明文。我们的做法是把这些值 **hex 编码后集中存放在一个文件里**，运行时再解码使用；本地 `flutter run` / `flutter build` 不需要传额外参数。

> ⚠️ **这是编码，不是加密。** 拿到源码或 APK 都能直接还原，因此它们在安全上等同于公开值，只用来通过仓库的字面量检查，绝不要用来存放真正的机密。

## 唯一配置入口

`lib/core/config/campus_config.dart` 集中存放 6 个 hex 常量：

| 常量（hex） | 解码后的用途 |
|---|---|
| `_rootHex` | 校园根域名，其余校内子域均由它派生 |
| `_mapBaseUrlHex` | 校园地图后端地址（`duohuo.org.cn` 的 HTTPS 地图子域） |
| `_shuttlePageUrlHex` | 校园小公交公开页面地址（第三方 HTTP 页面） |
| `_shuttleApiHostHex` | 校园小公交实时状态服务主机（第三方公网 IP） |
| `_passkeyExportKeyHex` | 通行密钥导出用的内置 AES 密钥（16 个 ASCII 字符） |
| `_vpnSpaKeyHex` | Enlink SSL VPN 的 SPA 敲门密钥 |

导出的 `CampusHosts` 包含：
- 由根域名派生的子域：`authserver`、`jwxt`、`icard`、`iportal`、`bulletin`、`labor`（注意 CAS 要求首字母大写）、`cxcyjy`、`cxxf`、`library`、`vpnController`；
- 直接解码的主机：`shuttleApi`。

业务代码**只引用 `CampusHosts`**，不自己拼接根域。

社团自有服务不属于校内地址，以明文常量放在 `lib/core/config/api_endpoints.dart` 中，包括：应用公告、应用更新（`kUpdateEndpoint`）、贡献者名单、课表 WakeUp 分享与导入端点。

### 修改或生成 hex

需要修改上述地址或密钥时，只改 `campus_config.dart` 一处即可（仅支持 ASCII）：

```bash
python3 -c "print('your-host.example'.encode().hex())"

# PowerShell
-join ('your-host.example'.ToCharArray() | ForEach-Object { [int][char]$_ | ForEach-Object { $_.ToString('x2') } })
```

## Android 明文放行清单（NSC）

Android 的网络安全配置（Network Security Config）是原生 XML，不能执行 Dart。`android/app/build.gradle.kts` 会在构建时用正则读取 `campus_config.dart` 中的 `_mapBaseUrlHex`、`_shuttlePageUrlHex` 和 `_shuttleApiHostHex`，解码后动态生成 NSC 到 `build/app/generated/nsc/`（不入库）：

- **release**：放行地图主机、两个小公交主机、`duohuo.org.cn` 以及 **`127.0.0.1`**。
  - 小公交页面和状态服务为 HTTP，必须放行明文；
  - `127.0.0.1` 用于校园地图本地环回代理（`CampusMapProxy`），让 MapLibre 原生层在校外也能经由内置 VPN 加载瓦片与静态资源；
  - 地图后端已切到 HTTPS，保留明文放行项是为了兼容本地联调临时切回 HTTP。
- **debug**：在 release 基础上额外放行 `localhost` / `10.0.2.2`，并信任用户安装的 CA 证书（方便抓包调试）。

## 代码约定与 CI 守卫

- 校内主机名一律从 `CampusHosts` 派生，严禁明文硬编码；只模板化主机名，路径、大小写和尾斜杠必须与服务端保持原样（CAS 会精确校验 `service`）。
- 由于运行时才解码，派生主机名是 `final` 而非 `const`；需要默认参数的 API 请用可空参数加 `??` 兜底。
- CI 的 `Check for sensitive literals` 会扫描源码、原生目录和文档，拦截校内域名后缀、校园网段 IP、明文私钥、硬编码导出密钥，以及白名单 `202512340001` 以外的 12 位学号。
- **误提交明文怎么办**：只改文件盖掉不够，必须重写 Git 历史彻底清除。
