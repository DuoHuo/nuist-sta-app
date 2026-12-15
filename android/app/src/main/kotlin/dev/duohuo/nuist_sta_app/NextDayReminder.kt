package dev.duohuo.nuist_sta_app

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import kotlin.math.roundToInt

/** 明日课表专用本地调度，不涉及课前提醒，也不在后台访问网络或凭据。 */
object NextDayReminder {
    internal const val CHANNEL_ID = "timetable_next_day"
    private const val NOTIFICATION_ID = 2200
    private const val ALARM_REQUEST = 2201
    private const val PREFS = "timetable_next_day"
    const val OPEN_URI = "nuist://timetable/today?focus=tomorrow"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun alarmIntent(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context, ALARM_REQUEST,
        Intent(context, NextDayReminderReceiver::class.java).setAction("nuist.TIMETABLE_EVE"),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /** 按日期合并整学期课程文案，保存天气偏好；关闭/解绑时清空并取消闹钟。 */
    fun update(context: Context, args: Map<*, *>, diagnostics: MutableList<Map<String, Any?>> = mutableListOf()): Boolean {
        val minute = (args["minuteOfDay"] as? Number)?.toInt() ?: 1320
        val enabled = args["enabled"] == true
        val stored = prefs(context)
        val payloads = if (enabled) {
            val cached = try {
                JSONObject(stored.getString("payloads", "{}") ?: "{}")
            } catch (error: Exception) {
                diagnostics.add(notifyFailureDetails(error, "next_day.decode") + ("reason_code" to "reminder_cache_invalid_json"))
                return false
            }
            val dates = (args["dates"] as List<*>).map { it as String }.toSet()
            cached.keys().asSequence().toList().filter { it !in dates }.forEach(cached::remove)
            (args["payloads"] as Map<*, *>).forEach { (date, value) ->
                cached.put(date as String, JSONObject(value as Map<*, *>))
            }
            cached
        } else JSONObject()
        val saved = prefs(context).edit()
            .putBoolean("enabled", enabled)
            .putInt("minuteOfDay", if (minute in 1260..1410 && minute % 30 == 0) minute else 1320)
            .putString("payloads", payloads.toString())
            .putString("weatherMode", args["weatherMode"] as String)
            .putBoolean("weatherTemperature", args["weatherTemperature"] == true)
            // lastEveNotifyDate 独立保留，开关反复切换/改时间不会在当天重复推送。
            .commit()
        if (saved) reschedule(context, diagnostics)
        return saved
    }

    /** 只排下一次本机时间闹钟；系统广播、App 更新和每次闹钟后都会重排。 */
    fun reschedule(context: Context, diagnostics: MutableList<Map<String, Any?>> = mutableListOf()) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pending = alarmIntent(context)
        alarms.cancel(pending)
        if (!prefs(context).getBoolean("enabled", false)) {
            NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
            return
        }
        createChannel(context)
        val now = Calendar.getInstance()
        val minute = prefs(context).getInt("minuteOfDay", 1320)
        val target = (now.clone() as Calendar).apply {
            set(Calendar.HOUR_OF_DAY, minute / 60)
            set(Calendar.MINUTE, minute % 60)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (now.timeInMillis >= target.timeInMillis) {
            // 最晚当日 23:59:59；跨午夜只取新一天的文案，绝不补昨天。
            notifyToday(context, now, diagnostics)
            target.add(Calendar.DAY_OF_MONTH, 1)
        }
        try {
            if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, target.timeInMillis, pending)
                return
            }
            diagnostics.add(mapOf("reason_code" to "exact_alarm_permission_unavailable", "stage" to "next_day.schedule"))
        } catch (error: RuntimeException) {
            diagnostics.add(notifyFailureDetails(error, "next_day.schedule") + ("reason_code" to "exact_alarm_failed"))
            // 权限被撤销等情况退回非精确闹钟，不要求用户跳系统设置。
        }
        try {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, target.timeInMillis, pending)
        } catch (error: RuntimeException) {
            diagnostics.add(notifyFailureDetails(error, "next_day.schedule") + ("reason_code" to "alarm_schedule_failed"))
            // 系统调度服务暂不可用时等待下次启动/系统广播重试。
        }
    }

    private fun createChannel(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(NotificationChannel(
            CHANNEL_ID, "明日课表", NotificationManager.IMPORTANCE_DEFAULT,
        ).apply { description = "每晚推送次日课程安排" })
    }

    /** 手动选择有课或无课时只发送匹配的今日计划，不消耗晚间定时提醒。 */
    internal fun notifyToday(
        context: Context, now: Calendar, diagnostics: MutableList<Map<String, Any?>>,
        requestedCourses: Boolean? = null,
    ): Boolean {
        val scheduled = requestedCourses == null
        val stored = prefs(context)
        val day = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(now.time)
        if (scheduled && stored.getString("lastEveNotifyDate", null) == day) return false
        val payload = try {
            JSONObject(stored.getString("payloads", "{}") ?: "{}").optJSONObject(day)
        } catch (error: Exception) {
            diagnostics.add(notifyFailureDetails(error, "next_day.decode") + ("reason_code" to "reminder_cache_invalid_json"))
            null
        } ?: return false
        val courseTitle = payload.optString("title")
        if (!scheduled) {
            val hasCourses = !courseTitle.contains("没课") && courseTitle != "明天有 PU 活动"
            if (hasCourses != requestedCourses) return false
            createChannel(context)
        }
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        val system = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (system.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE) return false
        val tomorrow = (now.clone() as Calendar).apply { add(Calendar.DAY_OF_MONTH, 1) }
        val weather = weatherForDate(
            context, SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(tomorrow.time),
            courseTitle.contains("没课"), diagnostics,
        )
        val title = listOfNotNull(courseTitle, weather).joinToString(" · ")
        val body = payload.optString("body")
        val notification = notification(context, title, body)
        // 先持久化去重标记；进程在 notify 后被杀也不会再弹一次。
        if (scheduled && !stored.edit().putString("lastEveNotifyDate", day).commit()) return false
        try {
            manager.notify(NOTIFICATION_ID, notification)
            return true
        } catch (error: SecurityException) {
            diagnostics.add(notifyFailureDetails(error, "next_day.notify") + ("reason_code" to "notification_permission_revoked"))
            // 恰在发送时撤销权限：恢复标记，重新授权后当晚仍可补推。
            if (scheduled) stored.edit().remove("lastEveNotifyDate").commit()
            return false
        }
    }

    /** 单独构建通知，去重标记仍只由实际调度写入。 */
    private fun notification(context: Context, title: String, body: String): android.app.Notification {
        val open = NotifyStore.launchIntent(context, "/apps/timetable?focus=tomorrow")
        val contentIntent = PendingIntent.getActivity(
            context, NOTIFICATION_ID, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(AppIconStore.currentIconResId(context))
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().setBigContentTitle(title).bigText(body))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .build()
    }

    /** 每晚读取最新的本地天气 JSON，按明天的日期匹配，超出预报范围时不拼接天气。 */
    private fun weatherForDate(context: Context, date: String, noCourses: Boolean,
                               diagnostics: MutableList<Map<String, Any?>>): String? {
        val stored = prefs(context)
        val mode = stored.getString("weatherMode", "rainSnow") ?: "rainSnow"
        if (mode == "none") return null
        // 与 path_provider 的 Android 应用文档目录保持一致，直接读取 Flutter 天气缓存。
        val file = File(context.getDir("flutter", Context.MODE_PRIVATE), "weather/cache.json")
        if (!file.exists()) return null
        return try {
            val days = JSONObject(file.readText()).getJSONObject("data").getJSONArray("days")
            val day = (0 until days.length()).asSequence().map { days.getJSONObject(it) }
                .firstOrNull { it.optString("date") == date } ?: return null
            nextDayReminderWeatherText(
                mode, stored.getBoolean("weatherTemperature", false),
                day.optString("skycon"), day.optDouble("temp_min"), day.optDouble("temp_max"), noCourses,
            )
        } catch (error: Exception) {
            diagnostics.add(notifyFailureDetails(error, "next_day.weather.read") + ("reason_code" to "weather_cache_read_failed"))
            null
        }
    }
}

