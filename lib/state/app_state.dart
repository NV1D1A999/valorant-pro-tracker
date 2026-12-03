import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config.dart';
import '../l10n/localization.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../services/device_info.dart';
import '../services/friends_store.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../services/proxy_client.dart';
import '../services/proxy_probe.dart';
import '../services/system_proxy.dart';
import '../services/update_checker.dart';
import '../services/valorant_assets.dart';

/// 全局应用状态: 语言 / 地区 / 后端地址与登录 Token (仅本机) /
/// 最近查询 (仅本机) / 查询结果.
/// v1.2: 所有查询统一走云端后端, 次数由服务器控制; 本机不再保存
/// Henrik Key 作查询用途 (旧版 v1.1 保存的 Key 在新版里不再被使用).
/// 最近查询仅在用户允许时本地保存.
class AppState extends ChangeNotifier {
  static const String _kLocale = 'locale';
  static const String _kLocaleManual = 'locale_manual';
  static const String _kRegion = 'region';
  static const String _kApiKey = 'henrik_api_key';
  static const String _kBackendUrl = 'backend_base_url';
  static const String _kBackendToken = 'backend_user_token';
  static const String _kBackendRefreshToken = 'backend_refresh_token';
  static const String _kBackendEmail = 'backend_user_email';
  static const String _kRecent = 'recent_searches';
  static const String _kSaveRecent = 'save_recent';

  String locale = 'zh-Hans';
  bool localeManual = false;
  String region = 'ap'; // ap / eu / na / kr / latam / br

  /// 旧版 v1.1 遗留的本机 Henrik Key. v1.2 正式版不再用它查询
  /// (查询只走后端), 仅开发者测试模式 (编译开关打开时) 会用到.
  /// 正式版 UI 不提供填写入口; 旧 Key 留在本地存储里是惰性的,
  /// 不会被读取、不会上传, 升级说明见 UPGRADE.md.
  String? apiKey;

  /// v1.2 必须配置: 查询统一走云端后端, Henrik Key 只存服务器,
  /// 会员次数由服务器控制. 未配置时查询直接拒绝, 不回落直连.
  /// 本字段只保存用户在设置页手动填写的覆盖地址 (可为空);
  /// 有效地址见 effectiveBackendBaseUrl.
  String? backendBaseUrl;

  /// 有效后端地址: 设置页保存的地址优先, 否则用编译期内置的
  /// 默认地址 (kDefaultBackendUrl, 正式发布包由 CI 注入 Render
  /// 地址), 两者都为空时为 null (未配置). 内置默认值永不写入
  /// SharedPreferences, 新版换地址后立即生效.
  String? get effectiveBackendBaseUrl {
    if (backendBaseUrl != null && backendBaseUrl!.trim().isNotEmpty) {
      return backendBaseUrl!.trim();
    }
    if (kDefaultBackendUrl.trim().isNotEmpty) {
      return kDefaultBackendUrl.trim();
    }
    return null;
  }

  /// 后端用户登录后得到的 JWT (仅存本机). 密码本身绝不保存.
  String? backendToken;

  /// 刷新 Token (仅存本机, 用于登出时撤销会话; 密码本身绝不保存).
  String? refreshToken;

  /// 当前登录账号邮箱 (仅存本机, 用于个人中心展示与改邮箱流程).
  String? currentEmail;

  /// 设备头缓存 (首次解析后复用; 登录/注册前 await ensureDeviceHeaders).
  Map<String, String>? _deviceHeadersCache;

  /// 供 _refreshAccessToken 立即持久化新 Token 用: load(prefs) 时记下,
  /// 之后 _save 每次都会更新. 401 刷新发生在不带 prefs 参数的方法里
  /// (如 fetchSessions), 不能临时取不到 prefs.
  SharedPreferences? _prefs;

  /// 单元测试注入: 设置后 authApi / api 改用此 Client 发请求
  /// (MockClient 拦截); 生产代码恒为 null.
  @visibleForTesting
  http.Client? testHttpClient;

  /// 进行中的一次 Token 刷新 (并发 401 共用同一 Future, 不重复发请求).
  Future<String?>? _refreshInFlight;

  /// 401 自动刷新 access token (15 分钟过期) 并立即持久化.
  /// 成功返回新 Token; 刷新失败 (refresh token 被撤销/过期, 后端
  /// 401) 时清本地登录态并返回 null, 调用方按原有 401 逻辑显示
  /// 「后段登入已过期」. 刷新请求本身网络失败时不清登录态.
  Future<String?> _refreshAccessToken() {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    final f = _doRefreshAccessToken();
    _refreshInFlight = f;
    return f.whenComplete(() => _refreshInFlight = null);
  }

  Future<String?> _doRefreshAccessToken() async {
    if (!useBackend || refreshToken == null || refreshToken!.trim().isEmpty) {
      return null;
    }
    final api = authApi;
    try {
      final fresh = await api.refresh(refreshToken!);
      if (fresh == null || fresh.isEmpty) {
        await _clearBackendLogin();
        return null;
      }
      backendToken = fresh;
      if (_prefs != null) await _save(_prefs!);
      notifyListeners();
      return fresh;
    } catch (_) {
      // 刷新请求本身网络失败: 不清登录态, 本次调用按原 401 报错,
      // 下次调用会再次尝试刷新.
      return null;
    } finally {
      api.dispose();
    }
  }

  /// 清本地登录态 (刷新失败时调用; 不调后端 logout, 因为会话已无效).
  Future<void> _clearBackendLogin() async {
    backendToken = null;
    refreshToken = null;
    currentEmail = null;
    if (_prefs != null) await _save(_prefs!);
    notifyListeners();
  }

  /// 登录/注册/刷新随请求带的设备头 (X-Device-Id / Name / Type).
  /// 首次调用时解析并缓存; 解析失败时返回空 (不阻塞登录).
  Future<Map<String, String>> ensureDeviceHeaders(
      SharedPreferences prefs) async {
    if (_deviceHeadersCache != null) return _deviceHeadersCache!;
    try {
      final info = DeviceInfo(prefs);
      _deviceHeadersCache = await info.headers();
    } catch (_) {
      _deviceHeadersCache = {};
    }
    return _deviceHeadersCache!;
  }

