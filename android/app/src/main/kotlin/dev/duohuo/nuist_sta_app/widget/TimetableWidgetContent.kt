package dev.duohuo.nuist_sta_app.widget

import android.appwidget.AppWidgetHostView
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.SystemClock
import android.util.TypedValue
import android.widget.RemoteViews
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.ColorUtils
import androidx.glance.ColorFilter
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.action.clickable
import androidx.glance.appwidget.AndroidRemoteViews
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontFamily
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import dev.duohuo.nuist_sta_app.NotifyStore
import dev.duohuo.nuist_sta_app.R
import dev.duohuo.nuist_sta_app.TimetableWidgetProvider
import java.util.Calendar
import kotlin.math.ceil

private val LocalWidgetTheme = staticCompositionLocalOf<WidgetTheme?> { null }

/** OriginOS 与荣耀由宿主实际测量内容，其他桌面保留原有尺寸预算。 */
@Composable
internal fun TimetableWidgetContent(data: WidgetSnapshot, square: Boolean) {
    val context = LocalContext.current
    val originOs = TimetableWidgetGeometry.isOriginOsHome(context)
    val honorHome = TimetableWidgetGeometry.isHonorHome(context)
    val cacheWarning = if (data.state == "loadFailed" && data.usable) "更新失败，请打开课表刷新" else ""
    val bgTint = data.widgetTheme?.let {
        ColorFilter.tint(androidx.glance.color.ColorProvider(Color(it.bgLight), Color(it.bgDark)))
    }
    // 背景、圆角、点击与缓存告警统一附着在可见卡片上，保持启动动画和读屏范围一致。
    val surface = GlanceModifier.appWidgetBackground()
        .background(ImageProvider(R.drawable.wg_bg), colorFilter = bgTint).cornerRadius(20.dp)
        .clickable(actionStartActivity(NotifyStore.launchIntent(context)))
        .then(if (cacheWarning.isNotEmpty()) GlanceModifier.semantics {
            contentDescription = cacheWarning
        } else GlanceModifier)
    CompositionLocalProvider(LocalWidgetTheme provides data.widgetTheme) {
        if (honorHome) {
            // 两种规格都在宿主侧测量：2×2 保持正方形，4×2 按相同网格关系折算等高。
            val views = if (square) RemoteViews(context.packageName, R.layout.widget_square_container)
            else wideCardViews(context)
            val contentId = if (square) R.id.wg_square_content else R.id.wg_wide_content
            AndroidRemoteViews(views, contentId, GlanceModifier.fillMaxSize()) {
                HostMeasuredCard(data, square, surface)
            }
        } else if (originOs) {
            // 此分支不读取 LocalSize，也不执行基于上报宽高的文字测量和内容删减。
            HostMeasuredCard(data, square, surface)
        } else {
            val contentSize = TimetableWidgetGeometry.contentSize(square, LocalSize.current)
            Box(GlanceModifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CompositionLocalProvider(LocalSize provides contentSize) {
                    TimetableCard(data, square,
                        GlanceModifier.width(contentSize.width).height(contentSize.height).then(surface))
                }
            }
        }
    }
}

/** 按已验证的荣耀网格关系折算：（四列可见宽度－左右默认边距）/ 2。 */
private fun wideCardViews(context: Context): RemoteViews {
    val padding = AppWidgetHostView.getDefaultPaddingForWidget(context,
        ComponentName(context, TimetableWidgetProvider::class.java), null)
    return RemoteViews(context.packageName, R.layout.widget_wide_container).apply {
        setViewPadding(R.id.wg_wide_height, padding.left, 0, padding.right, 0)
    }
}

