package dev.duohuo.nuist_sta_app.widget

import android.content.Context
import android.graphics.Typeface
import android.text.TextUtils
import android.util.TypedValue
import android.text.TextPaint
import android.text.StaticLayout
import android.text.Layout
import kotlin.math.ceil
import kotlin.math.floor

/** 一块课程的显示内容和自然高度，不保存任何桌面坐标或方向猜测。 */
internal data class CourseBlock(
    val course: WidgetCourse,
    val nameSize: Float,
    val nameLines: Int,
    val detail: String,
    val time: String,
    val timeSize: Float,
    val clockLabel: String,
    val clock: String,
    val clockWidth: Float,
    val clockSize: Float,
    val contentHeight: Float,
    val height: Float,
    val compact: Boolean = false,
)

/** 通用桌面的布局预算；OriginOS 与荣耀由宿主实际测量，不使用此预估方案。 */
internal data class WidgetLayout(
    val inset: Float,
    val headerHeight: Float,
    val blocks: List<CourseBlock>,
    val tomorrow: CourseBlock?,
    val lastHeight: Float,
    val showEmptyDetail: Boolean,
    val showEmptyButton: Boolean,
    val statusLines: Int,
    val showStatus: Boolean,
    val tomorrowHeight: Float,
)

/** 按 Android 实际字体与字号计算文字预算；只精简内容，不缩放或偏移宿主视图。 */
internal class WidgetTextMeasure(val context: Context) {
    private val density = context.resources.displayMetrics.density

    private fun paint(sp: Float, medium: Boolean) = TextPaint(TextPaint.ANTI_ALIAS_FLAG).apply {
        textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sp, context.resources.displayMetrics)
        typeface = Typeface.create(if (medium) "sans-serif-medium" else "sans-serif", Typeface.NORMAL)
    }

    fun width(value: String, sp: Float, medium: Boolean = false): Float =
        ceil(Layout.getDesiredWidth(value, paint(sp, medium))) / density

    fun height(value: String, sp: Float, availableWidth: Float, lines: Int = 1, medium: Boolean = false): Float =
        StaticLayout.Builder.obtain(value, 0, value.length, paint(sp, medium),
            ceil(availableWidth.coerceAtLeast(1f) * density).toInt())
            .setIncludePad(true).setMaxLines(lines).build().height / density

    fun firstFitting(values: List<String>, sp: Float, width: Float): String =
        values.firstOrNull { width(it, sp) <= width } ?: values.last()

    fun ellipsize(value: String, sp: Float, width: Float): String {
        if (value.isEmpty() || width <= 0f || width(value, sp) <= width) return value
        return TextUtils.ellipsize(
            value,
            paint(sp, false),
            width * density,
            TextUtils.TruncateAt.END,
        ).toString()
    }
}