  /// 邮箱认证 API (POST /api/v1/auth/*, 契约 §1.3).
  /// 注入 _refreshAccessToken: 后端认证请求 401 时自动刷新重试一次.
  AuthApi get authApi => AuthApi(
        backendBaseUrl: effectiveBackendBaseUrl ?? '',
        client: testHttpClient,
        deviceHeadersProvider: () => _deviceHeadersCache ?? {},
        onRefreshToken: _refreshAccessToken,
      );

  bool get useBackend => effectiveBackendBaseUrl != null;
  bool get backendLoggedIn =>
      backendToken != null && backendToken!.trim().isNotEmpty;
  bool saveRecent = true;
  List<String> recentSearches = [];

  /// 特工/地图图片 (valorant-api.com, 免费无需 Key; 内存 + 本地缓存).
  /// 查询页/历史页/详情页共用同一实例.
  final ValorantAssets valorantAssets = ValorantAssets();

  /// 好友列表 (v1.4.4): 用户手动添加的 Riot ID, 只存本机.
  /// 无任何在线状态 (无公开 API 可查, 见 friends_page.dart).
  List<String> friends = [];

  // 当前查询结果 (全部来自真实 API; 未查询时为 null -> 空状态/骨架屏).
  PlayerProfile? profile;
  List<MatchSummary> matches = [];
  PlayerStats stats = const PlayerStats();
  /// 当前档案数据的更新时间 (v1.4.6): 后端 completed_lookups.updated_at
  /// (数据实际拉取时间); 档案页与对局页显示, null 时不显示该行.
  DateTime? dataUpdatedAt;
  bool isLoading = false;
  HenrikException? lastError;
  String? lastQueryRiotId;

  /// 后端返回的会员次数 (v1.2 只有后端模式).
  /// 免费: quotaRemaining 为今日还可查询的完整查询次数 (每天 5 次,
  /// 北京时间 00:00 重置); PRO: quotaRemaining 为 null (不限次).
  /// 次数由后端统一计算, 客户端只显示, 不自己算.
  int? quotaRemaining;
  int quotaTotal = 5;
  String? quotaPlan;

  /// 从后端拉取最新剩余次数 (后端代理模式且已登录时).
  Future<void> fetchQuota() async {
    if (!useBackend || !backendLoggedIn) return;
    final client = api;
    try {
      final q = await client.fetchMembership();
      if (q != null) {
        quotaRemaining = q.remaining;
        quotaTotal = q.total;
        quotaPlan = q.plan;
        notifyListeners();
      }
    } catch (_) {
      // 取不到不阻塞查询: 次数显示缺省即可.
    } finally {
      client.dispose();
    }
  }

  /// 最后一次请求的网络诊断 (成功与失败都记录, 仅存本机, 供报错页/设置页展示).
  NetworkDiag? lastNetDiag;

  /// 待处理的更新 (启动检查发现新版后设置; 强制更新时主界面显示横幅).
  /// 普通更新用户点「稍后再说」后清除, 下次启动重新检查 (不持久化"不再提醒").
  UpdateInfo? pendingUpdate;

  void setPendingUpdate(UpdateInfo? info) {
    pendingUpdate = info;
    notifyListeners();
  }

  /// 网络诊断小字 (本地化): 成功显示耗时, 失败显示错误类型 + 耗时 + 尝试次数.
  /// v1.4.4: 後面附上最近一次請求實際走的路徑 (直連 / 經代理 /
  /// 代理失敗後直連), 失敗時不再只看到直連的 DNS 錯誤.
  String netDiagText() {
    final d = lastNetDiag;
    if (d == null) return t('netDiagNone');
    final base = d.kind == null
        ? t('netDiagOk', params: {'ms': '${d.durationMs}'})
        : t('netDiagLine', params: {
            'detail': t(d.kind!.titleKey),
            'ms': '${d.durationMs}',
            'tries': '${d.attempts}',
          });
    final route = proxyRouteText();
    return route.isEmpty ? base : '$base\n$route';
  }

  HenrikApi get api => HenrikApi(
      apiKey: apiKey,
      backendBaseUrl: effectiveBackendBaseUrl,
      backendToken: backendToken,
      onRefreshToken: _refreshAccessToken,
      client: testHttpClient);

  String t(String key, {Map<String, String>? params}) =>
      tr(locale, key, params: params);

  static const List<String> regions = ['ap', 'eu', 'na', 'kr', 'latam', 'br'];

  Future<void> load(SharedPreferences prefs) async {
    _prefs = prefs;
    locale = prefs.getString(_kLocale) ?? locale;
    localeManual = prefs.getBool(_kLocaleManual) ?? false;
    region = prefs.getString(_kRegion) ?? region;
    apiKey = prefs.getString(_kApiKey);
    backendBaseUrl = prefs.getString(_kBackendUrl);
    backendToken = prefs.getString(_kBackendToken);
    refreshToken = prefs.getString(_kBackendRefreshToken);
    currentEmail = prefs.getString(_kBackendEmail);
    saveRecent = prefs.getBool(_kSaveRecent) ?? true;
    recentSearches =
        prefs.getStringList(_kRecent) ?? <String>[];
    friends = FriendsStore.load(prefs);
    // 特工/地图图片预热 (读本地缓存, 不阻塞; 联网失败静默回退占位).
    unawaited(valorantAssets.warmUp(prefs));
    // 本機代理設定 (v1.4.2): 讀入共用實例 (原地更新, 引用不變),
    // 之後每次請求都即時讀它, 改完立即生效, 不用重啟 App.
    ProxyConfig.shared.loadFrom(ProxyConfig.fromPrefs(prefs));
    // 按需探測 (v1.4.5): 啟動時背景探測尚未完成 (或當時無後端地址),
    // 備援鏈又需要已探測端口時現跑一次. 用當前的後端地址算 health
    // URL; 偏好設定未就緒時回 null, 不阻塞請求.
    ProxyConfig.shared.onDemandProbe = () async {
      final base = effectiveBackendBaseUrl;
      final saved = _prefs;
      if (base == null || base.isEmpty || saved == null) return null;
      final health = Uri.parse(base).replace(path: '/health');
      return ProxyProbe.detectAndApply(ProxyConfig.shared, health, saved);
    };
    // 代理偵測 (v1.4.4, v1.4.5 並行探測): 啟動時建立一次共用 Future,
    // fire-and-forget, 不阻塞載入、不阻塞啟動 (系統代理讀取 2 秒超時,
    // 本機端口探測與它並行跑, 見 _detectProxy). 登錄/查詢入口與
    // ProxyHttpClient.send 會 await 它 (見 ensureProxyDetected),
    // 保證第一個請求發出前偵測已完成, 殺死登錄頁競態.
    _startProxyDetection(prefs);
    notifyListeners();
  }

