// 本機代理 HTTP 客戶端 (v1.4.2, v1.4.3 自動跟隨系統代理,
// v1.4.4 殺死登錄頁競態 + 無系統代理時探測本機端口作備援,
// v1.4.5 系統代理失敗時備援鏈: 同端口 127.0.0.1 -> 已探測端口 ->
// 直連, 不再代理一失敗就直連).
//
// 背景: 國內直連境外域名常解析失敗 (Failed host lookup), 而走
// Clash 等本機代理可以連通. v1.4.2 寫死 127.0.0.1:7890, 在代理
// 不在該端口的手機上失效; v1.4.3 預設 auto, 經 MethodChannel 讀
// Android 系統代理 (見 system_proxy.dart). 注意: 系統代理是 OS /
// Wi-Fi 設定提供的代理, Clash VPN (TUN) 模式並不會設定它 (見
// system_proxy.dart 的說明); 系統代理讀不到時, v1.4.4 再探測本機
// 常用代理端口作備援 (見 proxy_probe.dart), 絕不只靠系統代理.
// v1.4.5 的教訓 (實測 2026-12-04): 系統代理可能「讀得到、連不上」
// (如 127.84.9.12:41825 回 EPERM), 此時 v1.4.4 只會直連重試一次
// 就死在 DNS, 探測到的備援端口完全沒機會上場. v1.4.5 啟動時就並行
// 探測本機端口先快取起來, 代理失敗時依序試: 同端口的 127.0.0.1、
// 已探測端口, 最後才直連; 全部失敗時錯誤文案列出整條鏈, 不再只丟
// 直連的 DNS 錯誤掩蓋代理失敗. Web 平台沒有 dart:io,
// 由瀏覽器自己處理代理, 直接用 http.Client(), 見 proxy_client_stub.dart.
// 設定存在 SharedPreferences, AppState 在 load() 時讀入共用實例
// (ProxyConfig.shared); 每次請求都即時讀設定, 改完立即生效,
// 不用重啟 App. 單元測試傳入自己的 ProxyConfig, 不碰共用實例.

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_client_platform.dart' as platform;

/// 代理模式 (v1.4.3): auto 先用 Android 系統代理 (OS / Wi-Fi 設定
/// 提供的代理, 見 system_proxy.dart), 讀不到時探測本機端口作備援
/// (見 proxy_probe.dart); manual 用使用者手動填的主機/端口.
enum ProxyMode { auto, manual }

/// 本機代理設定 (存在 SharedPreferences).
class ProxyConfig {
  static const String keyEnabled = 'proxy_enabled';
  static const String keyHost = 'proxy_host';
  static const String keyPort = 'proxy_port';
  static const String keyMode = 'proxy_mode';
  static const String keyProbedPort = 'proxy_probed_port';

  static const String defaultHost = '127.0.0.1';
  static const int defaultPort = 7890;

  /// 進程內共用實例: AppState 在 load() 時讀入, 設定頁修改時原地更新;
  /// ProxyHttpClient 每次請求都即時讀它, 改完立即生效, 不用重啟.
  static final ProxyConfig shared = ProxyConfig();

  bool enabled;
  ProxyMode mode;
  String host;
  int port;

  /// 偵測到的系統代理 (v1.4.3): 只放記憶體, 不持久化, 由
  /// SystemProxy.refreshInto() 寫入; 無代理時為 null.
  String? systemHost;
  int? systemPort;

  /// 探測到的本機代理端口 (v1.4.4): 僅 auto 模式、無系統代理時由
  /// ProxyProbe 寫入; 持久化 (下次啟動直接復用, 見 ProxyProbe),
  /// 系統代理優先於它. 直連 / 手動模式下不使用.
  int? probedPort;

  /// 代理偵測就緒 Future (v1.4.4): AppState.load() 時設定為當次
  /// 偵測流程 (系統代理讀取 + 無系統代理時本機端口探測);
  /// ProxyHttpClient.send() 每次發請求前 await 它, 保證第一個請求
  /// 發出前偵測已完成, 不再有「登錄頁先發請求、系統代理還沒讀到」
  /// 的競態. 偵測只在啟動時跑一次, 完成後此處不再等待; 偵測永不
  /// 拋錯 (內部已處理全部異常與超時). 不持久化, 測試預設 null.
  Future<void>? detectionFuture;

