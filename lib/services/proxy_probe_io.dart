// io 平台的端口探測實作 (Android/iOS/桌面, 單元測試也在 VM 上跑).
//
// 經 dart:io HttpClient (findProxy 固定回 PROXY 127.0.0.1:port)
// GET healthUrl: https 目標時 HttpClient 會對代理發 CONNECT,
// http 目標時發絕對路徑 GET, 兩種都由本機代理轉發.
// 200 且 body 為後端健康 JSON (見 ProxyProbe.isHealthBody) 才回 port,
// 其餘一律 null. 任何異常 (含超時) 都回 null, 絕不拋錯.
import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'proxy_probe.dart';

/// 經 PROXY 127.0.0.1:port GET healthUrl, 成功回傳 port, 否則 null.
Future<int?> tryPortViaProxy(int port, Uri healthUrl) async {
  io.HttpClient? client;
  try {
    client = io.HttpClient();
    client.connectionTimeout = ProxyProbe.perAttemptTimeout;
    client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
    final request = await client
        .getUrl(healthUrl)
        .timeout(ProxyProbe.perAttemptTimeout);
    final response = await request
        .close()
        .timeout(ProxyProbe.perAttemptTimeout);
    if (response.statusCode != 200) return null;
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(ProxyProbe.perAttemptTimeout);
    return ProxyProbe.isHealthBody(body) ? port : null;
  } catch (_) {
    return null;
  } finally {
    client?.close(force: true);
  }
}
