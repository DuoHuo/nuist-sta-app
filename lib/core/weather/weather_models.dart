import 'dart:collection';

/// 将本地日期格式化为 `YYYY-MM-DD`，用于索引逐日天气数据。
String formatWeatherDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// 解析 `YYYY-MM-DD` 日期键为本地日期；格式非法返回 null。
DateTime? parseWeatherDateKey(String key) {
  final parts = key.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return null;
  return dt;
}

int? _asInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite) return raw.round();
  if (raw is String) {
    final trimmed = raw.trim();
    final direct = int.tryParse(trimmed);
    if (direct != null) return direct;
    final parsed = double.tryParse(trimmed);
    if (parsed != null && parsed.isFinite) return parsed.round();
  }
  return null;
}

double? _asDouble(Object? raw) {
  if (raw is num && raw.isFinite) return raw.toDouble();
  if (raw is String) {
    final parsed = double.tryParse(raw.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}

String? _asNonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// 气象预警等级（彩云 v3）：严格按服务端 `level` 字段解析，绝不从标题或 ID 推断。
enum WeatherAlertLevel {
  red('红色预警', 4),
  orange('橙色预警', 3),
  yellow('黄色预警', 2),
  blue('蓝色预警', 1);

  const WeatherAlertLevel(this.label, this.priority);

  /// 界面展示的中文等级标签。
  final String label;

  /// 排序权重，数值越大越靠前。
  final int priority;

  /// 解析服务端 `level` 字符串；为空或未知值返回 null。
  static WeatherAlertLevel? tryParse(Object? raw) {
    if (raw is! String) return null;
    switch (raw.trim().toLowerCase()) {
      case 'red':
        return WeatherAlertLevel.red;
      case 'orange':
        return WeatherAlertLevel.orange;
      case 'yellow':
        return WeatherAlertLevel.yellow;
      case 'blue':
        return WeatherAlertLevel.blue;
      default:
        return null;
    }
  }

  /// 按 `red > orange > yellow > blue > null` 降序比较两个等级。
  static int comparePriority(WeatherAlertLevel? a, WeatherAlertLevel? b) {
    final pa = a?.priority ?? 0;
    final pb = b?.priority ?? 0;
    return pb.compareTo(pa);
  }
}

/// 实况天气数据。
class WeatherRealtime {
  const WeatherRealtime({
    required this.skycon,
    required this.temp,
    this.apparentTemp,
    this.humidity,
    this.windSpeed,
    this.windDir,
    this.aqi,
    this.keypoint = '',
  });

  /// 天气现象代码（如 `CLEAR_DAY`、`LIGHT_RAIN`）。
  final String skycon;

  /// 当前温度（摄氏度）。
  final double temp;

  /// 体感温度（摄氏度）。
  final double? apparentTemp;

  /// 相对湿度（0~1）。
  final double? humidity;

  /// 风速（km/h，公制默认）。
  final double? windSpeed;

  /// 风向角度（0~360°）。
  final double? windDir;

  /// 空气质量指数（国标 chn）。
  final int? aqi;

  /// 一句话天气提示。
  final String keypoint;

  /// 百分比形式的湿度（0~100）。
  int? get humidityPercent =>
      humidity == null ? null : (humidity!.clamp(0.0, 1.0) * 100).round();

  /// 国标 AQI 中文等级。
  String? get aqiLabel {
    final v = aqi;
    if (v == null || v < 0) return null;
    if (v <= 50) return '优';
    if (v <= 100) return '良';
    if (v <= 150) return '轻度污染';
    if (v <= 200) return '中度污染';
    if (v <= 300) return '重度污染';
    return '严重污染';
  }

  /// 风向角度对应的八方位中文风向。
  String? get windDirectionLabel {
    final dir = windDir;
    if (dir == null) return null;
    final normalized = ((dir % 360) + 360) % 360;
    const labels = ['北风', '东北风', '东风', '东南风', '南风', '西南风', '西风', '西北风'];
    final index = ((normalized + 22.5) ~/ 45) % 8;
    return labels[index];
  }

  Map<String, dynamic> toJson() => {
    'skycon': skycon,
    'temp': temp,
    if (apparentTemp != null) 'apparent_temp': apparentTemp,
    if (humidity != null) 'humidity': humidity,
    if (windSpeed != null) 'wind_speed': windSpeed,
    if (windDir != null) 'wind_dir': windDir,
    if (aqi != null) 'aqi': aqi,
    'keypoint': keypoint,
  };

  static WeatherRealtime? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final skycon = _asNonEmptyString(raw['skycon']);
    final temp = _asDouble(raw['temp']);
    if (skycon == null || temp == null) return null;
    return WeatherRealtime(
      skycon: skycon,
      temp: temp,
      apparentTemp: _asDouble(raw['apparent_temp']),
      humidity: _asDouble(raw['humidity']),
      windSpeed: _asDouble(raw['wind_speed']),
      windDir: _asDouble(raw['wind_dir']),
      aqi: _asInt(raw['aqi']),
      keypoint: (raw['keypoint'] is String)
          ? (raw['keypoint'] as String).trim()
          : '',
    );
  }
}

/// 气象预警条目（彩云 v3）。
class WeatherAlert {
  const WeatherAlert({
    required this.id,
    required this.type,
    required this.level,
    required this.title,
    required this.pubTime,
    required this.description,
  });

  /// 预警唯一标识，原样保留用于本地已读关闭去重。
  final String id;

  /// 预警类型编码（如 `156110214`）。
  final String type;

  /// 预警等级；服务端缺失或未知时为 null，不从标题或 ID 推断。
  final WeatherAlertLevel? level;

  /// 预警标题。
  final String title;

  /// 发布时间戳（秒级）。
  final int pubTime;

  /// 预警正文详情。
  final String description;

  /// 发布时间（本地时区）；`pubTime <= 0` 时返回 null。
  DateTime? get publishedAt => pubTime > 0
      ? DateTime.fromMillisecondsSinceEpoch(pubTime * 1000).toLocal()
      : null;

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'level': level?.name,
    'title': title,
    'pub_time': pubTime,
    'description': description,
  };

  static WeatherAlert? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final idRaw = raw['id'];
    if (idRaw is! String || idRaw.isEmpty) return null;
    final title = (raw['title'] is String)
        ? (raw['title'] as String).trim()
        : '';
    final description = (raw['description'] is String)
        ? (raw['description'] as String).trim()
        : '';
    if (title.isEmpty && description.isEmpty) return null;
    return WeatherAlert(
      id: idRaw,
      type: raw['type'] is String ? raw['type'] as String : '',
      level: WeatherAlertLevel.tryParse(raw['level']),
      title: title,
      pubTime: _asInt(raw['pub_time']) ?? 0,
      description: description,
    );
  }
}

