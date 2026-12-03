// 代理偵測競態 + 本機端口探測備援測試 (v1.4.4, v1.4.5 備援鏈).
//
// 覆蓋:
// (a) 登錄先等代理偵測完成 (請求在系統代理回來後才發出);
// (b) 診斷行顯示偵測到的代理 (狀態文案各情況 + 登錄頁頁尾 widget);
// (c) 無系統代理時探測備援: 假本機代理回健康 JSON 才算數,
//     回 200 其它內容的誘餌不算數; 探到的端口寫入設定;
// (d) 無代理可探時回 DIRECT, 不拖慢啟動;
// (e) 探到的端口下次啟動直接復用 (SharedPreferences);
// (f) 啟動不被偵測阻塞.
// (g) v1.4.5: 有系統代理也並行探測 (probeEvenWithSystemProxy),
//     偵測只等系統代理讀取, 不等探測完成.
// (h) v1.4.5: 診斷行系統代理 + 已探測端口一併顯示; 路徑文案列出整條鏈.
// 假代理用本機 HttpServer, MockClient 攔截登錄請求, 不發真實請求.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/pages/auth_page.dart';
import 'package:valorant_pro_tracker/services/proxy_client.dart';
import 'package:valorant_pro_tracker/services/proxy_probe.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

/// 後端健康 JSON (兩個特徵都具備).
const _healthBody =
    '{"ok":true,"service":"valorant-pro-tracker-backend","status":"ok"}';

/// 誘餌: 200 但不是後端健康 JSON (缺第二個特徵).
const _decoyBody = '{"ok":true,"service":"something-else"}';

/// 探測用的健康 URL: 主機端口不重要 (請求一律經代理發出),
/// 用未佔用的端口, 確保直連不可能成功.
final _healthUrl = Uri.parse('http://127.0.0.1:9/health');

const _channel = MethodChannel('com.valorantpro/system_proxy');

/// 讓區間內的 dart:io HttpClient 走真實網路 (flutter_test 預設攔截
/// 全部 HttpClient 並回 400, 見 _binding_io.dart setupHttpOverrides;
/// HttpOverrides.runZoned 優先於該全域 mock, 基底
/// createHttpClient 直接建真實 _HttpClient, 不遞迴).
/// 只包真正要連本機假代理的呼叫; MockClient 的測試不需要.
class _RealHttpOverrides extends HttpOverrides {}

Future<T> _withRealHttp<T>(Future<T> Function() fn) =>
    HttpOverrides.runZoned(
      fn,
      createHttpClient: (context) =>
          _RealHttpOverrides().createHttpClient(context),
    );

/// 在本機端口上起一個「假代理」: 不管請求路徑, 一律回指定 body.
Future<HttpServer> _startFakeProxy(int port, String body) async {
  final server = await HttpServer.bind('127.0.0.1', port);
  server.listen((req) async {
    req.response.statusCode = 200;
    req.response.headers.contentType = ContentType.json;
    req.response.write(body);
    await req.response.close();
  });
  return server;
}

/// 在本機端口上起一個「慢假代理」: 延遲後才回指定 body.
/// 用來證明啟動偵測不等探測: 探測要 1.5 秒, 偵測必須遠快於它.
/// 延遲必須 < 2 秒 (探測單次嘗試的超時, 見 proxy_probe_io.dart).
Future<HttpServer> _startSlowFakeProxy(
    int port, String body, Duration delay) async {
  final server = await HttpServer.bind('127.0.0.1', port);
  server.listen((req) async {
    await Future.delayed(delay);
    req.response.statusCode = 200;
    req.response.headers.contentType = ContentType.json;
    req.response.write(body);
    await req.response.close();
  });
  return server;
}

