# 课表与考试小程序

`lib/mini_apps/timetable/` 同时承载**课表（`timetable`）**与**考试安排（`exam-schedule`）**两个注册入口，涵盖教务同步、同步变动比对（Diff）、本地自定义与拖动调课、多课表切换、WakeUp 口令导入导出、上课与次日提醒，以及 Android 桌面小组件。

> 所有校内主机名均从 `CampusHosts.jwxt` 派生，文中不写明文域名。

## 1. 教务接口契约

### 1.1 课表接口（应用 `wdkb`）

调用以下任意 POST 接口前，先 `GET /jwapp/sys/wdkb/*default/index.do` 建立会话；POST 统一携带 `X-Requested-With: XMLHttpRequest`、表单 `Content-Type` 以及 `Origin` / `Referer`。

| 客户端方法 | 接口路径 | 请求体 | 关键返回字段 |
|---|---|---|---|
| `fetchCurrentTerm` | `POST …/wdkb/modules/jshkcb/dqxnxq.do` | 空 | `datas.dqxnxq.rows[0]`：`DM`（如 `2026-2027-1`）、`XNDM`、`XQQM` |
| `fetchCurrentWeek` | `POST …/wdkb/modules/jshkcb/dqzc.do` | `XN=&XQ=&RQ=yyyy-MM-dd` | `datas.dqzc.rows[0]`：`ZC`（当前周）、`XQJ`（1=周一…7=周日）、`RQ` |
| `fetchNodes` | `POST …/wdkb/modules/jshkcb/jc.do` | 空 | `datas.jc.rows[]`：`DM`、`KSSJ`/`JSSJ`、`MC`、`SFSY`（第 12 节常见 `SFSY=0`） |
| `fetchSchedule` | `POST …/wdkb/modules/xskcb/cxxszhxqkb.do` | `XNXQDM=` | `datas.cxxszhxqkb.rows[]`（周课表） |
| `fetchUnscheduled` | `POST …/wdkb/modules/xskcb/xswpkc.do` | `XNXQDM=` | `datas.xswpkc.rows[]`（未排课，归入「其他课程」） |

**关键解析约定**：
- **开学日反推**：教务学期接口不返回开学日，统一按 `dqzc.do` 反推：`week1Monday = date(RQ) - (XQJ - 1)天 - (ZC - 1)周`。
- **总周数**：取所有课程（教务课 + 手动课）最晚有课的周次（无有效周次时默认 20）；已知开学日时，落在 1–104 周内的考试日期也会拉长总周数。
- **字段坑点**：
  - 格子课序号用 **`KXH`**，不用长串 `JXBID`；不展示冗长的 `SKBJ`；
  - `KSJC` / `JSJC` 在响应里是字符串，解析时转 `int`；`SKXQ` 为 `int`；
  - `SKZC` 周次位串长度不固定（常见 20 / 24 / 30），按 `maxWeeks` 对齐；
  - `JASMC` 为空时常见 `null`；未排课的 `SKZC` 可能是 `null` 或中文（如 `"2-17周"`），不要当异常位串丢弃。

### 1.2 考试安排接口（应用 `studentWdksapApp`）

1. 先 `GET /jwapp/sys/studentWdksapApp/*default/index.do` 建立应用会话。
2. `POST /jwapp/sys/studentWdksapApp/WdksapController/cxxsksap.do`，表单参数 `requestParamStr={"XNXQDM":"<学年学期>","*order":"-KSRQ,-KSSJMS"}`，一次性返回全部记录（`datas.cxxsksap.rows[]`，顶层 `code == "0"` 为成功）。
3. 映射到 `ScheduleEvent`（`kind = exam`、`source = jwxt`），唯一键 `examKey = KCH + KSRQ + KSKSSJ`。
4. **过滤与脱敏**：`SFAPSJ != "1"` 或缺 `KCH`/`KSRQ`/`KSKSSJ`/`KSJSSJ` 的条目直接跳过；同 `examKey` 仅留首条；`XH`、`XSBH`、`ZJJSXM` 等字段不入库、不打日志；成功且 `rows` 为空时清空本学期教务考试（保留手动考试），失败时保留旧缓存。

