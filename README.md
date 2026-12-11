<p align="center">
  <img src="assets/images/app_icon.png" alt="NUIST++ Logo" width="160" />
</p>

# NUIST++

面向南京信息工程大学学生的开源校园服务 App。

把查课表、看成绩、找空教室、查电费、逛校园地图这些常用功能放在同一个入口里，由社区持续维护。绑定一次统一门户后，后续使用不用反复登录，校外也可以通过内置 VPN 访问校内系统。

> 非官方项目，由学生社区开发与维护。

[![Flutter CI](https://github.com/DuoHuo/nuist-sta-app/actions/workflows/ci.yml/badge.svg)](https://github.com/DuoHuo/nuist-sta-app/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/DuoHuo/nuist-sta-app)](https://github.com/DuoHuo/nuist-sta-app/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/DuoHuo/nuist-sta-app/total)](https://github.com/DuoHuo/nuist-sta-app/releases)

<img width="2160" height="1820" alt="IMG_20261205_154730" src="https://github.com/user-attachments/assets/fc4dc40b-d075-4c44-9438-9d6abfa44085" />

## 功能

### 学习与教务

- 查看当前学期、周次进度、GPA、已修学分以及班级和专业排名
- 查询各学期成绩明细、双创学分和劳动积分
- 实时同步教务课表与考试安排（考试安排也可从独立入口查看），支持多课表切换、自定义备注/配色/拖动调课、单次课转考试、WakeUp 口令导入导出、上课与次日提醒，以及 4×6、4×2、2×2 三种 Android 桌面小组件
- 图书馆馆藏检索（含封面）和「我的借阅」查询
- 阳光跑次数与场次记录计算，支持撤销并与入学年级联动

### 校园生活

- 按教学楼、日期、时段、楼层和教室类型查找空教室
- 按校区和楼栋选择宿舍，查看电费余额与历史用量
- 校园地图：搜索地点，查看楼宇详情、实拍图集和 3D 模型，从课表直达上课教室，查看校园小公交实时位置；校外通过内置 VPN 访问
- 信息公告栏：按关键词和类目订阅学校公告，支持 PDF、图片以及常见 Office 附件的应用内预览和搜索

### 通用体验

- 统一门户支持 Passkey 本地登录，可通过二维码、剪贴板或 `.nuistkey` 文件在设备间迁移凭据
- 支持跟随系统或手动切换深浅色模式、更换多款内置或自定义应用图标、宽屏与折叠屏双栏布局，以及应用内检查更新

功能以小程序的形式陆续增加，可用范围会随学校系统和项目进度调整。

## 下载与安装

前往 [Releases](https://github.com/DuoHuo/nuist-sta-app/releases/latest) 下载最新 APK，安装后也可以在应用内直接检查和更新。

- 需要 Android 8.0 及以上（`minSdk 26`），目前仅提供 `arm64-v8a` 版本
- 暂未上架应用商店，以 GitHub Releases 为主要分发渠道
- 首次安装时，系统可能会提示允许安装未知来源的应用

## 登录与隐私

学校门户绑定在学校页面完成。「学习 → 第二课堂 PU」使用独立的 PU 账号。登录后默认展示「我的活动 → 全部活动」，可按报名和活动进度筛选，也可切换到活动列表。页面列出总学时及活动、实践分项，活动卡片显示单项学时、地点、报名和活动时间。

报名已通过且尚未开始的活动会自动显示在课表中。打开课表或下拉刷新 PU 页面可同步改期和取消。要停止同步并清除本机 PU 会话，请在 PU 页面右上角选择「PU 账号 → 确认退出 PU」。

- Passkey 私钥和门户会话 Cookie 只保存在系统安全存储（Android Keystore / iOS Keychain）里；项目没有云端账号，也不会向社团服务器发送门户凭据、Cookie 或学号
- 首次启动会询问是否同意隐私政策。同意后，社团自有接口请求会携带由设备标识派生的统计标识及应用/系统版本；拒绝后只发随机 UUID，不附带系统版本；未选择时不发设备标识。随时可以在「我的 → 设置 → 隐私」里修改，详见 [隐私说明](PRIVACY.md)
- 除学校业务系统外，应用只访问社团自有服务（应用公告、应用更新、贡献者名单、课表 WakeUp 分享与导入、校园地图）、小公交公开页面和用户主动登录的 PU 口袋校园，这些请求不携带门户会话；课表分享与导入需先同意隐私政策
- 诊断日志只在设备本地缓存并自动脱敏，不会自动上传，可在「我的 → 设置 → 诊断与日志」主动导出或清除
- 校外使用的内置 VPN 复用本机 Passkey 认证，使用前需先完成统一门户绑定

## 反馈与参与

遇到问题请先确认应用版本、机型、系统版本和复现步骤，也可以在「我的 → 设置 → 诊断与日志」导出日志后提 Issue。公开反馈时注意遮挡学号、Cookie、私钥或成绩截图。

欢迎同学和社团参与共建，不熟悉 Flutter 也可以从 H5 小程序入手：

- [贡献指南](CONTRIBUTING.md)：开发环境、运行测试、提交规范与发版流程
- [架构说明](docs/architecture.md)：整体分层、路由、宽屏与返回、状态管理、主题与 VPN
- [新增一个小程序](docs/mini-app-guide.md)：原生 Flutter 与 H5 接入步骤
- [统一门户登录](docs/portal-auth.md)：CAS 认证链路、会话复用、异常分类与安全边界
- [校园地址与密钥](docs/configuration.md)：校内域名 hex 编码约定与 Android 明文放行配置
- [日志与诊断](docs/logging.md)：日志写法、自动采集范围、脱敏与本地轮转
- [路线图](docs/roadmap.md)：计划中的功能和待认领事项

## 免责声明

- 本项目为学生自发开发的非官方工具，与南京信息工程大学及其下属部门无关
- 数据来自学校各业务系统，仅供学习交流，请勿用于商业用途
- 学校系统可能随时变动，不保证接口长期可用
- 使用本软件产生的后果由使用者自行承担

## Acknowledgements

<p align="center">
  <a href="https://github.com/DuoHuo/nuist-sta-app/graphs/contributors"><img src="https://contrib.rocks/image?repo=DuoHuo/nuist-sta-app" alt="Contributors" /></a>
</p>

## Star History

<a href="https://www.star-history.com/?repos=DuoHuo%2Fnuist-sta-app&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=DuoHuo/nuist-sta-app&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=DuoHuo/nuist-sta-app&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=DuoHuo/nuist-sta-app&type=date&legend=top-left" />
 </picture>
</a>

## License

> [!IMPORTANT]
> 采用 [AGPL-3.0](LICENSE) 协议
