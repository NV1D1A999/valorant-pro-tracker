// 系統代理讀取 (v1.4.3, v1.4.4 修正說明).
//
// 背景: 1.4.2 把代理寫死成 127.0.0.1:7890, 但使用者手機上的代理
// 在別的端口, 該端口沒人聽, 代理失敗後直連又因本地 DNS 污染失敗.
// 本檔案經 Android MethodChannel 讀 ProxySelector 選出的系統代理.
//
// 重要澄清 (v1.4.4, 已驗證): 系統代理是 OS / Wi-Fi 設定提供的代理,
// Clash VPN (TUN) 模式並不會設定系統代理 —— 它在 IP 層攔截流量,
// ProxySelector 會回 DIRECT. 但實測本機上 ProxySelector 確實回了
// 可用的代理 (TRACKER 1.4.3 在該手機上能查), 所以系統代理仍是
// auto 模式的首選; 只有它回空時, 才由 proxy_probe.dart 探測本機
// 常用端口作備援, 探測絕不在已有系統代理時執行.
//
// 安全: Web 平台直接回 null; 任何異常 (含 MissingPluginException、
// 超時 2 秒) 一律回 null, 絕不拋錯. 讀到的值只放 ProxyConfig 的
// 記憶體欄位, 不寫 SharedPreferences.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'proxy_client.dart';

class SystemProxy {
  static const MethodChannel _channel =
      MethodChannel('com.valorantpro/system_proxy');

  /// 探測用的 URL: 用真正要連的後端地址, 因為 ProxySelector 會按
  /// URL (及系統繞行規則) 決定代理.
  static const String probeUrl =
      'https://valorant-pro-tracker-backend.onrender.com/health';

  /// 讀取系統為該 URL 選的代理, 沒有或任何異常回 null, 絕不拋錯.
  static Future<({String host, int port})?> getProxyForUrl(
    String url,
  ) async {
    if (kIsWeb) return null;
    try {
      final result = await _channel
          .invokeMethod<Map<dynamic, dynamic>?>(
            'getProxyForUrl',
            {'url': url},
          )
          .timeout(const Duration(seconds: 2));
      if (result == null) return null;
      final host = result['host'];
      final port = result['port'];
      if (host is! String || host.isEmpty) return null;
      if (port is! int || port < 1 || port > 65535) return null;
      return (host: host, port: port);
    } catch (_) {
      return null;
    }
  }

  /// 把讀到的系統代理寫入 config.systemHost/systemPort
  /// (只放記憶體, 不持久化); 無代理時清為 null. 絕不拋錯.
  static Future<void> refreshInto(ProxyConfig config) async {
    try {
      final proxy = await getProxyForUrl(probeUrl);
      if (proxy == null) {
        config.systemHost = null;
        config.systemPort = null;
      } else {
        config.systemHost = proxy.host;
        config.systemPort = proxy.port;
      }
    } catch (_) {
      config.systemHost = null;
      config.systemPort = null;
    }
  }
}