/** 两种占格共用自然高度与剩余空间分配，宽高由桌面的 RemoteViews 容器实际测量。 */
@Composable
private fun HostMeasuredCard(data: WidgetSnapshot, square: Boolean, surface: GlanceModifier) {
    val context = LocalContext.current
    val honorSquare = square && TimetableWidgetGeometry.isHonorHome(context)
    val largeHonorText = context.resources.configuration.fontScale > 1f &&
        TimetableWidgetGeometry.isHonorHome(context)
    val open = actionStartActivity(NotifyStore.launchIntent(context))
    val courses = if (data.usable) data.pending.take(if (square) 2 else data.preferences.courseCount)
        else emptyList()
    Column(GlanceModifier.fillMaxSize().then(surface).padding(10.dp)) {
        Header(data, square, courses.size, GlanceModifier)
        Spacer(GlanceModifier.height(4.dp))
        when {
            !data.usable -> Column(GlanceModifier.fillMaxWidth().defaultWeight(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalAlignment = Alignment.CenterHorizontally) {
                Column(GlanceModifier.fillMaxWidth().defaultWeight(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalAlignment = Alignment.CenterHorizontally) {
                    Label(data.statusTitle, 15f, R.color.wg_t1, medium = true, lines = 2,
                        align = TextAlign.Center)
                    if (!square && !largeHonorText) {
                        Spacer(GlanceModifier.height(4.dp))
                        Label(data.statusDetail,
                            11f, R.color.wg_t3, lines = 2, align = TextAlign.Center)
                    }
                }
                Spacer(GlanceModifier.height(4.dp))
                Box(GlanceModifier.height(48.dp).background(ImageProvider(R.drawable.wg_button))
                    .clickable(open).padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
                    Label(if (data.state == "loadFailed") "打开课表重试" else "打开 App",
                        12f, R.color.wg_on_acc)
                }
            }
            courses.isEmpty() -> Column(GlanceModifier.fillMaxWidth().defaultWeight().semantics {
                contentDescription = listOf(data.statusTitle, data.tomorrow?.let {
                    "明天 ${widgetTime(it.start)} ${it.displayName}"
                } ?: "明天没有安排").joinToString("，")
            }) {
                Box(GlanceModifier.fillMaxWidth().defaultWeight(), contentAlignment = Alignment.Center) {
                    Label(data.statusTitle, 12f, R.color.wg_t3, lines = 2, align = TextAlign.Center)
                }
                Spacer(GlanceModifier.height(5.dp))
                Box(GlanceModifier.fillMaxWidth().height(1.dp).background(widgetColor(context, R.color.wg_divider))) {}
                Spacer(GlanceModifier.height(5.dp))
                val tomorrow = data.tomorrow
                if (tomorrow != null) {
                    HostMeasuredCourse(tomorrow, data, square, 1, 1, tomorrow = true)
                } else {
                    Box(GlanceModifier.fillMaxWidth().defaultWeight(), contentAlignment = Alignment.Center) {
                        Label("明天没有安排", 12f, R.color.wg_t3)
                    }
                }
            }
            !square -> Box(GlanceModifier.fillMaxWidth().defaultWeight()) {
                // Glance 只能等分权重，固定比例交给原生槽位布局；每节课占一份布局副本的对应槽位并叠放。
                val layout = if (courses.size >= 3) R.layout.widget_course_slots_three
                    else R.layout.widget_course_slots_two
                val slots = listOf(R.id.wg_slot_1, R.id.wg_slot_2, R.id.wg_slot_3)
                courses.forEachIndexed { index, course ->
                    AndroidRemoteViews(RemoteViews(context.packageName, layout), slots[index],
                        GlanceModifier.fillMaxSize()) {
                        HostMeasuredCourse(course, data, square, index, courses.size, GlanceModifier.fillMaxHeight())
                    }
                }
                if (courses.size == 1 && data.pending.size == 1) {
                    Box(GlanceModifier.fillMaxSize(), contentAlignment = Alignment.BottomStart) {
                        Label(lastItemText(courses.first()), 10f, R.color.wg_t3)
                    }
                }
            }
            else -> Column(GlanceModifier.fillMaxWidth().defaultWeight()) {
                courses.forEachIndexed { index, course ->
                    if (index > 0) Spacer(GlanceModifier.height(if (honorSquare) 6.dp else 5.dp))
                    if (!honorSquare && index > 0) Spacer(GlanceModifier.defaultWeight())
                    HostMeasuredCourse(course, data, square, index, courses.size)
                }
                if (courses.size == 1) {
                    Spacer(GlanceModifier.defaultWeight())
                    if (data.pending.size == 1) {
                        Spacer(GlanceModifier.height(4.dp))
                        Label(lastItemText(courses.first()), 10f, R.color.wg_t3)
                    }
                }
            }
        }
    }
}

/** 课程文字由宿主按实际列宽换行和省略，不使用预估的文字宽高锁定行框。 */
@Composable
private fun HostMeasuredCourse(
    course: WidgetCourse, data: WidgetSnapshot, square: Boolean, index: Int, count: Int,
    modifier: GlanceModifier = GlanceModifier, tomorrow: Boolean = false,
) {
    val context = LocalContext.current
    val honorSquare = square && TimetableWidgetGeometry.isHonorHome(context)
    val main = index == 0 && !tomorrow
    val compact = !square && index == 2
    val dense = !square && count >= 2
    val singleLine = !square && count >= 3
    // 荣耀两种等高卡片放大字号时优先保留课名和时间，附属信息仍保留在读屏描述中。
    val largeHonorText = LocalContext.current.resources.configuration.fontScale > 1f &&
        TimetableWidgetGeometry.isHonorHome(LocalContext.current)
    val compactRows = singleLine || (!square && largeHonorText && count > 1)
    val ongoing = main && course.start <= data.now
    val target = if (ongoing) course.end else course.start
    val countdown = !square && ongoing && data.preferences.showCountdown
    val clock = widgetTime(target)
    val clockLabel = if (tomorrow) "明天" else if (countdown) {
        "距${if (ongoing) course.endLabel else course.startLabel}"
    } else if (ongoing) course.endLabel else course.startLabel
    val detail = listOf(course.location, course.teacher).filter { it.isNotBlank() }.joinToString(" · ")
    val time = if (square && !main) {
        listOf("${if (tomorrow) "明天" else "之后"} ${widgetTime(course.start)}", course.location)
            .filter { it.isNotBlank() }.joinToString(" · ")
    } else {
        listOf(course.nodes.takeIf { !square }.orEmpty(), course.timeRange)
            .filter { it.isNotBlank() }.joinToString(" · ")
    }
    var surface = modifier.fillMaxWidth()
    val chipTint = chipTint(LocalWidgetTheme.current)

    if (!square && !compact) surface = surface.background(ImageProvider(R.drawable.wg_chip), colorFilter = chipTint)
    Box(surface.padding(horizontal = if (square) 0.dp else 8.dp,
        vertical = if (square || compact) 0.dp else 2.dp).semantics {
        contentDescription = listOf(course.displayName, course.location, course.teacher, course.nodes,
            course.timeRange, if (countdown) "正在进行，${widgetTime(course.end)} ${course.endLabel}"
            else "$clockLabel，$clock").filter { it.isNotBlank() }.joinToString("，")
    }, contentAlignment = Alignment.CenterStart) {
        // 色条由原生相对布局贴齐文字容器，不用 fillMaxHeight 反向撑高自然高度行。
        AndroidRemoteViews(courseContentViews(LocalContext.current, course), R.id.wg_course_content,
            GlanceModifier.fillMaxWidth()) {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(GlanceModifier.defaultWeight(), verticalAlignment = Alignment.CenterVertically) {
                    if (honorSquare) {
                        AdaptiveCourseTitle(course.displayName, main, if (main && count == 1) 2 else 1)
                    } else {
                        Label(course.displayName, if (square) { if (main) 16f else 12f } else if (singleLine) 13f else 14f,
                            R.color.wg_t1, medium = true, lines = if (square && main && count == 1) 2 else 1)
                    }
                    if (!compactRows) {
                        if (detail.isNotBlank() && !dense && !largeHonorText && (!square || main)) {
                            Spacer(GlanceModifier.height(2.dp))
                            Label(detail, 11f, R.color.wg_t3)
                        }
                        Spacer(GlanceModifier.height(2.dp))
                        Label(time, if (square) 11f else 10f, R.color.wg_t3)
                    }
                }
                if (!square) {
                    Spacer(GlanceModifier.width(8.dp))
                    Column(horizontalAlignment = Alignment.End, verticalAlignment = Alignment.CenterVertically) {
                        val color = if (main) { if (ongoing) R.color.wg_acc else R.color.wg_brk_text } else R.color.wg_t1
                        if (!compactRows || countdown) {
                            Label(clockLabel, 10f, if (main) color else R.color.wg_t3)
                        }
                        if (countdown) {
                            val clockSize = if (singleLine) 13f else 17f
                            val width = ceil(WidgetTextMeasure(LocalContext.current)
                                .width(countdownSample(course.end - data.now), clockSize, medium = true) + 4f)
                            Countdown(course, data, clockSize, color, GlanceModifier.width(width.dp))
                        } else {
                            Label(clock, if (singleLine) 13f else if (main) 17f else 15f, color, medium = true)
                        }
                    }
                }
            }
        }
    }
}

/** 荣耀 2×2 课名按宿主实际文字区域自动选字号，不依据 LocalSize 估算。 */
@Composable
private fun AdaptiveCourseTitle(text: String, primary: Boolean, lines: Int) {
    val context = LocalContext.current
    val layout = if (primary) R.layout.widget_course_title_primary else R.layout.widget_course_title_secondary
    val views = RemoteViews(context.packageName, layout).apply {
        setTextViewText(R.id.wg_course_title, text)
        setInt(R.id.wg_course_title, "setMaxLines", lines)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setColorInt(R.id.wg_course_title, "setTextColor",
                widgetThemeContext(context, false).getColor(R.color.wg_t1),
                widgetThemeContext(context, true).getColor(R.color.wg_t1))
        }
    }
    AndroidRemoteViews(views, GlanceModifier.fillMaxWidth())
}

