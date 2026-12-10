package dev.duohuo.nuist_sta_app

import android.content.Context
import androidx.core.content.ContextCompat
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * WebView 进程级代理桥接：按 Dart 侧栈顶页面的设置，把全部 WebView 流量指向
 * Rust 校园 VPN 引擎的本机 SOCKS5 端口，或恢复系统默认。
 *
 * 回调固定在主线程执行，满足 MethodChannel.Result 的线程要求；代理规则不追加
 * DIRECT 兜底，代理异常时请求直接失败，不能静默改走直连掩盖故障。
 */
class WebProxyPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "nuist/web_proxy")
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(supported())
            "setOverride" -> {
                val port = call.argument<Int>("port")
                if (port == null || port !in 1..65535) {
                    result.error("arguments", "WebView 代理端口无效", null)
                    return
                }
                if (!supported()) {
                    result.error("unsupported", "系统 WebView 不支持代理覆盖", null)
                    return
                }
                val config = ProxyConfig.Builder()
                    .addProxyRule("socks5://127.0.0.1:$port")
                    .build()
                apply(result, "proxy_override_failed") { executor, done ->
                    ProxyController.getInstance().setProxyOverride(config, executor, done)
                }
            }
            "clearOverride" -> {
                if (!supported()) {
                    result.success(null)
                    return
                }
                apply(result, "proxy_clear_failed") { executor, done ->
                    ProxyController.getInstance().clearProxyOverride(executor, done)
                }
            }
            else -> result.notImplemented()
        }
    }

    // 精简 ROM 缺少系统 WebView 时，查询特性可能抛 RuntimeException 或 UnsatisfiedLinkError
    // 等 Error；一律按不支持处理，避免主线程未捕获异常导致崩溃。
    private fun supported(): Boolean =
        runCatching { WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE) }
            .getOrDefault(false)

    private fun apply(
        result: MethodChannel.Result,
        code: String,
        action: (java.util.concurrent.Executor, Runnable) -> Unit,
    ) {
        try {
            action(ContextCompat.getMainExecutor(context)) { result.success(null) }
        } catch (error: Exception) {
            result.error(code, error.message ?: error.javaClass.name, error.javaClass.name)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }
}
