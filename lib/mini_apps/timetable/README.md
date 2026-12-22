# 课表与考试小程序

`lib/mini_apps/timetable/` 同时承载课表（`timetable`）和考试安排（`exam-schedule`）两个入口，包含教务同步、变动比对（Diff）、本地自定义与拖动调课、多课表切换、WakeUp 口令导入导出、上课与次日提醒，以及 Android 桌面小组件。

校内主机名统一从 `CampusHosts.jwxt` 派生，文中不写明文域名。远程拉取通过 `graduate_timetable_api.dart` 中的 `TimetableRemoteSource` 按 `AppAcademicTrack.instance.value` 分发：本科生走 `UndergraduateTimetableSource`（`TimetableApi`），研究生走 `GraduateTimetableSource`（当前为占位实现，抛出 `AcademicTrackNotImplementedException`，且在研究生模式下跳过冷启动与手动刷新的 PU 日历拉取）。

## 教务接口

### 课表接口（应用 `wdkb`）

调以下 POST 接口前先 `GET /jwapp/sys/wdkb/*default/index.do` 建立会话；POST 请求统一带 `X-Requested-With: XMLHttpRequest`、表单 `Content-Type` 以及 `Origin` / `Referer`。

| 方法 | 接口路径 | 请求体 | 关键返回字段 |
|---|---|---|---|
| `fetchCurrentTerm` | `POST …/wdkb/modules/jshkcb/dqxnxq.do` | 空 | `datas.dqxnxq.rows[0]`：`DM`（如 `2026-2027-1`）、`XNDM`、`XQQM` |
| `fetchCurrentWeek` | `POST …/wdkb/modules/jshkcb/dqzc.do` | `XN=&XQ=&RQ=yyyy-MM-dd` | `datas.dqzc.rows[0]`：`ZC`（当前周）、`XQJ`（1=周一…7=周日）、`RQ` |
| `fetchNodes` | `POST …/wdkb/modules/jshkcb/jc.do` | 空 | `datas.jc.rows[]`：`DM`、`KSSJ`/`JSSJ`、`MC`、`SFSY`（第 12 节常见 `SFSY=0`） |
| `fetchSchedule` | `POST …/wdkb/modules/xskcb/cxxszhxqkb.do` | `XNXQDM=` | `datas.cxxszhxqkb.rows[]`（周课表） |
| `fetchUnscheduled` | `POST …/wdkb/modules/xskcb/xswpkc.do` | `XNXQDM=` | `datas.xswpkc.rows[]`（未排课，归入「其他课程」） |

解析注意事项：

- 学期接口不返回开学日，开学日由 `dqzc.do` 反推：`week1Monday = date(RQ) - (XQJ - 1)天 - (ZC - 1)周`。
- 总周数取所有课程（教务课加手动课）最晚有课的那一周，无有效周次时默认 20；已知开学日时，落在第 1–104 周内的考试日期也会延长总周数。
- 格子课序号用 `KXH`，不用长串 `JXBID`；不展示冗长的 `SKBJ`。
- `KSJC` 和 `JSJC` 在响应里是字符串，解析时转 `int`；`SKXQ` 是 `int`。
- `SKZC` 周次位串长度不固定（常见 20 / 24 / 30），按 `maxWeeks` 对齐；`JASMC` 为空时常见 `null`；未排课的 `SKZC` 可能是 `null` 或中文（如 `"2-17周"`），不要当异常位串丢弃。

### 考试安排接口（应用 `studentWdksapApp`）

先 `GET /jwapp/sys/studentWdksapApp/*default/index.do` 建立会话，再 `POST /jwapp/sys/studentWdksapApp/WdksapController/cxxsksap.do`，表单参数 `requestParamStr={"XNXQDM":"<学年学期>","*order":"-KSRQ,-KSSJMS"}`，一次返回全部记录（`datas.cxxsksap.rows[]`，顶层 `code == "0"` 为成功）。

