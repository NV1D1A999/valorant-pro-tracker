import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config.dart';
import '../l10n/localization.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../services/device_info.dart';
import '../services/friends_store.dart';
import '../services/henrik_api.dart';
import '../services/live_match_api.dart';
import '../services/history_filters.dart';
import '../services/models.dart';
import '../services/proxy_client.dart';
import '../services/proxy_probe.dart';
import '../services/season_table.dart';
import '../services/system_proxy.dart';
import '../services/tactics_api.dart';
import '../services/tactics_assets.dart';
import '../services/update_checker.dart';
import '../services/valorant_assets.dart';

/// 从图片字节识别 MIME (v2.0.1 云端头像): 仅 JPEG / PNG; 其他返回 null.
/// 识别依据文件头魔数, 不信扩展名.
String? detectAvatarMime(List<int> bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }
  return null;
}

/// 从 data URL 取出图片字节 (v2.0.1 云端头像): 仅接受
/// data:image/jpeg|png;base64,... 格式不对返回 null (不抛错).
List<int>? bytesFromAvatarDataUrl(String url) {
  final prefix = url.startsWith('data:image/jpeg;base64,')
      ? 'data:image/jpeg;base64,'
      : url.startsWith('data:image/png;base64,')
          ? 'data:image/png;base64,'
          : null;
  if (prefix == null) return null;
  try {
    return base64Decode(url.substring(prefix.length));
  } catch (_) {
    return null;
  }
}

/// 全局应用状态: 语言 / 地区 / 后端地址与登录 Token (仅本机) /
/// 最近查询 (仅本机) / 查询结果.
/// v1.2: 所有查询统一走云端后端, 次数由服务器控制; 本机不再保存
/// Henrik Key 作查询用途 (旧版 v1.1 保存的 Key 在新版里不再被使用).
/// 最近查询仅在用户允许时本地保存.
class AppState extends ChangeNotifier {
  static const String _kLocale = 'locale';
  static const String _kLocaleManual = 'locale_manual';
  static const String _kRegion = 'region';
  static const String _kServer = 'server';
  static const String _kApiKey = 'henrik_api_key';
  static const String _kBackendUrl = 'backend_base_url';
  static const String _kBackendToken = 'backend_user_token';
  static const String _kBackendRefreshToken = 'backend_refresh_token';
  static const String _kBackendEmail = 'backend_user_email';
  static const String _kBackendUserId = 'backend_user_id';
  static const String _kRecent = 'recent_searches';
  static const String _kSaveRecent = 'save_recent';

  /// 历史对局「加载更多」上限 (Phase 3): Henrik v3 未证实支持 offset,
  /// 用加大 size 实现, 后端代理把 size 钳制在 50 以内; 到 50 即为
  /// 上限, 界面诚实标注, 不假装能无限翻页.
  // v1.4.11: Henrik v4 matches 单次最多 10 场, start 偏移分页;
  // 每页 10 场, 累计上限 100 场 (安全值, 之前 50 是错的 —
  // v3 单次也只回 10 场, 所谓 50 上限从来没达到过).
  static const int matchesPageSize = 10;
  static const int matchesMaxSize = 100;

  /// 当前已取回的对局数对应的请求 size (20 起, 加载更多后 50).
  int matchesSize = matchesPageSize;

  /// 是否已取到接口上限 (再点加载更多也不会有新场次).
  bool matchesHasMore = true;

  /// 加载更多进行中 (按钮禁用, 防重复提交).
  bool matchesLoadingMore = false;

  String locale = 'zh-Hans';
  bool localeManual = false;
  String region = 'ap'; // ap / eu / na / kr / latam / br

  /// 2.1.3: 查询服务器 — 目前恒为 'gl' 国际服 (预留字段, 供后端
  /// 路由). 与 region 同样持久化到 SharedPreferences.
  String server = 'gl'; // gl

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

  /// 当前登录账号的用户 id (仅存本机, 登录返回的 user.id; 我的页
  /// UID 只显示前 8 位, 复制时复制完整 id. 未登录时为 null).
  String? currentUserId;

  /// 云端头像 (v2.0.1 / 后端 1.3.1): 服务端存的头像 data URL; 登录 /
  /// 我的页加载时从后端取, 本机再缓存一份文件供离线用. 无头像时为 null,
  /// 界面显示红底首字母.
  String? avatarDataUrl;

  /// 本机缓存的头像文件 (离线显示用; 与 avatarDataUrl 同步).
  File? avatarFile;

  /// 头像正在上传 (我的页显示上传中状态, 防重复提交).
  bool avatarUploading = false;

  /// 最近一次头像操作失败的原因 key (页面据此显示文案; 成功时清空).
  String? avatarError;

  /// v2.0.1: 头像上传上限, 与后端 1.3.1 一致 (300 KB 解码后大小).
  static const int avatarMaxBytes = 307200;

  /// 单元测试注入: 头像本机缓存目录 (生产代码恒为 null, 正式用
  /// getApplicationDocumentsDirectory()).
  final Directory? avatarCacheDirOverride;

  AppState({this.avatarCacheDirOverride});

  /// 设备头缓存 (首次解析后复用; 登录/注册前 await ensureDeviceHeaders).
  Map<String, String>? _deviceHeadersCache;

  /// 供 _refreshAccessToken 立即持久化新 Token 用: load(prefs) 时记下,
  /// 之后 _save 每次都会更新. 401 刷新发生在不带 prefs 参数的方法里
  /// (如 fetchSessions), 不能临时取不到 prefs.
  SharedPreferences? _prefs;

  /// 供页面复用同一份 SharedPreferences (如准星库收藏持久化).
  /// load(prefs) 之前为 null, 调用方需按 null 处理 (仅内存).
  SharedPreferences? get prefs => _prefs;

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
    currentUserId = null;
    membershipQuota = null;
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

  /// 战术地图 API (后端 /api/v1/tactics, 2.0.0 D).
  /// 401 时自动刷新 Token 重试一次 (与 authApi 同一回调).
  TacticsApi get tacticsApi => TacticsApi(
        backendBaseUrl: effectiveBackendBaseUrl ?? '',
        tokenProvider: () => backendToken,
        onRefreshToken: _refreshAccessToken,
        localeProvider: () => locale,
        client: testHttpClient,
      );

  /// 战术地图素材 (valorant-api.com 小地图/callouts/特工技能, 与
  /// ValorantAssets 同源同缓存策略, 战术模块专用实例).
  final TacticsAssets tacticsAssets = TacticsAssets();

  bool get useBackend => effectiveBackendBaseUrl != null;
  bool get backendLoggedIn =>
      backendToken != null && backendToken!.trim().isNotEmpty;
  bool saveRecent = true;
  List<String> recentSearches = [];

  /// 特工/地图图片 (valorant-api.com, 免费无需 Key; 内存 + 本地缓存).
  /// 查询页/历史页/详情页共用同一实例.
  final ValorantAssets valorantAssets = ValorantAssets();

  /// 赛季表 (valorant-api.com /v1/seasons, 免费无需 Key; 内置已核对
  /// 的快照打底, 联网时定期刷新). 历史页赛季筛选共用同一实例.
  final SeasonTable seasonTable = SeasonTable();

