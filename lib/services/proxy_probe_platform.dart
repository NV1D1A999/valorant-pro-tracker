// 條件匯出: io 平台 (Android/iOS/桌面) 用真實探測,
// 其餘平台 (Web) 用樁 (瀏覽器自己處理代理, 不探測).
export 'proxy_probe_stub.dart' if (dart.library.io) 'proxy_probe_io.dart';