  Future<void> _save(SharedPreferences prefs) async {
    _prefs = prefs;
    await prefs.setString(_kLocale, locale);
    await prefs.setBool(_kLocaleManual, localeManual);
    await prefs.setString(_kRegion, region);
    await prefs.setBool(_kSaveRecent, saveRecent);
    await prefs.setStringList(_kRecent, recentSearches);
    if (apiKey == null) {
      await prefs.remove(_kApiKey);
    } else {
      await prefs.setString(_kApiKey, apiKey!);
    }
    if (backendBaseUrl == null) {
      await prefs.remove(_kBackendUrl);
    } else {
      await prefs.setString(_kBackendUrl, backendBaseUrl!);
    }
    if (backendToken == null) {
      await prefs.remove(_kBackendToken);
    } else {
      await prefs.setString(_kBackendToken, backendToken!);
    }
    if (refreshToken == null) {
      await prefs.remove(_kBackendRefreshToken);
    } else {
      await prefs.setString(_kBackendRefreshToken, refreshToken!);
    }
    if (currentEmail == null) {
      await prefs.remove(_kBackendEmail);
    } else {
      await prefs.setString(_kBackendEmail, currentEmail!);
    }
  }

  Future<void> setBackendBaseUrl(String? url, SharedPreferences prefs) async {
    backendBaseUrl =
        (url == null || url.trim().isEmpty) ? null : url.trim();
    await _save(prefs);
    notifyListeners();
  }

  /// 本機代理設定 (v1.4.2): 共用實例, 讀寫都走這裡.
  /// 原地更新 + 持久化, ProxyHttpClient 每次請求即時讀共用實例,
  /// 改完後續請求立即生效, 不用重啟 App.
  ProxyConfig get proxyConfig => ProxyConfig.shared;

  /// 代理偵測進行中的 Future (v1.4.4): load() 時建立一次, 之後
  /// 所有入口共用同一 Future; 已完成後再 await 立即返回.
  /// 偵測永不拋錯 (內部已處理全部異常與超時).
  Future<void>? _proxyDetectionFuture;

  /// 等待代理偵測完成 (登錄/查詢入口呼叫): 偵測進行中時等它,
  /// 已完成/未開始時立即返回. 絕不拋錯.
  Future<void> ensureProxyDetected() async {
    final f = _proxyDetectionFuture;
    if (f == null) return;
    try {
      await f;
    } catch (_) {
      // 偵測永不拋錯, 此處只防萬一.
    }
  }

  /// 代理偵測流程 (v1.4.4, v1.4.5 啟動並行探測):
  /// 先啟動本機端口背景探測 (與系統代理讀取並行跑, 見
  /// probeEvenWithSystemProxy), 再讀系統代理 (ProxySelector, 2 秒
  /// 超時). _detectProxy 本身只等系統代理讀取 (~2 秒) 就完成,
  /// 不等探測: 探測 Future 掛在 ProxyConfig.probeFuture 上,
  /// send() 只在無系統代理、或系統代理失敗需要備援時才等它
  /// (見 _awaitProbeIfNeeded / _ensureProbedPort).
  /// 系統代理可能讀得到、連不上 (如 127.84.9.12:41825 EPERM),
  /// 備援鏈需要已探測端口先快取好, 所以有系統代理也照常探測.
  /// 全程 best-effort, 絕不拋錯; 完成後 notifyListeners,
  /// 讓登錄頁/設定頁的診斷行更新.
  Future<void> _detectProxy(SharedPreferences prefs) async {
    try {
      final base = effectiveBackendBaseUrl;
      if (base != null && base.isNotEmpty) {
        final health = Uri.parse(base).replace(path: '/health');
        ProxyConfig.shared.probeFuture = ProxyProbe.detectAndApply(
          ProxyConfig.shared,
          health,
          prefs,
          probeEvenWithSystemProxy: true,
        );
        unawaited(ProxyConfig.shared.probeFuture!
            .then((_) {}, onError: (_) {}));
      }
      await SystemProxy.refreshInto(ProxyConfig.shared);
    } catch (_) {
      // best-effort: 偵測失敗就用目前已知的設定繼續.
    } finally {
      notifyListeners();
    }
  }

  /// 啟動時建立共用偵測 Future (fire-and-forget, 不阻塞載入).
  void _startProxyDetection(SharedPreferences prefs) {
    _proxyDetectionFuture = _detectProxy(prefs);
    ProxyConfig.shared.detectionFuture = _proxyDetectionFuture;
    unawaited(_proxyDetectionFuture!.then((_) {}, onError: (_) {}));
  }

  /// 代理重探測 (v1.4.4): 設定頁「重新探測」用. 重新建立偵測
  /// Future 並等它完成 (已完成時立即返回); 全程 best-effort,
  /// 絕不拋錯.
  Future<void> redetectProxy(SharedPreferences prefs) async {
    _startProxyDetection(prefs);
    await ensureProxyDetected();
  }

