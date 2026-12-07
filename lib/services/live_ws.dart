// 实时推送 WebSocket (2.1.3): 跨平台条件导出.
// io 平台 (Android/iOS/桌面) 用 dart:io WebSocket (可带 Authorization 头);
// Web 用 dart:html WebSocket (握手带不了头, token 走 ?token= 查询参数,
// 后端须接受该方式, 见 live_match_api.dart streamUri).
export 'live_ws_stub.dart'
    if (dart.library.io) 'live_ws_io.dart'
    if (dart.library.html) 'live_ws_web.dart';