void _resetSharedProxyConfig() {
  ProxyConfig.shared.loadFrom(ProxyConfig());
  ProxyConfig.shared.systemHost = null;
  ProxyConfig.shared.systemPort = null;
  ProxyConfig.shared.detectionFuture = null;
  ProxyConfig.shared.probeFuture = null;
  ProxyConfig.shared.onDemandProbe = null;
  ProxyConfig.shared.lastRouteHost = null;
  ProxyConfig.shared.lastRoutePort = null;
  ProxyConfig.shared.lastProxyFailed = false;
  ProxyConfig.shared.lastRouteKnown = false;
  ProxyConfig.shared.lastAttemptChain = [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  // 預設: 無系統代理 (多數測試的起點); 個別測試再覆寫.
  setUpAll(() {
    messenger.setMockMethodCallHandler(_channel, (_) async => null);
  });
  tearDownAll(() {
    messenger.setMockMethodCallHandler(_channel, null);
  });
  tearDown(_resetSharedProxyConfig);

  group('ProxyProbe.isHealthBody', () {
    test('兩個特徵同時具備才算數', () {
      expect(ProxyProbe.isHealthBody(_healthBody), isTrue);
      expect(ProxyProbe.isHealthBody(_decoyBody), isFalse);
      expect(ProxyProbe.isHealthBody('{"ok":true}'), isFalse);
      expect(
          ProxyProbe.isHealthBody(
              '{"service":"valorant-pro-tracker-backend"}'),
          isFalse);
      expect(ProxyProbe.isHealthBody(''), isFalse);
    });
  });

  group('ProxyProbe.probe (假本機代理)', () {
    late HttpServer decoy;
    late HttpServer real;

    setUp(() async {
      decoy = await _startFakeProxy(7890, _decoyBody);
      real = await _startFakeProxy(7891, _healthBody);
    });
    tearDown(() async {
      await decoy.close(force: true);
      await real.close(force: true);
    });

    test('跳過回 200 其它內容的誘餌, 選中回健康 JSON 的端口', () async {
      final found = await _withRealHttp(() => ProxyProbe.probe(_healthUrl));
      expect(found, 7891);
    });

    test('誘餌端口單獨存在時不算數', () async {
      await real.close(force: true);
      final found = await _withRealHttp(() => ProxyProbe.probe(_healthUrl));
      expect(found, isNull);
    });
  });

  group('ProxyProbe.probe (無代理可探)', () {
    test('回 null 且很快完成, 不拖過預算', () async {
      final sw = Stopwatch()..start();
      final found = await _withRealHttp(() => ProxyProbe.probe(_healthUrl));
      sw.stop();
      expect(found, isNull);
      // 8 個端口並行拒絕, 正常遠低於 2 秒; 5 秒是寬鬆上限.
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });

  group('ProxyProbe.detectAndApply', () {
    late HttpServer real;

    setUp(() async {
      real = await _startFakeProxy(7891, _healthBody);
    });
    tearDown(() async {
      await real.close(force: true);
    });

    test('無系統代理時探到端口, 寫入設定並持久化', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig();
      final found = await _withRealHttp(
          () => ProxyProbe.detectAndApply(config, _healthUrl, prefs));
      expect(found, 7891);
      expect(config.probedPort, 7891);
      expect(prefs.getInt(ProxyConfig.keyProbedPort), 7891);
      expect(proxyForUri(config, _healthUrl), 'PROXY 127.0.0.1:7891');
    });

    test('已有系統代理時不探測', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig(systemHost: '10.0.0.1', systemPort: 8080);
      var attempts = 0;
      final found = await ProxyProbe.detectAndApply(
        config,
        _healthUrl,
        prefs,
        attempt: (port, url) async {
          attempts++;
          return port;
        },
      );
      expect(found, isNull);
      expect(attempts, 0);
      expect(config.probedPort, isNull);
    });

    test('v1.4.5: probeEvenWithSystemProxy 時有系統代理也探測', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig(systemHost: '10.0.0.1', systemPort: 8080);
      final found = await _withRealHttp(() => ProxyProbe.detectAndApply(
            config,
            _healthUrl,
            prefs,
            probeEvenWithSystemProxy: true,
          ));
      expect(found, 7891);
      expect(config.probedPort, 7891);
      expect(prefs.getInt(ProxyConfig.keyProbedPort), 7891);
      // 系統代理仍是首選 (探測只是備援快取).
      expect(proxyForUri(config, _healthUrl), 'PROXY 10.0.0.1:8080');
    });

    test('已存端口重驗成功時保留, 不重探', () async {
      SharedPreferences.setMockInitialValues(
          {ProxyConfig.keyProbedPort: 7891});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig.fromPrefs(prefs);
      expect(config.probedPort, 7891);
      var attempts = 0;
      final found = await ProxyProbe.detectAndApply(
        config,
        _healthUrl,
        prefs,
        attempt: (port, url) async {
          attempts++;
          return port;
        },
      );
      // 重驗成功: 只試了已存端口一次, 沒跑全量探測.
      expect(found, 7891);
      expect(attempts, 1);
      expect(prefs.getInt(ProxyConfig.keyProbedPort), 7891);
    });

    test('已存端口失效時清除, 再全量探測無果回 null', () async {
      SharedPreferences.setMockInitialValues(
          {ProxyConfig.keyProbedPort: 7893});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig.fromPrefs(prefs);
      expect(config.probedPort, 7893);
      await real.close(force: true);
      final found = await _withRealHttp(
          () => ProxyProbe.detectAndApply(config, _healthUrl, prefs));
      expect(found, isNull);
      expect(config.probedPort, isNull);
      expect(prefs.getInt(ProxyConfig.keyProbedPort), isNull);
    });
  });

  group('ProxyConfig probedPort 持久化 (下次啟動復用)', () {
    test('fromPrefs 讀到已存端口, proxyForUri 直接用它', () async {
      SharedPreferences.setMockInitialValues(
          {ProxyConfig.keyProbedPort: 7891});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig.fromPrefs(prefs);
      expect(config.probedPort, 7891);
      expect(proxyForUri(config, _healthUrl), 'PROXY 127.0.0.1:7891');
    });

    test('系統代理優先於已存探測端口', () async {
      SharedPreferences.setMockInitialValues(
          {ProxyConfig.keyProbedPort: 7891});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig.fromPrefs(prefs);
      config.systemHost = '10.0.0.1';
      config.systemPort = 8080;
      expect(proxyForUri(config, _healthUrl), 'PROXY 10.0.0.1:8080');
    });

    test('save 寫入已存端口, 清除時移除', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final config = ProxyConfig(probedPort: 7897);
      await config.save(prefs);
      expect(prefs.getInt(ProxyConfig.keyProbedPort), 7897);
      config.probedPort = null;
      await config.save(prefs);
      expect(prefs.getInt(ProxyConfig.keyProbedPort), isNull);
    });
  });

  group('AppState: 登錄先等代理偵測 (殺死競態)', () {
    test('系統代理回來前不發登錄請求', () async {
      DateTime? channelDoneAt;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        await Future.delayed(const Duration(milliseconds: 300));
        channelDoneAt = DateTime.now();
        return <String, Object>{'host': '127.0.0.1', 'port': 7891};
      });
      try {
        SharedPreferences.setMockInitialValues(
            {'backend_base_url': 'https://backend.example.com'});
        final prefs = await SharedPreferences.getInstance();
        final state = AppState();
        await state.load(prefs);
        DateTime? requestAt;
        state.testHttpClient = MockClient((req) async {
          requestAt ??= DateTime.now();
          expect(req.url.path, '/api/v1/auth/login');
          return http.Response(
              jsonEncode({
                'accessToken': 'tok-1',
                'refreshToken': 'ref-1',
                'email': 'a@qq.com',
              }),
              200,
              headers: {'content-type': 'application/json'});
        });
        // 不等 ensureProxyDetected, 直接登錄: 必須等偵測完成才發請求.
        final result =
            await state.loginWithEmail('a@qq.com', 'password123', prefs);
        expect(result.accessToken, 'tok-1');
        expect(state.proxyConfig.systemHost, '127.0.0.1');
        expect(state.proxyConfig.systemPort, 7891);
        expect(channelDoneAt, isNotNull);
        expect(requestAt, isNotNull);
        // 沒等偵測的話請求會在 300ms 延遲結束前發出; 等了才會在其後.
        expect(
          requestAt!.difference(channelDoneAt!).inMilliseconds,
          greaterThanOrEqualTo(0),
        );
      } finally {
        messenger.setMockMethodCallHandler(_channel, (_) async => null);
      }
    });
  });

  group('AppState: 啟動不被偵測阻塞', () {
    test('無系統代理、無本機代理時 load 立即返回, 偵測很快收斂', () async {
      SharedPreferences.setMockInitialValues(
          {'backend_base_url': 'http://127.0.0.1:9'});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      // runZoned 必須包住 load() 到偵測完成的整段 (偵測是
      // fire-and-forget, HttpClient 在 load() 返回後才建立).
      final loadSw = Stopwatch()..start();
      var detectMs = 0;
      await _withRealHttp(() async {
        await state.load(prefs);
        loadSw.stop();
        final detectSw = Stopwatch()..start();
        await state.ensureProxyDetected();
        detectSw.stop();
        detectMs = detectSw.elapsedMilliseconds;
      });
      expect(loadSw.elapsedMilliseconds, lessThan(2000));
      expect(detectMs, lessThan(5000));
      expect(state.proxyConfig.systemHost, isNull);
      expect(state.proxyConfig.probedPort, isNull);
      expect(proxyForUri(state.proxyConfig, _healthUrl), 'DIRECT');
    });
  });

  group('AppState: 啟動並行探測 (v1.4.5)', () {
    test('有系統代理也探測, 且偵測不等探測完成', () async {
      // 慢假代理: 探測要 ~1.5 秒才收斂; 系統代理立即回來.
      final slow = await _startSlowFakeProxy(
          7891, _healthBody, const Duration(milliseconds: 1500));
      messenger.setMockMethodCallHandler(_channel, (_) async {
        return <String, Object>{'host': '10.0.0.1', 'port': 8080};
      });
      try {
        SharedPreferences.setMockInitialValues(
            {'backend_base_url': 'http://127.0.0.1:9'});
        final prefs = await SharedPreferences.getInstance();
        final state = AppState();
        final detectSw = Stopwatch()..start();
        await _withRealHttp(() async {
          await state.load(prefs);
          // 偵測只等系統代理讀取, 不等 1.5 秒的探測: 必須遠快於探測.
          await state.ensureProxyDetected();
          detectSw.stop();
          expect(detectSw.elapsedMilliseconds, lessThan(1000));
          expect(state.proxyConfig.systemHost, '10.0.0.1');
          expect(state.proxyConfig.systemPort, 8080);
          // 探測在背景並行跑: Future 已掛上, 完成後端口快取好.
          final probe = state.proxyConfig.probeFuture;
          expect(probe, isNotNull);
          final found = await probe;
          expect(found, 7891);
          expect(state.proxyConfig.probedPort, 7891);
          // 系統代理仍是首選, 探測端口只是備援快取.
          expect(proxyForUri(state.proxyConfig, _healthUrl),
              'PROXY 10.0.0.1:8080');
        });
      } finally {
        messenger.setMockMethodCallHandler(_channel, (_) async => null);
        await slow.close(force: true);
      }
    });
  });

  group('診斷行 proxyStatusText', () {
    test('各情況文案正確, 系統代理 + 已探測端口一併顯示', () {
      final state = AppState();
      // 預設: auto, 無代理.
      expect(state.proxyStatusText(), '代理：自动 · 未检测到');
      // 系統代理.
      ProxyConfig.shared.systemHost = '127.0.0.1';
      ProxyConfig.shared.systemPort = 7891;
      expect(state.proxyStatusText(), '代理：自动 · 系统代理 127.0.0.1:7891');
      // 已探測端口 (無系統代理時).
      ProxyConfig.shared.systemHost = null;
      ProxyConfig.shared.systemPort = null;
      ProxyConfig.shared.probedPort = 7897;
      expect(state.proxyStatusText(), '代理：自动 · 已探测 127.0.0.1:7897');
      // 系統代理 + 已探測端口一併顯示 (v1.4.5 備援已就緒).
      ProxyConfig.shared.systemHost = '10.0.0.1';
      ProxyConfig.shared.systemPort = 8080;
      expect(state.proxyStatusText(),
          '代理：自动 · 系统代理 10.0.0.1:8080 · 已探测 127.0.0.1:7897');
      // 手動模式.
      ProxyConfig.shared.systemHost = null;
      ProxyConfig.shared.systemPort = null;
      ProxyConfig.shared.probedPort = null;
      ProxyConfig.shared.mode = ProxyMode.manual;
      ProxyConfig.shared.host = '10.0.0.2';
      ProxyConfig.shared.port = 1080;
      expect(state.proxyStatusText(), '代理：手动 · 10.0.0.2:1080');
      // 已關閉.
      ProxyConfig.shared.enabled = false;
      expect(state.proxyStatusText(), '代理：已关闭');
    });

    test('路徑文案: 未請求 / 直連 / 經代理 / 代理失敗後直連', () {
      final state = AppState();
      expect(state.proxyRouteText(), '');
      ProxyConfig.shared.lastRouteKnown = true;
      expect(state.proxyRouteText(), '直连');
      ProxyConfig.shared.lastRouteHost = '127.0.0.1';
      ProxyConfig.shared.lastRoutePort = 7891;
      expect(state.proxyRouteText(), '经代理 127.0.0.1:7891');
      ProxyConfig.shared.lastProxyFailed = true;
      expect(state.proxyRouteText(), '代理 127.0.0.1:7891 失败，已尝试直连');
    });

    test('路徑文案 v1.4.5: 備援鏈列出整條鏈', () {
      final state = AppState();
      ProxyConfig.shared.lastRouteKnown = true;
      ProxyConfig.shared.lastAttemptChain = [
        'PROXY 127.84.9.12:41825',
        'PROXY 127.0.0.1:41825',
        'DIRECT',
      ];
      expect(state.proxyRouteText(),
          '经代理 127.84.9.12:41825 → 经代理 127.0.0.1:41825 → 直连');
    });
  });

  group('登錄頁 widget: 頁尾顯示偵測到的代理', () {
    testWidgets('顯示系統代理診斷行', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      await state.ensureProxyDetected();
      ProxyConfig.shared.systemHost = '127.0.0.1';
      ProxyConfig.shared.systemPort = 7891;
      await tester.pumpWidget(MaterialApp(
        home: AuthPage(state: state, prefs: prefs),
      ));
      await tester.pump();
      expect(find.text('代理：自动 · 系统代理 127.0.0.1:7891'),
          findsOneWidget);
      await tester.pumpWidget(Container());
    });
  });

  group('l10n: 10 個新鍵 11 語言齊全', () {
    const newKeys = [
      'proxyRedetect',
      'proxyDiagAutoSystem',
      'proxyDiagAutoSystemProbed',
      'proxyDiagAutoProbed',
      'proxyDiagAutoNone',
      'proxyDiagManual',
      'proxyDiagOff',
      'proxyRouteDirect',
      'proxyRouteProxy',
      'proxyRouteProxyFailed',
    ];
    test('每個新鍵在 11 種語言裡都有非空翻譯', () {
      expect(newKeys.length, 10);
      for (final code in SupportedLocales.codes) {
        for (final key in newKeys) {
          final v = tr(code, key);
          expect(v.isNotEmpty, true, reason: '$code/$key 為空');
          expect(v, isNot(key), reason: '$code/$key 缺翻譯回退到 key 本身');
        }
      }
    });

    test('帶參數的鍵替換後無殘留佔位符', () {
      for (final code in SupportedLocales.codes) {
        for (final key in [
          'proxyDiagAutoSystem',
          'proxyDiagAutoProbed',
          'proxyDiagManual',
          'proxyRouteProxy',
          'proxyRouteProxyFailed',
        ]) {
          final v = tr(code, key,
              params: {'host': '127.0.0.1', 'port': '7891'});
          expect(v.contains('127.0.0.1'), true, reason: '$code/$key');
          expect(v.contains('7891'), true, reason: '$code/$key');
          expect(v.contains('{host}'), false, reason: '$code/$key');
          expect(v.contains('{port}'), false, reason: '$code/$key');
        }
        // v1.4.5 新鍵: 四個參數全替換.
        final combined = tr(code, 'proxyDiagAutoSystemProbed', params: {
          'host': '10.0.0.1',
          'port': '8080',
          'probedHost': '127.0.0.1',
          'probedPort': '7891',
        });
        expect(combined.contains('10.0.0.1'), true, reason: code);
        expect(combined.contains('8080'), true, reason: code);
        expect(combined.contains('127.0.0.1'), true, reason: code);
        expect(combined.contains('7891'), true, reason: code);
        expect(combined.contains('{host}'), false, reason: code);
        expect(combined.contains('{port}'), false, reason: code);
        expect(combined.contains('{probedHost}'), false, reason: code);
        expect(combined.contains('{probedPort}'), false, reason: code);
      }
    });
  });
}
