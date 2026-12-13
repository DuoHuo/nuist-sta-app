package dev.duohuo.nuist_sta_app

import android.app.Activity
import android.app.AppOpsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** 小组件与自定义图标共用的桌面快捷方式权限检查和设置入口。 */
internal object DesktopShortcutPermission {
    private const val MIUI_OP_INSTALL_SHORTCUT = 10017

    /** 按当前默认桌面选择指引，第三方桌面不套用手机品牌的限制。 */
    fun launcherGuide(context: Context): String {
        val home = try {
            context.packageManager.resolveActivity(
                Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME),
                PackageManager.MATCH_DEFAULT_ONLY,
            )?.activityInfo?.packageName
        } catch (_: Exception) {
            null
        }
        return when {
            home == "com.miui.home" || home == "com.mi.android.globallauncher" -> "miui"
            home == "com.bbk.launcher2" || home?.startsWith("com.vivo.launcher") == true -> "originOs"
            home != null && home != "android" -> "generic"
            Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true) -> "miui"
            Build.MANUFACTURER.equals("vivo", ignoreCase = true) -> "originOs"
            else -> "generic"
        }
    }

    /** 所有桌面都执行检查；未提供可读取的权限开关时保留未知，不冒充已授权。 */
    fun check(context: Context): Boolean? {
        if (launcherGuide(context) != "miui") return null
        return try {
            val manager = context.getSystemService(AppOpsManager::class.java)
            val mode = AppOpsManager::class.java.getMethod(
                "checkOpNoThrow", Int::class.javaPrimitiveType, Int::class.javaPrimitiveType,
                String::class.java,
            ).invoke(manager, MIUI_OP_INSTALL_SHORTCUT, context.applicationInfo.uid, context.packageName)
            when (mode) {
                AppOpsManager.MODE_ALLOWED -> true
                AppOpsManager.MODE_IGNORED, AppOpsManager.MODE_ERRORED -> false
                else -> null
            }
        } catch (_: Exception) {
            null
        }
    }

    /** 沿用小组件的权限页入口，厂商入口不可用时打开本应用详情。 */
    fun openSettings(context: Context): Boolean = start(
        context,
        Intent("miui.intent.action.APP_PERM_EDITOR")
            .setPackage("com.miui.securitycenter")
            .putExtra("extra_pkgname", context.packageName),
    ) || start(
        context,
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")),
    )

    private fun start(context: Context, intent: Intent): Boolean {
        if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
