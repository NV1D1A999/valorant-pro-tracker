// dart:io 实现 (Android/iOS/桌面): Authorization 头传 token.
import 'dart:async';
import 'dart:io';
import 'live_ws_channel.dart';

class _IoLiveWsChannel implements LiveWsChannel {
  final WebSocket _ws;
  _IoLiveWsChannel(this._ws);

  @override
  Stream<String> get messages => _ws.map(
        (e) => e is String ? e : e.toString(),
      );

  @override
  Future<void> get done => _ws.done;

  @override
  Future<void> close() async {
    try {
      await _ws.close();
    } catch (_) {}
  }
}

Future<LiveWsChannel> connectLiveWs(Uri uri, {String? token}) async {
  final ws = await WebSocket.connect(
    uri.toString(),
    headers: token != null && token.isNotEmpty
        ? {'Authorization': 'Bearer $token'}
        : null,
  );
  return _IoLiveWsChannel(ws);
}