  /// 代理診斷行 (v1.4.4, v1.4.5 備援端口一併顯示): 登錄頁頁尾與設定頁
  /// 代理區共用, 顯示偵測到的代理 (來源: 系統 / 已探測 / 無)、模式
  /// 與啟用狀態, 下次出問題一張截圖就能診斷. 偵測完成後經
  /// notifyListeners 更新. 系統代理之外還探測到本機端口時一併顯示
  /// (備援已就緒), 下次代理失敗的截圖能看到整條備援鏈.
  String proxyStatusText() {
    final c = ProxyConfig.shared;
    if (!c.enabled) return t('proxyDiagOff');
    if (c.mode == ProxyMode.manual) {
      return t('proxyDiagManual',
          params: {'host': c.host, 'port': '${c.port}'});
    }
    if (c.systemHost != null && c.systemPort != null) {
      if (c.probedPort != null) {
        return t('proxyDiagAutoSystemProbed', params: {
          'host': c.systemHost!,
          'port': '${c.systemPort!}',
          'probedHost': '127.0.0.1',
          'probedPort': '${c.probedPort!}',
        });
      }
      return t('proxyDiagAutoSystem',
          params: {'host': c.systemHost!, 'port': '${c.systemPort!}'});
    }
    if (c.probedPort != null) {
      return t('proxyDiagAutoProbed', params: {
        'host': '127.0.0.1',
        'port': '${c.probedPort!}',
      });
    }
    return t('proxyDiagAutoNone');
  }

  /// 最近一次請求實際走的路徑 (v1.4.4, v1.4.5 備援鏈全列出, 診斷用):
  /// 未發過請求時回 ''; 單一路徑時: 直連 / 經代理 / 代理失敗後直連
  /// 重試三種; 備援鏈走過多跳時列出整條鏈 (如 經代理 127.84.9.12:41825
  /// → 經代理 127.0.0.1:41825 → 直連), 不再只顯示最後一跳.
  /// 代理失敗時回傳的文案會附在登錄錯誤與網路診斷後面,
  /// 不讓直連的 DNS 錯誤掩蓋真正的代理失敗.
  String proxyRouteText() {
    final c = ProxyConfig.shared;
    if (!c.lastRouteKnown) return '';
    final chain = c.lastAttemptChain;
    if (chain.length > 1) {
      return chain.map(_routeHopText).join(' → ');
    }
    final host = c.lastRouteHost;
    final port = c.lastRoutePort;
    if (host == null || port == null) return t('proxyRouteDirect');
    if (c.lastProxyFailed) {
      return t('proxyRouteProxyFailed',
          params: {'host': host, 'port': '$port'});
    }
    return t('proxyRouteProxy', params: {'host': host, 'port': '$port'});
  }

  /// 嘗試鏈中的一跳轉診斷文字 (v1.4.5): 'PROXY host:port' ->
  /// 經代理 host:port; 'DIRECT' -> 直連; 未知格式原樣顯示.
  String _routeHopText(String entry) {
    if (entry == 'DIRECT') return t('proxyRouteDirect');
    if (entry.startsWith('PROXY ')) {
      final target = entry.substring('PROXY '.length);
      final colon = target.lastIndexOf(':');
      if (colon > 0) {
        return t('proxyRouteProxy', params: {
          'host': target.substring(0, colon),
          'port': target.substring(colon + 1),
        });
      }
    }
    return entry;
  }

  /// 最近一次請求是否代理失敗後直連重試過 (v1.4.4, 登錄頁錯誤提示用).
  bool get lastProxyFailed => ProxyConfig.shared.lastProxyFailed;

  Future<void> setProxyEnabled(bool value, SharedPreferences prefs) async {
    ProxyConfig.shared.enabled = value;
    await ProxyConfig.shared.save(prefs);
    notifyListeners();
  }

  /// 代理模式切換 (v1.4.3, v1.4.4): auto 先用系統代理, 讀不到時
  /// 探測本機端口作備援 (見 proxy_probe.dart); manual 手動主機端口.
  Future<void> setProxyMode(ProxyMode mode, SharedPreferences prefs) async {
    ProxyConfig.shared.mode = mode;
    await ProxyConfig.shared.save(prefs);
    notifyListeners();
  }

  Future<void> setProxyHost(String host, SharedPreferences prefs) async {
    final h = host.trim();
    ProxyConfig.shared.host =
        h.isEmpty ? ProxyConfig.defaultHost : h;
    await ProxyConfig.shared.save(prefs);
  }

  Future<void> setProxyPort(int port, SharedPreferences prefs) async {
    if (port < 1 || port > 65535) return;
    ProxyConfig.shared.port = port;
    await ProxyConfig.shared.save(prefs);
  }

  /// 后端用户注册: POST /api/v1/auth/register (带设备头).
  /// 成功只返回验证信息, 不直接登录 (必须先验证邮箱).
  /// 失败抛 AuthException (调用方按码显示真实文案).
  Future<RegisterResult> register(
      String email, String password, SharedPreferences prefs) async {
    if (!useBackend) throw const AuthException('NO_BACKEND', 'Backend URL not set');
    // v1.4.4: 先等代理偵測完成再發請求 (殺死登錄頁競態).
    await ensureProxyDetected();
    await ensureDeviceHeaders(prefs);
    final api = authApi;
    try {
      return await api.register(email, password);
    } finally {
      api.dispose();
    }
  }

  /// 后端用户登录: POST /api/v1/auth/login (带设备头).
  /// 成功只保存返回的 access/refresh Token 与邮箱, 密码不保存、不留痕.
  /// 未验证邮箱抛 403 EMAIL_NOT_VERIFIED (调用方引导去验证).
  Future<LoginResult> loginWithEmail(
      String email, String password, SharedPreferences prefs) async {
    if (!useBackend) throw const AuthException('NO_BACKEND', 'Backend URL not set');
    // v1.4.4: 先等代理偵測完成再發請求 (殺死登錄頁競態:
    // 使用者一點登錄就發請求時, 系統代理可能還沒讀到).
    await ensureProxyDetected();
    await ensureDeviceHeaders(prefs);
    final api = authApi;
    try {
      final result = await api.login(email, password);
      backendToken = result.accessToken;
      refreshToken = result.refreshToken;
      currentEmail = result.email ?? email.trim();
      await _save(prefs);
      notifyListeners();
      return result;
    } finally {
      api.dispose();
    }
  }

