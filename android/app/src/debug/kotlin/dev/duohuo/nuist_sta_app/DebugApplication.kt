package dev.duohuo.nuist_sta_app

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar

/** 只随 Debug 构建注册。复用业务通知渠道和样式，不改写闹钟、去重状态或更新任务。 */
class DebugApplication : Application(), ActivityChannels {
    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    private val customChannel = "nuist.debug.notifications"
    private var nextId = 0

    override fun attach(activity: MainActivity, engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "nuist/debug")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "restart" -> {
                        // FlutterActivity 持有独立引擎，重建后从新环境的存储重新启动。
                        result.success(null)
                        activity.window.decorView.post { activity.recreate() }
                    }
                    "canNotify", "notify" -> {
                        val type = call.argument<String>("type")
                        val channel = when (type) {
                            "classReminder" -> ReminderScheduler.CHANNEL_ID
                            "tomorrow", "tomorrowFree" -> NextDayReminder.CHANNEL_ID
                            "updateProgress", "updateReady" -> AppUpdateService.CHANNEL_ID
                            "custom" -> customChannel
                            else -> {
                                result.error("invalid", "请选择通知类型", null)
                                return@setMethodCallHandler
                            }
                        }
                        if (call.method == "canNotify") {
                            result.success(canNotify(channel))
                            return@setMethodCallHandler
                        }
                        if (!canNotify(channel)) {
                            result.error("permission", "请开启应用和所选渠道的通知权限", null)
                            return@setMethodCallHandler
                        }
                        when (channel) {
                            ReminderScheduler.CHANNEL_ID, NextDayReminder.CHANNEL_ID ->
                                dispatchReminder(type!!, result)
                            AppUpdateService.CHANNEL_ID -> {
                                manager.notify(customChannel, ++nextId, AppUpdateService.preview(this, type == "updateProgress"))
                                result.success(null)
                            }
                            else -> {
                                val title = call.argument<String>("title").orEmpty().trim()
                                val body = call.argument<String>("body").orEmpty().trim()
                                if (title.codePointCount(0, title.length) !in 1..60 ||
                                    body.codePointCount(0, body.length) !in 1..240
                                ) {
                                    result.error("invalid", "请填写 1 至 60 字标题与 1 至 240 字正文", null)
                                    return@setMethodCallHandler
                                }
                                manager.notify(customChannel, ++nextId, customNotification(title, body))
                                result.success(null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun dispatchReminder(type: String, result: MethodChannel.Result) {
        val upcoming = type == "classReminder"
        val stage = if (upcoming) "reminder.dispatch" else "next_day.dispatch"
        TimetableNativeWork.reply(result, "notify", "发送提醒失败", stage, action = {
            val diagnostics = mutableListOf<Map<String, Any?>>()
            val now = Calendar.getInstance()
            val sent = if (upcoming) {
                val alarm = ReminderScheduler.alarms(this, diagnostics).firstOrNull {
                    it.getLongExtra("fireAt", 0L) > now.timeInMillis
                }
                alarm != null && ReminderScheduler.show(this, alarm, diagnostics)
            } else {
                NextDayReminder.notifyToday(this, now, diagnostics, requestedCourses = type == "tomorrow")
            }
            NativeBackgroundDiagnostics.enqueue(this, diagnostics)
            when {
                sent -> null
                diagnostics.isNotEmpty() -> "发送提醒失败，请检查通知权限和诊断日志"
                upcoming -> "暂无待发送的上课提醒，请检查课表和上课提醒设置"
                else -> "明日提醒计划与所选场景不匹配，请检查课表和明日提醒设置"
            }
        }, onSuccess = { message ->
            if (message is String) result.error("unavailable", message, null) else result.success(null)
        })
    }

    private fun canNotify(channel: String): Boolean =
        (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) &&
            manager.areNotificationsEnabled() &&
            manager.getNotificationChannel(channel)?.importance != NotificationManager.IMPORTANCE_NONE

    private fun customNotification(title: String, body: String): Notification {
        manager.createNotificationChannel(
            NotificationChannel(customChannel, "调试通知", NotificationManager.IMPORTANCE_DEFAULT)
        )
        val open = PendingIntent.getActivity(
            this, 8787, NotifyStore.launchIntent(this, NotifyStore.ROUTE_TIMETABLE),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return Notification.Builder(this, customChannel)
            .setSmallIcon(AppIconStore.currentIconResId(this))
            .setContentTitle("【测试】$title")
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
    }
}