/** 色条跟随宿主当前主题染色，Android 12 起由 RemoteViews 在明暗切换时选择颜色。 */
private fun courseContentViews(context: Context, course: WidgetCourse): RemoteViews {
    val colors = courseColor(context, course)
    return RemoteViews(context.packageName, R.layout.widget_course_content).apply {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setColorInt(R.id.wg_course_bar, "setColorFilter",
                colors.getColor(widgetThemeContext(context, false)).toArgb(),
                colors.getColor(widgetThemeContext(context, true)).toArgb())
        } else {
            setInt(R.id.wg_course_bar, "setColorFilter", colors.getColor(context).toArgb())
        }
    }
}

@Composable
private fun TimetableCard(data: WidgetSnapshot, square: Boolean, modifier: GlanceModifier) {
    val context = LocalContext.current
    val size = LocalSize.current
    val plan = TimetableWidgetLayout.plan(context, data, square, size.width.value, size.height.value)
    val open = actionStartActivity(NotifyStore.launchIntent(context))
    Column(
        modifier = modifier.padding(plan.inset.dp),
    ) {
        if (plan.headerHeight > 0) {
            Header(data, square, plan.blocks.size, GlanceModifier.height((plan.headerHeight - 4).dp))
            Spacer(GlanceModifier.height(4.dp))
        }
        if (!data.usable) {
            Column(GlanceModifier.fillMaxWidth().defaultWeight(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalAlignment = Alignment.CenterHorizontally) {
                Label(data.statusTitle, 15f, R.color.wg_t1, medium = true, lines = plan.statusLines, align = TextAlign.Center)
                if (plan.showEmptyDetail) {
                    Spacer(GlanceModifier.height(8.dp))
                    Label(data.statusDetail,
                        11f, R.color.wg_t3, lines = 3, align = TextAlign.Center)
                }
                if (plan.showEmptyButton) {
                    Spacer(GlanceModifier.height(8.dp))
                    Box(GlanceModifier.height(48.dp).background(ImageProvider(R.drawable.wg_button))
                        .clickable(open).padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
                        Label(if (data.state == "loadFailed") "打开课表重试" else "打开 App",
                            12f, R.color.wg_on_acc)
                    }
                }
            }
        } else if (data.pending.isEmpty()) {
            Column(GlanceModifier.fillMaxWidth().defaultWeight().semantics {
                contentDescription = listOf(data.statusTitle, data.tomorrow?.let {
                    "明天 ${widgetTime(it.start)} ${it.displayName}"
                } ?: "明天没有安排").joinToString("，")
            }, verticalAlignment = if (plan.showStatus) Alignment.Top else Alignment.CenterVertically) {
                if (plan.showStatus) {
                    Box(GlanceModifier.fillMaxWidth().defaultWeight(), contentAlignment = Alignment.Center) {
                        Label(data.statusTitle, 12f, R.color.wg_t3, lines = plan.statusLines, align = TextAlign.Center)
                    }
                    Spacer(GlanceModifier.height(5.dp))
                    Box(GlanceModifier.fillMaxWidth().height(1.dp).background(widgetColor(context, R.color.wg_divider))) {}
                    Spacer(GlanceModifier.height(5.dp))
                }
                val tomorrow = plan.tomorrow
                if (tomorrow != null) {
                    Course(tomorrow, data, square, false, false, GlanceModifier.height(tomorrow.height.dp))
                } else {
                    Box(GlanceModifier.fillMaxWidth().height(plan.tomorrowHeight.dp), contentAlignment = Alignment.Center) {
                        Label("明天没有安排", 12f, R.color.wg_t3)
                    }
                }
            }
        } else {
            val blocks = plan.blocks
            Column(GlanceModifier.fillMaxWidth().defaultWeight()) {
                if (square && blocks.size > 1) Spacer(GlanceModifier.defaultWeight())
                // 宽卡的 block.height 已是按比例算好的固定高度，剩余空间统一留白。
                blocks.forEachIndexed { index, block ->
                    if (index > 0) Spacer(GlanceModifier.height(5.dp))
                    Course(block, data, square, index == 0, block.course.start <= data.now,
                        GlanceModifier.height(block.height.dp))
                }
                Spacer(GlanceModifier.defaultWeight())
                if (plan.lastHeight > 0) {
                    Spacer(GlanceModifier.height(4.dp))
                    Label(lastItemText(blocks.first().course), 10f, R.color.wg_t3,
                        modifier = GlanceModifier.padding(start = if (square) 0.dp else 8.dp))
                }
            }
        }
    }
}

@Composable
private fun Header(data: WidgetSnapshot, square: Boolean, shown: Int, modifier: GlanceModifier) {
    val calendar = Calendar.getInstance().apply { timeInMillis = data.now }
    val weekdays = listOf("周日", "周一", "周二", "周三", "周四", "周五", "周六")
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Label(if (square) "我的课表" else "今日课表", if (square) 11f else 12f, R.color.wg_t2,
            modifier = GlanceModifier.defaultWeight())
        val hidden = data.pending.size - shown
        if (!square && data.usable && data.preferences.showCount && hidden > 0) {
            Label("+$hidden", 12f, R.color.wg_link, modifier = GlanceModifier.padding(start = 8.dp))
        }
        Label("${calendar.get(Calendar.MONTH) + 1}/${calendar.get(Calendar.DAY_OF_MONTH)}",
            if (square) 10f else 11f, R.color.wg_t2, modifier = GlanceModifier.padding(start = 4.dp))
        Label(weekdays[calendar.get(Calendar.DAY_OF_WEEK) - 1], if (square) 10f else 11f,
            R.color.wg_weekday, modifier = GlanceModifier.padding(start = 3.dp))
    }
}

