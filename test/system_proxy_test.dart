// 系統代理讀取測試 (v1.4.3).
//
// 覆蓋: channel 回值 → getProxyForUrl 回 host/port,
// refreshInto 寫入 systemHost/systemPort; 回 null → 回 null /
// 清為 null; 拋錯 (MissingPluginException) → 回 null / 清為 null;
// 無效回值 (空 host / 非法 port) → null.
// MethodChannel 用 TestDefaultBinaryMessenger mock, 不發真實平台呼叫.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/proxy_client.dart';
import 'package:valorant_pro_tracker/services/system_proxy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.valorantpro/system_proxy');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockHandler(Future<dynamic> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, handler);
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('SystemProxy.getProxyForUrl', () {
    test('channel 回值時回 host/port', () async {
      mockHandler((call) async {
        expect(call.method, 'getProxyForUrl');
        expect(call.arguments['url'], SystemProxy.probeUrl);
        return <String, Object>{'host': '127.0.0.1', 'port': 7891};
      });
      final proxy = await SystemProxy.getProxyForUrl(SystemProxy.probeUrl);
      expect(proxy, isNotNull);
      expect(proxy!.host, '127.0.0.1');
      expect(proxy.port, 7891);
    });

    test('channel 回 null 時回 null', () async {
      mockHandler((_) async => null);
      expect(
        await SystemProxy.getProxyForUrl(SystemProxy.probeUrl),
        isNull,
      );
    });

    test('channel 拋錯時回 null, 不拋出', () async {
      mockHandler((_) async {
        throw MissingPluginException('no plugin');
      });
      expect(
        await SystemProxy.getProxyForUrl(SystemProxy.probeUrl),
        isNull,
      );
    });

    test('無效回值時回 null (空 host / 非法 port)', () async {
      mockHandler((_) async => <String, Object>{'host': '', 'port': 7890});
      expect(
        await SystemProxy.getProxyForUrl(SystemProxy.probeUrl),
        isNull,
      );

      mockHandler((_) async => <String, Object>{'host': '127.0.0.1', 'port': 0});
      expect(
        await SystemProxy.getProxyForUrl(SystemProxy.probeUrl),
        isNull,
      );

      mockHandler(
        (_) async => <String, Object>{'host': '127.0.0.1', 'port': 70000},
      );
      expect(
        await SystemProxy.getProxyForUrl(SystemProxy.probeUrl),
        isNull,
      );
    });
  });

  group('SystemProxy.refreshInto', () {
    test('有系統代理時寫入 config, 無代理時清為 null', () async {
      final config = ProxyConfig();
      mockHandler((_) async => <String, Object>{'host': '10.0.0.1', 'port': 8080});
      await SystemProxy.refreshInto(config);
      expect(config.systemHost, '10.0.0.1');
      expect(config.systemPort, 8080);

      mockHandler((_) async => null);
      await SystemProxy.refreshInto(config);
      expect(config.systemHost, isNull);
      expect(config.systemPort, isNull);
    });

    test('channel 拋錯時清為 null, 不拋出', () async {
      final config = ProxyConfig(systemHost: '10.0.0.1', systemPort: 8080);
      mockHandler((_) async {
        throw MissingPluginException('no plugin');
      });
      await SystemProxy.refreshInto(config);
      expect(config.systemHost, isNull);
      expect(config.systemPort, isNull);
    });
  });
}
