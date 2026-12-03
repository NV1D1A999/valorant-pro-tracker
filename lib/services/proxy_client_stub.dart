// 非 io 平台 (Web) 的代理客戶端樁: 沒有 dart:io, 瀏覽器自己處理
// 系統代理, 直接用普通 http.Client(); 不做代理/直連重試
// (重試同一客戶端只會重複發送, 沒有意義).
import 'package:http/http.dart' as http;

import 'proxy_client.dart';

http.Client createProxiedClient(ProxyConfig config) => http.Client();

/// 用固定代理字串建立客戶端 (v1.4.5 備援鏈用): Web 沒有 dart:io,
/// 瀏覽器自己處理代理, 直接回普通客戶端 (備援鏈在 Web 不執行,
/// 見 ProxyHttpClient.send 的 kIsWeb 短路).
http.Client createProxiedClientForProxy(String proxyString) =>
    http.Client();

bool isProxyConnectionError(Object e) => e is http.ClientException;