/** 按天气范围与温度开关生成标题末尾文案，仅雨雪天提醒带伞。 */
internal fun nextDayReminderWeatherText(mode: String, temperature: Boolean, skycon: String?,
                                       tempMin: Double?, tempMax: Double?, noCourses: Boolean): String? {
    if (mode == "none") return null
    val code = skycon?.trim()?.uppercase(Locale.ROOT)
    val wet = when (code) {
        "LIGHT_RAIN", "MODERATE_RAIN", "HEAVY_RAIN", "STORM_RAIN" -> "有雨"
        "SLEET" -> "雨夹雪"
        "LIGHT_SNOW", "MODERATE_SNOW", "HEAVY_SNOW", "STORM_SNOW" -> "有雪"
        else -> null
    }
    if (mode == "rainSnow" && wet == null) return null
    val label = when (code) {
        "CLEAR_DAY", "CLEAR_NIGHT" -> "晴"
        "PARTLY_CLOUDY_DAY", "PARTLY_CLOUDY_NIGHT" -> "多云"
        "CLOUDY" -> "阴"
        "LIGHT_HAZE" -> "轻度雾霾"
        "MODERATE_HAZE" -> "中度雾霾"
        "HEAVY_HAZE" -> "重度雾霾"
        "FOG" -> "雾"
        "DUST" -> "浮尘"
        "SAND" -> "沙尘"
        "WIND" -> "大风"
        else -> wet ?: return null
    }
    val degrees = if (temperature && tempMin != null && tempMax != null && tempMin.isFinite() && tempMax.isFinite())
        "${tempMin.roundToInt()}–${tempMax.roundToInt()}℃" else null
    return if (wet != null) {
        listOfNotNull(wet, degrees, if (noCourses) "出门记得带伞" else "记得带伞").joinToString("，")
    } else listOfNotNull(label, degrees).joinToString(" · ")
}

/** 闹钟、开机、校时、时区变化和升级后恢复下一次本地调度。 */
class NextDayReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in ALLOWED_ACTIONS) return
        val pending = goAsync()
        val app = context.applicationContext
        TimetableNativeWork.background(app, "next_day.dispatch", "next_day_dispatch_failed", pending::finish) {
            NextDayReminder.reschedule(app, it)
        }
    }

    companion object {
        private val ALLOWED_ACTIONS = setOf(
            "nuist.TIMETABLE_EVE",
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
        )
    }
}
