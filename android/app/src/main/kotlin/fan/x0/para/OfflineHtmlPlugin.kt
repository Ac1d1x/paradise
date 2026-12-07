package fan.x0.para

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

class OfflineHtmlPlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "app.offlineHtml").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "blockNetwork") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val identifier = (call.arguments as? Number)?.toLong()
                val view = identifier?.let { WebViewFlutterAndroidExternalApi.getWebView(binding, it) }
                if (view == null) {
                    result.error("webview_not_found", "Offline WebView is not registered", null)
                    return@setMethodCallHandler
                }
                view.settings.blockNetworkLoads = true
                result.success(null)
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
