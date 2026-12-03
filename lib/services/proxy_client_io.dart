// io 平台的代理客戶端實作 (Android/iOS/桌面, 單元測試也在 VM 上跑).
// dart:io HttpClient 的 findProxy 在每次請求時即時讀 ProxyConfig,
// 設定變更立即生效, 不用重建客戶端.
// 不用 package:http 的 IOClient (1.6.0 未從 http.dart 匯出,
// 直接 import src 會觸發 implementation_imports), 改用 dart:io
// 公開 API 自己包一層 BaseClient.
import 'dart:io' as io;

import 'package:http/http.dart' as http;

import 'proxy_client.dart';

/// 帶本機代理的客戶端: findProxy 依即時設定回傳 PROXY 或 DIRECT.
http.Client createProxiedClient(ProxyConfig config) {
  final inner = io.HttpClient();
  inner.findProxy = (uri) => proxyForUri(config, uri);
  return _ProxiedIoClient(inner);
}

/// 用固定代理字串建立客戶端 (v1.4.5 備援鏈用): findProxy 固定回傳
/// [proxyString] ('PROXY host:port'), 不讀 ProxyConfig, 供一次重試
/// 嘗試專用; 呼叫方用完即關閉 (見 ProxyHttpClient._sendViaProxy).
http.Client createProxiedClientForProxy(String proxyString) {
  final inner = io.HttpClient();
  inner.findProxy = (_) => proxyString;
  return _ProxiedIoClient(inner);
}

/// dart:io HttpClient 的薄包裝 (只轉發 method/url/headers/body,
/// 回傳 StreamedResponse; 連線錯誤原樣拋出, 不包裝).
class _ProxiedIoClient extends http.BaseClient {
  final io.HttpClient _inner;

  _ProxiedIoClient(this._inner);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final ioReq = await _inner.openUrl(request.method, request.url);
    request.headers.forEach(ioReq.headers.set);
    ioReq.followRedirects = request.followRedirects;
    ioReq.maxRedirects = request.maxRedirects;
    ioReq.persistentConnection = request.persistentConnection;
    final contentLength = request.contentLength;
    if (contentLength != null && contentLength >= 0) {
      ioReq.contentLength = contentLength;
    }
    await ioReq.addStream(request.finalize());
    final ioRes = await ioReq.close();
    final headers = <String, String>{};
    ioRes.headers.forEach((name, values) {
      headers[name] = values.join(', ');
    });
    return http.StreamedResponse(
      ioRes,
      ioRes.statusCode,
      // 後端 (Render 經 Cloudflare) 回覆是 chunked、無 Content-Length,
      // 此時 ioRes.contentLength 為 -1; http 包遇到 -1 會拋
      // ArgumentError, 所以負值改傳 null (未知長度).
      // 後端 (Render 經 Cloudflare) 回覆是 chunked、無 Content-Length,
      // 此時 ioRes.contentLength 為 -1; http 包遇到 -1 會拋
      // ArgumentError, 所以負值改傳 null (未知長度).
      contentLength: ioRes.contentLength < 0 ? null : ioRes.contentLength,
      request: request,
      headers: headers,
      isRedirect: ioRes.isRedirect,
      persistentConnection: ioRes.persistentConnection,
      reasonPhrase: ioRes.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}

/// 是否為代理連線失敗 (值得直連重試一次的錯誤):
/// - SocketException: 代理 unreachable / 連不上.
/// - HttpException: 代理拒絕 CONNECT 等代理層失敗.
/// - http.ClientException: http 包層面的連線失敗.
/// 超時 (TimeoutException) 與 HTTP 狀態錯不在此列, 不重試.
bool isProxyConnectionError(Object e) =>
    e is io.SocketException ||
    e is io.HttpException ||
    e is http.ClientException;