@Composable
private fun Course(block: CourseBlock, data: WidgetSnapshot, square: Boolean, main: Boolean, ongoing: Boolean, modifier: GlanceModifier) {
    var surface = modifier.fillMaxWidth()
    val chipTint = chipTint(LocalWidgetTheme.current)

    if (!square && !block.compact) surface = surface.background(ImageProvider(R.drawable.wg_chip), colorFilter = chipTint)
    val horizontal = if (square) 0.dp else 8.dp
    val countdown = !square && main && ongoing && data.preferences.showCountdown
    val description = listOf(block.course.displayName, block.course.location, block.course.teacher,
        block.course.timeRange, if (countdown) "正在进行，${widgetTime(block.course.end)} ${block.course.endLabel}"
        else "${block.clockLabel}，${block.clock}").filter { it.isNotBlank() }.joinToString("，")
    Box(surface.padding(horizontal = horizontal, vertical = if (square || block.compact) 0.dp else 2.dp)
        .semantics { contentDescription = description }, contentAlignment = Alignment.CenterStart) {
        // 行撑满固定高度的卡片，色条随卡片拉满，文字列与时间列各自垂直居中。
        // 卡片高度由比例决定，行内不再锁定按内容预估的高度。
        Row(GlanceModifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
            Image(ImageProvider(R.drawable.wg_bar), contentDescription = null,
                modifier = GlanceModifier.width(4.dp).fillMaxHeight(), contentScale = ContentScale.FillBounds,
                colorFilter = ColorFilter.tint(courseColor(LocalContext.current, block.course)))
            Spacer(GlanceModifier.width(8.dp))
            Column(GlanceModifier.defaultWeight(), verticalAlignment = Alignment.CenterVertically) {
                Label(block.course.displayName, block.nameSize, R.color.wg_t1, medium = true, lines = block.nameLines)
                if (block.detail.isNotBlank()) {
                    Spacer(GlanceModifier.height(2.dp))
                    Label(block.detail, 11f, R.color.wg_t3)
                }
                if (block.time.isNotBlank()) {
                    Spacer(GlanceModifier.height(2.dp))
                    Label(block.time, block.timeSize, R.color.wg_t3)
                }
            }
            if (block.clockWidth > 0) {
                Spacer(GlanceModifier.width(8.dp))
                Column(GlanceModifier.width(block.clockWidth.dp), horizontalAlignment = Alignment.End,
                    verticalAlignment = Alignment.CenterVertically) {
                    val color = if (main) { if (ongoing) R.color.wg_acc else R.color.wg_brk_text } else R.color.wg_t1
                    if (block.clockLabel.isNotBlank()) Label(block.clockLabel, 10f, if (main) color else R.color.wg_t3)
                    if (countdown) {
                        Countdown(block.course, data, block.clockSize, color, GlanceModifier.fillMaxWidth())
                    } else {
                        Label(block.clock, block.clockSize, color, medium = true)
                    }
                }
            }
        }
    }
}

