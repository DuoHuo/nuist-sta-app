# 校园地址与密钥的存储方式

仓库源码和文档里不能出现校内域名、校园 IP 和内置密钥的明文。目前的做法是把真实值 hex 编码后集中放在一个文件里，运行时再解码；`flutter run` 和 `flutter build` 都不需要额外参数。

> 这是编码，不是加密。拿到源码或 APK 都能直接还原，所以这些值按公开处理，不要用来存真正的机密，目的只是让仓库里不出现明文字面量。

## 唯一配置入口

`lib/core/config/campus_config.dart` 存放 7 个 hex 常量：

| 常量（hex） | 解码后 |
|---|---|
| `_rootHex` | 校园根域名，所有校内子域由它派生 |
| `_mapBaseUrlHex` | 校园地图后端地址（`duohuo.org.cn` 的 HTTPS 地图子域） |
| `_shuttlePageUrlHex` | 校园小公交公开页面地址（第三方 HTTP 页面） |
| `_shuttleApiHostHex` | 校园小公交实时状态服务主机（第三方公网 IP） |
| `_physicalTestHostHex` | 体测成绩查询系统主机（校内 IP，仅 HTTP，经校园 VPN 访问） |
| `_passkeyExportKeyHex` | 通行密钥导出用的内置 AES 密钥（16 个 ASCII 字符） |
| `_vpnSpaKeyHex` | Enlink SSL VPN 的 SPA 敲门密钥 |

导出的 `CampusHosts` 中，`authserver`、`jwxt`、`icard`、`iportal`、`bulletin`、`labor`（CAS 要求首字母大写）、`cxcyjy`、`cxxf`、`library`、`vpnController` 由根域派生，`shuttleApi` 直接解码自 `_shuttleApiHostHex`，`physicalTest` 直接解码自 `_physicalTestHostHex`。业务代码只引用 `CampusHosts`。

社团自有服务（应用公告、应用更新 `kUpdateEndpoint`、贡献者名单、课表 WakeUp 分享与导入）不属于校内地址，以明文常量放在 `lib/core/config/api_endpoints.dart`。

需要修改地址或密钥时，只改 `campus_config.dart` 一处即可（仅支持 ASCII）：

```bash
python3 -c "print('your-host.example'.encode().hex())"

# PowerShell
-join ('your-host.example'.ToCharArray() | ForEach-Object { [int][char]$_ | ForEach-Object { $_.ToString('x2') } })
```

## Android 明文放行清单（NSC）

Android 的网络安全配置是原生 XML，无法执行 Dart。`android/app/build.gradle.kts` 在构建时会用正则读取 `campus_config.dart` 里的 `_mapBaseUrlHex`、`_shuttlePageUrlHex`、`_shuttleApiHostHex` 和 `_physicalTestHostHex`，解码后动态生成 NSC 到 `build/app/generated/nsc/`（不入库）：

- `release`：放行地图主机、两个小公交主机、体测成绩主机、`duohuo.org.cn` 和 `127.0.0.1`。小公交和体测成绩系统只有 HTTP，必须放行；`127.0.0.1` 供校园地图本地环回代理（`CampusMapProxy`）使用，让 MapLibre 原生层在校外经内置 VPN 加载资源；地图后端已切 HTTPS，保留放行只是方便本地联调临时切 HTTP。
- `debug`：在 `release` 基础上额外放行 `localhost` 和 `10.0.2.2`，并信任用户 CA 证书（抓包用）。

## 代码约定与检查

- 校内主机名一律从 `CampusHosts` 派生，不要硬编码；只模板化主机名，路径、大小写和尾斜杠保持服务端原样（CAS 精确匹配 `service`）。
- 配置值在运行时解码，类型是 `final` 不是 `const`；需要默认参数的接口用可空参数加 `??` 兜底。
- CI 的 `Check for sensitive literals` 会扫描源码、原生目录和文档，拦截校内域名后缀、校园网段 IP、明文私钥、硬编码导出密钥，以及白名单 `202512340001` 以外的 12 位学号。
- 如果误提交了明文，只改文件盖掉不够，需要重写 Git 历史清除。