  /// 最近一次請求實際走的路徑 (v1.4.4, 僅記憶體, 供診斷顯示):
  /// lastRouteHost/lastRoutePort 為走代理時的值, 直連時為 null;
  /// lastProxyFailed 為 true 表示代理連線失敗後直連重試過
  /// (此時直連的錯誤不能掩蓋代理失敗, 見 send()).
  /// lastRouteKnown 為 false 表示還沒發過任何請求.
  String? lastRouteHost;
  int? lastRoutePort;
  bool lastProxyFailed = false;
  bool lastRouteKnown = false;

  /// 本次請求嘗試過的完整路徑鏈 (v1.4.5, 僅記憶體, 供診斷與錯誤文案):
  /// 依序記錄每次嘗試, 如 ['PROXY 127.84.9.12:41825',
  /// 'PROXY 127.0.0.1:41825', 'DIRECT']; 成功的那次為最後一項,
  /// 全部失敗時最後一項為直連. 每次 send() 開頭重置.
  List<String> lastAttemptChain = [];

  /// 背景探測進行中的 Future (v1.4.5): 啟動時與系統代理讀取並行跑,
  /// 完成後 probedPort 已寫入; send() 的備援鏈在需要時 await 它
  /// (已完成立即返回). 探測本身絕不拋錯 (見 ProxyProbe).
  /// 僅記憶體, 由 AppState._detectProxy 設定.
  Future<int?>? probeFuture;

  /// 按需探測回呼 (v1.4.5): 無進行中探測、也無已探測端口時,
  /// send() 的備援鏈呼叫它現跑一次探測. 由 AppState.load() 設定
  /// (閉包內算 health URL); 測試可注入假實作. 僅記憶體, 可為 null.
  Future<int?> Function()? onDemandProbe;

  ProxyConfig({
    this.enabled = true,
    this.mode = ProxyMode.auto,
    this.host = defaultHost,
    this.port = defaultPort,
    this.systemHost,
    this.systemPort,
    this.probedPort,
  });

  factory ProxyConfig.fromPrefs(SharedPreferences prefs) => ProxyConfig(
        enabled: prefs.getBool(keyEnabled) ?? true,
        mode: prefs.getString(keyMode) == 'manual'
            ? ProxyMode.manual
            : ProxyMode.auto,
        host: prefs.getString(keyHost) ?? defaultHost,
        port: prefs.getInt(keyPort) ?? defaultPort,
        probedPort: prefs.getInt(keyProbedPort),
      );

  /// 把另一實例的值寫入本實例 (AppState.load 用, 保持引用不變,
  /// 已建立的 ProxyHttpClient 不用重建).
  /// systemHost/systemPort 不從 prefs 讀, 保持現值 (由 refreshInto 寫入);
  /// probedPort 從 prefs 讀 (持久化的探測結果, 下次啟動直接復用).
  /// detectionFuture / 路徑記錄是執行期狀態, 不在此複製.
  void loadFrom(ProxyConfig other) {
    enabled = other.enabled;
    mode = other.mode;
    host = other.host;
    port = other.port;
    probedPort = other.probedPort;
  }

  Future<void> save(SharedPreferences prefs) async {
    await prefs.setBool(keyEnabled, enabled);
    await prefs.setString(
      keyMode,
      mode == ProxyMode.manual ? 'manual' : 'auto',
    );
    await prefs.setString(keyHost, host);
    await prefs.setInt(keyPort, port);
    if (probedPort == null) {
      await prefs.remove(keyProbedPort);
    } else {
      await prefs.setInt(keyProbedPort, probedPort!);
    }
  }
}