/** 在卡片内按文字实际高度分配内容，保留大字号下的防溢出处理。 */
internal object TimetableWidgetLayout {
    fun plan(context: Context, data: WidgetSnapshot, square: Boolean, width: Float, height: Float): WidgetLayout {
        val measure = WidgetTextMeasure(context)
        val inset = if (width < 140 || height < 140) 8f else 10f
        val innerWidth = (width - inset * 2).coerceAtLeast(1f)
        var header = maxOf(16f, measure.height("今日课表", if (square) 11f else 12f, innerWidth)) + 4f
        var body = (height - inset * 2 - header).coerceAtLeast(1f)
        fun hideHeader() {
            header = 0f
            body = (height - inset * 2).coerceAtLeast(1f)
        }
        val pending = data.pending
        var details = true
        // 宽卡课名固定单行省略；2×2 保留原有的两行课名降级。
        var multiline = square
        var count = minOf(pending.size, if (square) 2 else data.preferences.courseCount)
        fun blocks() = pending.take(count).mapIndexed { index, course ->
            block(measure, course, data, square, index, innerWidth, details, multiline)
        }
        var blocks = if (data.usable) blocks() else emptyList()
        fun needed(): Float = blocks.sumOf { it.height.toDouble() }.toFloat() +
            (blocks.size - 1).coerceAtLeast(0) * 5
        if (square) {
            if (needed() > body) { multiline = false; blocks = blocks() }
            if (needed() > body) { details = false; blocks = blocks() }
            while (needed() > body && count > 1) { count--; blocks = blocks() }
            if (needed() > body) hideHeader()
        } else if (blocks.isNotEmpty()) {
            // 宽卡每节课按内容区比例固定高度，与荣耀／vivo 的原生槽位布局一致，不随内容伸缩。
            fun fits() = blocks.withIndex().all { (index, block) ->
                block.height <= wideSlotHeight(body, blocks.size, index)
            }
            if (!fits()) { details = false; blocks = blocks() }
            if (!fits()) hideHeader()
            // 极端字号下最后才减少节数，避免内容被固定高度裁切。
            while (!fits() && count > 1) { count--; blocks = blocks() }
            blocks = blocks.mapIndexed { index, block ->
                block.copy(height = wideSlotHeight(body, blocks.size, index))
            }
        }
        // “最后一节”和非课程的“最后一项”等宽，统一预留一次文字高度。
        val lastHeight = measure.height("今天最后一项", 10f, innerWidth) + 4f
        val tomorrow = if (data.usable && pending.isEmpty()) data.tomorrow?.let {
            var result = block(measure, it, data, square, 1, innerWidth, true, false, tomorrow = true)
            if (result.height + measure.height(data.statusTitle, 12f, innerWidth, 2) + 11f > body) {
                result = block(measure, it, data, square, 1, innerWidth, false, false, tomorrow = true)
            }
            result
        } else null
        var statusLines = 2
        var showStatus = true
        val tomorrowHeight = tomorrow?.height ?: maxOf(42f, measure.height("明天没有安排", 12f, innerWidth))
        if (data.usable && pending.isEmpty()) {
            fun statusHeight() = measure.height(data.statusTitle, 12f, innerWidth, statusLines)
            if (statusHeight() + tomorrowHeight + 11f > body) statusLines = 1
            if (statusHeight() + tomorrowHeight + 11f > body) hideHeader()
            // 极小格子配合最大字号时优先保留明日课名与时间，状态仍提供给读屏。
            showStatus = statusHeight() + tomorrowHeight + 11f <= body
        }
        if (!data.usable && measure.height(data.statusTitle, 15f, innerWidth, statusLines, true) > body) {
            hideHeader()
            if (measure.height(data.statusTitle, 15f, innerWidth, statusLines, true) > body) statusLines = 1
        }
        val titleHeight = measure.height(data.statusTitle, 15f, innerWidth, statusLines, true)
        val subHeight = measure.height(data.statusDetail, 11f, innerWidth, 3) + 8f
        return WidgetLayout(inset, header, blocks, tomorrow,
            if (pending.size == 1 && needed() + lastHeight <= body) lastHeight else 0f,
            titleHeight + subHeight + 56f <= body,
            titleHeight + 56f <= body, statusLines, showStatus, tomorrowHeight)
    }

