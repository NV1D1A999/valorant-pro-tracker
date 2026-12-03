// chunked 回覆 (無 Content-Length) 回歸測試 (v1.4.3).
//
// 後端 (Render 經 Cloudflare) 回覆是 chunked、無 Content-Length,
// 客戶端看到的 contentLength 為 -1; 未修復時 _ProxiedIoClient 把 -1
// 傳給 StreamedResponse 而拋 ArgumentError('Invalid content length -1').
//
// 注意: 本檔案刻意不用 TestWidgetsFlutterBinding (它會把 HttpClient
// 全部 mock 成 400, 真實連線永遠不會發生), 用真實本機 HttpServer +
// HttpClient, 只用 flutter_test 的 test/expect.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/proxy_client.dart';
import 'package:valorant_pro_tracker/services/proxy_client_io.dart';

void main() {
  test('contentLength -1 時 send() 不拋錯, body 正常讀出', () async {
    // 本地 server 不設 contentLength -> chunked 回覆, 客戶端看到的
    // contentLength 為 -1 (跟 Render 經 Cloudflare 的回覆一樣).
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((req) {
      req.response
        ..headers.contentType = ContentType.json
        ..write('{"ok":true}')
        ..close();
    });
    final client = createProxiedClient(ProxyConfig(enabled: false));
    addTearDown(client.close);
    final res = await client.get(
      Uri.parse('http://127.0.0.1:${server.port}/health'),
    );
    expect(res.statusCode, 200);
    expect(res.body, '{"ok":true}');
  });
}
