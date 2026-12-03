// 本機代理客戶端測試 (v1.4.2, v1.4.3 自動跟隨系統代理,
// v1.4.4 偵測等待與路徑記錄, v1.4.5 代理失敗備援鏈).
//
// 覆蓋: proxyForUri 四種情況 (關閉→DIRECT、auto 無系統代理→DIRECT、
// auto 有系統代理→用系統代理、manual→用手動值)、代理失敗時只重試一次
// 直連且成功、代理與直連都失敗時錯誤只拋出一次且不循環、帶 body 的
// POST 重試正確、非連線錯誤不重試、設定讀寫預設值與持久化 (含模式).
// v1.4.5: 系統代理 EPERM 失敗 → 同端口 127.0.0.1 → 已探測端口 →
// 直連; 全部失敗時拋直連的錯, 嘗試鏈列出每一跳.
// MockClient 攔截全部請求, 不發真實請求.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/proxy_client.dart';

final _uri = Uri.parse('https://valorant-pro-tracker-backend.onrender.com/api/v1/auth/login');

http.Response _ok(String body) => http.Response(
      body,
      200,
      headers: {'content-type': 'application/json'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('proxyForUri', () {
    test('關閉時回傳 DIRECT', () {
      expect(
        proxyForUri(ProxyConfig(enabled: false), _uri),
        'DIRECT',
      );
    });

    test('auto 且無系統代理時回傳 DIRECT', () {
      expect(
        proxyForUri(ProxyConfig(), _uri),
        'DIRECT',
      );
    });

    test('auto 且有系統代理時用系統代理', () {
      expect(
        proxyForUri(
          ProxyConfig(systemHost: '127.0.0.1', systemPort: 7891),
          _uri,
        ),
        'PROXY 127.0.0.1:7891',
      );
    });

    test('manual 時回傳 PROXY 手動 host:port (預設 127.0.0.1:7890)', () {
      expect(
        proxyForUri(ProxyConfig(mode: ProxyMode.manual), _uri),
        'PROXY 127.0.0.1:7890',
      );
    });

    test('auto 且無系統代理但有探測端口時用探測端口 (v1.4.4)', () {
      expect(
        proxyForUri(ProxyConfig(probedPort: 7897), _uri),
        'PROXY 127.0.0.1:7897',
      );
    });

    test('auto 時系統代理優先於探測端口 (v1.4.4)', () {
      expect(
        proxyForUri(
          ProxyConfig(
            systemHost: '10.0.0.1',
            systemPort: 8080,
            probedPort: 7897,
          ),
          _uri,
        ),
        'PROXY 10.0.0.1:8080',
      );
    });

    test('manual 自訂主機與埠號, 不受系統代理影響', () {
      expect(
        proxyForUri(
          ProxyConfig(
            mode: ProxyMode.manual,
            host: '192.168.1.1',
            port: 8080,
            systemHost: '127.0.0.1',
            systemPort: 7891,
          ),
          _uri,
        ),
        'PROXY 192.168.1.1:8080',
      );
    });
  });

  group('ProxyHttpClient.send', () {
    test('啟用且代理成功: 只走代理, 不走直連', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((req) async {
          proxyCalls++;
          expect(req.url, _uri);
          return _ok('{"ok":true}');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return _ok('{}');
        }),
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(res.body, '{"ok":true}');
      expect(proxyCalls, 1);
      expect(directCalls, 0);
      client.close();
    });

    test('關閉時: 不走代理, 只直連一次', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(enabled: false),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          return _ok('{}');
        }),
        directClient: MockClient((req) async {
          directCalls++;
          expect(req.url, _uri);
          return _ok('{"ok":true}');
        }),
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(res.body, '{"ok":true}');
      expect(proxyCalls, 0);
      expect(directCalls, 1);
      client.close();
    });

    test('代理 SocketException 時只重試一次直連且成功', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('Failed host lookup');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return _ok('{"ok":true}');
        }),
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(res.body, '{"ok":true}');
      expect(proxyCalls, 1);
      expect(directCalls, 1);
      client.close();
    });

    test('代理 ClientException 時也重試一次直連', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw http.ClientException('proxy refused', _uri);
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return _ok('{"ok":true}');
        }),
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(proxyCalls, 1);
      expect(directCalls, 1);
      client.close();
    });

    test('代理與直連都失敗: 直連的錯只拋出一次, 不循環', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          throw const SocketException('direct down');
        }),
      );
      await expectLater(
        client.get(_uri),
        throwsA(
          isA<SocketException>()
              .having((e) => e.message, 'message', 'direct down'),
        ),
      );
      expect(proxyCalls, 1);
      expect(directCalls, 1);
      client.close();
    });

    test('代理失敗但直連回 500: 不再重試, 原樣回傳 500', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return http.Response('server error', 500);
        }),
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 500);
      expect(proxyCalls, 1);
      expect(directCalls, 1);
      client.close();
    });

    test('代理拋非連線錯誤時不重試, 原樣拋出', () async {
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const FormatException('bad response');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return _ok('{}');
        }),
      );
      await expectLater(client.get(_uri), throwsA(isA<FormatException>()));
      expect(proxyCalls, 1);
      expect(directCalls, 0);
      client.close();
    });

    test('帶 body 的 POST 重試: method/url/headers/body 全部正確複製', () async {
      const body = '{"email":"343322736@qq.com","password":"secret-pw"}';
      var proxyCalls = 0;
      http.BaseRequest? retried;
      final client = ProxyHttpClient(
        config: ProxyConfig(),
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((req) async {
          retried = req;
          return _ok('{"accessToken":"new-token"}');
        }),
      );
      final res = await client.post(
        _uri,
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'Authorization': 'Bearer old-token',
        },
        body: body,
      );
      expect(res.statusCode, 200);
      expect(proxyCalls, 1);
      expect(retried, isNotNull);
      expect(retried!.method, 'POST');
      expect(retried!.url, _uri);
      expect(retried!.headers['Authorization'], 'Bearer old-token');
      expect(retried!.headers['Content-Type'], 'application/json');
      expect(retried, isA<http.Request>());
      expect(
        (retried as http.Request).body,
        body,
      );
      expect(
        utf8.decode((retried as http.Request).bodyBytes),
        body,
      );
      client.close();
    });
  });

  group('ProxyHttpClient.send: 偵測等待與路徑記錄 (v1.4.4)', () {
    test('detectionFuture 未完成時不發請求, 完成後才發', () async {
      final completer = Completer<void>();
      final config = ProxyConfig();
      config.detectionFuture = completer.future;
      DateTime? proxyCalledAt;
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          proxyCalledAt = DateTime.now();
          return _ok('{}');
        }),
        directClient: MockClient((_) async => _ok('{}')),
      );
      final pending = client.get(_uri);
      await Future.delayed(const Duration(milliseconds: 150));
      expect(proxyCalledAt, isNull);
      completer.complete();
      final res = await pending;
      expect(res.statusCode, 200);
      expect(proxyCalledAt, isNotNull);
      client.close();
    });

    test('經代理成功: 記錄代理路徑, 無失敗標記', () async {
      final config = ProxyConfig(systemHost: '127.0.0.1', systemPort: 7891);
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async => _ok('{}')),
        directClient: MockClient((_) async => _ok('{}')),
      );
      await client.get(_uri);
      expect(config.lastRouteKnown, isTrue);
      expect(config.lastRouteHost, '127.0.0.1');
      expect(config.lastRoutePort, 7891);
      expect(config.lastProxyFailed, isFalse);
      client.close();
    });

    test('代理失敗後直連重試成功: 記錄代理失敗, 鏈上保留代理路徑 (v1.4.5)', () async {
      final config = ProxyConfig(systemHost: '127.0.0.1', systemPort: 7891);
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async => _ok('{"ok":true}')),
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      // 最後一跳是直連 (最後走的路徑), 失敗的代理記在嘗試鏈上.
      expect(config.lastRouteHost, isNull);
      expect(config.lastProxyFailed, isTrue);
      expect(config.lastAttemptChain, [
        'PROXY 127.0.0.1:7891',
        'DIRECT',
      ]);
      client.close();
    });

    test('直連: 路徑為空, 無失敗標記', () async {
      final config = ProxyConfig();
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async => _ok('{}')),
        directClient: MockClient((_) async => _ok('{}')),
      );
      await client.get(_uri);
      expect(config.lastRouteKnown, isTrue);
      expect(config.lastRouteHost, isNull);
      expect(config.lastProxyFailed, isFalse);
      client.close();
    });
  });

  group('ProxyConfig 持久化', () {
    test('預設值: 啟用, auto 模式, 手動值 127.0.0.1:7890', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig.fromPrefs(prefs);
      expect(config.enabled, isTrue);
      expect(config.mode, ProxyMode.auto);
      expect(config.host, '127.0.0.1');
      expect(config.port, 7890);
      expect(config.systemHost, isNull);
      expect(config.systemPort, isNull);
    });

    test('寫入後重讀一致, 共用實例原地更新', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final saved = ProxyConfig(
        enabled: false,
        mode: ProxyMode.manual,
        host: '10.0.0.2',
        port: 1080,
      );
      await saved.save(prefs);
      final reloaded = ProxyConfig.fromPrefs(prefs);
      expect(reloaded.enabled, isFalse);
      expect(reloaded.mode, ProxyMode.manual);
      expect(reloaded.host, '10.0.0.2');
      expect(reloaded.port, 1080);

      ProxyConfig.shared.loadFrom(reloaded);
      expect(ProxyConfig.shared.enabled, isFalse);
      expect(ProxyConfig.shared.mode, ProxyMode.manual);
      expect(ProxyConfig.shared.host, '10.0.0.2');
      expect(ProxyConfig.shared.port, 1080);
      // 恢復預設, 不污染其它測試.
      ProxyConfig.shared.loadFrom(ProxyConfig());
      expect(ProxyConfig.shared.enabled, isTrue);
      expect(ProxyConfig.shared.mode, ProxyMode.auto);
    });
  });

  group('fallbackProxyRoutes (v1.4.5)', () {
    test('127.84.9.12:41825 → 同端口 127.0.0.1', () {
      expect(
        fallbackProxyRoutes('PROXY 127.84.9.12:41825'),
        ['PROXY 127.0.0.1:41825'],
      );
    });

    test('已是 127.0.0.1 時無候選', () {
      expect(fallbackProxyRoutes('PROXY 127.0.0.1:7890'), isEmpty);
    });

    test('非 loopback 位址無候選', () {
      expect(fallbackProxyRoutes('PROXY 10.0.0.1:8080'), isEmpty);
      expect(fallbackProxyRoutes('PROXY 192.168.1.1:8080'), isEmpty);
    });

    test('localhost 視為 loopback', () {
      expect(
        fallbackProxyRoutes('PROXY localhost:7890'),
        ['PROXY 127.0.0.1:7890'],
      );
    });

    test('DIRECT / 格式錯誤無候選', () {
      expect(fallbackProxyRoutes('DIRECT'), isEmpty);
      expect(fallbackProxyRoutes('PROXY 127.0.0.1'), isEmpty);
      expect(fallbackProxyRoutes('PROXY 127.0.0.1:abc'), isEmpty);
    });
  });

  group('ProxyHttpClient.send: 代理失敗備援鏈 (v1.4.5)', () {
    test('系統代理 EPERM 失敗 → 同端口 127.0.0.1 成功, 不走直連', () async {
      final config = ProxyConfig(systemHost: '127.84.9.12', systemPort: 41825);
      var proxyCalls = 0;
      var fallbackCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException(
              'Connection failed (OS Error: Operation not permitted, errno = 1)');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return _ok('{}');
        }),
        proxyClientFactory: (route) {
          expect(route, 'PROXY 127.0.0.1:41825');
          return MockClient((_) async {
            fallbackCalls++;
            return _ok('{"ok":true}');
          });
        },
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(res.body, '{"ok":true}');
      expect(proxyCalls, 1);
      expect(fallbackCalls, 1);
      expect(directCalls, 0);
      expect(config.lastAttemptChain, [
        'PROXY 127.84.9.12:41825',
        'PROXY 127.0.0.1:41825',
      ]);
      expect(config.lastRouteHost, '127.0.0.1');
      expect(config.lastRoutePort, 41825);
      expect(config.lastProxyFailed, isFalse);
      client.close();
    });

    test('系統代理失敗 → 已探測端口成功', () async {
      final config = ProxyConfig(
        systemHost: '10.0.0.1',
        systemPort: 8080,
        probedPort: 7897,
      );
      var proxyCalls = 0;
      var fallbackCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          return _ok('{}');
        }),
        proxyClientFactory: (route) {
          // 10.0.0.1 不是 loopback, 無同端口候選, 直接試探測端口.
          expect(route, 'PROXY 127.0.0.1:7897');
          return MockClient((_) async {
            fallbackCalls++;
            return _ok('{"ok":true}');
          });
        },
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(proxyCalls, 1);
      expect(fallbackCalls, 1);
      expect(directCalls, 0);
      expect(config.lastAttemptChain, [
        'PROXY 10.0.0.1:8080',
        'PROXY 127.0.0.1:7897',
      ]);
      client.close();
    });

    test('系統代理失敗、無快取端口: 按需探測的端口上場', () async {
      final config = ProxyConfig(systemHost: '127.84.9.12', systemPort: 41825);
      var onDemandCalls = 0;
      config.onDemandProbe = () async {
        onDemandCalls++;
        return 7897;
      };
      final fallbackRoutes = <String>[];
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async => _ok('{}')),
        proxyClientFactory: (route) {
          fallbackRoutes.add(route);
          if (route == 'PROXY 127.0.0.1:41825') {
            return MockClient((_) async {
              throw const SocketException('same-port down');
            });
          }
          return MockClient((_) async => _ok('{"ok":true}'));
        },
      );
      final res = await client.get(_uri);
      expect(res.statusCode, 200);
      expect(onDemandCalls, 1);
      expect(fallbackRoutes, [
        'PROXY 127.0.0.1:41825',
        'PROXY 127.0.0.1:7897',
      ]);
      expect(config.lastAttemptChain, [
        'PROXY 127.84.9.12:41825',
        'PROXY 127.0.0.1:41825',
        'PROXY 127.0.0.1:7897',
      ]);
      client.close();
    });

    test('全部失敗: 拋直連的錯, 鏈上列出每一跳', () async {
      final config = ProxyConfig(
        systemHost: '127.84.9.12',
        systemPort: 41825,
        probedPort: 7897,
      );
      var proxyCalls = 0;
      var directCalls = 0;
      final fallbackRoutes = <String>[];
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          throw const SocketException('direct down');
        }),
        proxyClientFactory: (route) {
          fallbackRoutes.add(route);
          return MockClient((_) async {
            throw SocketException('fallback $route down');
          });
        },
      );
      await expectLater(
        client.get(_uri),
        throwsA(
          isA<SocketException>()
              .having((e) => e.message, 'message', 'direct down'),
        ),
      );
      expect(proxyCalls, 1);
      expect(fallbackRoutes, [
        'PROXY 127.0.0.1:41825',
        'PROXY 127.0.0.1:7897',
      ]);
      expect(directCalls, 1);
      expect(config.lastAttemptChain, [
        'PROXY 127.84.9.12:41825',
        'PROXY 127.0.0.1:41825',
        'PROXY 127.0.0.1:7897',
        'DIRECT',
      ]);
      expect(config.lastProxyFailed, isTrue);
      client.close();
    });

    test('無系統代理、無探測端口: 直連一次, 鏈只有 DIRECT', () async {
      final config = ProxyConfig();
      var proxyCalls = 0;
      var directCalls = 0;
      final client = ProxyHttpClient(
        config: config,
        proxyClient: MockClient((_) async {
          proxyCalls++;
          throw const SocketException('proxy down');
        }),
        directClient: MockClient((_) async {
          directCalls++;
          throw const SocketException('direct down');
        }),
      );
      await expectLater(
        client.get(_uri),
        throwsA(
          isA<SocketException>()
              .having((e) => e.message, 'message', 'direct down'),
        ),
      );
      expect(proxyCalls, 1);
      expect(directCalls, 1);
      expect(config.lastAttemptChain, ['DIRECT']);
      expect(config.lastProxyFailed, isFalse);
      client.close();
    });
  });
}
