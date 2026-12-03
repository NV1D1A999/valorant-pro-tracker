package com.nv1d1a999.valorant_pro_tracker

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.URI

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 系統代理查詢 (v1.4.3): 讓 App 跟瀏覽器一樣讀 Android 系統代理
        // (Clash 等 VPN 設定的代理), 不再寫死端口. 沒有代理或任何異常
        // 一律 success(null), 絕不拋錯.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.valorantpro/system_proxy"
        ).setMethodCallHandler { call, result ->
            if (call.method == "getProxyForUrl") {
                try {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val proxies = ProxySelector.getDefault()?.select(URI(url))
                    val proxy = proxies?.firstOrNull {
                        it.type() == Proxy.Type.HTTP &&
                            it.address() is InetSocketAddress
                    }
                    val address = proxy?.address() as? InetSocketAddress
                    if (address == null) {
                        result.success(null)
                    } else {
                        result.success(
                            mapOf(
                                "host" to address.hostString,
                                "port" to address.port
                            )
                        )
                    }
                } catch (e: Exception) {
                    result.success(null)
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