/// dart:io HttpClient 的 findProxy 回傳值 (純函數, 可單測):
/// - 關閉 -> DIRECT.
/// - manual -> PROXY 手動主機:端口 (預設 127.0.0.1:7890).
/// - auto -> 優先系統代理, 其次探測到的本機端口, 都沒有才 DIRECT.
String proxyForUri(ProxyConfig config, Uri uri) {
  if (!config.enabled) return 'DIRECT';
  if (config.mode == ProxyMode.manual) {
    return 'PROXY ${config.host}:${config.port}';
  }
  final host = config.systemHost;
  final port = config.systemPort;
  if (host != null && host.isNotEmpty && port != null) {
    return 'PROXY $host:$port';
  }
  final probed = config.probedPort;
  if (probed != null) return 'PROXY 127.0.0.1:$probed';
  return 'DIRECT';
}

/// 從一次失敗的代理路徑算出「同端口換 127.0.0.1」的備援候選 (v1.4.5,
/// 純函數, 可單測): 失敗的代理在 127.0.0.0/8 (如系統代理回的
/// 127.84.9.12:41825) 且不是 127.0.0.1 時, 同端口的 127.0.0.1 很
/// 可能就是同一個代理行程 (監聽全部 loopback 位址, 只是系統代理回
/// 的那個位址連不上, 如 EPERM). 'localhost' 也視為 loopback.
/// 已是 127.0.0.1、非 loopback 位址、或解析不出端口時回空串列.
/// 已探測端口由 send() 另行加入 (見 _ensureProbedPort).
List<String> fallbackProxyRoutes(String failedRoute) {
  if (!failedRoute.startsWith('PROXY ')) return const [];
  final target = failedRoute.substring('PROXY '.length);
  final colon = target.lastIndexOf(':');
  if (colon <= 0) return const [];
  final host = target.substring(0, colon);
  final port = int.tryParse(target.substring(colon + 1));
  if (port == null || port < 1 || port > 65535) return const [];
  final loopback = host == 'localhost' ||
      (host.startsWith('127.') && host != '127.0.0.1');
  if (!loopback) return const [];
  return ['PROXY 127.0.0.1:$port'];
}

/// 預設走本機代理的 HTTP 客戶端 (http.BaseClient).
///
/// send() 流程 (v1.4.5):
/// - 先 await config.detectionFuture (v1.4.4, 已完成時立即返回):
///   保證第一個請求發出前系統代理已知, 殺死登錄頁競態; 偵測本身
///   有超時 (系統代理 2 秒), 此處另設 15 秒後備超時, 超時/失敗時
///   用目前已知的設定繼續, 絕不無限阻塞.
/// - auto 模式且無系統代理時, 再等背景探測完成 (_awaitProbeIfNeeded):
///   探測在啟動時已與系統代理讀取並行跑, 這裡只在它還沒完成時等
///   (最多 12 秒); 有系統代理時不等待, 直接走系統代理.
/// - 未啟用或 Web 平台: 直接走直連客戶端, 不重試.
/// - 啟用時: 先走代理客戶端 (dart:io HttpClient, findProxy 即時讀
///   ProxyConfig, 設定變更立即生效); 只有代理連線失敗
///   (SocketException / HttpException / http.ClientException,
///   見 proxy_client_io.dart 的 isProxyConnectionError) 時才進備援鏈,
///   依序: (a) 失敗代理同端口的 127.0.0.1 (見 fallbackProxyRoutes);
///   (b) 已探測端口 (背景探測已快取, 或現跑一次按需探測, 見
///   _ensureProbedPort); (c) 最後才直連一次. 備援嘗試各用獨立的
///   固定代理客戶端 (見 _sendViaProxy, 用完即關), 不動共用設定.
/// - 直連也失敗時原樣拋直連的錯 (SocketException, 訊息不變, 供既有
///   測試與呼叫方判斷), 不再重試, 不循環; 但會記錄整條嘗試鏈
///   (見 lastAttemptChain) 與 lastProxyFailed, 診斷行與登錄錯誤
///   會列出每一條試過的路徑, 不讓直連的 DNS 錯誤掩蓋真正的代理失敗.
/// - 其它錯誤 (如超時、HTTP 狀態錯) 不重試: 超時重試可能重複提交,
///   狀態錯重試也解決不了.
/// 原請求被 finalize 後不能重發, 重試一律用重建的副本; 非 http.Request
/// (如 MultipartRequest) 無法安全重建 body 時不重試, 原樣拋原錯.
class ProxyHttpClient extends http.BaseClient {
  final ProxyConfig config;

