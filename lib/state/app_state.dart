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
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../services/proxy_client.dart';
import '../services/system_proxy.dart';
import '../services/update_checker.dart';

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

  // 当前查询结果 (全部来自真实 API; 未查询时为 null -> 空状态/骨架屏).
  PlayerProfile? profile;
  List<MatchSummary> matches = [];
  PlayerStats stats = const PlayerStats();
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
  String netDiagText() {
    final d = lastNetDiag;
    if (d == null) return t('netDiagNone');
    if (d.kind == null) {
      return t('netDiagOk', params: {'ms': '${d.durationMs}'});
    }
    return t('netDiagLine', params: {
      'detail': t(d.kind!.titleKey),
      'ms': '${d.durationMs}',
      'tries': '${d.attempts}',
    });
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
    // 本機代理設定 (v1.4.2): 讀入共用實例 (原地更新, 引用不變),
    // 之後每次請求都即時讀它, 改完立即生效, 不用重啟 App.
    ProxyConfig.shared.loadFrom(ProxyConfig.fromPrefs(prefs));
    // 系統代理偵測 (v1.4.3): best-effort, 不 await、不阻塞載入、
    // 不拋錯 (refreshInto 內部已處理全部異常, 含 2 秒超時);
    // 讀到後後續請求即時生效.
    unawaited(
      SystemProxy.refreshInto(ProxyConfig.shared).then(
        (_) {},
        onError: (_) {},
      ),
    );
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

  Future<void> setProxyEnabled(bool value, SharedPreferences prefs) async {
    ProxyConfig.shared.enabled = value;
    await ProxyConfig.shared.save(prefs);
    notifyListeners();
  }

  /// 代理模式切換 (v1.4.3): auto 跟隨系統代理 / manual 手動主機端口.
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
    final client = api;
    try {
      final result =
          await client.lookupComplete(name, tag, regionCode);
      profile = result.profile;
      matches = result.matches;
      stats = _aggregate(result.matches);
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
    final client = api;
    var fellBack = false;
    try {
      final result = await client.lookupComplete(name, tag, regionCode,
          refresh: true);
      profile = result.profile;
      matches = result.matches;
      stats = _aggregate(result.matches);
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
    double? hsSum;
    var hsCount = 0;
    for (final m in list) {
      if (m.won == true) wins++;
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
      }
      if (m.headshotPct != null) {
        hsSum = (hsSum ?? 0) + m.headshotPct!;
        hsCount++;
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
    return PlayerStats(
      kdTrend: kdTrend.reversed.toList(),
      acsTrend: acsTrend.reversed.toList(),
      recentForm: form.take(10).toList(),
      mapWinRate: mapWinRate,
      mapMatches: mapTotal,
      agentUsage: agentUsage,
      agentMatches: agentCount,
      winRate: list.isEmpty ? null : wins / list.length,
      totalMatches: list.length,
      wins: wins,
      losses: list.length - wins,
      avgKd: deaths > 0 ? kills / deaths : null,
      avgAcs: acsCount > 0 ? acsSum / acsCount : null,
      headshotPct: hsCount > 0 ? hsSum! / hsCount : null,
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
