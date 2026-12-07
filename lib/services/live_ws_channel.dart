// 实时推送 WebSocket: 平台无关的最小接口 (io / web 两个实现共用).
import 'dart:async';

/// 一条已建立的推送通道.
abstract class LiveWsChannel {
  /// 收到的文本消息流 (每条为一个快照 JSON).
  Stream<String> get messages;

  /// 通道关闭时完成 (正常关闭与异常断开都会完成, 不抛错).
  Future<void> get done;

  /// 关闭通道 (幂等).
  Future<void> close();
}
