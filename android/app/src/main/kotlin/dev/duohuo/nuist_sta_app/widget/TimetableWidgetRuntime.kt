package dev.duohuo.nuist_sta_app.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.os.Build
import android.util.SizeF
import android.widget.RemoteViews
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.glance.appwidget.ExperimentalGlanceRemoteViewsApi
import androidx.glance.appwidget.GlanceRemoteViews
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

/** 在广播工作队列中直接组合并推送，不启动 Glance 会话或 WorkManager。 */
@OptIn(ExperimentalGlanceRemoteViewsApi::class)
internal object TimetableWidgetRuntime {
    fun render(context: Context, manager: AppWidgetManager, ids: IntArray, square: Boolean) {
        if (ids.isEmpty()) return
        val app = context.applicationContext
        val snapshot = TimetableWidgetData.read(app)
        val hostMeasured = TimetableWidgetGeometry.isOriginOsHome(app) || TimetableWidgetGeometry.isHonorHome(app)
        for (id in ids) {
            val options = manager.getAppWidgetOptions(id)
            val portrait = SizeF(options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH).toFloat(),
                options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT).toFloat())
            val landscape = SizeF(options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH).toFloat(),
                options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT).toFloat())
            val views = runBlocking {
                withTimeout(5_000L) {
                    suspend fun compose(size: SizeF): RemoteViews = GlanceRemoteViews().compose(
                        app, DpSize(size.width.dp, size.height.dp), appWidgetOptions = options,
                    ) { TimetableWidgetContent(snapshot, square) }.remoteViews
                    if (hostMeasured) {
                        compose(portrait)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                            .orEmpty().distinct()
                        // 与 Exact 一致：宿主未提供尺寸列表时使用横竖屏 MIN/MAX。
                        val exact = sizes.ifEmpty { listOf(portrait, landscape).distinct() }
                        val layouts = linkedMapOf<SizeF, RemoteViews>()
                        for (size in exact) layouts[size] = compose(size)
                        RemoteViews(layouts)
                    } else {
                        RemoteViews(compose(landscape), compose(portrait))
                    }
                }
            }
            manager.updateAppWidget(id, views)
        }
    }
}