/// 逐小时预报条目。
class WeatherHour {
  const WeatherHour({
    required this.h,
    required this.skycon,
    required this.temp,
    this.prob,
  });

  /// 小时（0..23）。
  final int h;

  /// 天气现象代码。
  final String skycon;

  /// 温度（摄氏度）。
  final double temp;

  /// 降水概率（0~100）。
  final int? prob;

  Map<String, dynamic> toJson() => {
    'h': h,
    'skycon': skycon,
    'temp': temp,
    if (prob != null) 'prob': prob,
  };

  static WeatherHour? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final h = _asInt(raw['h']);
    final skycon = _asNonEmptyString(raw['skycon']);
    final temp = _asDouble(raw['temp']);
    if (h == null || h < 0 || h > 23 || skycon == null || temp == null) {
      return null;
    }
    final prob = _asInt(raw['prob']);
    return WeatherHour(
      h: h,
      skycon: skycon,
      temp: temp,
      prob: prob?.clamp(0, 100),
    );
  }
}

/// 单日天气数据（逐日与逐小时日期并集）。
///
/// 末尾仅有小时数据的日期，逐日字段（[skycon]、[tempMin]、[tempMax] 等）为 null；
/// 昨日无小时数据时 [hours] 为空列表。
class WeatherDay {
  WeatherDay({
    required this.date,
    this.skycon,
    this.tempMin,
    this.tempMax,
    this.precipProb,
    this.windSpeed,
    this.sunrise,
    this.sunset,
    List<WeatherHour> hours = const [],
  }) : hours = List<WeatherHour>.unmodifiable(
         [...hours]..sort((a, b) => a.h.compareTo(b.h)),
       );

  /// 日期键（`YYYY-MM-DD`）。
  final String date;

  /// 逐日天气现象；仅含小时数据的末尾日期为 null。
  final String? skycon;

  /// 最低温度。
  final double? tempMin;

  /// 最高温度。
  final double? tempMax;

  /// 降水概率（0~100）。
  final int? precipProb;

