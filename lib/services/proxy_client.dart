// 本機代理 HTTP 客戶端 (v1.4.2, v1.4.3 自動跟隨系統代理,
// v1.4.4 殺死登錄頁競態 + 無系統代理時探測本機端口作備援).
//
// 背景: 國內直連境外域名常解析失敗 (Failed host lookup), 而走
// Clash 等本機代理可以連通. v1.4.2 寫死 127.0.0.1:7890, 在代理
// 不在該端口的手機上失效; v1.4.3 預設 auto, 經 MethodChannel 讀
// Android 系統代理 (見 system_proxy.dart). 注意: 系統代理是 OS /
// Wi-Fi 設定提供的代理, Clash VPN (TUN) 模式並不會設定它 (見
// system_proxy.dart 的說明); 系統代理讀不到時, v1.4.4 再探測本機
// 常用代理端口作備援 (見 proxy_probe.dart), 絕不只靠系統代理.
// 代理連不上時重試一次直連, 僅一次, 不循環; 重試會記錄實際路徑
// (見 lastRouteHost/lastRoutePort/lastProxyFailed), 供診斷顯示,
// 不再只丟出直連的 DNS 錯誤掩蓋代理失敗. Web 平台沒有 dart:io,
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

/// 預設走本機代理的 HTTP 客戶端 (http.BaseClient).
///
/// send() 流程:
/// - 先 await config.detectionFuture (v1.4.4, 已完成時立即返回):
///   保證第一個請求發出前代理偵測已完成, 殺死登錄頁競態; 偵測本身
///   有超時 (系統代理 2 秒 + 探測總預算 10 秒), 此處另設 15 秒後備
///   超時, 超時/失敗時用目前已知的設定繼續, 絕不無限阻塞.
/// - 未啟用或 Web 平台: 直接走直連客戶端, 不重試.
/// - 啟用時: 先走代理客戶端 (dart:io HttpClient, findProxy 即時讀
///   ProxyConfig, 設定變更立即生效); 只有代理連線失敗
///   (SocketException / HttpException / http.ClientException,
///   見 proxy_client_io.dart 的 isProxyConnectionError) 時,
///   重建請求 (method/url/headers/body 全部複製) 再直連一次.
/// - 直連也失敗時原樣拋直連的錯, 不再重試, 不循環; 但會記錄
///   lastProxyFailed, 診斷行會說明代理先失敗過, 不讓直連的 DNS
///   錯誤掩蓋真正的代理失敗 (v1.4.4).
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

  http.Client? _proxyCache;
  http.Client? _directCache;

  ProxyHttpClient({
    ProxyConfig? config,
    http.Client? proxyClient,
    http.Client? directClient,
  })  : config = config ?? ProxyConfig.shared,
        _proxyOverride = proxyClient,
        _directOverride = directClient;

  http.Client get _proxied =>
      _proxyOverride ?? (_proxyCache ??= platform.createProxiedClient(config));

  http.Client get _direct =>
      _directOverride ?? (_directCache ??= http.Client());

  /// 等待代理偵測就緒 (v1.4.4): 只等啟動時建立的那一次偵測,
  /// 完成後後續請求不再等待; 未設定 (測試/舊路徑) 時直接返回.
  /// 後備超時 15 秒 (偵測本身有 2 秒/10 秒超時, 此處只防萬一),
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

  /// 記錄本次請求實際走的路徑 (供診斷顯示, 見 ProxyConfig).
  void _recordRoute({String? host, int? port}) {
    config.lastRouteHost = host;
    config.lastRoutePort = port;
    config.lastProxyFailed = false;
    config.lastRouteKnown = true;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await _awaitDetection();
    if (!config.enabled || kIsWeb) {
      _recordRoute();
      return _direct.send(request);
    }
    final route = proxyForUri(config, request.url);
    final viaProxy = route.startsWith('PROXY ');
    if (viaProxy) {
      final target = route.substring('PROXY '.length);
      final colon = target.lastIndexOf(':');
      _recordRoute(
        host: colon > 0 ? target.substring(0, colon) : target,
        port: colon > 0 ? int.tryParse(target.substring(colon + 1)) : null,
      );
    } else {
      _recordRoute();
    }
    try {
      return await _proxied.send(request);
    } catch (e) {
      if (!platform.isProxyConnectionError(e)) rethrow;
      final retry = _rebuild(request);
      if (retry == null) rethrow;
      // 經代理失敗才標記 (直連本身失敗時不算代理失敗).
      if (viaProxy) config.lastProxyFailed = true;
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