/** 由桌面宿主运行实时倒计时；读屏使用固定结束时刻，避免逐秒播报。 */
@Composable
private fun Countdown(
    course: WidgetCourse, data: WidgetSnapshot, clockSize: Float, color: Int,
    modifier: GlanceModifier = GlanceModifier,
) {
    val context = LocalContext.current
    val colors = widgetColor(context, color, LocalWidgetTheme.current)
    val height = countdownHeight(context, clockSize)
    val views = RemoteViews(context.packageName, R.layout.widget_course_countdown).apply {
        setChronometerCountDown(R.id.wg_course_countdown, true)
        setChronometer(R.id.wg_course_countdown,
            SystemClock.elapsedRealtime() + (course.end - data.now), null, true)
        setTextViewTextSize(R.id.wg_course_countdown, TypedValue.COMPLEX_UNIT_SP, clockSize)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setColorInt(R.id.wg_course_countdown, "setTextColor",
                colors.getColor(widgetThemeContext(context, false)).toArgb(),
                colors.getColor(widgetThemeContext(context, true)).toArgb())
        } else {
            setTextColor(R.id.wg_course_countdown, colors.getColor(context).toArgb())
        }
        setContentDescription(R.id.wg_course_countdown,
            "正在进行，${widgetTime(course.end)} ${course.endLabel}")
    }
    // Chronometer 以 wrap_content 嵌入时会在桌面上塌成 0 高，必须显式给高度；
    // 宽度由调用方按最长读数固定，避免逐秒跳动。
    Box(modifier.height(height.dp), contentAlignment = Alignment.CenterEnd) {
        AndroidRemoteViews(views, GlanceModifier.fillMaxSize())
    }
}

