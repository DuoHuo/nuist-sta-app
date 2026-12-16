package dev.duohuo.nuist_sta_app.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import dev.duohuo.nuist_sta_app.NotifyStore
import dev.duohuo.nuist_sta_app.TimetableWeekWidgetProvider
import dev.duohuo.nuist_sta_app.TimetableWidget2x2Provider
import dev.duohuo.nuist_sta_app.TimetableWidgetProvider
import java.util.Calendar

/** 三种尺寸共用刷新闹钟；周组件按自身渲染输入决定是否需要全量更新。 */
internal object TimetableWidgetUpdates {
    const val ACTION_TICK = "dev.duohuo.nuist_sta_app.WIDGET_TICK"
    const val ACTION_REFRESH = "dev.duohuo.nuist_sta_app.WIDGET_REFRESH"
    const val EXTRA_FORCE = "force"
    private val receivers = listOf(
        TimetableWidgetProvider::class.java,
        TimetableWidget2x2Provider::class.java,
        TimetableWeekWidgetProvider::class.java,
    )

    fun refresh(context: Context, force: Boolean = false) {
        TimetableWidgetData.invalidate(context)
        val manager = AppWidgetManager.getInstance(context)
        for (receiver in receivers) {
            val component = ComponentName(context, receiver)
            val ids = manager.getAppWidgetIds(component)
            if (ids.isNotEmpty()) {
                // 系统更新广播在部分新系统中受保护，应用主动刷新使用自己的显式 action。
                context.sendBroadcast(Intent(ACTION_REFRESH).setComponent(component).putExtra(EXTRA_FORCE, force))
            }
        }
        schedule(context)
    }

    fun save(context: Context, json: String) {
        NotifyStore.prefs(context).edit().putString(NotifyStore.KEY_WIDGET, json).apply()
        refresh(context)
    }

    fun nextRefresh(snapshot: WidgetSnapshot, hasDailyWidgets: Boolean): Long {
        val now = snapshot.now
        var next = Calendar.getInstance().apply {
            timeInMillis = now
            add(Calendar.DAY_OF_MONTH, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        snapshot.jwxtExpiresAt?.let { next = minOf(next, it) }
        if (!hasDailyWidgets || !snapshot.usable) return next
        for (course in snapshot.days.flatMap { it.courses }) {
            for (boundary in listOf(course.start, course.end)) {
                if (boundary > now) next = minOf(next, boundary)
            }
        }
        return next
    }

    fun schedule(context: Context) {
        val alarm = context.getSystemService(AlarmManager::class.java) ?: return
        val pending = PendingIntent.getBroadcast(context, 9_000,
            Intent(context, TimetableWidgetProvider::class.java).setAction(ACTION_TICK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val manager = AppWidgetManager.getInstance(context)
        if (receivers.none { manager.getAppWidgetIds(ComponentName(context, it)).isNotEmpty() }) {
            alarm.cancel(pending)
            return
        }
        val hasDailyWidgets = receivers.take(2).any { manager.getAppWidgetIds(ComponentName(context, it)).isNotEmpty() }
        val at = nextRefresh(TimetableWidgetData.read(context), hasDailyWidgets) + 50L
        try {
            if (NotifyStore.canExact(context)) alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
            else alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        } catch (_: SecurityException) {
            alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        }
    }
}
