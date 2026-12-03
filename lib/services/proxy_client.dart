// 本機代理 HTTP 客戶端 (v1.4.2, v1.4.3 改為自動跟隨系統代理).
//
// 背景: 國內直連境外域名常解析失敗 (Failed host lookup), 而瀏覽器走
// Clash 等本機代理可以連通. v1.4.2 寫死 127.0.0.1:7890, 在系統代理
// 不在該端口的手機上失效; v1.4.3 預設 auto, 經 MethodChannel 讀
// Android 系統代理 (見 system_proxy.dart), 跟瀏覽器行為一致,
// VPN 開著就能查; 手動模式仍可用自填主機/端口. 代理連不上時重試
// 一次直連, 僅一次, 不循環. Web 平台沒有 dart:io, 由瀏覽器自己
// 處理代理, 直接用 http.Client(), 見 proxy_client_stub.dart.
// 設定存在 SharedPreferences, AppState 在 load() 時讀入共用實例
// (ProxyConfig.shared); 每次請求都即時讀設定, 改完立即生效,
// 不用重啟 App. 單元測試傳入自己的 ProxyConfig, 不碰共用實例.

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_client_platform.dart' as platform;

/// 代理模式 (v1.4.3): auto 跟隨 Android 系統代理 (VPN 開著就能查,
/// 跟瀏覽器行為一致, 預設); manual 用使用者手動填的主機/端口.
enum ProxyMode { auto, manual }

/// 本機代理設定 (存在 SharedPreferences).
class ProxyConfig {
  static const String keyEnabled = 'proxy_enabled';
  static const String keyHost = 'proxy_host';
  static const String keyPort = 'proxy_port';
  static const String keyMode = 'proxy_mode';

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

  ProxyConfig({
    this.enabled = true,
    this.mode = ProxyMode.auto,
    this.host = defaultHost,
    this.port = defaultPort,
    this.systemHost,
    this.systemPort,
  });

  factory ProxyConfig.fromPrefs(SharedPreferences prefs) => ProxyConfig(
        enabled: prefs.getBool(keyEnabled) ?? true,
        mode: prefs.getString(keyMode) == 'manual'
            ? ProxyMode.manual
            : ProxyMode.auto,
        host: prefs.getString(keyHost) ?? defaultHost,
        port: prefs.getInt(keyPort) ?? defaultPort,
      );

  /// 把另一實例的值寫入本實例 (AppState.load 用, 保持引用不變,
  /// 已建立的 ProxyHttpClient 不用重建).
  /// systemHost/systemPort 不從 prefs 讀, 保持現值 (由 refreshInto 寫入).
  void loadFrom(ProxyConfig other) {
    enabled = other.enabled;
    mode = other.mode;
    host = other.host;
    port = other.port;
  }

  Future<void> save(SharedPreferences prefs) async {
    await prefs.setBool(keyEnabled, enabled);
    await prefs.setString(
      keyMode,
      mode == ProxyMode.manual ? 'manual' : 'auto',
    );
    await prefs.setString(keyHost, host);
    await prefs.setInt(keyPort, port);
  }
}

/// dart:io HttpClient 的 findProxy 回傳值 (純函數, 可單測):
/// - 關閉 -> DIRECT.
/// - manual -> PROXY 手動主機:端口 (預設 127.0.0.1:7890).
/// - auto -> 有系統代理就 PROXY 系統主機:端口, 沒有就 DIRECT.
String proxyForUri(ProxyConfig config, Uri uri) {
  if (!config.enabled) return 'DIRECT';
  if (config.mode == ProxyMode.manual) {
    return 'PROXY ${config.host}:${config.port}';
  }
  final host = config.systemHost;
  final port = config.systemPort;
  if (host == null || host.isEmpty || port == null) return 'DIRECT';
  return 'PROXY $host:$port';
}

/// 預設走本機代理的 HTTP 客戶端 (http.BaseClient).
///
/// send() 流程:
/// - 未啟用或 Web 平台: 直接走直連客戶端, 不重試.
/// - 啟用時: 先走代理客戶端 (dart:io HttpClient, findProxy 即時讀
///   ProxyConfig, 設定變更立即生效); 只有代理連線失敗
///   (SocketException / HttpException / http.ClientException,
///   見 proxy_client_io.dart 的 isProxyConnectionError) 時,
///   重建請求 (method/url/headers/body 全部複製) 再直連一次.
/// - 直連也失敗時原樣拋直連的錯, 不再重試, 不循環.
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

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!config.enabled || kIsWeb) {
      return _direct.send(request);
    }
    try {
      return await _proxied.send(request);
    } catch (e) {
      if (!platform.isProxyConnectionError(e)) rethrow;
      final retry = _rebuild(request);
      if (retry == null) rethrow;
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
