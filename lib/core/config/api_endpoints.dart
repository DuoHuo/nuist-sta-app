/// 自有公网服务（非校内地址），按普通常量明文存放，不做 hex 编码。
library;

/// 自有服务的接口根路径。
const String kApiBase = 'https://app.duohuo.org.cn/api/v1';

/// 贡献者名单接口。
const String kContributorsEndpoint = '$kApiBase/contributors';

/// 公告接口。
const String kAnnouncementEndpoint = '$kApiBase/announcement';

/// 校园天气接口。
const String kWeatherEndpoint = '$kApiBase/weather';

/// 课表 WakeUp 分享口令生成接口。
const String kTimetableWakeupEndpoint = '$kApiBase/timetable/wakeup-share';

/// 课表 WakeUp 分享口令导入解析接口。
const String kTimetableWakeupImportEndpoint =
    '$kApiBase/timetable/wakeup-import';

/// 应用更新缓存接口，不由客户端直接访问 GitHub。
const String kUpdateEndpoint = '$kApiBase/updates';