  /// 风速。
  final double? windSpeed;

  /// 日出时间（如 `06:12`）。
  final String? sunrise;

  /// 日落时间（如 `17:45`）。
  final String? sunset;

  /// 逐小时预报列表，按小时升序排列。
  final List<WeatherHour> hours;

  /// 是否包含完整逐日预报（以 `skycon != null` 为准）。
  bool get hasDailyForecast => skycon != null && skycon!.isNotEmpty;

  /// 解析后的本地日期对象。
  DateTime? get parsedDate => parseWeatherDateKey(date);

  Map<String, dynamic> toJson() => {
    'date': date,
    'skycon': skycon,
    'temp_min': tempMin,
    'temp_max': tempMax,
    'precip_prob': precipProb,
    'wind_speed': windSpeed,
    'sunrise': sunrise,
    'sunset': sunset,
    'hours': [for (final hour in hours) hour.toJson()],
  };

  static WeatherDay? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final date = _asNonEmptyString(raw['date']);
    if (date == null || parseWeatherDateKey(date) == null) return null;
    final rawHours = raw['hours'];
    final hours = <WeatherHour>[];
    if (rawHours is List) {
      for (final item in rawHours) {
        final parsed = WeatherHour.tryFromJson(item);
        if (parsed != null) hours.add(parsed);
      }
    }
    final prob = _asInt(raw['precip_prob']);
    return WeatherDay(
      date: date,
      skycon: _asNonEmptyString(raw['skycon']),
      tempMin: _asDouble(raw['temp_min']),
      tempMax: _asDouble(raw['temp_max']),
      precipProb: prob?.clamp(0, 100),
      windSpeed: _asDouble(raw['wind_speed']),
      sunrise: _asNonEmptyString(raw['sunrise']),
      sunset: _asNonEmptyString(raw['sunset']),
      hours: hours,
    );
  }
}

/// 完整的校园天气响应模型。
class WeatherData {
  WeatherData({
    required this.campus,
    this.unit = 'metric',
    this.timezone = 'Asia/Shanghai',
    required this.updatedAt,
    required this.alertsUpdatedAt,
    this.realtime,
    List<WeatherAlert> alerts = const [],
    List<WeatherDay> days = const [],
  }) : alerts = List<WeatherAlert>.unmodifiable(
         [...alerts]..sort((a, b) {
           final byLevel = WeatherAlertLevel.comparePriority(a.level, b.level);
           if (byLevel != 0) return byLevel;
           return b.pubTime.compareTo(a.pubTime);
         }),
       ),
       days = List<WeatherDay>.unmodifiable(days),
       daysByDate = UnmodifiableMapView({
         for (final day in days) day.date: day,
       }),
       dailyForecastDays = List<WeatherDay>.unmodifiable([
         for (final day in days)
           if (day.hasDailyForecast) day,
       ]);

  /// 校区名称。
  final String campus;

  /// 计量单位，默认 `metric`。
  final String unit;

  /// 时区，默认 `Asia/Shanghai`。
  final String timezone;

  /// 天气主数据更新时间戳（秒级）。
  final int updatedAt;

  /// 预警数据更新时间戳（秒级）。
  final int alertsUpdatedAt;

  /// 实况天气。
  final WeatherRealtime? realtime;

  /// 按严重程度 `red > orange > yellow > blue > null` 排好序的生效预警列表。
  final List<WeatherAlert> alerts;

  /// 逐日与逐小时日期并集列表。
  final List<WeatherDay> days;

  /// 按 `YYYY-MM-DD` 索引的日期查找表。
  final Map<String, WeatherDay> daysByDate;

  /// 过滤出 `skycon != null` 的有效逐日预报列表。
  final List<WeatherDay> dailyForecastDays;

  /// 主数据更新时间（本地时区）；无效时间戳返回 null。
  DateTime? get updatedAtDateTime => updatedAt > 0
      ? DateTime.fromMillisecondsSinceEpoch(updatedAt * 1000).toLocal()
      : null;

  /// 预警更新时间（本地时区）；无效时间戳返回 null。
  DateTime? get alertsUpdatedAtDateTime => alertsUpdatedAt > 0
      ? DateTime.fromMillisecondsSinceEpoch(alertsUpdatedAt * 1000).toLocal()
      : null;