/**
 * 自定义卡片底色时的课程块染色。
 *
 * 叠加色先与卡片底色混合成不透明色再染色：直接用半透明色染 wg_chip 时，部分系统按
 * SRC_ATOP 与 wg_chip 自身的浅灰底混合，课程块会脱离卡片底色变成近白色。
 */
private fun chipTint(theme: WidgetTheme?): ColorFilter? = theme?.let {
    ColorFilter.tint(androidx.glance.color.ColorProvider(
        Color(chipColor(it.bgLight, night = false)), Color(chipColor(it.bgDark, night = true))))
}

/** 深底叠少量白（深色模式叠灰）提亮一档，浅底叠半透明白，与卡片底色保持同一色相。 */
private fun chipColor(background: Int, night: Boolean): Int {
    val opaque = ColorUtils.setAlphaComponent(background, 255)
    val darkSurface = ColorUtils.calculateLuminance(opaque) < 0.35
    val (overlay, ratio) = when {
        !darkSurface -> 0xFFFFFFFF.toInt() to 0x7A / 255f
        night -> 0xFF32353E.toInt() to 0x4D / 255f
        else -> 0xFFFFFFFF.toInt() to 0x3D / 255f
    }
    return ColorUtils.blendARGB(opaque, overlay, ratio)
}
private fun lastItemText(item: WidgetCourse): String =
    if (item.kind == WidgetItemKind.COURSE) "今天最后一节" else "今天最后一项"

