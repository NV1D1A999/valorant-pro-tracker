// 條件匯出: io 平台 (Android/iOS/桌面) 用真實代理客戶端,
// 其餘平台 (Web) 用樁 (瀏覽器自己處理代理).
export 'proxy_client_stub.dart' if (dart.library.io) 'proxy_client_io.dart';