  /// 測試注入: 代理路徑與直連路徑用的客戶端. 生產代碼不傳,
  /// 由平台實作建立 (見 proxy_client_io.dart).
  final http.Client? _proxyOverride;
  final http.Client? _directOverride;

  /// 測試注入: 備援嘗試用的客戶端工廠, 按代理字串 ('PROXY host:port')
  /// 回傳客戶端. 生產代碼不傳, 由平台實作建立固定代理客戶端
  /// (見 createProxiedClientForProxy); 測試傳入按代理字串分派的假客戶端.
  final http.Client Function(String proxyString)? _proxyClientFactory;

  http.Client? _proxyCache;
  http.Client? _directCache;

  ProxyHttpClient({
    ProxyConfig? config,
    http.Client? proxyClient,
    http.Client? directClient,
    http.Client Function(String proxyString)? proxyClientFactory,
  })  : config = config ?? ProxyConfig.shared,
        _proxyOverride = proxyClient,
        _directOverride = directClient,
        _proxyClientFactory = proxyClientFactory;

  http.Client get _proxied =>
      _proxyOverride ?? (_proxyCache ??= platform.createProxiedClient(config));

  http.Client get _direct =>
      _directOverride ?? (_directCache ??= http.Client());

  /// 等待代理偵測就緒 (v1.4.4): 只等啟動時建立的那一次偵測,
  /// 完成後後續請求不再等待; 未設定 (測試/舊路徑) 時直接返回.
  /// 後備超時 15 秒 (偵測本身有 2 秒超時, 此處只防萬一),
  /// 超時或失敗都用目前已知的設定繼續, 絕不阻塞請求.
  Future<void> _awaitDetection() async {
    final ready = config.detectionFuture;
    if (ready == null) return;
    try {
      await ready.timeout(const Duration(seconds: 15));
    } catch (_) {
      // 偵測超時/失敗: 用目前已知的設定繼續.
    }
  }

  /// 無系統代理的 auto 模式下, 等背景探測完成 (v1.4.5): 探測在啟動時
  /// 已與系統代理讀取並行跑, 這裡只在它還沒完成時等, 最多 12 秒
  /// (探測本身總預算 10 秒 + 餘量); 有系統代理、非 auto 模式、
  /// 未啟用時立即返回, 不等待. 探測永不拋錯.
  /// 無進行中探測且無已探測端口時, 現跑一次按需探測 (見 onDemandProbe).
  Future<void> _awaitProbeIfNeeded() async {
    if (!config.enabled || config.mode != ProxyMode.auto) return;
    if (config.systemHost != null) return;
    final probe = config.probeFuture;
    if (probe != null) {
      try {
        await probe.timeout(const Duration(seconds: 12));
      } catch (_) {
        // 探測超時/失敗: 用目前已知的設定繼續.
      }
      return;
    }
    final onDemand = config.onDemandProbe;
    if (onDemand != null) {
      try {
        await onDemand().timeout(const Duration(seconds: 12));
      } catch (_) {
        // 按需探測失敗: 用目前已知的設定繼續.
      }
    }
  }

  /// 備援鏈需要已探測端口時呼叫 (v1.4.5): 已快取的直接回傳;
  /// 進行中的背景探測等它完成 (最多 12 秒); 無進行中探測時現跑一次
  /// 按需探測. 回傳端口或 null. 絕不拋錯.
  Future<int?> _ensureProbedPort() async {
    try {
      final cached = config.probedPort;
      if (cached != null) return cached;
      final probe = config.probeFuture;
      if (probe != null) {
        final found = await probe.timeout(const Duration(seconds: 12));
        if (found != null) return found;
        return config.probedPort;
      }
      final onDemand = config.onDemandProbe;
      if (onDemand != null) {
        final found = await onDemand().timeout(const Duration(seconds: 12));
        if (found != null) return found;
        return config.probedPort;
      }
      return null;
    } catch (_) {
      return config.probedPort;
    }
  }