  /// 关注列表 (v1.4.8, 后端 1.2.8): 以后端 /me/follows 为准,
  /// App 启动/登录时同步, 增删走接口; 本机 SharedPreferences 只做
  /// 离线缓存 (未登录或同步失败时照常用, 联网后再同步; 同步时把
  /// 本机独有的行尽力推上去, 避免离线添加的关注被同步刷掉).
  /// 无任何在线状态 (无公开 API 可查, 见 friends_page.dart).
  List<String> friends = [];

  /// 后端关注行 (按小写 Riot ID 索引): 含后端 id、赛区、puuid,
  /// 供删除走 DELETE /me/follows/{id} 与轻量档案按关注赛区拉取用.
  final Map<String, Follow> followRows = {};

  /// 收藏的 Riot ID (小写索引, H1 2.0.0): 以后端 follows.is_favorite
  /// 为准 (启动/登录同步), 本机 SharedPreferences 只做离线缓存.
  /// 换机登录后收藏仍在, 不再是本机标记.
  final Set<String> favoriteRiotIds = {};

  // 当前查询结果 (全部来自真实 API; 未查询时为 null -> 空状态/骨架屏).
  PlayerProfile? profile;
  List<MatchSummary> matches = [];
  PlayerStats stats = const PlayerStats();
  /// 当前档案数据的更新时间 (v1.4.6): 后端 completed_lookups.updated_at
  /// (数据实际拉取时间); 档案页与对局页显示, null 时不显示该行.
  DateTime? dataUpdatedAt;
  /// H2 (2.0.0): 当前档案的后端缓存是否超过 6 小时 TTL.
  bool dataCacheStale = false;
  /// H2 (2.0.0): 当前档案的生涯累积摘要 (后端自首次查询起累积).
  LifetimeSummary? lifetimeSummary;
  bool isLoading = false;
  /// Phase 5: 完整查询进行中标志 — searchPlayer / refreshPlayer 的
  /// 重入守卫共用 (isLoading 是界面状态, 不能当守卫用: refreshPlayer
  /// 回退时会调 searchPlayer, 共用 isLoading 会把回退挡掉).
  bool _lookupInFlight = false;
  HenrikException? lastError;
  String? lastQueryRiotId;

  /// 后端返回的会员次数 (v1.2 只有后端模式).
  /// 后端返回的完整会员信息 (GET /api/v1/users/me/membership):
  /// plan / 到期日 / 剩余天数 / 暂停状态. 我的页会员中心行与 VIP 页
  /// 共用这一份, 客户端只显示服务端返回的值, 不自己算过期.
  /// fetchQuota() 与每次完整查询的 _applyQuota() 都会更新它.
  MembershipQuota? membershipQuota;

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
        membershipQuota = q;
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

  /// 供 LiveMatchApi 等其它后端客户端复用: 后端认证请求收到 401 时
  /// 刷新 access token 后重试一次 (与 HenrikApi 注入的回调同一函数).
  TokenRefreshCallback get refreshAccessToken => _refreshAccessToken;

  /// 正在对局中 API (2.1.3): 与 api 同一套后端地址/Token/刷新回调.
  LiveMatchApi get liveMatchApi => LiveMatchApi(
        baseUrl: effectiveBackendBaseUrl ?? '',
        token: backendToken,
        onRefreshToken: _refreshAccessToken,
        client: testHttpClient,
      );

  HenrikApi get api => HenrikApi(
      apiKey: apiKey,
      backendBaseUrl: effectiveBackendBaseUrl,
      backendToken: backendToken,
      onRefreshToken: _refreshAccessToken,
      server: server,
      client: testHttpClient);

  String t(String key, {Map<String, String>? params}) =>
      tr(locale, key, params: params);

  static const List<String> regions = ['ap', 'eu', 'na', 'kr', 'latam', 'br'];

  /// 2.1.3: 可选服务器 (目前仅 'gl'; 查询页不提供切换,
  /// 对比/排行榜同样只走 GL).
  static const List<String> servers = ['gl'];

  Future<void> load(SharedPreferences prefs) async {
    _prefs = prefs;
    locale = prefs.getString(_kLocale) ?? locale;
    localeManual = prefs.getBool(_kLocaleManual) ?? false;
    // v1.4.10: 只接受已知赛区, 其它值 (旧版本残留/损坏) 回退 AP;
    // 全新安装无保存值时默认就是 AP, 不会落到 EU.
    final savedRegion = prefs.getString(_kRegion);
    if (savedRegion != null && regions.contains(savedRegion)) {
      region = savedRegion;
    }
    // 2.1.3: 只接受已知服务器, 其它值回退 GL (国际服).
    final savedServer = prefs.getString(_kServer);
    if (savedServer != null && servers.contains(savedServer)) {
      server = savedServer;
    }
    apiKey = prefs.getString(_kApiKey);
    backendBaseUrl = prefs.getString(_kBackendUrl);
    backendToken = prefs.getString(_kBackendToken);
    refreshToken = prefs.getString(_kBackendRefreshToken);
    currentEmail = prefs.getString(_kBackendEmail);
    currentUserId = prefs.getString(_kBackendUserId);
    saveRecent = prefs.getBool(_kSaveRecent) ?? true;
    recentSearches =
        prefs.getStringList(_kRecent) ?? <String>[];
    friends = FriendsStore.load(prefs);
    favoriteRiotIds
      ..clear()
      ..addAll(FriendsStore.loadFavorites(prefs)
          .map((e) => e.toLowerCase()));
    // 特工/地图图片预热 (读本地缓存, 不阻塞; 联网失败静默回退占位).
    unawaited(valorantAssets.warmUp(prefs));
    // 赛季表预热 (内置已核对快照打底, 联网失败也不阻塞).
    unawaited(seasonTable.warmUp(prefs));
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
    // 云端头像 (v2.0.1): 先恢复本机缓存 (离线能显示), 登录后后台再从
    // 服务端校准 (换手机后取到新头像).
    unawaited(_restoreAvatarCacheFile());
    if (backendToken != null) unawaited(fetchMyAvatar());
    notifyListeners();
  }

  Future<void> _save(SharedPreferences prefs) async {
    _prefs = prefs;
    await prefs.setString(_kLocale, locale);
    await prefs.setBool(_kLocaleManual, localeManual);
    await prefs.setString(_kRegion, region);
    await prefs.setString(_kServer, server);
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
    if (currentUserId == null) {
      await prefs.remove(_kBackendUserId);
    } else {
      await prefs.setString(_kBackendUserId, currentUserId!);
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
      currentUserId = result.userId;
      await _save(prefs);
      notifyListeners();
      // 登录后同步关注 (后端为准; 失败静默保留本机缓存).
      unawaited(syncFollows());
      // 登录后同步云端头像 (v2.0.1): 登录响应自带 avatarDataUrl,
      // 更新本机缓存; 失败静默 (我的页加载时再取).
      unawaited(_applyAvatarFromLogin(result));
      return result;
    } finally {
      api.dispose();
    }
  }

  static const String _kAvatarCacheFile = 'avatar_cache.bin';

  Future<File> _avatarCacheFile() async {
    final dir =
        avatarCacheDirOverride ?? await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_kAvatarCacheFile');
  }

