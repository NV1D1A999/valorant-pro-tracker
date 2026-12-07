// Web 实现 (dart:html): 浏览器 WebSocket 握手带不了自定义头,
// token 改走 ?token= 查询参数 (后端须接受, 见 live_match_api.dart).
import 'dart:async';
import 'dart:html' as html;
import 'live_ws_channel.dart';

class _WebLiveWsChannel implements LiveWsChannel {
  final html.WebSocket _ws;
  final StreamController<String> _controller = StreamController<String>();
  bool _closed = false;

  _WebLiveWsChannel(this._ws) {
    _ws.onMessage.listen((e) {
      final data = e.data;
      if (data is String) _controller.add(data);
    });
    _ws.onClose.listen((_) => _finish());
    _ws.onError.listen((_) => _finish());
  }

  void _finish() {
    if (_closed) return;
    _closed = true;
    _controller.close();
  }

  @override
  Stream<String> get messages => _controller.stream;

  @override
  Future<void> get done => _controller.done;

  @override
  Future<void> close() async {
    try {
      _ws.close();
    } catch (_) {}
    _finish();
  }
}

Future<LiveWsChannel> connectLiveWs(Uri uri, {String? token}) async {
  var target = uri;
  if (token != null && token.isNotEmpty) {
    target = uri.replace(queryParameters: {
      ...uri.queryParameters,
      'token': token,
    });
  }
  final ws = html.WebSocket(target.toString());
  // 等握手完成 (open) 或失败 (error/close 先到).
  final completer = Completer<LiveWsChannel>();
  late StreamSubscription openSub;
  late StreamSubscription errorSub;
  late StreamSubscription closeSub;
  void cleanup() {
    openSub.cancel();
    errorSub.cancel();
    closeSub.cancel();
  }

  openSub = ws.onOpen.listen((_) {
    cleanup();
    completer.complete(_WebLiveWsChannel(ws));
  });
  errorSub = ws.onError.listen((_) {
    cleanup();
    if (!completer.isCompleted) {
      completer.completeError(StateError('WebSocket failed to connect'));
    }
  });
  closeSub = ws.onClose.listen((_) {
    cleanup();
    if (!completer.isCompleted) {
      completer.completeError(StateError('WebSocket closed'));
    }
  });
  return completer.future;
}