  /// 旧版 backendLogin 兼容壳: 返回 null 表示成功, 否则返回错误说明.
  /// 新页面优先用 loginWithEmail (抛 AuthException, 可按码处理).
  Future<String?> backendLogin(
      String email, String password, SharedPreferences prefs) async {
    try {
      await loginWithEmail(email, password, prefs);
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString().replaceAll('\n', ' ').trim();
    }
  }

  /// 后端用户退出: 先调 POST /api/v1/auth/logout 撤销服务端会话
  /// (尽力调用, 失败也不阻塞), 再清本地 Token 与邮箱.
  Future<void> backendLogout(SharedPreferences prefs) async {
    final api = authApi;
    try {
      await api.logout(refreshToken);
    } finally {
      api.dispose();
    }
    backendToken = null;
    refreshToken = null;
    currentEmail = null;
    await _save(prefs);
    notifyListeners();
  }

  /// 我的设备会话列表 (GET /api/v1/users/me/sessions).
  Future<List<UserSession>> fetchSessions() async {
    if (!useBackend || !backendLoggedIn) return [];
    final api = authApi;
    try {
      return await api.fetchSessions(backendToken!);
    } finally {
      api.dispose();
    }
  }

  /// 撤销一个自己的会话. 返回 true 表示被撤销的是当前会话,
  /// 调用方据此清本地登录态 (退出登录).
  Future<bool> revokeSession(
      String sessionId, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) return false;
    final api = authApi;
    try {
      final revokedCurrent =
          await api.revokeSession(backendToken!, sessionId);
      if (revokedCurrent) {
        backendToken = null;
        refreshToken = null;
        currentEmail = null;
        await _save(prefs);
        notifyListeners();
      }
      return revokedCurrent;
    } finally {
      api.dispose();
    }
  }

  /// 修改绑定邮箱第 1 步: 向当前邮箱发验证码 (purpose=change_email).
  Future<void> requestEmailChange(String newEmail) async {
    if (!useBackend || !backendLoggedIn) {
      throw const AuthException('NO_BACKEND', 'Backend login required');
    }
    final api = authApi;
    try {
      await api.requestEmailChange(backendToken!, newEmail);
    } finally {
      api.dispose();
    }
  }

  /// 修改绑定邮箱第 2 步: 验证当前邮箱验证码 (10 分钟内有效).
  Future<void> verifyCurrentEmail(String code) async {
    if (!useBackend || !backendLoggedIn) {
      throw const AuthException('NO_BACKEND', 'Backend login required');
    }
    final api = authApi;
    try {
      await api.verifyCurrentEmail(backendToken!, code);
    } finally {
      api.dispose();
    }
  }

  /// 修改绑定邮箱第 3 步 (前半): 向新邮箱发验证码.
  /// 返回 resendAfterSeconds (60 秒内重发受限).
  Future<int> sendNewEmailCode(String newEmail) async {
    if (!useBackend || !backendLoggedIn) {
      throw const AuthException('NO_BACKEND', 'Backend login required');
    }
    final api = authApi;
    try {
      return await api.sendNewEmailCode(backendToken!, newEmail);
    } finally {
      api.dispose();
    }
  }

  /// 修改绑定邮箱第 3 步 (后半): 验新邮箱码 + 改邮箱.
  /// 成功后更新本地绑定邮箱; user id、会员、订单、查询记录不受影响.
  Future<void> confirmEmailChange(
      String newEmail, String code, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      throw const AuthException('NO_BACKEND', 'Backend login required');
    }
    final api = authApi;
    try {
      await api.confirmEmailChange(backendToken!, newEmail, code);
      currentEmail = newEmail.trim();
      await _save(prefs);
      notifyListeners();
    } finally {
      api.dispose();
    }
  }

  /// 系统公告 (GET /api/v1/notices?audience=tracker, 公开).
  /// 拉不到时返回空列表 (不阻塞个人中心), 不编造公告.
  Future<List<SystemNotice>> fetchNotices() async {
    if (!useBackend) return [];
    final api = authApi;
    try {
      return await api.fetchNotices(audience: 'tracker');
    } catch (_) {
      return [];
    } finally {
      api.dispose();
    }
  }

  Future<void> setLocale(String code, SharedPreferences prefs) async {
    locale = code;
    localeManual = true;
    await _save(prefs);
    notifyListeners();
  }

  Future<void> autoLocale(String systemCode, SharedPreferences prefs) async {
    if (localeManual) return;
    locale = systemCode;
    await _save(prefs);
    notifyListeners();
  }

  Future<void> setRegion(String r, SharedPreferences prefs) async {
    region = r;
    await _save(prefs);
    notifyListeners();
  }

  /// 仅开发者测试模式使用 (编译开关 VALORANT_DIRECT_MODE 打开时).
  /// 正式版 UI 不调用本方法, 也不提供填写本机 Key 的入口.
  /// 保留本方法是为了不丢失旧版已保存的值、以及测试覆盖直连路径.
  Future<void> setApiKey(String? key, SharedPreferences prefs) async {
    apiKey = (key == null || key.trim().isEmpty) ? null : key.trim();
    await _save(prefs);
    notifyListeners();
  }

  Future<void> setSaveRecent(bool v, SharedPreferences prefs) async {
    saveRecent = v;
    if (!v) recentSearches = [];
    await _save(prefs);
    notifyListeners();
  }

  Future<void> clearRecent(SharedPreferences prefs) async {
    recentSearches = [];
    await _save(prefs);
    notifyListeners();
  }

  Future<void> clearCache(SharedPreferences prefs) async {
    // 只清查询缓存 (结果), 保留语言/地区/Key 设置.
    profile = null;
    matches = [];
    stats = const PlayerStats();
    lastError = null;
    lastQueryRiotId = null;
    lastNetDiag = null;
    // 好友轻量档案缓存一并清除 (下次刷新重新拉取).
    _lightProfileCache.clear();
    _lightProfileCachedAt.clear();
    notifyListeners();
  }

  void _addRecent(String riotId, SharedPreferences prefs) {
    if (!saveRecent) return;
    recentSearches.remove(riotId);
    recentSearches.insert(0, riotId);
    if (recentSearches.length > 10) {
      recentSearches = recentSearches.sublist(0, 10);
    }
    prefs.setStringList(_kRecent, recentSearches);
  }

  /// 好友: 添加 (格式不对返回 false, 不抛错).
  Future<bool> addFriend(String raw, SharedPreferences prefs) async {
    final riotId = FriendsStore.normalize(raw);
    if (riotId == null) return false;
    friends = FriendsStore.add(friends, riotId);
    await FriendsStore.save(prefs, friends);
    notifyListeners();
    return true;
  }

  Future<void> removeFriend(
      String riotId, SharedPreferences prefs) async {
    friends = FriendsStore.remove(friends, riotId);
    await FriendsStore.save(prefs, friends);
    notifyListeners();
  }

  /// 轻量档案缓存 (v1.4.5): 好友刷新缓存 + 错峰.
  /// 10 个好友 × 每次 3 次附属调用 ≈ 30 次请求, 已触免费 Key
  /// 30 req/min 上限. 缓存为进程内内存缓存, TTL 10 分钟:
  /// 窗口内重复刷新直接复用, 不再发请求; 只缓存成功结果,
  /// 失败不缓存 (下次刷新可重试). key 为小写 Riot ID.
  static const Duration lightProfileCacheTtl = Duration(minutes: 10);

  /// 好友逐个刷新时间隔 (v1.4.5): 只有真实发了网络请求才停顿,
  /// 缓存命中不等待; 避免 10 人并行突发冲爆限流.
  static const Duration friendsRefreshGap = Duration(milliseconds: 400);

  final Map<String, LightProfileResult> _lightProfileCache = {};
  final Map<String, DateTime> _lightProfileCachedAt = {};
  final Map<String, Future<LightProfileResult?>> _lightProfileInFlight = {};

  /// 好友逐个刷新进行中 (行逐个填入, 刷新按钮期间禁用).
  bool friendsRefreshing = false;

  String _lightCacheKey(String riotId) => riotId.trim().toLowerCase();

  /// 取未过期的缓存轻量档案; 无缓存 / 已过期 / 失败未缓存时返回 null.
  LightProfileResult? cachedLightProfile(String riotId) {
    final key = _lightCacheKey(riotId);
    final at = _lightProfileCachedAt[key];
    if (at == null) return null;
    if (DateTime.now().difference(at) >= lightProfileCacheTtl) return null;
    return _lightProfileCache[key];
  }

  /// 某好友的轻量档案是否正在请求中 (行显示加载态用).
  bool isLightProfileLoading(String riotId) =>
      _lightProfileInFlight.containsKey(_lightCacheKey(riotId));

  /// 轻量档案 (v1.4.4): account + MMR v2 + matches, 走附属 /query
  /// 调用, 不扣完整查询次数, 也不改当前档案 (好友行刷新用).
  /// v1.4.5: 先读 10 分钟内存缓存, 命中直接返回不发请求; 未命中时
  /// 同一 Riot ID 的并发调用共用同一个在途 Future, 不重复发请求.
  /// 失败 (含后端守卫 403: 该玩家未出现在请求者的已完成查询里)
  /// 返回 null, 调用方按需回退完整查询.
  Future<LightProfileResult?> fetchLightProfile(String riotId) async {
    final cached = cachedLightProfile(riotId);
    if (cached != null) return cached;
    final key = _lightCacheKey(riotId);
    final inFlight = _lightProfileInFlight[key];
    if (inFlight != null) return inFlight;
    final parts = riotId.split('#');
    if (parts.length != 2 ||
        parts[0].trim().isEmpty ||
        parts[1].trim().isEmpty) {
      return null;
    }
    if (!useBackend || !backendLoggedIn) return null;
    final future = _fetchLightProfileNetwork(
        parts[0].trim(), parts[1].trim());
    _lightProfileInFlight[key] = future;
    try {
      final result = await future;
      if (result != null) {
        _lightProfileCache[key] = result;
        _lightProfileCachedAt[key] = DateTime.now();
      }
      return result;
    } finally {
      _lightProfileInFlight.remove(key);
    }
  }

  Future<LightProfileResult?> _fetchLightProfileNetwork(
      String name, String tag) async {
    final client = api;
    try {
      final result = await client.getLightProfile(name, tag, region);
      lastNetDiag = client.lastDiag;
      return result;
    } catch (_) {
      lastNetDiag = client.lastDiag;
      return null;
    } finally {
      client.dispose();
    }
  }

  /// 好友逐个刷新 (v1.4.5): 顺序一个一个拉, 不并行突发;
  /// 每拉完一人立即 notifyListeners, 行逐个填入;
  /// 只有真实发了网络请求才停顿 friendsRefreshGap,
  /// 缓存命中的好友不等待也不发请求. 刷新进行中再次调用直接返回.
  Future<void> refreshFriendsSequentially(List<String> riotIds,
      {Duration gap = friendsRefreshGap}) async {
    if (friendsRefreshing) return;
    if (riotIds.isEmpty) return;
    friendsRefreshing = true;
    notifyListeners();
    try {
      for (final riotId in riotIds) {
        final hadFreshCache = cachedLightProfile(riotId) != null;
        await fetchLightProfile(riotId);
        notifyListeners();
        if (!hadFreshCache) {
          await Future.delayed(gap);
        }
      }
    } finally {
      friendsRefreshing = false;
      notifyListeners();
    }
  }

  /// 仅测试用: 把某好友的缓存记为已过期, 供 TTL 失效测试使用.
  @visibleForTesting
  void expireLightProfileCacheForTest(String riotId) {
    final key = _lightCacheKey(riotId);
    if (_lightProfileCachedAt.containsKey(key)) {
      _lightProfileCachedAt[key] = DateTime.now()
          .subtract(lightProfileCacheTtl + const Duration(minutes: 1));
    }
  }

  void _applyQuota(MembershipQuota? quota) {
    if (quota == null) return;
    quotaRemaining = quota.remaining;
    quotaTotal = quota.total;
    quotaPlan = quota.plan;
  }

  PlayerPageData _toPageData(LightProfileResult r, String riotId,
      SharedPreferences prefs) {
    _addRecent(riotId, prefs);
    return PlayerPageData(
      profile: r.profile,
      matches: r.matches,
      stats: _aggregate(r.matches),
      dataUpdatedAt: r.updatedAt,
    );
  }

  /// 取一页玩家档案 (v1.4.5): 返回该页自持的 PlayerPageData,
  /// 不写共享 profile/matches/stats (多页返回时各页数据互不覆盖).
  /// 路径: puuid 优先 (by-puuid 附属调用, 不扣次) -> name+tag 轻量
  /// (不扣次) -> 守卫 403 时回退完整查询 (扣 1 次).
  /// by-puuid 403/404 与 name+tag 403 都继续回退, 其它错误直接抛出,
  /// 由 PlayerPage 显示专属错误页.
  Future<PlayerPageData> fetchPlayerPage(PlayerIdentity identity,
      String regionCode, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      throw const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
    }
    // v1.4.4: 先等代理偵測完成再發請求 (同登錄頁競態).
    await ensureProxyDetected();
    final client = api;
    try {
      if (identity.hasPuuid) {
        try {
          final r = await client.getLightProfileByPuuid(
              identity.puuid!, regionCode);
          lastNetDiag = client.lastDiag;
          return _toPageData(r, identity.riotId, prefs);
        } on HenrikException catch (e) {
          if (e.statusCode != 403 && e.statusCode != 404) rethrow;
          // 守卫拒绝 / 后端暂无该端点 -> 回退 name+tag 路径.
        }
      }
      try {
        final r = await client.getLightProfile(
            identity.name, identity.tag, regionCode);
        lastNetDiag = client.lastDiag;
        return _toPageData(r, identity.riotId, prefs);
      } on HenrikException catch (e) {
        if (e.statusCode != 403) rethrow;
        // 守卫拒绝 -> 回退完整查询 (扣 1 次).
        final result = await client.lookupComplete(
            identity.name, identity.tag, regionCode);
        _applyQuota(result.quota);
        lastNetDiag = client.lastDiag;
        return PlayerPageData(
          profile: result.profile,
          matches: result.matches,
          stats: _aggregate(result.matches),
          dataUpdatedAt: result.updatedAt,
        );
      }
    } finally {
      lastNetDiag = client.lastDiag;
      client.dispose();
    }
  }

  /// 刷新一页玩家档案 (v1.4.5): 读已完成的查询结果, 不扣次数;
  /// 后端没有该玩家的已完成结果 (404) 时回退为一次新查询.
  /// 同 fetchPlayerPage, 返回该页自持的数据, 不写共享档案.
  Future<PlayerPageData> refreshPlayerPage(PlayerIdentity identity,
      String regionCode, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      return fetchPlayerPage(identity, regionCode, prefs);
    }
    // v1.4.4: 先等代理偵測完成再發請求 (同登錄頁競態).
    await ensureProxyDetected();
    final client = api;
    var fellBack = false;
    try {
      final result = await client.lookupComplete(
          identity.name, identity.tag, regionCode,
          refresh: true);
      _applyQuota(result.quota);
      lastNetDiag = client.lastDiag;
      return PlayerPageData(
        profile: result.profile,
        matches: result.matches,
        stats: _aggregate(result.matches),
        dataUpdatedAt: result.updatedAt,
      );
    } on HenrikException catch (e) {
      // 404 (后端无已完成结果) 时回退为一次新查询; 其余错误直接抛出.
      if (e.kind == HenrikErrorKind.notFound) {
        fellBack = true;
        return fetchPlayerPage(identity, regionCode, prefs);
      }
      rethrow;
    } finally {
      if (!fellBack) {
        lastNetDiag = client.lastDiag;
        client.dispose();
      }
    }
  }

  /// 查询玩家 (一次新的主动查询).
  /// v1.2: 走一次完整查询 POST /api/v1/query/complete, 成功扣
  /// 1 次 (免费每天 5 次完整查询, 北京时间 00:00 重置); 失败不扣次.
  /// 未配置后端地址、或未登录后端账号时直接拒绝, 不发任何请求,
  /// 不回落直连. 任一步失败即按错误种类显示专属界面.
  Future<bool> searchPlayer(
      String riotId, String regionCode, SharedPreferences prefs) async {
    final parts = riotId.split('#');
    if (parts.length != 2 || parts[0].trim().isEmpty || parts[1].trim().isEmpty) {
      lastError = HenrikException(HenrikErrorKind.server, t('invalidRiotId'));
      notifyListeners();
      return false;
    }
    // 后端-only 门禁: 未配置/未登录时不发任何请求.
    if (!useBackend) {
      lastError = const HenrikException(
          HenrikErrorKind.noKey, 'Backend required (backend-only build)');
      notifyListeners();
      return false;
    }
    if (!backendLoggedIn) {
      lastError = const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
      notifyListeners();
      return false;
    }
    final name = parts[0].trim();
    final tag = parts[1].trim();
    isLoading = true;
    lastError = null;
    lastQueryRiotId = riotId;
    notifyListeners();
    // v1.4.4: 先等代理偵測完成再發請求 (同登錄頁競態).
    await ensureProxyDetected();
    final client = api;
    try {
      final result =
          await client.lookupComplete(name, tag, regionCode);
      profile = result.profile;
      matches = result.matches;
      stats = _aggregate(result.matches);
      dataUpdatedAt = result.updatedAt;
      if (result.quota != null) {
        quotaRemaining = result.quota!.remaining;
        quotaTotal = result.quota!.total;
        quotaPlan = result.quota!.plan;
      }
      _addRecent(riotId, prefs);
      return true;
    } on HenrikException catch (e) {
      lastError = e;
      return false;
    } finally {
      isLoading = false;
      lastNetDiag = client.lastDiag;
      client.dispose();
      notifyListeners();
    }
  }

  /// 刷新已完成的查询页面 (玩家页右上角刷新按钮).
  /// 读已完成的查询结果, 不扣次数 (refresh=true, 后端不调 Henrik);
  /// 若后端没有该玩家的已完成结果, 回退为一次新查询.
  /// 未配置后端/未登录时直接拒绝 (与 searchPlayer 同样的门禁).
  Future<bool> refreshPlayer(
      String riotId, String regionCode, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      return searchPlayer(riotId, regionCode, prefs);
    }
    final parts = riotId.split('#');
    if (parts.length != 2 || parts[0].trim().isEmpty || parts[1].trim().isEmpty) {
      return searchPlayer(riotId, regionCode, prefs);
    }
    final name = parts[0].trim();
    final tag = parts[1].trim();
    isLoading = true;
    lastError = null;
    notifyListeners();
    // v1.4.4: 先等代理偵測完成再發請求 (同登錄頁競態).
    await ensureProxyDetected();
    final client = api;
    var fellBack = false;
    try {
      final result = await client.lookupComplete(name, tag, regionCode,
          refresh: true);
      profile = result.profile;
      matches = result.matches;
      stats = _aggregate(result.matches);
      dataUpdatedAt = result.updatedAt;
      if (result.quota != null) {
        quotaRemaining = result.quota!.remaining;
        quotaTotal = result.quota!.total;
        quotaPlan = result.quota!.plan;
      }
      return true;
    } on HenrikException catch (e) {
      // 404 (后端无已完成结果) 时回退为一次新查询; 其余错误直接显示.
      if (e.kind == HenrikErrorKind.notFound) {
        fellBack = true;
        client.dispose();
        return searchPlayer(riotId, regionCode, prefs);
      }
      lastError = e;
      return false;
    } finally {
      if (!fellBack) {
        isLoading = false;
        lastNetDiag = client.lastDiag;
        client.dispose();
        notifyListeners();
      }
    }
  }

  PlayerStats _aggregate(List<MatchSummary> list) {
    if (list.isEmpty) return const PlayerStats();
    var wins = 0;
    var draws = 0;
    var kills = 0;
    var deaths = 0;
    var acsSum = 0;
    var acsCount = 0;
    final kdTrend = <double>[];
    final acsTrend = <double>[];
    final form = <bool>[];
    final mapWins = <String, int>{};
    final mapTotal = <String, int>{};
    final agentCount = <String, int>{};
    final agentWins = <String, int>{};
    // v1.4.6: 总爆头率按真实命中数加权 (Σhead / Σ(head+body+leg)),
    // 不再对每场百分比取算术平均; 没有完整命中数据的场次不计入,
    // 全部缺失时为 null (暂无数据).
    var headTotal = 0;
    var bodyTotal = 0;
    var legTotal = 0;
    var hsMatchCount = 0;
    for (final m in list) {
      if (m.won == true) wins++;
      // v1.4.6: 平局 (won == null) 既不算胜也不算负, 单独记 draws.
      if (m.won == null) draws++;
      if (m.won != null) form.add(m.won!);
      kills += m.kills ?? 0;
      deaths += m.deaths ?? 0;
      if (m.acs != null) {
        acsSum += m.acs!;
        acsCount++;
        acsTrend.add(m.acs!.toDouble());
      }
      if (m.kdRatio != null) kdTrend.add(m.kdRatio!);
      if (m.mapName != null) {
        mapTotal[m.mapName!] = (mapTotal[m.mapName!] ?? 0) + 1;
        if (m.won == true) {
          mapWins[m.mapName!] = (mapWins[m.mapName!] ?? 0) + 1;
        }
      }
      if (m.agentName != null) {
        agentCount[m.agentName!] = (agentCount[m.agentName!] ?? 0) + 1;
        if (m.won == true) {
          agentWins[m.agentName!] = (agentWins[m.agentName!] ?? 0) + 1;
        }
      }
      if (m.headShots != null &&
          m.bodyShots != null &&
          m.legShots != null) {
        headTotal += m.headShots!;
        bodyTotal += m.bodyShots!;
        legTotal += m.legShots!;
        hsMatchCount++;
      }
    }
    final mapWinRate = <String, double>{};
    mapTotal.forEach((map, total) {
      mapWinRate[map] = (mapWins[map] ?? 0) / total;
    });
    final agentUsage = <String, double>{};
    agentCount.forEach((agent, count) {
      agentUsage[agent] = count / list.length;
    });
    // 胜率 = 胜 / 有胜负的场次 (平局不计入分母); 无胜负场次时为 null.
    final decided = list.length - draws;
    final totalHits = headTotal + bodyTotal + legTotal;
    return PlayerStats(
      kdTrend: kdTrend.reversed.toList(),
      acsTrend: acsTrend.reversed.toList(),
      recentForm: form.take(10).toList(),
      mapWinRate: mapWinRate,
      mapMatches: mapTotal,
      agentUsage: agentUsage,
      agentMatches: agentCount,
      agentWins: agentWins,
      winRate: decided > 0 ? wins / decided : null,
      totalMatches: list.length,
      wins: wins,
      losses: list.length - wins - draws,
      draws: draws,
      avgKd: deaths > 0 ? kills / deaths : null,
      avgAcs: acsCount > 0 ? acsSum / acsCount : null,
      headshotPct: hsMatchCount > 0 && totalHits > 0
          ? headTotal / totalHits * 100
          : null,
      avgKills: list.isEmpty ? null : kills / list.length,
    );
  }

  /// 对局详情 (5v5).
  Future<MatchDetail> fetchMatchDetail(String matchId) async {
    if (profile == null) {
      throw const HenrikException(HenrikErrorKind.noKey, 'No profile loaded');
    }
    final client = api;
    try {
      final detail = await client.getMatchDetail(matchId,
          currentName: profile!.name, currentTag: profile!.tag);
      lastNetDiag = client.lastDiag;
      notifyListeners();
      return detail;
    } catch (e) {
      lastNetDiag = client.lastDiag;
      notifyListeners();
      rethrow;
    } finally {
      client.dispose();
    }
  }

  /// 最近活跃 = 最近一场比赛时间; 实时状态恒为「未知」.
  DateTime? get lastMatchTime =>
      matches.isEmpty ? null : matches.first.startedAt;
}

/// 最近查询记录 (JSON 序列化用).
String recentToJson(List<String> items) => jsonEncode(items);