  /// 記錄本次請求實際走的路徑 (供診斷顯示, 見 ProxyConfig).
  /// [route] 為 'PROXY host:port' 或 'DIRECT'.
  void _recordRoute(String route) {
    config.lastRouteKnown = true;
    if (route == 'DIRECT') {
      config.lastRouteHost = null;
      config.lastRoutePort = null;
    } else {
      final target = route.substring('PROXY '.length);
      final colon = target.lastIndexOf(':');
      config.lastRouteHost = colon > 0 ? target.substring(0, colon) : target;
      config.lastRoutePort =
          colon > 0 ? int.tryParse(target.substring(colon + 1)) : null;
    }
    // 嘗試鏈: 同一路徑不重複記 (直連重試時鏈尾已是 DIRECT).
    if (config.lastAttemptChain.isEmpty ||
        config.lastAttemptChain.last != route) {
      config.lastAttemptChain.add(route);
    }
  }

  /// 經固定代理字串發一次請求 (v1.4.5 備援鏈用): 每次建獨立客戶端,
  /// 用完即關, 不動共用設定與快取客戶端.
  Future<http.StreamedResponse> _sendViaProxy(
      http.BaseRequest request, String route) async {
    final created = _proxyClientFactory?.call(route) ??
        platform.createProxiedClientForProxy(route);
    try {
      return await created.send(request);
    } finally {
      created.close();
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await _awaitDetection();
    config.lastAttemptChain = [];
    config.lastProxyFailed = false;
    if (!config.enabled || kIsWeb) {
      _recordRoute('DIRECT');
      return _direct.send(request);
    }
    await _awaitProbeIfNeeded();
    final route = proxyForUri(config, request.url);
    _recordRoute(route);
    try {
      return await _proxied.send(request);
    } catch (e) {
      if (!platform.isProxyConnectionError(e)) rethrow;
      // 代理連線失敗: 進備援鏈, 不直接跳直連 (v1.4.5).
      final candidates = <String>[...fallbackProxyRoutes(route)];
      final probed = await _ensureProbedPort();
      if (probed != null) {
        final probedRoute = 'PROXY 127.0.0.1:$probed';
        if (!candidates.contains(probedRoute) && probedRoute != route) {
          candidates.add(probedRoute);
        }
      }
      for (final candidate in candidates) {
        final retry = _rebuild(request);
        if (retry == null) break;
        try {
          _recordRoute(candidate);
          return await _sendViaProxy(retry, candidate);
        } catch (e2) {
          if (!platform.isProxyConnectionError(e2)) rethrow;
        }
      }
      // 最後才直連一次 (原有行為: 直連失敗原樣拋直連的錯, 不包裝,
      // 供呼叫方與既有測試判斷; 完整鏈記在 lastAttemptChain, 由
      // 診斷行與登錄錯誤列出). 僅鏈上真有代理時才標記代理失敗
      // (直連本身失敗時不算).
      final retry = _rebuild(request);
      if (retry == null) rethrow;
      if (config.lastAttemptChain
          .any((entry) => entry.startsWith('PROXY '))) {
        config.lastProxyFailed = true;
      }
      _recordRoute('DIRECT');
      return _direct.send(retry);
    }
  }

  /// 重建請求 (原請求已被 finalize, 不能重發).
  /// 僅 http.Request 可完整複製 (body 在記憶體裡, finalize 後仍可讀);
  /// 其它類型返回 null, 調用方原樣拋原錯, 不重試.
  http.Request? _rebuild(http.BaseRequest original) {
    if (original is! http.Request) return null;
    final copy = http.Request(original.method, original.url);
    copy.headers.addAll(original.headers);
    copy.bodyBytes = original.bodyBytes;
    copy.followRedirects = original.followRedirects;
    copy.maxRedirects = original.maxRedirects;
    copy.persistentConnection = original.persistentConnection;
    return copy;
  }

  @override
  void close() {
    _proxyCache?.close();
    _directCache?.close();
    super.close();
  }
}
