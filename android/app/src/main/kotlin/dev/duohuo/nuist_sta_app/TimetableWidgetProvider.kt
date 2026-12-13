package dev.duohuo.nuist_sta_app

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import dev.duohuo.nuist_sta_app.widget.TimetableWeekWidgetRuntime
import dev.duohuo.nuist_sta_app.widget.TimetableWidgetRuntime
import dev.duohuo.nuist_sta_app.widget.TimetableWidgetUpdates

/** 4×2 今日课表。保留组件名，使已固定的小组件在应用升级后继续有效。 */
open class TimetableWidgetProvider : AppWidgetProvider() {
    protected open val square: Boolean = false

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            TimetableWidgetUpdates.ACTION_TICK -> {
                val pending = goAsync()
                val app = context.applicationContext
                TimetableNativeWork.background(app, "widget.tick", "widget_broadcast_failed", pending::finish) {
                    val manager = AppWidgetManager.getInstance(app)
                    TimetableWidgetRuntime.render(app, manager,
                        manager.getAppWidgetIds(ComponentName(app, TimetableWidgetProvider::class.java)), false)
                    TimetableWidgetRuntime.render(app, manager,
                        manager.getAppWidgetIds(ComponentName(app, TimetableWidget2x2Provider::class.java)), true)
                    TimetableWeekWidgetRuntime.render(app, manager,
                        manager.getAppWidgetIds(ComponentName(app, TimetableWeekWidgetProvider::class.java)))
                    TimetableWidgetUpdates.schedule(app)
                }
            }
            TimetableWidgetUpdates.ACTION_REFRESH -> {
                val manager = AppWidgetManager.getInstance(context)
                update(context, manager, manager.getAppWidgetIds(ComponentName(context, javaClass)), "refresh")
            }
            else -> super.onReceive(context, intent)
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        update(context, manager, appWidgetIds, "update")
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        update(context, manager, intArrayOf(id), "resize")
    }

    override fun onDisabled(context: Context) {
        val pending = goAsync()
        TimetableNativeWork.background(context, "widget.disabled", "widget_broadcast_failed", pending::finish) {
            TimetableWidgetUpdates.schedule(context)
        }
    }

    private fun update(context: Context, manager: AppWidgetManager, ids: IntArray, stage: String) {
        val pending = goAsync()
        val app = context.applicationContext
        TimetableNativeWork.background(app, "widget.$stage", "widget_broadcast_failed", pending::finish) {
            TimetableWidgetRuntime.render(app, manager, ids, square)
            TimetableWidgetUpdates.schedule(app)
        }
    }

    companion object {
        /** 接收 Flutter 现有 payload，并通知三种尺寸刷新。 */
        fun savePayload(context: Context, json: String) = TimetableWidgetUpdates.save(context, json)

        /** 开机、时间变化和手动同步共用入口。 */
        fun refreshAll(context: Context, force: Boolean = false) = TimetableWidgetUpdates.refresh(context, force)

        /** 配置变化影响密度、语言和字号，统一重新组合。 */
        fun refreshIfNightChanged(context: Context) = TimetableWidgetUpdates.refresh(context)
    }
}