  /// 缓存是否超过 24 小时（超期后首页 Banner 不展示过期实况温度）。
  bool isRealtimeStale(DateTime now) {
    if (updatedAt <= 0) return true;
    final updatedUtc = DateTime.fromMillisecondsSinceEpoch(
      updatedAt * 1000,
      isUtc: true,
    );
    return now.toUtc().difference(updatedUtc) > const Duration(hours: 24);
  }

  /// 按本地日期查找并集日条目。
  WeatherDay? dayForDate(DateTime date) =>
      daysByDate[formatWeatherDateKey(date)];

  /// 按 `YYYY-MM-DD` 查找并集日条目。
  WeatherDay? dayForKey(String dateKey) => daysByDate[dateKey];

  /// 仅在命中完整逐日预报（`skycon != null`）时返回该日数据。
  WeatherDay? dailyForecastForDate(DateTime date) {
    final day = dayForDate(date);
    return day != null && day.hasDailyForecast ? day : null;
  }

  Map<String, dynamic> toJson() => {
    'campus': campus,
    'unit': unit,
    'timezone': timezone,
    'updated_at': updatedAt,
    'alerts_updated_at': alertsUpdatedAt,
    if (realtime != null) 'realtime': realtime!.toJson(),
    'alerts': [for (final alert in alerts) alert.toJson()],
    'days': [for (final day in days) day.toJson()],
  };

  factory WeatherData.fromJson(Map<String, dynamic> json) {
    final campus = _asNonEmptyString(json['campus']) ?? '';
    final unit = _asNonEmptyString(json['unit']) ?? 'metric';
    final timezone = _asNonEmptyString(json['timezone']) ?? 'Asia/Shanghai';
    final updatedAt = _asInt(json['updated_at']) ?? 0;
    final alertsUpdatedAt = _asInt(json['alerts_updated_at']) ?? 0;
    final realtime = WeatherRealtime.tryFromJson(json['realtime']);

    final alerts = <WeatherAlert>[];
    final rawAlerts = json['alerts'];
    if (rawAlerts is List) {
      for (final item in rawAlerts) {
        final parsed = WeatherAlert.tryFromJson(item);
        if (parsed != null) alerts.add(parsed);
      }
    }

    final days = <WeatherDay>[];
    final rawDays = json['days'];
    if (rawDays is List) {
      for (final item in rawDays) {
        final parsed = WeatherDay.tryFromJson(item);
        if (parsed != null) days.add(parsed);
      }
    }

    return WeatherData(
      campus: campus,
      unit: unit,
      timezone: timezone,
      updatedAt: updatedAt,
      alertsUpdatedAt: alertsUpdatedAt,
      realtime: realtime,
      alerts: alerts,
      days: days,
    );
  }
}

/// 解析 `/api/v1/weather` 响应体；顶层结构非法时抛出 [FormatException]。
WeatherData parseWeatherResponse(Object? raw) {
  if (raw is! Map) {
    throw const FormatException('天气响应格式无效：顶层不是 JSON 对象');
  }
  final map = Map<String, dynamic>.from(raw);
  final hasAnySection =
      map['realtime'] != null || map['days'] is List || map['alerts'] is List;
  if (!hasAnySection) {
    throw const FormatException('天气响应缺少有效数据字段');
  }
  return WeatherData.fromJson(map);
}

/// 本地持久化的天气缓存（含条件请求校验头与最近拉取时间）。
class WeatherCache {
  const WeatherCache({
    required this.data,
    required this.fetchedAt,
    this.etag,
    this.lastModified,
  });

  final WeatherData data;
  final DateTime fetchedAt;
  final String? etag;
  final String? lastModified;

  Map<String, dynamic> toJson() => {
    'data': data.toJson(),
    'fetched_at': fetchedAt.toUtc().toIso8601String(),
    if (etag != null) 'etag': etag,
    if (lastModified != null) 'last_modified': lastModified,
  };

  static WeatherCache? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final dataRaw = raw['data'];
    if (dataRaw is! Map) return null;
    final fetchedRaw = raw['fetched_at'];
    final fetchedAt = fetchedRaw is String
        ? DateTime.tryParse(fetchedRaw)?.toLocal()
        : null;
    if (fetchedAt == null) return null;
    return WeatherCache(
      data: WeatherData.fromJson(Map<String, dynamic>.from(dataRaw)),
      fetchedAt: fetchedAt,
      etag: _asNonEmptyString(raw['etag']),
      lastModified: _asNonEmptyString(raw['last_modified']),
    );
  }
}
