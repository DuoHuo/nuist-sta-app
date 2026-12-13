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
import android.content.res.Configuration
import android.os.Build
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/** 明日课表专用本地调度，不涉及课前提醒，也不在后台访问网络或凭据。 */
object NextDayReminder {
    private const val CHANNEL_ID = "timetable_next_day"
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

    /** 原子替换所有日期文案，关闭/解绑时立即删除文案并取消闹钟。 */
    fun update(context: Context, args: Map<*, *>, diagnostics: MutableList<Map<String, Any?>> = mutableListOf()): Boolean {
        val minute = (args["minuteOfDay"] as? Number)?.toInt() ?: 1320
        val enabled = args["enabled"] == true
        val payloads = if (enabled) args["payloads"] as? Map<*, *> ?: emptyMap<Any, Any>()
            else emptyMap<Any, Any>()
        val saved = prefs(context).edit()
            .putBoolean("enabled", enabled)
            .putInt("minuteOfDay", if (minute in 1260..1410 && minute % 30 == 0) minute else 1320)
            .putString("payloads", JSONObject(payloads).toString())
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

    private fun notifyToday(context: Context, now: Calendar, diagnostics: MutableList<Map<String, Any?>>) {
        val stored = prefs(context)
        val day = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).format(now.time)
        if (stored.getString("lastEveNotifyDate", null) == day) return
        val payload = try {
            JSONObject(stored.getString("payloads", "{}") ?: "{}").optJSONObject(day)
        } catch (error: Exception) {
            diagnostics.add(notifyFailureDetails(error, "next_day.decode") + ("reason_code" to "reminder_cache_invalid_json"))
            null
        } ?: return
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val system = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (system.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE) return
        val open = NotifyStore.launchIntent(context, "/apps/timetable?focus=tomorrow")
        val contentIntent = PendingIntent.getActivity(
            context, NOTIFICATION_ID, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val title = payload.optString("title")
        val body = payload.optString("body")
        val warm = payload.optString("warmLine", "").takeUnless { it == "null" }.orEmpty()
        val expanded = SpannableString(listOf(body, warm).filter { it.isNotEmpty() }.joinToString("\n"))
        if (warm.isNotEmpty()) {
            val start = expanded.indexOf(warm)
            if (start >= 0) {
                val isNight = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
                val color = if (isNight) 0xFFF5B851.toInt() else 0xFFB7791F.toInt()
                expanded.setSpan(ForegroundColorSpan(color), start, start + warm.length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        val icon = AppIconStore.notificationIcon(context)
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(icon.first)
            .setLargeIcon(icon.second)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().setBigContentTitle(title).bigText(expanded))
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .build()
        // 先持久化去重标记；进程在 notify 后被杀也不会再弹一次。
        if (!stored.edit().putString("lastEveNotifyDate", day).commit()) return
        try {
            manager.notify(NOTIFICATION_ID, notification)
        } catch (error: SecurityException) {
            diagnostics.add(notifyFailureDetails(error, "next_day.notify") + ("reason_code" to "notification_permission_revoked"))
            // 恰在发送时撤销权限：恢复标记，重新授权后当晚仍可补推。
            stored.edit().remove("lastEveNotifyDate").commit()
        }
    }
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
