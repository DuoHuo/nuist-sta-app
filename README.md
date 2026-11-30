<p align="center">
  <img src="assets/images/app_icon.png" alt="NUIST++ Logo" width="160" />
</p>

# NUIST++

面向南京信息工程大学学生的开源校园服务 App。

把查课表、看成绩、找空教室、查电费、逛校园地图这些高频校园功能装进一个入口，通过「大壳 + 小程序」的方式由社区持续共建。绑定一次统一门户后，后续使用无需反复登录；校外也能通过内置 VPN 自动访问校内系统。

> **非官方项目**：由学生社区开发与维护

[![Flutter CI](https://github.com/DuoHuo/nuist-sta-app/actions/workflows/ci.yml/badge.svg)](https://github.com/DuoHuo/nuist-sta-app/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/DuoHuo/nuist-sta-app)](https://github.com/DuoHuo/nuist-sta-app/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/DuoHuo/nuist-sta-app/total)](https://github.com/DuoHuo/nuist-sta-app/releases)

## 你可以用它做什么

### 学习与教务

- **课表与考试**：实时同步教务课表和考试安排，支持多课表切换、备注/配色/拖动调课、单次课转考试、WakeUp 口令导入导出、上课与次日提醒，以及 4×6 / 4×2 / 2×2 三种尺寸的 Android 桌面小组件；考试安排也提供独立入口与首页卡片
- **学业与成绩**：查看当前学期进度、GPA、已修学分与班级/专业排名，以及各学期成绩明细
- **双创与劳动**：查看双创学分总分、评定结果与已认定项目，查看劳动积分总分及各分项明细
- **图书馆**：检索公开馆藏（含封面图），绑定门户后查看「我的借阅」
- **阳光跑**：记录与计算阳光跑次数/场次，支持撤销操作并与入学年级联动

### 校园生活

- **空教室**：按教学楼、日期、时段、楼层和教室类型筛选空教室
- **宿舍电费**：按校区和楼栋选择宿舍，查看电费余额与历史用量折线图
- **校园地图**：搜索校园地点、查看楼宇详情 / 实拍图集 / 3D 模型、从课表直达上课教室、查看校园小公交实时位置；校外可通过内置 VPN 自动访问
- **信息公告栏**：按关键词和类目订阅学校公告，支持 PDF、图片及 Word/Excel/PPT 等常见 Office 附件的应用内离线预览与检索

### 使用体验

- **免密与跨设备迁移**：统一门户支持 Passkey 本地登录，并支持通过二维码、剪贴板或 `.nuistkey` 文件在设备间迁移凭据
- **个性化与多端适配**：支持跟随系统或手动切换深浅色模式、切换多款内置应用图标（含自定义图标）、宽屏与折叠屏双栏自适应，以及应用内检查与更新

功能以小程序形式持续增加，可用范围会随学校业务系统及项目进度变化。

## 下载与安装

前往 **[Releases](https://github.com/DuoHuo/nuist-sta-app/releases/latest)** 下载最新 APK，安装后也可在应用内直接检查并更新到新版本。

- 系统要求：Android 8.0+（`minSdk 26`），目前仅提供 `arm64-v8a` 架构包
- 分发渠道：暂未上架应用商店，GitHub Releases 为主要发布渠道
- 首次安装时，系统可能提示允许安装来自未知来源的应用

## 登录与隐私

NUIST++ 通过学校统一门户获取需要登录的数据。绑定过程在学校自己的页面完成，应用**不会代收或上传你的密码**。

- **凭据只留在本机**：Passkey 私钥和门户会话 Cookie 保存在系统安全存储（Android Keystore / iOS Keychain）中，不提供云端账号，也不向社团服务器发送任何门户凭据或学号
- **隐私选择完全可控**：首次启动会询问是否同意隐私政策。同意后，社团自有接口请求会携带由设备标识派生的匿名统计标识及应用/系统版本；拒绝后仅发送随机 UUID 且不附带系统版本；未选择时不发送设备标识。随时可在「我的 → 设置 → 隐私」撤回或修改，详见 [隐私说明](PRIVACY.md)
- **非学校网络出口透明**：除学校业务系统外，应用只连接社团自有服务（应用公告、应用更新、贡献者名单、课表 WakeUp 分享/导入、校园地图）和校园小公交公开页面；这些请求均不携带门户会话。课表 WakeUp 分享与导入需先同意隐私政策
- **诊断日志不自动上传**：日志仅在本机缓存留存并自动脱敏，你可在「我的 → 设置 → 诊断与日志」主动导出或清除
- **校外访问**：内置 VPN 复用本机 Passkey 完成认证，使用前需先绑定统一门户

## 反馈与共建

遇到问题时，建议在「我的 → 设置 → 诊断与日志」导出脱敏日志，并附上应用版本、设备型号、系统版本和复现步骤提交 Issue。切勿在公开 Issue 中粘贴学号、Cookie、私钥或成绩截图。

欢迎同学和社团成员一起共建（不熟悉 Flutter 也可以通过 H5 小程序接入）：

| 文档 | 内容 |
|---|---|
| [贡献指南](CONTRIBUTING.md) | 环境配置、运行与测试、Commit 规范、发版流程 |
| [架构总览](docs/architecture.md) | 壳 + 注册表 + 小程序结构、路由、宽屏/返回、状态与主题、VPN |
| [新增一个小程序](docs/mini-app-guide.md) | 原生 Flutter 与 H5 小程序的接入步骤和检查清单 |
| [统一门户登录](docs/portal-auth.md) | CAS 认证链路、会话复用、异常分类与安全边界 |
| [校园地址与密钥](docs/configuration.md) | 校内主机名 hex 编码约定与 Android 明文放行清单 |
| [日志与诊断](docs/logging.md) | 结构化日志用法、自动采集、脱敏与本地轮转 |
| [路线图](docs/roadmap.md) | 计划中的功能与待认领事项 |

## 免责声明

- 本项目是学生自发开发的非官方工具，与南京信息工程大学及其任何下属部门无关
- 数据来自学校各业务系统，仅供学习交流，请勿用于商业用途
- 学校系统可能随时调整，项目不保证接口持续可用
- 使用本软件产生的任何后果由使用者自行承担

## Acknowledgements

<p align="center">
  <a href="https://github.com/DuoHuo/nuist-sta-app/graphs/contributors"><img src="https://contrib.rocks/image?repo=DuoHuo/nuist-sta-app" alt="Contributors" /></a>
</p>

## License

> [!IMPORTANT]
> 采用 [AGPL-3.0](LICENSE) 协议