@Composable
private fun Label(
    text: String, size: Float, color: Int, modifier: GlanceModifier = GlanceModifier,
    medium: Boolean = false, lines: Int = 1, align: TextAlign = TextAlign.Start,
) {
    Text(text, modifier, style = TextStyle(color = widgetColor(LocalContext.current, color, LocalWidgetTheme.current), fontSize = size.sp,
        fontFamily = FontFamily(if (medium) "sans-serif-medium" else "sans-serif"), textAlign = align), maxLines = lines)
}

/** 使用公开的昼夜颜色接口，避免依赖 Glance 内部资源 ColorProvider 重载。 */
private fun widgetColor(context: Context, resource: Int, theme: WidgetTheme? = null): ColorProvider {
    fun resolve(night: Boolean): Color {
        if (theme != null) {
            val bg = if (night) theme.bgDark else theme.bgLight
            val darkSurface = ColorUtils.calculateLuminance(bg) < 0.35
            return when (resource) {
                R.color.wg_t1 -> if (darkSurface) Color(0xFFF2F3F5) else Color(0xFF171A1F)
                R.color.wg_t2 -> if (darkSurface) Color(0xFFC8CBD2) else Color(0xFF4A4F66)
                R.color.wg_t3 -> if (darkSurface) Color(0xFFAAB1C1) else Color(0xFF5F6675)
                R.color.wg_divider -> if (darkSurface) Color(0x26FFFFFF) else Color(0x1F000000)
                R.color.wg_weekday -> if (darkSurface) Color(0xFF8ECAFF) else Color(0xFF005CAF)
                R.color.wg_link -> if (darkSurface) Color(0xFF8ECAFF) else Color(0xFF005CAF)
                else -> Color(widgetThemeContext(context, night).getColor(resource))
            }
        }
        return Color(widgetThemeContext(context, night).getColor(resource))
    }
    return androidx.glance.color.ColorProvider(resolve(false), resolve(true))
}

private fun widgetThemeContext(context: Context, night: Boolean): Context {
    val configuration = Configuration(context.resources.configuration).apply {
        uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or
            if (night) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
    }
    return context.createConfigurationContext(configuration)
}

/** 保留两套课程色，并确保竖条在浅／深色卡片和课程块上的对比度。 */
private fun courseColor(context: Context, course: WidgetCourse): ColorProvider {
    fun color(night: Boolean): Color {
        val themed = widgetThemeContext(context, night)
        val raw = if (night) course.darkColor else course.lightColor
        val initial = if (raw != 0) ColorUtils.setAlphaComponent(raw, 255) else themed.getColor(R.color.wg_acc)
        val target = themed.getColor(R.color.wg_t1)
        for (step in 0..10) {
            val value = ColorUtils.blendARGB(initial, target, step / 10f)
            if (minOf(ColorUtils.calculateContrast(value, themed.getColor(R.color.wg_bg)),
                    ColorUtils.calculateContrast(value, themed.getColor(R.color.wg_chip))) >= 3.0) return Color(value)
        }
        return Color(target)
    }
    return androidx.glance.color.ColorProvider(color(false), color(true))
}