    private fun block(
        measure: WidgetTextMeasure, course: WidgetCourse, data: WidgetSnapshot, square: Boolean,
        index: Int, width: Float, details: Boolean, multiline: Boolean, tomorrow: Boolean = false,
    ): CourseBlock {
        val compact = !square && index == 2
        val main = index == 0
        val nameSize = if (square) { if (main) 16f else 12f } else if (compact) 13f else 14f
        val ongoing = main && course.start <= data.now
        val target = if (ongoing) course.end else course.start
        val countdown = !square && ongoing && data.preferences.showCountdown
        var clock = if (countdown) countdownSample(course.end - data.now) else widgetTime(target)
        val clockSize = if (main) 17f else if (compact) 12f else 15f
        val clockMeasureWidth = measure.width(clock, clockSize, true) + if (countdown) 4f else 0f
        var clockWidth = if (square) 0f else maxOf(if (main) 68f else 64f, clockMeasureWidth)
        val padding = if (square) 12f else 28f
        if (square || !countdown && !compact && measure.width(course.timeRange, 10f) > width - padding - clockWidth - 8f) {
            clock = ""
            clockWidth = 0f
        }
        val textWidth = (width - padding - if (clockWidth > 0) clockWidth + 8 else 0f).coerceAtLeast(1f)
        val nameLines = if (multiline && main && measure.width(course.displayName, nameSize, true) > textWidth) 2 else 1
        val fullDetail = listOf(course.location, course.teacher).filter { it.isNotBlank() }.joinToString(" · ")
        val detail = if (details && !compact && (!square || main)) {
            when {
                measure.width(fullDetail, 11f) <= textWidth -> fullDetail
                course.teacher.isBlank() -> course.location
                course.location.isBlank() -> measure.ellipsize(course.teacher, 11f, textWidth)
                else -> {
                    val prefix = "${course.location} · "
                    val teacher = measure.ellipsize(
                        course.teacher,
                        11f,
                        textWidth - measure.width(prefix, 11f),
                    )
                    if (teacher.isEmpty()) course.location else prefix + teacher
                }
            }
        } else ""
        val timeSize = if (square) 11f else 10f
        val prefix = "${if (tomorrow) "明天" else "之后"} ${widgetTime(course.start)}"
        val time = when {
            compact -> ""
            square && !main -> {
                val full = listOf(prefix, course.location)
                    .filter { it.isNotBlank() }.joinToString(" · ")
                if (measure.width(full, timeSize) <= textWidth || course.location.isBlank()) {
                    full
                } else {
                    val roomPrefix = "$prefix · "
                    val location = measure.ellipsize(
                        course.location,
                        timeSize,
                        textWidth - measure.width(roomPrefix, timeSize),
                    )
                    if (location.isNotEmpty()) roomPrefix + location else measure.firstFitting(
                        listOf(prefix, widgetTime(course.start)),
                        timeSize,
                        textWidth,
                    )
                }
            }
            else -> measure.firstFitting(listOf(
                listOf(course.nodes.takeIf { !square && details }.orEmpty(), course.timeRange)
                    .filter { it.isNotBlank() }.joinToString(" · "),
                course.timeRange,
                "${widgetTime(target)} ${if (ongoing) course.endLabel else course.startLabel}",
                widgetTime(target)),
                timeSize, textWidth)
        }
        val textHeight = measure.height(course.displayName, nameSize, textWidth, nameLines, true) +
            (if (detail.isNotEmpty()) 2 + measure.height(detail, 11f, textWidth) else 0f) +
            (if (time.isNotEmpty()) 2 + measure.height(time, timeSize, textWidth) else 0f)
        val clockLabel = if (compact) "" else if (tomorrow) "明天" else if (countdown) {
            "距${if (ongoing) course.endLabel else course.startLabel}"
        } else if (ongoing) course.endLabel else course.startLabel
        val clockValueHeight = if (clockWidth == 0f) 0f
            else if (countdown) countdownHeight(measure.context, clockSize)
            else measure.height(clock, clockSize, clockWidth, medium = true)
        val clockHeight = if (clockWidth == 0f) 0f else clockValueHeight +
            (if (clockLabel.isNotEmpty()) measure.height(clockLabel, 10f, clockWidth) else 0f)
        val natural = maxOf(textHeight, clockHeight) + if (square || compact) 0 else 4
        return CourseBlock(course, nameSize, nameLines, detail, time, timeSize,
            clockLabel, clock, clockWidth, clockSize, maxOf(textHeight, clockHeight),
            maxOf(natural, if (square && !main) 42f else if (compact) 24f else 0f), compact)
    }
}

/**
 * 宽卡第 [index] 节课的固定高度，比例与 `widget_course_slots_two/three.xml` 保持一致：
 * 一到两节各占 45%，三节时前两节各 38%、第三节紧凑行占 24%，间距 5dp 先行扣除。
 */
internal fun wideSlotHeight(body: Float, count: Int, index: Int): Float {
    val three = count >= 3
    val unit = (body - if (three) 10f else 5f).coerceAtLeast(1f)
    val ratio = if (!three) 0.45f else if (index < 2) 0.38f else 0.24f
    return floor(unit * ratio)
}

/**
 * 倒计时控件的固定高度（dp）：按字号 1.5 倍行高换算，跟随系统字体缩放（含非线性缩放），
 * 不依赖文字测量，保证 Chronometer 上下不被裁切。
 */
internal fun countdownHeight(context: Context, clockSize: Float): Float {
    val metrics = context.resources.displayMetrics
    return ceil(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, clockSize * 1.5f, metrics) / metrics.density)
}

internal fun countdownSample(remainingMs: Long): String = when {
    remainingMs >= 36_000_000L -> "88:88:88"
    remainingMs >= 3_600_000L -> "8:88:88"
    else -> "88:88"
}