### 1.3 同步失败分类（`TimetableSyncFailure`）

按顺序命中，失败一律不清空已有本地课表：
1. 超时或断网 → `network`（提示重试）；
2. HTTP 5xx → `server`（提示重试，不自动重登）；
3. 401、最终跳转 URL 含 `authserver/login` 或 200 HTML 含登录页特征 → 自动重登一次，仍失败则判为 `sessionExpired`（提示重新登录）；
4. 其他异常 HTML 或 JSON `code != "0"` → `unknown`。

## 2. 同步变动比对（Diff）与去重

实现位于 `timetable_sync_diff.dart`。教务拉取成功后，只拿**最新教务源数据**与**本地教务源缓存**比对（不碰用户配色、备注、调课等覆盖层）：

- **稳定键**：
  - 正常课程：`KCH|KXH|SKXQ|KSJC|JSJC|SKZC`
  - 未排课：`other|KCH|KXH`
  - 教务考试：`exam|KCH|date|start`
- **6 种变动类型（`TimetableChangeType`）**：`added`、`removed`、`locationChanged`、`teacherChanged`、`timeChanged`、`retakeFlagChanged`。
- **归并规则**：同一门课（`KCH + KXH`）在同一次同步中同时出现 `removed` 和 `added` 时，一对一归并为 `timeChanged`（优先配对同星期同节次），避免刷屏两条提醒。
- **字段规范化**：教师名单统一逗号并排序后再比对（顺序变化不误报）；`JASMC` 空字符串与 `null` 等价；忽略 `rows` 顺序和冗余展示字段。
- **只弹一次提醒**：每条变动记录包含 `time`、`courseWeeks`、`termStartDate` 和内容指纹 `fingerprint`；已通知过的指纹不再重复弹窗，同一时段再次变更会生成新指纹并重新提醒。

## 3. 本地覆盖、调课与单次课转考试

- **拖动调课（`timetable/overrides.json`）**：教务同步会覆盖源课表，因此拖动调课单独存为覆盖记录（按 `courseId + origDay/origStart/origEnd + origWeeks` 匹配），每次同步后再套用。
  - **教务优先失效**：只在教务同步成功后检查——若原课消失、原时段星期/节次变化或 `SKZC` 变化，自动删除失效记录；解绑和同步失败不删除记录。
  - **手动课**：拖动直接修改手动课自身时段，不走覆盖记录。
  - **恢复原位置**：一次性清除该时段的全部覆盖记录，还原回教务原时间。
- **单次课程改为考试**：仅把当前周的这一时段转为独立手动考试日程（教务课通过本地覆盖移除该周，不动教务快照；手动课直接移除该周），转换后与原课解耦，且撤销整天调课不会恢复原次课程。

## 4. 多课表、导入导出、提醒与桌面小组件

- **多课表管理**（`timetable_multi_models.dart`、`timetable_switcher_sheet.dart`）：支持在教务课表之外新建和切换多份本地课表。
- **WakeUp 导出/导入**（`timetable_export_api.dart`、`timetable_import_api.dart`）：生成或解析 WakeUp 分享口令；真实分享与导入需先同意隐私政策，内置演示口令仅本地解析。
- **上课提醒与次日提醒**（`timetable_notify_service.dart`、`timetable_next_day_reminder.dart`）：
  - 「每周第一天」设为周日只改列顺序，周次仍按教务周一到周日计算；
  - 提醒时间取 `jc.do`（行内自带时间时优先），解绑后自动取消已排提醒并保留开关状态，重新同步后重排；`SFSY=0` 的节次不提醒。
- **Android 桌面小组件**：基于 Jetpack Glance + AlarmManager 精准刷新，提供 **4×6（可缩放周课表）**、**4×2（今日课表）** 和 **2×2（紧凑课表）** 三种规格及添加预览图。

## 5. 测试与夹具

所有单元测试仅使用 `test/fixtures/timetable/` 下的脱敏合成夹具（学号白名单 `202512340001`），真实抓包文件已 `.gitignore`，详见 [课表测试夹具说明](../../../test/fixtures/timetable/README.md)。