  Future<File?> _writeAvatarCacheFile(List<int> bytes) async {
    try {
      final f = await _avatarCacheFile();
      await f.writeAsBytes(bytes, flush: true);
      return f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearAvatarCacheFile() async {
    try {
      final f = await _avatarCacheFile();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 启动时恢复本机缓存头像 (离线也能显示; 登录后 fetchMyAvatar 再校准).
  Future<void> _restoreAvatarCacheFile() async {
    try {
      final f = await _avatarCacheFile();
      if (await f.exists()) avatarFile = f;
    } catch (_) {}
  }

  /// 登录响应自带的头像同步到本机 (v2.0.1): 有新头像写缓存, 无头像清缓存.
  /// 失败静默 (我的页加载时再取).
  Future<void> _applyAvatarFromLogin(LoginResult result) async {
    final url = result.avatarDataUrl;
    if (url == null || url.isEmpty) {
      if (avatarDataUrl != null || avatarFile != null) {
        avatarDataUrl = null;
        await _clearAvatarCacheFile();
        avatarFile = null;
        notifyListeners();
      }
      return;
    }
    if (url == avatarDataUrl && avatarFile != null) return;
    avatarDataUrl = url;
    final bytes = bytesFromAvatarDataUrl(url);
    avatarFile = bytes == null ? null : await _writeAvatarCacheFile(bytes);
    notifyListeners();
  }

  /// 进行中的一次头像拉取 (并发调用共用同一 Future, 不重复发请求;
  /// 也避免先到的旧响应把后到的新头像清掉).
  Future<void>? _avatarFetchInFlight;

  /// 从后端取我的头像 (v2.0.1): 登录后 / 我的页加载时调; 失败不抛错,
  /// 离线时用本机缓存文件. 有新头像时更新本机缓存文件.
  Future<void> fetchMyAvatar() async {
    final inFlight = _avatarFetchInFlight;
    if (inFlight != null) return inFlight;
    final fut = _fetchMyAvatarInner();
    _avatarFetchInFlight = fut;
    try {
      await fut;
    } finally {
      _avatarFetchInFlight = null;
    }
  }

  Future<void> _fetchMyAvatarInner() async {
    if (!useBackend || backendToken == null) return;
    final api = authApi;
    try {
      final profile = await api.fetchMyProfile(backendToken!);
      if (profile == null) return;
      final url = profile['avatarDataUrl'] as String?;
      if (url == avatarDataUrl) return;
      avatarDataUrl = url;
      if (url == null || url.isEmpty) {
        await _clearAvatarCacheFile();
        avatarFile = null;
      } else {
        final bytes = bytesFromAvatarDataUrl(url);
        avatarFile = bytes == null ? null : await _writeAvatarCacheFile(bytes);
      }
      notifyListeners();
    } catch (_) {
      // 取不到用缓存, 不阻塞页面.
    } finally {
      api.dispose();
    }
  }

  /// 选图 + 上传云端头像 (v2.0.1): 相册选图, 压到 512px / JPEG 85
  /// (ImagePicker 原生缩放), 上传后更新云端 + 本机缓存.
  /// 成功返回 true; 用户取消返回 false (不记错); 失败时 avatarError
  /// 记原因 key, 返回 false.
  Future<bool> pickAndUploadAvatar() async {
    if (avatarUploading) return false;
    avatarError = null;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );
      if (picked == null) return false; // 用户取消, 不是失败.
      final bytes = await picked.readAsBytes();
      return await uploadAvatarBytes(bytes);
    } catch (_) {
      avatarError = 'avatarPickFailed';
      notifyListeners();
      return false;
    }
  }

  /// 上传给定的图片字节为云端头像 (v2.0.1): 仅 JPEG/PNG, 解码后超
  /// 300KB 拒绝 (与后端 1.3.1 上限一致, 不发无效请求).
  /// 成功更新 avatarDataUrl + 本机缓存, 返回 true.
  Future<bool> uploadAvatarBytes(List<int> bytes) async {
    if (!useBackend || backendToken == null) {
      avatarError = 'avatarUploadFailed';
      notifyListeners();
      return false;
    }
    final mime = detectAvatarMime(bytes);
    if (mime == null) {
      avatarError = 'avatarPickFailed';
      notifyListeners();
      return false;
    }
    if (bytes.length > avatarMaxBytes) {
      avatarError = 'avatarTooLarge';
      notifyListeners();
      return false;
    }
    if (avatarUploading) return false;
    avatarUploading = true;
    avatarError = null;
    notifyListeners();
    final api = authApi;
    try {
      final url =
          await api.uploadAvatar(backendToken!, base64Encode(bytes), mime);
      avatarDataUrl = url;
      avatarFile = await _writeAvatarCacheFile(bytes);
      return true;
    } on AuthException catch (e) {
      avatarError =
          e.code == 'AVATAR_TOO_LARGE' ? 'avatarTooLarge' : 'avatarUploadFailed';
      return false;
    } catch (_) {
      avatarError = 'avatarUploadFailed';
      return false;
    } finally {
      avatarUploading = false;
      api.dispose();
      notifyListeners();
    }
  }

  /// 删除云端头像 (v2.0.1): 成功后清云端 + 本机缓存, 恢复默认红底首字母.
  Future<bool> deleteAvatar() async {
    if (!useBackend || backendToken == null) return false;
    final api = authApi;
    try {
      await api.deleteAvatar(backendToken!);
      avatarDataUrl = null;
      await _clearAvatarCacheFile();
      avatarFile = null;
      avatarError = null;
      notifyListeners();
      return true;
    } catch (_) {
      avatarError = 'avatarUploadFailed';
      notifyListeners();
      return false;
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
    currentUserId = null;
    membershipQuota = null;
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
        currentUserId = null;
        membershipQuota = null;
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

  /// 登录态改密码 (H1 2.0.0): POST /api/v1/me/change-password.
  /// 成功后其他设备会话被撤销, 当前会话保留. 旧 Token 无 sid 的
  /// 极少数情况 currentSessionRevoked=true, 调用方据此本地退出.
  Future<({int otherSessionsRevoked, bool currentSessionRevoked})>
      changePassword({
    required String currentPassword,
    required String newPassword,
    required String newPasswordConfirm,
  }) async {
    if (!useBackend || !backendLoggedIn) {
      throw const AuthException('NO_BACKEND', 'Backend login required');
    }
    final api = authApi;
    try {
      return await api.changePassword(backendToken!,
          currentPassword: currentPassword,
          newPassword: newPassword,
          newPasswordConfirm: newPasswordConfirm);
    } finally {
      api.dispose();
    }
  }

  /// 删除账号及全部数据 (H1 2.0.0): DELETE /api/v1/me/account.
  /// 成功后清本地全部登录态与本机关注/收藏缓存 (服务端数据已删,
  /// 调用方回到未登录界面).
  Future<void> deleteAccount(
      String password, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      throw const AuthException('NO_BACKEND', 'Backend login required');
    }
    final api = authApi;
    try {
      await api.deleteAccount(backendToken!, password);
    } finally {
      api.dispose();
    }
    backendToken = null;
    refreshToken = null;
    currentEmail = null;
    currentUserId = null;
    membershipQuota = null;
    friends = [];
    followRows.clear();
    favoriteRiotIds.clear();
    await FriendsStore.save(prefs, []);
    await FriendsStore.saveFavorites(prefs, []);
    await _save(prefs);
    notifyListeners();
  }

  /// 查询记录 (H1 2.0.0): GET /api/v1/me/query-history, 分页.
  /// 未登录时返回空结果 (页面显示暂无数据, 不编造).
  Future<QueryHistoryResult> fetchQueryHistory(
      {int limit = 20, int offset = 0}) async {
    if (!useBackend || !backendLoggedIn) {
      return const QueryHistoryResult(
          items: [], total: 0, limit: 20, offset: 0);
    }
    final api = authApi;
    try {
      return await api.fetchQueryHistory(backendToken!,
          limit: limit, offset: offset);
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
    // v1.4.10: 非法赛区值直接忽略, 不写脏数据.
    if (!regions.contains(r)) return;
    region = r;
    await _save(prefs);
    notifyListeners();
  }

  /// 2.1.3: 切换查询服务器. 非法值直接忽略, 不写脏数据.
  Future<void> setServer(String s, SharedPreferences prefs) async {
    if (!servers.contains(s)) return;
    server = s;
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
    // 关注轻量档案缓存一并清除 (下次刷新重新拉取).
    _lightProfileCache.clear();
    _lightProfileCachedAt.clear();
    notifyListeners();
  }

  /// 历史对局「加载更多」 (v1.4.11, v4 分页): 从已载入场次数起取
  /// 下一页 (每页 10 场), 按 matchId 去重合并; 本页不足 10 场、
  /// 无新增、或已到累计上限 100 场时即视为到顶.
  /// 走附属 matches 调用 (不扣完整查询次数, 需已有该玩家的已完成查询).
  Future<bool> loadMoreMatches(
      String riotId, String regionCode, SharedPreferences prefs) async {
    if (matchesLoadingMore || !matchesHasMore) return false;
    // v2.0.4: 下面的分支不再静默返回 false — 调用方会把 false 误读
    // 为"无新增/已到顶" (与 loadMoreMatchesForPlayer 06:35 真机
    // 事故同款). 抛错, 调用方显示真实原因, hasMore 保持不变可重试.
    if (!useBackend) {
      throw const AuthException('NO_BACKEND', 'Backend URL not set');
    }
    if (!backendLoggedIn) {
      throw const AuthException('NOT_LOGGED_IN', 'Backend login required');
    }
    if (profile == null) {
      throw const HenrikException(
          HenrikErrorKind.server, 'No profile loaded');
    }
    final parts = riotId.split('#');
    if (parts.length != 2) {
      throw const HenrikException(
          HenrikErrorKind.server, 'Invalid Riot ID');
    }
    matchesLoadingMore = true;
    notifyListeners();
    final client = api;
    try {
      final list = await client.getMatches(
        regionCode,
        parts[0].trim(),
        parts[1].trim(),
        size: matchesPageSize,
        start: matches.length,
      );
      lastNetDiag = client.lastDiag;
      final merged = HistoryFilters.mergeDeduped(matches, list);
      final grew = merged.length > matches.length;
      matches = merged;
      stats = _aggregate(matches);
      matchesSize = merged.length;
      // 到顶: 本页不足 10 场, 或无新增, 或已到累计上限 100 场.
      if (!grew ||
          list.length < matchesPageSize ||
          merged.length >= matchesMaxSize) {
        matchesHasMore = false;
      }
      return grew;
    } catch (e) {
      // v2.0.4: 不再静默吞错返回 false — 调用方无法区分"无新增"
      // 与"请求失败". 先记诊断, 再把错误抛给调用方显示真实原因;
      // matchesHasMore 保持不变, 用户可重试.
      lastNetDiag = client.lastDiag;
      rethrow;
    } finally {
      matchesLoadingMore = false;
      client.dispose();
      notifyListeners();
    }
  }

  /// 他人玩家页的「加载更多」 (v1.4.11, v4 分页): 玩家页自持的对局
  /// 列表不在共享档案里, 不能复用 loadMoreMatches; 这里按该页玩家的
  /// name/tag, 从已载入场次数起取下一页 (每页 10 场) 并去重合并.
  /// 返回 (合并后列表, 本页取回场次) — 调用方据此判断是否到顶
  /// (本页不足 10 场即到顶). 失败或 403 (后端无该玩家的已完成查询
  /// 覆盖) 时抛错 (调用方显示原因), 不再静默返回原列表.
  /// v2.0.4: 未配后端 / 未登录也抛错 — 之前这里静默返回
  /// (merged: current, fetched: 0), 调用方把 fetched:0 误读为
  /// "已到顶" 并关掉按钮: 用户点了毫无反馈、服务器也收不到任何
  /// 请求 (06:35 真机实测). 现在抛 AuthException, 调用方显示
  /// 真实原因, 按钮保持可重试.
  /// 走附属 matches 调用, 不扣完整查询次数.
  Future<({List<MatchSummary> merged, int fetched})>
      loadMoreMatchesForPlayer({
    required String name,
    required String tag,
    required String regionCode,
    required List<MatchSummary> current,
    String? puuid,
  }) async {
    if (!useBackend) {
      throw const AuthException('NO_BACKEND', 'Backend URL not set');
    }
    if (!backendLoggedIn) {
      throw const AuthException('NOT_LOGGED_IN', 'Backend login required');
    }
    final client = api;
    try {
      final list = await client.getMatches(
        regionCode,
        name,
        tag,
        size: matchesPageSize,
        start: current.length,
        puuid: puuid,
      );
      lastNetDiag = client.lastDiag;
      return (
        merged: HistoryFilters.mergeDeduped(current, list),
        fetched: list.length,
      );
    } finally {
      lastNetDiag = client.lastDiag;
      client.dispose();
    }
  }

  void _resetMatchesPaging() {
    matchesSize = matchesPageSize;
    matchesHasMore = true;
    matchesLoadingMore = false;
  }

  /// 最近查询条目格式 (v1.4.12): "RiotID#tag" 或 "RiotID#tag|cardUuid".
  /// 旧版只存 Riot ID, 无 '|' 的条目解析后 cardId 为 null, 照常显示占位图,
  /// 不编造卡面.
  static String recentRiotId(String entry) {
    final i = entry.indexOf('|');
    return i < 0 ? entry : entry.substring(0, i);
  }

  static String? recentCardId(String entry) {
    final i = entry.indexOf('|');
    if (i < 0) return null;
    final id = entry.substring(i + 1).trim();
    return id.isEmpty ? null : id;
  }

  void _addRecent(String riotId, SharedPreferences prefs, {String? cardId}) {
    if (!saveRecent) return;
    // 同一 Riot ID 只留一条 (新卡面覆盖旧条目, 旧无卡面条目也被替换).
    recentSearches.removeWhere((e) => recentRiotId(e) == riotId);
    final entry = (cardId == null || cardId.trim().isEmpty)
        ? riotId
        : '$riotId|${cardId.trim()}';
    recentSearches.insert(0, entry);
    if (recentSearches.length > 10) {
      recentSearches = recentSearches.sublist(0, 10);
    }
    prefs.setStringList(_kRecent, recentSearches);
  }

  /// 最近查询卡面后台补全 (v2.0.1): 1.4.12 之前存的最近条目没有卡面
  /// UUID, 列表只显示字母 tile. 这里后台走轻量档案 (附属调用, 不扣
  /// 完整查询次数) 补卡面, 补到后原位更新条目, 不改顺序, 不阻塞列表;
  /// 补不到 (拉取失败 / 对方无卡面) 就继续显示字母 tile, 不编造.
  final Set<String> _recentCardFetching = {};

  Future<void> fetchRecentCard(String riotId, SharedPreferences prefs) async {
    final key = riotId.trim().toLowerCase();
    if (_recentCardFetching.contains(key)) return;
    final entry = recentSearches.firstWhere(
      (e) => recentRiotId(e).toLowerCase() == key,
      orElse: () => '',
    );
    if (entry.isEmpty || recentCardId(entry) != null) return;
    if (!useBackend || !backendLoggedIn) return;
    _recentCardFetching.add(key);
    try {
      final cardId = (await fetchLightProfile(riotId))?.profile.cardId;
      if (cardId != null && cardId.isNotEmpty) {
        _updateRecentCard(riotId, cardId, prefs);
      }
    } finally {
      _recentCardFetching.remove(key);
    }
  }

  /// 原位更新最近条目的卡面 (v2.0.1): 只换卡面, 不改顺序, 不顶到最前.
  @visibleForTesting
  void updateRecentCardForTest(String riotId, String cardId,
          SharedPreferences prefs) =>
      _updateRecentCard(riotId, cardId, prefs);

  void _updateRecentCard(
      String riotId, String cardId, SharedPreferences prefs) {
    final key = riotId.trim().toLowerCase();
    final idx = recentSearches
        .indexWhere((e) => recentRiotId(e).toLowerCase() == key);
    if (idx < 0) return;
    final list = List<String>.from(recentSearches);
    list[idx] = '${recentRiotId(list[idx])}|${cardId.trim()}';
    recentSearches = list;
    unawaited(prefs.setStringList(_kRecent, list));
    notifyListeners();
  }

  /// 关注: 添加 (格式不对返回 false, 不抛错).
  /// 已登录时先走后端 POST /me/follows (后端幂等, 重复添加返回已有行);
  /// 后端失败时回退本机保存, 下次同步再尽力推上去.
  Future<bool> addFriend(String raw, SharedPreferences prefs) async {
    final riotId = FriendsStore.normalize(raw);
    if (riotId == null) return false;
    if (useBackend && backendLoggedIn) {
      final client = api;
      try {
        final row = await client.addFollow(
          riotName: riotId.split('#').first,
          riotTag: riotId.split('#').last,
          affinity: region,
          puuid: cachedLightProfile(riotId)?.profile.puuid,
        );
        friends = FriendsStore.add(friends, riotId);
        followRows[riotId.toLowerCase()] = row;
        await FriendsStore.save(prefs, friends);
        notifyListeners();
        return true;
      } catch (_) {
        // 回退本机保存 (下面).
      } finally {
        client.dispose();
      }
    }
    friends = FriendsStore.add(friends, riotId);
    await FriendsStore.save(prefs, friends);
    notifyListeners();
    return true;
  }

  /// 关注: 删除. 有后端行时先调 DELETE /me/follows/{id} (404 =
  /// 后端已无此行, 同样处理); 后端失败也照常清本机, 下次同步以
  /// 后端为准. 未登录时只清本机.
  Future<void> removeFriend(
      String riotId, SharedPreferences prefs) async {
    final row = followRows[riotId.trim().toLowerCase()];
    if (useBackend && backendLoggedIn && row != null) {
      final client = api;
      try {
        await client.removeFollow(row.id);
      } catch (_) {
        // 后端删失败也照常清本机, 下次同步以后端为准.
      } finally {
        client.dispose();
      }
    }
    followRows.remove(riotId.trim().toLowerCase());
    favoriteRiotIds.remove(riotId.trim().toLowerCase());
    friends = FriendsStore.remove(friends, riotId);
    await FriendsStore.save(prefs, friends);
    await FriendsStore.saveFavorites(prefs, favoriteRiotIds.toList());
    notifyListeners();
  }

  /// 收藏 / 取消收藏 (H1 2.0.0): 有后端行时走 PATCH /me/follows/:id/favorite,
  /// 成功才改本机态; 未登录或无后端行时只改本机缓存 (下次同步以后端为准).
  /// 后端失败时不改本机态, 界面如实保持原样. 返回新的收藏状态.
  Future<bool> toggleFavorite(String riotId, SharedPreferences prefs) async {
    final lower = riotId.trim().toLowerCase();
    final next = !favoriteRiotIds.contains(lower);
    final row = followRows[lower];
    if (useBackend && backendLoggedIn && row != null) {
      final client = api;
      try {
        final updated = await client.setFavorite(row.id, next);
        if (updated == null) {
          favoriteRiotIds.remove(lower);
        } else if (updated.isFavorite) {
          favoriteRiotIds.add(lower);
        } else {
          favoriteRiotIds.remove(lower);
        }
      } catch (_) {
        return favoriteRiotIds.contains(lower);
      } finally {
        client.dispose();
      }
    } else {
      if (next) {
        favoriteRiotIds.add(lower);
      } else {
        favoriteRiotIds.remove(lower);
      }
    }
    await FriendsStore.saveFavorites(prefs, favoriteRiotIds.toList());
    notifyListeners();
    return favoriteRiotIds.contains(lower);
  }

  /// 从后端同步关注 (启动/登录时调用, 尽力而为, 失败返回 false).
  /// 成功时以后端列表为准 (后端创建时间顺序), 并把本机独有的行
  /// (离线添加、后端还没有的) 尽力推上去, 避免离线添加的关注在
  /// 同步后丢失; 失败时保留本机列表不动.
  Future<bool> syncFollows() async {
    if (!useBackend || !backendLoggedIn) return false;
    final client = api;
    try {
      final fetched = await client.fetchFollows();
      if (fetched == null) return false;
      var rows = fetched;
      final known = rows.map((f) => f.riotId.toLowerCase()).toSet();
      for (final riotId in friends) {
        if (known.contains(riotId.toLowerCase())) continue;
        try {
          final parts = riotId.split('#');
          if (parts.length != 2) continue;
          final pushed = await client.addFollow(
            riotName: parts[0].trim(),
            riotTag: parts[1].trim(),
            affinity: region,
          );
          rows = [...rows, pushed];
        } catch (_) {
          // 推不上去就留在本机, 下次同步再试, 不阻塞.
        }
      }
      friends = rows.map((f) => f.riotId).toList();
      followRows
        ..clear()
        ..addEntries(
            rows.map((f) => MapEntry(f.riotId.toLowerCase(), f)));
      // H1: 收藏随关注一起从后端同步 (is_favorite), 本机缓存同步更新.
      final favoriteIds =
          rows.where((f) => f.isFavorite).map((f) => f.riotId).toList();
      favoriteRiotIds
        ..clear()
        ..addAll(favoriteIds.map((e) => e.toLowerCase()));
      final saved = _prefs;
      if (saved != null) {
        await FriendsStore.save(saved, friends);
        await FriendsStore.saveFavorites(saved, favoriteIds);
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.dispose();
    }
  }

  /// 某关注的后端行 (无后端行时返回 null, 如本机缓存的旧关注).
  Follow? followRowFor(String riotId) =>
      followRows[riotId.trim().toLowerCase()];

  /// 某关注轻量档案最后一次成功拉取的时间 (关注列表"数据更新时间").
  /// 从未拉取过返回 null; 过期缓存也返回其拉取时间 (诚实显示数据年龄).
  DateTime? lightProfileCachedAt(String riotId) =>
      _lightProfileCachedAt[_lightCacheKey(riotId)];

  /// 轻量档案缓存 (v1.4.5): 关注刷新缓存 + 错峰.
  /// 10 个关注 × 每次 3 次附属调用 ≈ 30 次请求, 已触免费 Key
  /// 30 req/min 上限. 缓存为进程内内存缓存, TTL 10 分钟:
  /// 窗口内重复刷新直接复用, 不再发请求; 只缓存成功结果,
  /// 失败不缓存 (下次刷新可重试). key 为小写 Riot ID.
  static const Duration lightProfileCacheTtl = Duration(minutes: 10);

  /// 轻量档案单次拉取总超时 (v2.0.1): getLightProfile 内部是 3 次附属
  /// 调用, 每调用 60 秒超时, 最坏 180 秒才返回 — 行会一直显示载入中.
  /// 这里把整次拉取封顶在 45 秒, 超时按失败记 (行显示失败 + 重试).
  static const Duration lightProfileTimeout = Duration(seconds: 45);

  /// 关注逐个刷新时间隔 (v1.4.5): 只有真实发了网络请求才停顿,
  /// 缓存命中不等待; 避免 10 人并行突发冲爆限流.
  static const Duration friendsRefreshGap = Duration(milliseconds: 400);

  final Map<String, LightProfileResult> _lightProfileCache = {};
  final Map<String, DateTime> _lightProfileCachedAt = {};
  final Map<String, Future<LightProfileResult?>> _lightProfileInFlight = {};

  /// 某关注轻量档案最近一次拉取失败的原因 key (v2.0.1): 行显示失败
  /// 文案 + 重试按钮用; 成功后清除. 无失败时返回 null.
  final Map<String, String> _lightProfileErrors = {};

  /// 某关注轻量档案最近一次拉取失败的原因 key, 无失败时返回 null.
  String? lightProfileError(String riotId) =>
      _lightProfileErrors[_lightCacheKey(riotId)];

  /// 关注逐个刷新进行中 (行逐个填入, 刷新按钮期间禁用).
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

  /// 某关注的轻量档案是否正在请求中 (行显示加载态用).
  bool isLightProfileLoading(String riotId) =>
      _lightProfileInFlight.containsKey(_lightCacheKey(riotId));

  /// 轻量档案 (v1.4.4): account + MMR v2 + matches, 走附属 /query
  /// 调用, 不扣完整查询次数, 也不改当前档案 (关注行刷新用).
  /// v1.4.5: 先读 10 分钟内存缓存, 命中直接返回不发请求; 未命中时
  /// 同一 Riot ID 的并发调用共用同一个在途 Future, 不重复发请求.
  /// 失败 (含后端守卫 403: 该玩家未出现在请求者的已完成查询里)
  /// 返回 null, 调用方按需回退完整查询.
  /// v1.4.8: affinity 缺省为当前选中赛区; 关注行自带赛区时传关注的
  /// 赛区 (同一 Riot ID 在不同赛区是不同的关注, 不能拿当前赛区硬查).
  Future<LightProfileResult?> fetchLightProfile(String riotId,
      {String? affinity}) async {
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
        parts[0].trim(), parts[1].trim(), affinity ?? region);
    _lightProfileInFlight[key] = future;
    try {
      final result = await future;
      if (result != null) {
        _lightProfileCache[key] = result;
        _lightProfileCachedAt[key] = DateTime.now();
        _lightProfileErrors.remove(key);
      } else {
        // v2.0.1: 拉取失败记一条行级错误 — 行显示失败文案 + 重试,
        // 不再永远停在载入中.
        _lightProfileErrors[key] = 'followLoadFailed';
      }
      return result;
    } finally {
      _lightProfileInFlight.remove(key);
    }
  }

  /// 单行重试 (v2.0.1, 关注行失败文案上的重试按钮): 清掉旧错误,
  /// 重新拉一次, 完成后通知界面刷新.
  Future<void> retryLightProfile(String riotId, {String? affinity}) async {
    _lightProfileErrors.remove(_lightCacheKey(riotId));
    notifyListeners();
    await fetchLightProfile(riotId, affinity: affinity);
    notifyListeners();
  }

  Future<LightProfileResult?> _fetchLightProfileNetwork(
      String name, String tag, String affinity) async {
    final client = api;
    try {
      // v2.0.1: 整次拉取封顶 45 秒 (见 lightProfileTimeout).
      final result = await client
          .getLightProfile(name, tag, affinity)
          .timeout(lightProfileTimeout);
      lastNetDiag = client.lastDiag;
      return result;
    } catch (_) {
      lastNetDiag = client.lastDiag;
      return null;
    } finally {
      client.dispose();
    }
  }

  /// 关注逐个刷新 (v1.4.5): 顺序一个一个拉, 不并行突发;
  /// 每拉完一人立即 notifyListeners, 行逐个填入;
  /// 只有真实发了网络请求才停顿 friendsRefreshGap,
  /// 缓存命中的关注不等待也不发请求. 刷新进行中再次调用直接返回.
  Future<void> refreshFriendsSequentially(List<String> riotIds,
      {Duration gap = friendsRefreshGap}) async {
    if (friendsRefreshing) return;
    if (riotIds.isEmpty) return;
    friendsRefreshing = true;
    notifyListeners();
    try {
      for (final riotId in riotIds) {
        final hadFreshCache = cachedLightProfile(riotId) != null;
        // 按关注自带的赛区拉取 (无后端行时用当前选中赛区).
        await fetchLightProfile(riotId,
            affinity: followRowFor(riotId)?.affinity);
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

  /// 仅测试用: 把某关注的缓存记为已过期, 供 TTL 失效测试使用.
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
    membershipQuota = quota;
    quotaRemaining = quota.remaining;
    quotaTotal = quota.total;
    quotaPlan = quota.plan;
  }

  /// H2 (2.0.0): 取生涯累积摘要, best-effort: 失败 (未登录/无数据/
  /// 网络错) 返回 null, 绝不阻塞玩家页, 页面显示"暂无数据".
  Future<LifetimeSummary?> _fetchLifetimeBestEffort(
      HenrikApi client, String puuid) async {
    if (puuid.isEmpty) return null;
    try {
      return await client.getLifetime(puuid);
    } catch (_) {
      return null;
    }
  }

  PlayerPageData _toPageData(LightProfileResult r, String riotId,
      SharedPreferences prefs) {
    _addRecent(riotId, prefs, cardId: r.profile.cardId);
    return PlayerPageData(
      profile: r.profile,
      matches: r.matches,
      stats: _aggregate(r.matches),
      dataUpdatedAt: r.updatedAt,
    );
  }

  /// 取一页玩家档案 (v1.4.10, 首开优先读已存数据): 返回该页自持的
  /// PlayerPageData, 不写共享 profile/matches/stats (多页返回时各页
  /// 数据互不覆盖).
  /// 路径: 先读已完成的查询结果 (lookupComplete refresh=true, 读
  /// 已存数据, 不扣次, 不调 Henrik) -> 无已存结果 (404) 时走轻量
  /// 附属调用 (by-puuid 优先, 再 name+tag, 不扣次) -> 守卫 403 时
  /// 回退完整查询 (扣 1 次). 之前首开先走轻量实时调用, 一触发限流
  /// 各区就全空, 必须再点右上角刷新才出数据 (刷新走的就是已存数据).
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
      // v1.4.10: 有已存的完整查询结果时直接用它 (与刷新同一路,
      // 不扣次); 没有 (404) 才走实时轻量调用.
      try {
        final stored = await client.lookupComplete(
            identity.name, identity.tag, regionCode,
            refresh: true);
        _applyQuota(stored.quota);
        lastNetDiag = client.lastDiag;
        return PlayerPageData(
          profile: stored.profile,
          matches: stored.matches,
          stats: _aggregate(stored.matches),
          dataUpdatedAt: stored.updatedAt,
          cacheStale: stored.cacheStale,
          lifetime: await _fetchLifetimeBestEffort(client, stored.profile.puuid),
          fromComplete: true,
        );
      } on HenrikException catch (e) {
        if (e.kind != HenrikErrorKind.notFound) rethrow;
        // 后端无已存结果 -> 继续走实时轻量调用.
      }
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
          cacheStale: result.cacheStale,
          lifetime: await _fetchLifetimeBestEffort(client, result.profile.puuid),
          fromComplete: true,
        );
      }
    } finally {
      lastNetDiag = client.lastDiag;
      client.dispose();
    }
  }

  /// 刷新一页玩家档案 (v2.1.7, 等级 38/60 问题): 先做一次新的完整查询
  /// (实时拉 Henrik, 成功扣 1 次; PRO 不限次), 再回退读已存数据.
  /// 背景: 之前刷新只读已存结果 (refresh=true, 后端不调 Henrik),
  /// 上游 Henrik 快照过期时 (如 LuoX#52025 等级 38、末场 09/23,
  /// 而 DailyVal 显示 60) 点刷新也拿不到新数据, 刷新按钮形同虚设.
  /// 新逻辑: 实时查询成功即返回新数据; 失败 (次数用完 / Henrik 限流
  /// 或故障 / 超时 / 断网) 时回退读已存结果, 保证页面仍有数据可看
  /// (「数据更新于」会显示已存数据的旧时间, 如实反映未拉到新数据).
  /// 实时查询加 20 秒内层超时, 避免它拖满玩家页 30 秒总超时导致连
  /// 已存数据都来不及回退. 后端没有该玩家的已完成结果 (404) 时回退
  /// 为一次新查询 (fetchPlayerPage, 与之前一致).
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
      // 先实时拉一次新的完整查询 (成功扣 1 次).
      try {
        final live = await client
            .lookupComplete(identity.name, identity.tag, regionCode)
            .timeout(const Duration(seconds: 20));
        _applyQuota(live.quota);
        lastNetDiag = client.lastDiag;
        return PlayerPageData(
          profile: live.profile,
          matches: live.matches,
          stats: _aggregate(live.matches),
          dataUpdatedAt: live.updatedAt,
          cacheStale: live.cacheStale,
          lifetime:
              await _fetchLifetimeBestEffort(client, live.profile.puuid),
          fromComplete: true,
        );
      } on HenrikException {
        // 实时查询失败 (次数用完 / Henrik 限流或故障 / 断网):
        // 回退读已存结果, 页面仍有数据可看; 再失败才往下抛.
      } on TimeoutException {
        // 实时查询超时: 同样回退读已存结果.
      }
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
        cacheStale: result.cacheStale,
        lifetime: await _fetchLifetimeBestEffort(client, result.profile.puuid),
        fromComplete: true,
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

  /// 完整查询一次 (v2.0.1, 玩家页后台补全数据用): 直接做一次新的完整
  /// 查询, 成功扣 1 次 (免费账号每天 5 次, PRO 不限次); 失败不扣次,
  /// 抛 HenrikException 由调用方显示原因 + 重试.
  Future<PlayerPageData> completePlayerPage(PlayerIdentity identity,
      String regionCode, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      throw const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
    }
    await ensureProxyDetected();
    final client = api;
    try {
      final result = await client.lookupComplete(
          identity.name, identity.tag, regionCode);
      _applyQuota(result.quota);
      lastNetDiag = client.lastDiag;
      return PlayerPageData(
        profile: result.profile,
        matches: result.matches,
        stats: _aggregate(result.matches),
        dataUpdatedAt: result.updatedAt,
        cacheStale: result.cacheStale,
        lifetime:
            await _fetchLifetimeBestEffort(client, result.profile.puuid),
        fromComplete: true,
      );
    } finally {
      lastNetDiag = client.lastDiag;
      client.dispose();
    }
  }

  /// 查询玩家 (一次新的主动查询).
  /// v1.2: 走一次完整查询 POST /api/v1/query/complete, 成功扣
  /// 1 次 (免费每天 5 次完整查询, 北京时间 00:00 重置); 失败不扣次.
  /// 未配置后端地址、或未登录后端账号时直接拒绝, 不发任何请求,
  /// 不回落直连. 任一步失败即按错误种类显示专属界面.
  /// Phase 5: 重入守卫 — 已有一次查询进行中时忽略重复提交, 防止
  /// 连点两次扣两次 (服务端幂等键是第二道防线, 见 henrik_api).
  Future<bool> searchPlayer(
      String riotId, String regionCode, SharedPreferences prefs) async {
    if (_lookupInFlight) return false;
    _lookupInFlight = true;
    try {
      return await _searchPlayerInner(riotId, regionCode, prefs);
    } finally {
      _lookupInFlight = false;
    }
  }

  Future<bool> _searchPlayerInner(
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
      dataCacheStale = result.cacheStale;
      lifetimeSummary = await _fetchLifetimeBestEffort(client, result.profile.puuid);
      _resetMatchesPaging();
      if (result.quota != null) {
        quotaRemaining = result.quota!.remaining;
        quotaTotal = result.quota!.total;
        quotaPlan = result.quota!.plan;
      }
      _addRecent(riotId, prefs, cardId: result.profile.cardId);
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
  /// Phase 5: 与 searchPlayer 共用重入守卫 (同一次查询进行中时
  /// 忽略重复提交, 防重复扣次).
  Future<bool> refreshPlayer(
      String riotId, String regionCode, SharedPreferences prefs) async {
    if (_lookupInFlight) return false;
    _lookupInFlight = true;
    try {
      return await _refreshPlayerInner(riotId, regionCode, prefs);
    } finally {
      _lookupInFlight = false;
    }
  }

  Future<bool> _refreshPlayerInner(
      String riotId, String regionCode, SharedPreferences prefs) async {
    if (!useBackend || !backendLoggedIn) {
      return _searchPlayerInner(riotId, regionCode, prefs);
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
      dataCacheStale = result.cacheStale;
      lifetimeSummary = await _fetchLifetimeBestEffort(client, result.profile.puuid);
      _resetMatchesPaging();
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
        return _searchPlayerInner(riotId, regionCode, prefs);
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

  /// 供 PlayerPage 在「加载更多」合并对局后重算本页统计 (与
  /// _aggregate 同一口径, 不写共享档案).
  PlayerStats aggregateMatches(List<MatchSummary> list) => _aggregate(list);

  PlayerStats _aggregate(List<MatchSummary> list) {
    if (list.isEmpty) return const PlayerStats();
    var wins = 0;
    var losses = 0;
    var draws = 0;
    var kills = 0;
    var deaths = 0;
    var assists = 0;
    var acsSum = 0;
    var acsCount = 0;
    // Phase 3: 均 ADR = Σdamage_made / Σrounds (只计两项都有的场次);
    // 均死 / 均助同理按真实场次算, 缺失为 null.
    var damageSum = 0;
    var damageRounds = 0;
    var adrMatchCount = 0;
    final kdTrend = <double>[];
    final acsTrend = <double>[];
    final adrTrend = <double>[];
    final form = <bool>[];
    final mapWins = <String, int>{};
    final mapTotal = <String, int>{};
    // v2.0.2: 每地图有胜负场次 (与总胜率同一口径: 胜恒计, 负只计队伍模式).
    final mapDecided = <String, int>{};
    final mapKills = <String, int>{};
    final mapDeaths = <String, int>{};
    final agentCount = <String, int>{};
    final agentWins = <String, int>{};
    final agentDecided = <String, int>{};
    final agentKills = <String, int>{};
    final agentDeaths = <String, int>{};
    // v1.4.6: 总爆头率按真实命中数加权 (Σhead / Σ(head+body+leg)),
    // 不再对每场百分比取算术平均; 没有完整命中数据的场次不计入,
    // 全部缺失时为 null (暂无数据).
    var headTotal = 0;
    var bodyTotal = 0;
    var legTotal = 0;
    var hsMatchCount = 0;
    for (final m in list) {
      // v2.0.1: 只有 isDraw 才是平局. 回合数未知时 won 为 null
      // 但 isDraw 为 false — 未知结果绝不计入平局, 也不计入胜/负.
      if (m.won == true) wins++;
      if (m.won == false && m.isTeamMode) losses++;
      if (m.isDraw) draws++;
      if (m.won != null) form.add(m.won!);
      kills += m.kills ?? 0;
      deaths += m.deaths ?? 0;
      assists += m.assists ?? 0;
      if (m.damageMade != null &&
          m.roundsPlayed != null &&
          m.roundsPlayed! > 0) {
        damageSum += m.damageMade!;
        damageRounds += m.roundsPlayed!;
        adrMatchCount++;
      }
      if (m.acs != null) {
        acsSum += m.acs!;
        acsCount++;
        acsTrend.add(m.acs!.toDouble());
      }
      if (m.kdRatio != null) kdTrend.add(m.kdRatio!);
      if (m.adr != null) adrTrend.add(m.adr!);
      if (m.mapName != null) {
        mapTotal[m.mapName!] = (mapTotal[m.mapName!] ?? 0) + 1;
        mapKills[m.mapName!] =
            (mapKills[m.mapName!] ?? 0) + (m.kills ?? 0);
        mapDeaths[m.mapName!] =
            (mapDeaths[m.mapName!] ?? 0) + (m.deaths ?? 0);
        if (m.won == true) {
          mapWins[m.mapName!] = (mapWins[m.mapName!] ?? 0) + 1;
        }
        if (m.won != null && (m.won! || m.isTeamMode)) {
          mapDecided[m.mapName!] = (mapDecided[m.mapName!] ?? 0) + 1;
        }
      }
      if (m.agentName != null) {
        agentCount[m.agentName!] = (agentCount[m.agentName!] ?? 0) + 1;
        agentKills[m.agentName!] =
            (agentKills[m.agentName!] ?? 0) + (m.kills ?? 0);
        agentDeaths[m.agentName!] =
            (agentDeaths[m.agentName!] ?? 0) + (m.deaths ?? 0);
        if (m.won != null && m.isTeamMode) {
          agentDecided[m.agentName!] =
              (agentDecided[m.agentName!] ?? 0) + 1;
        }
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
    // v2.0.2: 地图胜率 = 胜场 / 该地图有胜负场次; 无胜负场次时该地图
    // 不写入 mapWinRate (界面按缺失显示暂无数据). 旧口径除以总场次
    // 会把未知结果读成 0% (如全是暂无数据的地图显示 0% · 2 场).
    final mapWinRate = <String, double>{};
    mapTotal.forEach((map, _) {
      final decided = mapDecided[map] ?? 0;
      if (decided > 0) mapWinRate[map] = (mapWins[map] ?? 0) / decided;
    });
    // 每地图 K/D: 死亡为 0 时不编数字 (无 K/D, 界面显示暂无数据).
    final mapKd = <String, double>{};
    mapTotal.forEach((map, _) {
      final d = mapDeaths[map] ?? 0;
      if (d > 0) mapKd[map] = (mapKills[map] ?? 0) / d;
    });
    final agentUsage = <String, double>{};
    agentCount.forEach((agent, count) {
      agentUsage[agent] = count / list.length;
    });
    // 每特工胜率: 胜场 / 有胜负场次 (与总胜率同一口径; 无有胜负场次
    // 时该特工无胜率, 界面显示暂无数据). K/D 同地图口径, 死亡为 0
    // 时无 K/D.
    final agentWinRate = <String, double>{};
    agentCount.forEach((agent, _) {
      final decided = agentDecided[agent] ?? 0;
      if (decided > 0) agentWinRate[agent] = (agentWins[agent] ?? 0) / decided;
    });
    final agentKd = <String, double>{};
    agentCount.forEach((agent, _) {
      final d = agentDeaths[agent] ?? 0;
      if (d > 0) agentKd[agent] = (agentKills[agent] ?? 0) / d;
    });
    // 胜率 = 胜 / 有胜负的场次 (平局与非队伍模式不计入分母); 无胜负场次时为 null.
    final decided = wins + losses;
    final totalHits = headTotal + bodyTotal + legTotal;
    return PlayerStats(
      kdTrend: kdTrend.reversed.toList(),
      acsTrend: acsTrend.reversed.toList(),
      adrTrend: adrTrend.reversed.toList(),
      recentForm: form.take(10).toList(),
      mapWinRate: mapWinRate,
      mapMatches: mapTotal,
      mapKd: mapKd,
      mapWins: mapWins,
      agentUsage: agentUsage,
      agentMatches: agentCount,
      agentWins: agentWins,
      agentWinRate: agentWinRate,
      agentKd: agentKd,
      winRate: decided > 0 ? wins / decided : null,
      totalMatches: list.length,
      wins: wins,
      losses: losses,
      draws: draws,
      avgKd: deaths > 0 ? kills / deaths : null,
      avgAcs: acsCount > 0 ? acsSum / acsCount : null,
      headshotPct: hsMatchCount > 0 && totalHits > 0
          ? headTotal / totalHits * 100
          : null,
      avgKills: list.isEmpty ? null : kills / list.length,
      avgAdr: adrMatchCount > 0 && damageRounds > 0
          ? damageSum / damageRounds
          : null,
      avgDeaths: list.isEmpty ? null : deaths / list.length,
      avgAssists: list.isEmpty ? null : assists / list.length,
    );
  }

  /// 对局详情 (5v5).
  /// v1.4.8 (跳转链路修复): 「本人」不再强制取共享档案 — 调用方
  /// (PlayerPage / HistoryPage) 可传入该页玩家的 name/tag; 不传时
  /// 回退共享档案; 两者都没有时不标记任何人为本人, 但详情照常
  /// 返回 (之前共享档案为空会直接抛 No profile loaded, 从关注/
  /// 对手个人页点进比赛必报错).
  Future<MatchDetail> fetchMatchDetail(String matchId,
      {String? currentName, String? currentTag}) async {
    final name = (currentName != null && currentName.isNotEmpty)
        ? currentName
        : profile?.name ?? '';
    final tag = (currentTag != null && currentTag.isNotEmpty)
        ? currentTag
        : profile?.tag ?? '';
    final client = api;
    try {
      final detail = await client.getMatchDetail(matchId,
          currentName: name, currentTag: tag);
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

  /// 最近活跃 = 最近一场比赛时间 (取列表里第一个有时间的, 不是只看
  /// 第一场 — Phase 5: 首场时间缺失时不能直接说「尚無比賽紀錄」);
  /// 实时状态恒为「未知」.
  DateTime? get lastMatchTime {
    for (final m in matches) {
      if (m.startedAt != null) return m.startedAt;
    }
    return null;
  }
}

/// 最近查询记录 (JSON 序列化用).
String recentToJson(List<String> items) => jsonEncode(items);
