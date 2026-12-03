// 非 io 平台 (Web) 的端口探測樁: 瀏覽器自己處理代理,
// Dart 側無法對本機端口發探測請求, 一律回 null (不探測).
Future<int?> tryPortViaProxy(int port, Uri healthUrl) async => null;