每条记录映射为 `ScheduleEvent`（`kind = exam`、`source = jwxt`），唯一键 `examKey = KCH + KSRQ + KSKSSJ`。`SFAPSJ != "1"` 或缺 `KCH`/`KSRQ`/`KSKSSJ`/`KSJSSJ` 的跳过；同 `examKey` 只留首条；`XH`、`XSBH`、`ZJJSXM` 不入库也不打日志。成功且 `rows` 为空时清空本学期教务考试（手动考试不动），失败时保留旧缓存。

### 同步失败分类（`TimetableSyncFailure`）

按顺序匹配，失败都不清本地已缓存课表：

1. 当前教务模式接口尚未适配（`AcademicTrackNotImplementedException`）→ `unsupported`（不重试，也不置位登录过期）
2. 超时或断网 → `network`（提示重试）
3. HTTP 5xx → `server`（提示重试，不自动重登）
4. 401、最终跳转 URL 含 `authserver/login` 或 200 HTML 含登录页特征 → 自动重登一次，仍失败判为 `sessionExpired`（提示重新登录）
5. 其他异常 HTML 或 JSON `code != "0"` → `unknown`

## 同步变动比对（Diff）与去重

实现位于 `timetable_sync_diff.dart`。教务拉取成功后，只拿最新教务源数据和本地教务源缓存比对，不碰用户的配色、备注、调课等覆盖层：

- 稳定键：正常课程用 `KCH|KXH|SKXQ|KSJC|JSJC|SKZC`，未排课用 `other|KCH|KXH`，教务考试用 `exam|KCH|date|start`。
- 6 种变动类型（`TimetableChangeType`）：`added`、`removed`、`locationChanged`、`teacherChanged`、`timeChanged`、`retakeFlagChanged`。
- 同一门课（`KCH + KXH`）在同一次同步里同时出现 `removed` 和 `added` 时，一对一归并为 `timeChanged`（优先配对同星期同节次），避免重复触发多条提醒。
- 比对前教师名单统一逗号并排序（顺序变了不误报），`JASMC` 的空串与 `null` 等价，忽略 `rows` 顺序和冗余展示字段。
- 每条记录带 `time`、`courseWeeks`、`termStartDate` 和内容指纹 `fingerprint`；通知过的指纹不再重复弹窗，同一时段再次变化会生成新指纹并重新提醒。

## 本地覆盖、调课与单次课转考试

教务同步会整表覆盖源课表，所以拖动调课单独存在 `timetable/overrides.json`，每次同步完再套上去。只在教务同步成功后检查失效：原课消失、原时段星期/节次变化或 `SKZC` 变化时删除对应覆盖记录；解绑和同步失败都不删。手动课直接改自身时段，不走覆盖记录。「恢复原位置」会一次性清掉该时段的全部覆盖记录。

课程也可以按当前周单次转为独立手动考试日程（教务课通过本地覆盖隐藏该周，不动教务快照；手动课直接移除该周），转换后与原课不再关联，撤销整天调课也不会恢复原次课程。

## 多课表、WakeUp、提醒与小组件

- 多课表管理（`timetable_multi_models.dart`、`timetable_switcher_sheet.dart`）支持在教务课表外新建和切换多份本地课表。
- WakeUp 导出和导入（`timetable_export_api.dart`、`timetable_import_api.dart`）支持分享和解析口令；真实分享与导入需先同意隐私政策，内置演示口令只在本地解析。
- 上课提醒和次日提醒（`timetable_notify_service.dart`、`timetable_next_day_reminder.dart`）按 `jc.do` 时刻（行内有时间时优先）排程；「每周第一天」选周日时，周视图与 4×6 小组件的周日列展示本教学周周一前一天（上一教学周周日），教务教学周与提醒仍按周一到周日算；解绑后自动取消已排提醒并保留开关，重新同步后重排；`SFSY=0` 的节次不提醒。
- Android 桌面小组件基于 Jetpack Glance 和 AlarmManager 精准刷新，提供 4×6（可缩放周课表）、4×2（今日课表）和 2×2（紧凑课表）三种规格及桌面添加预览图。

## 测试夹具

单元测试只使用 `test/fixtures/timetable/` 下的脱敏合成夹具（学号白名单 `202512340001`），真实抓包文件已 `.gitignore`，见 [课表测试夹具说明](../../../test/fixtures/timetable/README.md)。
