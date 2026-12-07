// 兜底桩: io 与 html 都不适用时 (理论上不会到达, Flutter 目标平台
// 必为其一), 连接直接抛错, 调用方按推送失败处理 (仍可用 GET 轮询).
import 'live_ws_channel.dart';

Future<LiveWsChannel> connectLiveWs(Uri uri, {String? token}) async {
  throw UnsupportedError('WebSocket is not supported on this platform');
}
