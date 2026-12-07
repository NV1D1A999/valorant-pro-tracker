import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;
import 'package:http/http.dart' as http;
import '../config.dart';
import 'auth_api.dart';
import 'auth_models.dart';
import 'match_stats.dart';
import 'membership.dart';
import 'models.dart';
import 'proxy_client.dart';

// HenrikDev API v4.6.0 (Swagger, 2026-12-03 已验证).
// Base: https://api.henrikdev.xyz
// 认证: 每个请求必须带 API Key (Authorization: Bearer <key>).
// 限流: 与 Key 挂钩、按 Key 全域强制; 超限 429 附 Retry-After,
// 响应头含 X-RateLimit-Limit / Remaining / Reset / Window —— 实现必须读响应头,
// 不得硬编码 30/90 等旧数字.
// 端点 (全部 GET): 账号 v1/v2, MMR v1/v2/v3, 对局纪录仅 v3/v4,
// 对局详情仅 v2 /match/{id} 与 v4 /match/{affinity}/{id},
// 内容唯一端点 v1 /content (locale 参数).
// 无在线状态 / presence 端点, 无 IP 端点 —— 实时状态与 IP 均不可查.

class HenrikException implements Exception {
  final HenrikErrorKind kind;
  final String message;
  final int? retryAfterSeconds;
  final int? statusCode;
  final int? durationMs;
  final int? attempts;
  const HenrikException(this.kind, this.message,
      {this.retryAfterSeconds,
      this.statusCode,
      this.durationMs,
      this.attempts});
}

enum HenrikErrorKind {
  noKey, // 未设置 Key
  unauthorized, // 401
  forbidden, // 403
  notFound, // 404 玩家不存在
  rateLimited, // 429
  timeout, // 请求超时 (60s 内无回应)
  dns, // DNS 解析失败
  tls, // 连接被拒 / TLS 握手失败
  network, // 其它连接失败
  server, // 5xx / 其它 HTTP 错误
  serviceDown, // Henrik 数据服务故障 (后端 HENRIK_DOWN 等)
}

/// 后端错误码 -> 是否属于「Henrik 数据服务故障」 (2.1.0, 后端 1.3.5):
/// HENRIK_DOWN (新码, 后端 502)、HENRIK_UNREACHABLE (旧后端 502)、
/// UPSTREAM_ERROR (绑定路径的 502, 同样是 Henrik 5xx) 以及
/// HENRIK_ERROR 且 HTTP 状态 >= 500 (旧后端原样透传的 Henrik 500).
/// 404 玩家不存在 / 429 限流等其它错误一律不算, 保持原有提示不变.
bool isHenrikDown(String? code, int status) =>
    code == 'HENRIK_DOWN' ||
    code == 'HENRIK_UNREACHABLE' ||
    code == 'UPSTREAM_ERROR' ||
    (code == 'HENRIK_ERROR' && status >= 500);

/// 每种错误在界面上对应的本地化标题 key (见 l10n/strings.dart).
extension HenrikErrorKindLabel on HenrikErrorKind {
  String get titleKey {
    switch (this) {
      case HenrikErrorKind.noKey:
        return 'noKeyTitle';
      case HenrikErrorKind.unauthorized:
        return 'unauthorized';
      case HenrikErrorKind.forbidden:
        return 'errForbidden';
      case HenrikErrorKind.notFound:
        return 'notFound';
      case HenrikErrorKind.rateLimited:
        return 'rateLimited';
      case HenrikErrorKind.timeout:
        return 'errTimeout';
      case HenrikErrorKind.dns:
        return 'errDns';
      case HenrikErrorKind.tls:
        return 'errTls';
      case HenrikErrorKind.network:
        return 'networkError';
      case HenrikErrorKind.server:
        return 'errorTitle';
      case HenrikErrorKind.serviceDown:
        return 'henrikDown';
    }
  }
}

/// 后端返回的会员次数 (GET /api/v1/users/me/membership).
/// remaining 为 null 表示 PRO (不限次, 但仍受每分钟防刷限制).
/// v1.3 补: 到期日 / 剩余天数 / 暂停 / 到期提醒 (契约 §1.4).
class MembershipQuota {
  final String plan; // 'free' | 'pro'
  final int used;
  final int? remaining;
  final int total;
  final String? resetAt; // 下次北京时间 00:00 重置 (UTC ISO)
  final DateTime? expiresAt;
  final int daysRemaining; // 已过期为 0
  final bool suspended; // 暂停中的会员视为免费
  final bool remind3Days; // 剩余 <= 3 天且未过期
  final bool remind1Day; // 剩余 <= 1 天且未过期
  const MembershipQuota({
    required this.plan,
    required this.used,
    required this.remaining,
    required this.total,
    this.resetAt,
    this.expiresAt,
    this.daysRemaining = 0,
    this.suspended = false,
    this.remind3Days = false,
    this.remind1Day = false,
  });
  factory MembershipQuota.fromJson(Map<String, dynamic> j) =>
      MembershipQuota(
        plan: (j['plan'] as String?) ?? 'free',
        used: (j['queriesUsedToday'] as num?)?.toInt() ?? 0,
        remaining: (j['queriesRemainingToday'] as num?)?.toInt(),
        total: (j['dailyLimit'] as num?)?.toInt() ?? 5,
        resetAt: j['resetAt'] as String?,
        expiresAt: j['expiresAt'] == null
            ? null
            : DateTime.tryParse(j['expiresAt'].toString()),
        daysRemaining: (j['daysRemaining'] as num?)?.toInt() ?? 0,
        suspended: j['suspended'] == true,
        remind3Days: j['remind3Days'] == true,
        remind1Day: j['remind1Day'] == true,
      );

  /// 是否为有效 PRO (未暂停、未过期). 到期后后端自动返回 plan='free',
  /// 客户端只按服务端返回判断, 不自己算过期.
  bool get isProActive => plan == 'pro' && !suspended;
}

/// 一条后端关注 (GET/POST /api/v1/users/me/follows, 后端 1.2.8).
/// 关注以这张表为准: App 启动/登录时同步, 增删走接口, 本机只做离线缓存.
/// createdAt = 关注时间; updatedAt = 该行最后变动时间 (关注列表的
/// "数据更新时间" 用的是轻量档案缓存时间, 见 AppState.lightProfileCachedAt,
/// 不是这个字段 — 别把关注时间当成数据时间显示).
class Follow {
  final String id;
  final String riotName;
  final String riotTag;
  final String affinity;
  final String? puuid;
  /// H1 (2.0.0): 收藏标记, 存在 follows 行上, 随 GET /me/follows 同步.
  final bool isFavorite;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  const Follow({
    required this.id,
    required this.riotName,
    required this.riotTag,
    required this.affinity,
    this.puuid,
    this.isFavorite = false,
    this.createdAt,
    this.updatedAt,
  });

  String get riotId => '$riotName#$riotTag';

  factory Follow.fromJson(Map<String, dynamic> j) => Follow(
        id: (j['id'] as String?) ?? '',
        riotName: (j['riotName'] as String?) ?? '',
        riotTag: (j['riotTag'] as String?) ?? '',
        affinity: (j['affinity'] as String?) ?? 'ap',
        puuid: j['puuid'] as String?,
        isFavorite: j['isFavorite'] == true,
        createdAt: j['createdAt'] == null
            ? null
            : DateTime.tryParse(j['createdAt'].toString()),
        updatedAt: j['updatedAt'] == null
            ? null
            : DateTime.tryParse(j['updatedAt'].toString()),
      );
}

/// 游戏 ID 绑定异常: 携带后端返回的 error 码 (见 BINDING_API_CONTRACT.md),
/// 界面按码显示明确原因 (如 PLAYER_NOT_FOUND / REGION_MISMATCH /
/// PUUID_ALREADY_BOUND), 不只显示「失败」. statusCode 为 HTTP 状态码,
/// 0 表示请求根本没发出去 (未登录 / 网络异常).
class GameBindingException implements Exception {
  final String code;
  final int statusCode;
  final int? retryAfterSeconds;
  const GameBindingException(this.code, this.statusCode,
      {this.retryAfterSeconds});
}

/// 当前用户的游戏 ID 绑定 (GET /api/v1/me/binding, 后端 1.3.0).
/// 初期只支持一个主绑定, isPrimary 恒为 true.
class GameBinding {
  final String id;
  final String riotName;
  final String riotTag;
  final String affinity;
  final String? puuid;
  final bool isPrimary;
  final DateTime? verifiedAt;
  const GameBinding({
    required this.id,
    required this.riotName,
    required this.riotTag,
    required this.affinity,
    this.puuid,
    this.isPrimary = true,
    this.verifiedAt,
  });

  String get riotId => '$riotName#$riotTag';

  factory GameBinding.fromJson(Map<String, dynamic> j) => GameBinding(
        id: (j['id'] as String?) ?? '',
        riotName: (j['riotName'] as String?) ?? '',
        riotTag: (j['riotTag'] as String?) ?? '',
        affinity: (j['affinity'] as String?) ?? 'ap',
        puuid: j['puuid'] as String?,
        isPrimary: j['isPrimary'] != false,
        verifiedAt: j['verifiedAt'] == null
            ? null
            : DateTime.tryParse(j['verifiedAt'].toString()),
      );
}

/// 排行榜上的一名玩家 (GET /api/v1/leaderboard/{region} 返回的 players[]).
/// 只含榜单公开的数据 (名次、Riot ID、RR、胜场、段位); 匿名玩家
/// puuid 与名字均为 null, isAnonymous 为 true, 该行不可点、不可搜.
/// rankChange: 正数 = 上升、负数 = 下降、0 = 持平、null = 无历史
/// (首次快照 / 匿名 / 新上榜); isNew = 本次快照新上榜.
class LeaderboardEntry {
  final int rank;
  final String? puuid;
  final String? gameName;
  final String? tagLine;
  final int rr;
  final int? wins;
  final int? tier;
  final String? playerCardId;
  final bool isAnonymous;
  final int? rankChange;
  final bool isNew;
  const LeaderboardEntry({
    required this.rank,
    this.puuid,
    this.gameName,
    this.tagLine,
    required this.rr,
    this.wins,
    this.tier,
    this.playerCardId,
    required this.isAnonymous,
    this.rankChange,
    required this.isNew,
  });

  String get riotId =>
      gameName == null ? '' : (tagLine == null ? gameName! : '$gameName#$tagLine');

  factory LeaderboardEntry.fromJson(Map<String, dynamic> j) {
    final puuid = j['puuid'] as String?;
    final gameName = j['gameName'] as String?;
    return LeaderboardEntry(
      rank: (j['rank'] as num?)?.toInt() ?? 0,
      puuid: (puuid == null || puuid.isEmpty) ? null : puuid,
      gameName: (gameName == null || gameName.isEmpty) ? null : gameName,
      tagLine: j['tagLine'] as String?,
      rr: (j['rr'] as num?)?.toInt() ?? 0,
      wins: (j['wins'] as num?)?.toInt(),
      tier: (j['tier'] as num?)?.toInt(),
      playerCardId: j['playerCardId'] as String?,
      isAnonymous: j['isAnonymous'] == true,
      rankChange: (j['rankChange'] as num?)?.toInt(),
      isNew: j['isNew'] == true,
    );
  }
}

/// 一次排行榜快照读取 (GET /api/v1/leaderboard/{region}).
/// status: 'ok' 有榜可看; 'failed' 上次同步失败, 看的是上次成功
/// 的旧榜; 'syncing' 该区尚无快照 (首次同步中). totalPlayers 恒为
/// null — Henrik v3 不给总人数, 绝不编造.
class LeaderboardSnapshot {
  final String region;
  final String actId;
  final String? actName;
  final int? totalPlayers;
  final String status;
  final DateTime? fetchedAt;
  final DateTime? nextSyncAt;
  final int? cacheAgeSeconds;
  final bool stale;
  final List<LeaderboardEntry> players;
  const LeaderboardSnapshot({
    required this.region,
    required this.actId,
    this.actName,
    this.totalPlayers,
    required this.status,
    this.fetchedAt,
    this.nextSyncAt,
    this.cacheAgeSeconds,
    required this.stale,
    required this.players,
  });

  bool get hasBoard => status != 'syncing' && players.isNotEmpty;

  factory LeaderboardSnapshot.fromJson(Map<String, dynamic> j) {
    final raw = j['players'] as List<dynamic>? ?? [];
    return LeaderboardSnapshot(
      region: (j['region'] as String?) ?? '',
      actId: (j['actId'] as String?) ?? 'current',
      actName: j['actName'] as String?,
      totalPlayers: (j['totalPlayers'] as num?)?.toInt(),
      status: (j['status'] as String?) ?? 'syncing',
      fetchedAt: j['fetchedAt'] == null
          ? null
          : DateTime.tryParse(j['fetchedAt'].toString()),
      nextSyncAt: j['nextSyncAt'] == null
          ? null
          : DateTime.tryParse(j['nextSyncAt'].toString()),
      cacheAgeSeconds: (j['cacheAgeSeconds'] as num?)?.toInt(),
      stale: j['stale'] == true,
      players: raw
          .map((e) => LeaderboardEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

/// 在已载入的榜单内按 Riot ID 子字串筛选 (本地过滤, 不发请求).
/// 匿名行没有名字, 永远不匹配. 空查询返回原列表.
List<LeaderboardEntry> filterLeaderboardEntries(
    List<LeaderboardEntry> entries, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return entries;
  return entries.where((e) {
    if (e.gameName == null) return false;
    return e.riotId.toLowerCase().contains(needle);
  }).toList();
}

/// 一次完整查询的结果 (POST /api/v1/query/complete).
/// 计次口径 (用户 2026-12-03 09:49 正式决定): 一次成功完成的完整查询扣
/// 1 次; 刷新已完成结果 (cached=true) 不扣次.
class CompleteLookupResult {
  final PlayerProfile profile;
  final List<MatchSummary> matches;
  final bool cached;
  final MembershipQuota? quota;
  /// 数据更新时间 (v1.4.6): 后端 completed_lookups.updated_at
  /// (数据实际拉取/入库时间); 直接模式为本次拉取时间. null = 未知.
  final DateTime? updatedAt;
  /// H2 (2.0.0): 缓存是否过期 (后端 6 小时 TTL; 缓存数据仍可看,
  /// 但 App 要在"数据更新于"旁边标"数据可能过期", 不当 live 数据).
  final bool cacheStale;
  /// H2: 缓存数据的年龄 (毫秒); 新鲜数据为 0.
  final int cacheAgeMs;
  const CompleteLookupResult({
    required this.profile,
    required this.matches,
    required this.cached,
    this.quota,
    this.updatedAt,
    this.cacheStale = false,
    this.cacheAgeMs = 0,
  });
}


/// 轻量档案结果 (附属 /query 调用, 不扣次数): account + MMR v2 + matches.
class LightProfileResult {
  final PlayerProfile profile;
  final List<MatchSummary> matches;
  /// 数据更新时间 (v1.4.6): 轻量查询实时拉取, 即本次拉取时间.
  final DateTime? updatedAt;
  const LightProfileResult(
      {required this.profile, required this.matches, this.updatedAt});
}

/// 最后一次请求的网络诊断 (成功与失败都记录, 仅存本机, 供设置页/报错页展示).
class NetworkDiag {
  final String endpoint; // 如 GET /v1/account (不含 Key)
  final int durationMs;
  final int attempts;
  final HenrikErrorKind? kind; // null = 成功
  final int? statusCode;
  final String? detail; // 技术细节 (英文原文截断, 供截图排查)
  const NetworkDiag({
    required this.endpoint,
    required this.durationMs,
    required this.attempts,
    this.kind,
    this.statusCode,
    this.detail,
  });
}

/// 一条个人消息通知 (GET /api/v1/me/notifications, 后端 2.0.0 E).
/// 只来自真实事件 (绑定成功/解绑、战术方案被分享给你); 没有事件时
/// 列表为空, 绝不造假. 系统公告不在此模型里 — 它们是已有的
/// system_notices 已发布行, 由同一接口的 announcements 数组返回
/// (见 NotificationsResult), 没有个人已读状态.
class AppNotification {
final String id;
final String type; // 'binding' | 'tactics_shared'
final String title;
final String body;
final Map<String, dynamic> data;
final bool isRead;
final DateTime? createdAt;
const AppNotification({
  required this.id,
  required this.type,
  required this.title,
  required this.body,
  this.data = const {},
  required this.isRead,
  this.createdAt,
});

factory AppNotification.fromJson(Map<String, dynamic> j) {
  final rawData = j['data'];
  return AppNotification(
    id: (j['id'] as String?) ?? '',
    type: (j['type'] as String?) ?? '',
    title: (j['title'] as String?) ?? '',
    body: (j['body'] as String?) ?? '',
    data: rawData is Map<String, dynamic>
        ? rawData
        : (rawData is Map ? Map<String, dynamic>.from(rawData) : const {}),
    isRead: j['isRead'] == true,
    createdAt: j['createdAt'] == null
        ? null
        : DateTime.tryParse(j['createdAt'].toString()),
  );
}
}

/// GET /api/v1/me/notifications 的一次返回: 个人通知 (分页) +
/// 系统公告 (已发布 system_notices, 无已读状态) + 未读数 + 总数.
class NotificationsResult {
final List<AppNotification> notifications;
final List<SystemNotice> announcements;
final int unreadCount;
final int total;
const NotificationsResult({
  required this.notifications,
  required this.announcements,
  required this.unreadCount,
  required this.total,
});

factory NotificationsResult.fromJson(Map<String, dynamic> j) {
  final rawN = j['notifications'] as List<dynamic>? ?? [];
  final rawA = j['announcements'] as List<dynamic>? ?? [];
  return NotificationsResult(
    notifications: rawN
        .map((e) => AppNotification.fromJson(e as Map<String, dynamic>))
        .toList(),
    announcements: rawA
        .map((e) => SystemNotice.fromJson(e as Map<String, dynamic>))
        .toList(),
    unreadCount: (j['unreadCount'] as num?)?.toInt() ?? 0,
    total: (j['total'] as num?)?.toInt() ?? 0,
  );
}
}

class HenrikApi {
  static const String baseUrl = 'https://api.henrikdev.xyz/valorant';

  /// v1.1: 超时 20s -> 60s. Henrik 服务器在境外, 国内直连常需 10s 以上,
  /// 20s 在弱网/VPN 下极易误判为“网络连接失败”.
  static const Duration requestTimeout = Duration(seconds: 60);

  /// 失败自动重试一次 (仅 timeout / dns / tls / network / 5xx;
  /// 401/403/404/429 不重试, 重试也解决不了).
  static const int maxAttempts = 2;

  /// 仅开发者测试模式使用 (见 lib/config.dart). 正式版默认关闭,
  /// 此时该字段永远不会被用来发任何请求.
  final String? apiKey;
  final http.Client _client;

  /// v1.2: 所有查询统一走云端后端
  /// (POST {baseUrl}/api/v1/query/complete 与 /api/v1/query),
  /// Henrik Key 只存在服务器环境变量, 会员次数由服务器控制.
  /// backendToken 为用户在后端注册/登录后得到的 JWT (仅存本机),
  /// 密码本身绝不保存.
  final String? backendBaseUrl;
  final String? backendToken;

  /// 401 自动刷新回调 (AppState 注入, 见 auth_api.dart):
  /// 后端 access token 15 分钟过期, 后端认证请求收到 401 时调它
  /// 换新 Token 重试一次; 返回 null 表示刷新失败, 不再重试.
  /// 直连 Henrik 请求不走此回调 (401 是 Key 问题, 刷新解决不了).
  final TokenRefreshCallback? onRefreshToken;

  /// 本地直连模式开关. 默认取编译期开关 kDirectModeEnabled (默认
  /// false, 即正式版关闭). 只有显式传入 true 才能走直连路径;
  /// AppState 与任何生产代码都不传该参数, 因此正式包里直连路径
  /// 不可达. 单元测试传入 true 以覆盖直连路径的网络分类逻辑.
  final bool directModeEnabled;

  /// 最后一次请求的诊断 (成功与失败都记录).
  NetworkDiag? lastDiag;

  /// 查询服务器: 目前恒为 'gl' 国际服 (2.1.3 预留字段, 供后端
  /// 路由; 暂无其它取值).
  /// 随每次查询 POST 的 JSON body 一并发送, 后端据此路由;
  /// GL 请求除多出 server 字段外与之前完全一致.
  final String server;

  HenrikApi(
      {required this.apiKey,
      this.backendBaseUrl,
      this.backendToken,
      this.onRefreshToken,
      this.server = 'gl',
      bool? directModeEnabled,
      http.Client? client})
      : directModeEnabled = directModeEnabled ?? kDirectModeEnabled,
        _client = client ?? ProxyHttpClient();

  bool get useBackend =>
      backendBaseUrl != null && backendBaseUrl!.trim().isNotEmpty;

  /// 正式版 (directModeEnabled=false): 只有后端模式才算“可查询”.
  /// 开发测试模式: 直连也需要本机 Key.
  bool get hasKey =>
      useBackend ||
      (directModeEnabled && apiKey != null && apiKey!.trim().isNotEmpty);

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        if (hasKey) 'Authorization': 'Bearer ${apiKey!.trim()}',
      };

  /// 异常分类. 不 import dart:io (Web 端不可用), 只按类型名与
  /// 报错文本判断, 全平台可用.
  static HenrikErrorKind classifyError(Object e) {
    if (e is TimeoutException) return HenrikErrorKind.timeout;
    final type = e.runtimeType.toString().toLowerCase();
    final s = e.toString().toLowerCase();
    if (type.contains('timeout')) return HenrikErrorKind.timeout;
    if (s.contains('failed host lookup') ||
        s.contains('name or service not known') ||
        s.contains('nodename nor servname') ||
        s.contains('no address associated') ||
        s.contains('dns') ||
        s.contains('host not found')) {
      return HenrikErrorKind.dns;
    }
    if (s.contains('connection refused') ||
        s.contains('handshake') ||
        s.contains('certificate') ||
        s.contains('tls') ||
        s.contains('ssl') ||
        s.contains('connection reset') ||
        s.contains('broken pipe')) {
      return HenrikErrorKind.tls;
    }
    return HenrikErrorKind.network;
  }

  static String _shortDetail(Object e, [int max = 200]) {
    final s = e.toString().replaceAll('\n', ' ').trim();
    return s.length > max ? '${s.substring(0, max)}…' : s;
  }

  Future<Map<String, dynamic>> _get(String path,
      {Map<String, String>? query}) async {
    if (useBackend) return _getViaBackend(path, query: query);
    // v1.2 正式版: 未配置后端时直接拒绝, 不静默回落到直连.
    // 直连只在开发者测试模式 (directModeEnabled=true) 下可用.
    if (!directModeEnabled) {
      throw const HenrikException(
          HenrikErrorKind.noKey, 'Backend required (backend-only build)');
    }
    if (!hasKey) {
      throw const HenrikException(
          HenrikErrorKind.noKey, 'No API key configured');
    }
    final uri = Uri.parse('$baseUrl$path').replace(
      queryParameters: query,
    );
    final endpoint = 'GET $path';
    final stopwatch = Stopwatch()..start();
    var attempts = 0;
    while (true) {
      attempts++;
      http.Response res;
      try {
        res = await _client
            .get(uri, headers: _headers)
            .timeout(requestTimeout);
      } catch (e) {
        // 网络层失败: timeout / dns / tls / network, 失败自动重试一次.
        final kind = classifyError(e);
        if (attempts < maxAttempts) continue;
        final ms = stopwatch.elapsedMilliseconds;
        lastDiag = NetworkDiag(
          endpoint: endpoint,
          durationMs: ms,
          attempts: attempts,
          kind: kind,
          detail: _shortDetail(e),
        );
        throw HenrikException(
          kind,
          kind == HenrikErrorKind.timeout
              ? 'Timeout after ${requestTimeout.inSeconds}s (attempt $attempts)'
              : _shortDetail(e),
          durationMs: ms,
          attempts: attempts,
        );
      }
      final ms = stopwatch.elapsedMilliseconds;
      if (res.statusCode == 200) {
        lastDiag = NetworkDiag(
          endpoint: endpoint,
          durationMs: ms,
          attempts: attempts,
          statusCode: 200,
        );
        final dynamic decodedRaw;
        try {
          // v1.4.6: 非 JSON 响应 (如代理返回的 HTML 错误页) 会抛
          // FormatException, 必须转成 HenrikException, 否则页面
          // _load 的 catch 抓不到、直接崩溃 (Bug #1).
          decodedRaw = jsonDecode(res.body);
        } on FormatException {
          throw HenrikException(HenrikErrorKind.server, 'Bad JSON',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        if (decodedRaw is! Map<String, dynamic>) {
          throw HenrikException(HenrikErrorKind.server, 'Bad response',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        final decoded = decodedRaw;
        if (decoded['status'] is int && decoded['status'] != 200) {
          throw HenrikException(
              HenrikErrorKind.server, 'API status ${decoded['status']}',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        return decoded;
      }
      // HTTP 错误: 先定种类, 5xx 才重试一次, 其余直接抛.
      final HenrikErrorKind kind;
      final int? retryAfter;
      switch (res.statusCode) {
        case 401:
          kind = HenrikErrorKind.unauthorized;
          retryAfter = null;
        case 403:
          kind = HenrikErrorKind.forbidden;
          retryAfter = null;
        case 404:
          kind = HenrikErrorKind.notFound;
          retryAfter = null;
        case 429:
          kind = HenrikErrorKind.rateLimited;
          // 读 Retry-After (秒); 没有则读 X-RateLimit-Reset (unix 时间戳) 推算.
          retryAfter = _parseRetryAfter(res.headers);
        default:
          kind = HenrikErrorKind.server;
          retryAfter = null;
      }
      if (res.statusCode >= 500 && attempts < maxAttempts) continue;
      lastDiag = NetworkDiag(
        endpoint: endpoint,
        durationMs: ms,
        attempts: attempts,
        kind: kind,
        statusCode: res.statusCode,
        detail: 'HTTP ${res.statusCode}',
      );
      throw HenrikException(
        kind,
        'HTTP ${res.statusCode}${retryAfter != null ? ' (retry after ${retryAfter}s)' : ''}',
        retryAfterSeconds: retryAfter,
        statusCode: res.statusCode,
        durationMs: ms,
        attempts: attempts,
      );
    }
  }

  /// 后端代理: 把 Henrik 路径映射为后端 /api/v1/query 的白名单 endpoint.
  /// 后端只接受 account / mmr / matches / match / content, 其它路径拒绝.
  Map<String, dynamic>? _backendBodyFor(
      String path, Map<String, String>? query) {
    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    // seg[0] 为 v1/v2/v3.
    if (seg.length >= 4 && seg[1] == 'account') {
      return {
        'endpoint': 'account',
        'riotName': Uri.decodeComponent(seg[2]),
        'riotTag': Uri.decodeComponent(seg[3]),
      };
    }
    if (seg.length >= 5 && seg[1] == 'mmr') {
      return {
        'endpoint': 'mmr',
        'affinity': seg[2],
        'riotName': Uri.decodeComponent(seg[3]),
        'riotTag': Uri.decodeComponent(seg[4]),
      };
    }
    if (seg.length >= 5 && seg[1] == 'matches') {
      // v4: [v4, matches, affinity, platform, name, tag];
      // v3 (旧路径兜底): [v3, matches, affinity, name, tag].
      // start 透传给后端 (v4 分页偏移); size 默认 10 (v4 上限).
      final isV4 = seg.length >= 6;
      return {
        'endpoint': 'matches',
        'affinity': seg[2],
        'riotName': Uri.decodeComponent(seg[isV4 ? 4 : 3]),
        'riotTag': Uri.decodeComponent(seg[isV4 ? 5 : 4]),
        'size': int.tryParse(query?['size'] ?? '10') ?? 10,
        'start': int.tryParse(query?['start'] ?? '0') ?? 0,
      };
    }
    if (seg.length >= 3 && seg[1] == 'match') {
      return {
        'endpoint': 'match',
        'matchId': Uri.decodeComponent(seg[2]),
      };
    }
    if (seg.length >= 2 && seg[1] == 'content') {
      return {
        'endpoint': 'content',
        'locale': query?['locale'] ?? 'en-US',
      };
    }
    return null;
  }

  /// 经后端代理查询: POST {baseUrl}/api/v1/query.
  /// 后端返回 {data: <Henrik 完整响应体>}; 这里返回 Henrik 响应体本身,
  /// 与直连 _get 的返回约定一致. 后端错误码映射 (v1.4.10):
  /// 401 -> unauthorized (未登录/Token 失效), 403 免费次数用完
  /// (FREE_DAILY_*) -> rateLimited, 403 守卫拒绝
  /// (COMPLETED_LOOKUP_REQUIRED) -> forbidden, 404 -> notFound,
  /// 429 -> rateLimited (带 Retry-After), 503 未配 Key -> server.
  /// 调用方判断回退一律按 statusCode == 403, 不按 kind 判断.
  Future<Map<String, dynamic>> _getViaBackend(String path,
      {Map<String, String>? query}) async {
    final body = _backendBodyFor(path, query);
    if (body == null) {
      throw const HenrikException(
          HenrikErrorKind.server, 'Unsupported path for backend proxy');
    }
    return _postQueryBody(body, 'POST /api/v1/query (${body['endpoint']})');
  }

  /// 向后端 /api/v1/query 直发一次附属查询 (body 已是后端白名单格式).
  /// _getViaBackend 与 by-puuid 系列共用同一实现: 同样的 Token 刷新、
  /// 重试、错误映射与诊断记录, 行为完全一致.
  Future<Map<String, dynamic>> _postQueryBody(
      Map<String, dynamic> body, String endpoint) async {
    if (backendToken == null || backendToken!.trim().isEmpty) {
      throw const HenrikException(HenrikErrorKind.unauthorized,
          'Backend login required (no user token)');
    }
    final base = backendBaseUrl!.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/query');
    // 2.1.3: 每次查询 POST 都带 server (目前恒为 'gl'); 原 body 不动,
    // 只在编码时合并, 调用方传入的 Map 不被修改.
    final requestBody = {...body, 'server': server};
    final stopwatch = Stopwatch()..start();
    // 本次请求实际用的 Token: 401 刷新后换新值重试, 其余逻辑不变.
    var token = backendToken!.trim();
    var refreshed = false;
    var attempts = 0;
    while (true) {
      attempts++;
      http.Response res;
      try {
        res = await _client
            .post(uri,
                headers: {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                  'Authorization': 'Bearer $token',
                },
                body: jsonEncode(requestBody))
            .timeout(requestTimeout);
      } catch (e) {
        final kind = classifyError(e);
        if (attempts < maxAttempts) continue;
        final ms = stopwatch.elapsedMilliseconds;
        lastDiag = NetworkDiag(
          endpoint: endpoint,
          durationMs: ms,
          attempts: attempts,
          kind: kind,
          detail: _shortDetail(e),
        );
        throw HenrikException(kind, _shortDetail(e),
            durationMs: ms, attempts: attempts);
      }
      final ms = stopwatch.elapsedMilliseconds;
      if (res.statusCode == 200) {
        lastDiag = NetworkDiag(
          endpoint: endpoint,
          durationMs: ms,
          attempts: attempts,
          statusCode: 200,
        );
        final dynamic decodedRaw;
        try {
          // v1.4.6: 同 _get, 非 JSON 响应转 HenrikException.
          decodedRaw = jsonDecode(res.body);
        } on FormatException {
          throw HenrikException(HenrikErrorKind.server, 'Bad JSON',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        if (decodedRaw is! Map<String, dynamic>) {
          throw HenrikException(HenrikErrorKind.server, 'Bad response',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        final decoded = decodedRaw;
        final data = decoded['data'];
        if (data is! Map<String, dynamic>) {
          throw HenrikException(HenrikErrorKind.server, 'Bad response',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        if (data['status'] is int && data['status'] != 200) {
          throw HenrikException(
              HenrikErrorKind.server, 'API status ${data['status']}',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        return data;
      }
      // 401 (access token 15 分钟过期): 刷新一次并用新 Token 重试,
      // 仅一次; 刷新失败时走下面原有 401 逻辑 (unauthorized).
      if (res.statusCode == 401 && !refreshed && onRefreshToken != null) {
        final fresh = await onRefreshToken!();
        if (fresh != null && fresh.isNotEmpty) {
          token = fresh;
          refreshed = true;
          continue;
        }
      }
      final code = () {
        try {
          final d = jsonDecode(res.body);
          if (d is Map<String, dynamic>) return d['error']?.toString();
        } catch (_) {}
        return null;
      }();
      final HenrikErrorKind kind;
      final int? retryAfter;
      switch (res.statusCode) {
        case 401:
          kind = HenrikErrorKind.unauthorized;
          retryAfter = null;
        case 403:
          // v1.4.10: 403 不再一律冒充限流 — 免费次数用完
          // (FREE_DAILY_*) 仍算限流 (UI 按 FREE_DAILY 显示配额文案);
          // 守卫拒绝 (COMPLETED_LOOKUP_REQUIRED 等) 是权限问题,
          // 归 forbidden, 界面显示「需要先完整查询一次」.
          kind = (code != null && code.contains('FREE_DAILY'))
              ? HenrikErrorKind.rateLimited
              : HenrikErrorKind.forbidden;
          retryAfter = null;
        case 404:
          kind = HenrikErrorKind.notFound;
          retryAfter = null;
        case 429:
          kind = HenrikErrorKind.rateLimited;
          retryAfter = _parseRetryAfter(res.headers);
        default:
          // 2.1.0: Henrik 数据服务故障 (后端 HENRIK_DOWN 等) 单独
          // 归类, 界面显示友好提示; 其它 5xx/未知状态仍归 server.
          kind = isHenrikDown(code, res.statusCode)
              ? HenrikErrorKind.serviceDown
              : HenrikErrorKind.server;
          retryAfter = null;
      }
      if (res.statusCode >= 500 && attempts < maxAttempts) continue;
      lastDiag = NetworkDiag(
        endpoint: endpoint,
        durationMs: ms,
        attempts: attempts,
        kind: kind,
        statusCode: res.statusCode,
        detail: 'HTTP ${res.statusCode}${code != null ? ' $code' : ''}',
      );
      throw HenrikException(
        kind,
        'HTTP ${res.statusCode}${code != null ? ' ($code)' : ''}${retryAfter != null ? ' (retry after ${retryAfter}s)' : ''}',
        retryAfterSeconds: retryAfter,
        statusCode: res.statusCode,
        durationMs: ms,
        attempts: attempts,
      );
    }
  }

  /// HTTP 状态码 -> 错误种类 (后端认证类请求共用, 与 _requestBackend
  /// 内的 switch 一致; 401 在调用点已由 _authedWithRefresh 处理过).
  static HenrikErrorKind _kindForStatus(int status) => switch (status) {
        401 => HenrikErrorKind.unauthorized,
        403 => HenrikErrorKind.forbidden,
        404 => HenrikErrorKind.notFound,
        429 => HenrikErrorKind.rateLimited,
        _ => HenrikErrorKind.server,
      };

  /// 解析 429 的等待秒数: Retry-After 优先, 否则 X-RateLimit-Reset.
  static int? _parseRetryAfter(Map<String, String> headers) {
    final direct = int.tryParse(
        headers['retry-after'] ?? headers['Retry-After'] ?? '');
    if (direct != null) return direct;
    final reset = int.tryParse(headers['x-ratelimit-reset'] ??
        headers['X-RateLimit-Reset'] ??
        '');
    if (reset == null) return null;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = reset - nowSec;
    return diff > 0 ? diff : 0;
  }

  /// 一次性后端认证请求 401 时刷新 Token 重试一次 (仅限后端认证请求).
  /// 刷新失败或重试仍 401 时返回原响应, 调用方按原有逻辑处理
  /// (401 -> unauthorized, 其余不变). 直连 Henrik 请求不用它.
  Future<http.Response> _authedWithRefresh(
      Future<http.Response> Function(String token) send) async {
    final first = await send(backendToken!.trim());
    if (first.statusCode != 401 || onRefreshToken == null) return first;
    final fresh = await onRefreshToken!();
    if (fresh == null || fresh.isEmpty) return first;
    return send(fresh);
  }

  /// GET /api/v1/users/me/membership — 后端返回的剩余次数 (后端代理模式).
  /// 免费: remaining 为今日还可查询次数 (每天 5 次完整查询, 北京时间
  /// 00:00 重置); PRO: remaining 为 null (不限次).
  /// 401 时自动刷新 Token 重试一次; 任何失败仍返回 null (不阻塞查询).
  Future<MembershipQuota?> fetchMembership() async {
    if (!useBackend ||
        backendToken == null ||
        backendToken!.trim().isEmpty) {
      return null;
    }
    final base = backendBaseUrl!.trim().replaceAll(RegExp(r'/+$'), '');
    try {
      final res = await _authedWithRefresh((token) => _client
          .get(Uri.parse('$base/api/v1/users/me/membership'), headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          })
          .timeout(requestTimeout));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return MembershipQuota.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// GET /api/v1/users/me/follows — 后端关注列表 (后端 1.2.8).
  /// 未登录时返回 null; 失败 (含 401) 同样返回 null, 调用方回退本机缓存.
  Future<List<Follow>?> fetchFollows() async {
    if (!_backendAuthed) return null;
    try {
      final res = await _authedWithRefresh((token) => _client
          .get(Uri.parse('$_backendBase/api/v1/users/me/follows'), headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          })
          .timeout(requestTimeout));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final raw = decoded['follows'] as List<dynamic>? ?? [];
      return raw
          .map((e) => Follow.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return null;
    }
  }

  /// POST /api/v1/users/me/follows — 新增关注 (后端 1.2.8).
  /// 后端幂等: 同一 Riot ID + 赛区重复添加返回已有行 (不抛错).
  /// 成功返回该行; 400 (Riot ID/赛区非法) 抛 HenrikException.
  /// 401 时自动刷新 Token 重试一次.
  Future<Follow> addFollow({
    required String riotName,
    required String riotTag,
    String affinity = 'ap',
    String? puuid,
  }) async {
    if (!_backendAuthed) {
      throw const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
    }
    final res = await _authedWithRefresh((token) => _client
        .post(Uri.parse('$_backendBase/api/v1/users/me/follows'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'riotName': riotName,
              'riotTag': riotTag,
              'affinity': affinity,
              if (puuid != null && puuid.isNotEmpty) 'puuid': puuid,
            }))
        .timeout(requestTimeout));
    final decoded = jsonDecode(res.body);
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw HenrikException(_kindForStatus(res.statusCode),
          'Add follow failed (HTTP ${res.statusCode})',
          statusCode: res.statusCode);
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['follow'] is! Map<String, dynamic>) {
      throw const HenrikException(
          HenrikErrorKind.server, 'Bad follow response');
    }
    return Follow.fromJson(decoded['follow'] as Map<String, dynamic>);
  }

  /// DELETE /api/v1/users/me/follows/{id} — 删除一条关注 (后端 1.2.8).
  /// 成功返回 true; 404 (无此行或不是本人的) 返回 false, 不抛错.
  /// 其余失败抛 HenrikException. 401 时自动刷新 Token 重试一次.
  Future<bool> removeFollow(String id) async {
    if (!_backendAuthed) {
      throw const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
    }
    final res = await _authedWithRefresh((token) => _client.delete(
            Uri.parse('$_backendBase/api/v1/users/me/follows/${Uri.encodeComponent(id)}'),
            headers: {
              'Accept': 'application/json',
              'Authorization': 'Bearer $token',
            }).timeout(requestTimeout));
    if (res.statusCode == 200) return true;
    if (res.statusCode == 404) return false;
    throw HenrikException(_kindForStatus(res.statusCode),
        'Remove follow failed (HTTP ${res.statusCode})',
        statusCode: res.statusCode);
  }

  /// PATCH /api/v1/users/me/follows/{id}/favorite — 收藏 / 取消收藏
  /// (H1 2.0.0): 标记存在 follows 行上, 换机登录后仍在.
  /// 成功返回更新后的行; 404 (无此行或不是本人的) 返回 null, 不抛错.
  /// 其余失败抛 HenrikException. 401 时自动刷新 Token 重试一次.
  Future<Follow?> setFavorite(String id, bool isFavorite) async {
    if (!_backendAuthed) {
      throw const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
    }
    final res = await _authedWithRefresh((token) => _client.patch(
            Uri.parse(
                '$_backendBase/api/v1/users/me/follows/${Uri.encodeComponent(id)}/favorite'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'isFavorite': isFavorite})).timeout(requestTimeout));
    if (res.statusCode == 200) {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic> &&
          decoded['follow'] is Map<String, dynamic>) {
        return Follow.fromJson(decoded['follow'] as Map<String, dynamic>);
      }
      throw const HenrikException(
          HenrikErrorKind.server, 'Bad favorite response');
    }
    if (res.statusCode == 404) return null;
    throw HenrikException(_kindForStatus(res.statusCode),
        'Set favorite failed (HTTP ${res.statusCode})',
        statusCode: res.statusCode);
  }

  /// GET /api/v1/me/binding — 查我的绑定 (后端 1.3.0, 契约第 1 条).
  /// 未绑定时返回 null (后端返回 { "binding": null }, 不是错误).
  /// 未登录返回 null; 其它失败 (含 401) 抛 GameBindingException,
  /// 调用方据此显示「拉取失败, 点刷新重试」, 不把失败当成未绑定.
  Future<GameBinding?> fetchGameBinding() async {
    if (!_backendAuthed) return null;
    final res = await _authedWithRefresh((token) => _client
        .get(Uri.parse('$_backendBase/api/v1/me/binding'), headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        })
        .timeout(requestTimeout));
    if (res.statusCode != 200) throw _bindingError(res);
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) {
      throw const GameBindingException('BAD_RESPONSE', 200);
    }
    final b = decoded['binding'];
    if (b == null) return null;
    if (b is! Map<String, dynamic>) {
      throw const GameBindingException('BAD_RESPONSE', 200);
    }
    return GameBinding.fromJson(b);
  }

  /// POST /api/v1/me/binding — 绑定游戏账号 (后端 1.3.0, 契约第 2 条).
  /// password 为软件账号密码 (重新认证用, 必填), 绝不是游戏密码;
  /// 请求体里绝不出现 gamePassword / riotPassword 字段.
  /// 首次绑定 201、重新绑定 200 (rebound=true, 旧绑定被替换).
  /// 失败时按后端 error 码抛 GameBindingException (见契约错误码表).
  /// 401 时自动刷新 Token 重试一次.
  Future<({GameBinding binding, bool rebound})> bindGameAccount({
    required String riotName,
    required String riotTag,
    String affinity = 'ap',
    required String password,
  }) async {
    if (!_backendAuthed) {
      throw const GameBindingException('UNAUTHORIZED', 401);
    }
    final res = await _authedWithRefresh((token) => _client
        .post(Uri.parse('$_backendBase/api/v1/me/binding'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'riotName': riotName,
              'riotTag': riotTag,
              'affinity': affinity,
              'password': password,
            }))
        .timeout(requestTimeout));
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw _bindingError(res);
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic> ||
        decoded['binding'] is! Map<String, dynamic>) {
      throw const GameBindingException(
          'BAD_RESPONSE', 200);
    }
    return (
      binding:
          GameBinding.fromJson(decoded['binding'] as Map<String, dynamic>),
      rebound: decoded['rebound'] == true,
    );
  }

  /// DELETE /api/v1/me/binding — 解绑 (后端 1.3.0, 契约第 3 条).
  /// 请求体 { password } 为软件账号密码 (重新认证用), 绝不是游戏密码.
  /// 成功 200 不返回内容; 401 密码不正确 (绑定保留)、404 当前无绑定、
  /// 400 缺 password, 均按后端 error 码抛 GameBindingException.
  /// 401 时自动刷新 Token 重试一次.
  Future<void> unbindGameAccount({required String password}) async {
    if (!_backendAuthed) {
      throw const GameBindingException('UNAUTHORIZED', 401);
    }
    final res = await _authedWithRefresh((token) => _client
        .delete(
          Uri.parse('$_backendBase/api/v1/me/binding'),
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({'password': password}),
        )
        .timeout(requestTimeout));
    if (res.statusCode == 200) return;
    throw _bindingError(res);
  }

  /// 从绑定接口的失败响应里取出后端 error 码 (解析失败时按状态码兜底).
  GameBindingException _bindingError(http.Response res) {
    String? code;
    int? retryAfter;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        code = decoded['error']?.toString();
        final ra = decoded['retryAfterSeconds'];
        if (ra is num) retryAfter = ra.toInt();
      }
    } catch (_) {
      // 体不是 JSON 时按状态码兜底, 不抛解析错误.
    }
    retryAfter ??= _parseRetryAfter(res.headers);
    return GameBindingException(
      code ?? _bindingCodeForStatus(res.statusCode),
      res.statusCode,
      retryAfterSeconds: retryAfter,
    );
  }

  static String _bindingCodeForStatus(int status) {
    switch (status) {
      case 400:
        return 'VALIDATION_ERROR';
      case 401:
        return 'UNAUTHORIZED';
      case 403:
        return 'FORBIDDEN';
      case 404:
        return 'NOT_FOUND';
      case 409:
        return 'PUUID_ALREADY_BOUND';
      case 429:
        return 'RATE_LIMITED';
      case 502:
        return 'UPSTREAM_ERROR';
      default:
        return 'UNKNOWN';
    }
  }

// ---- 消息通知收件箱 (2.0.0 E) ----
// GET /api/v1/me/notifications?limit=&offset= (个人通知 + 系统公告);
// POST /api/v1/me/notifications/:id/read; DELETE 同上.
// 未登录返回空结果 (不抛); 其它失败 (含 401) 抛 HenrikException,
// 调用方据此显示加载失败, 不把失败当成空收件箱.
Future<NotificationsResult> fetchNotifications(
    {int limit = 20, int offset = 0}) async {
  if (!_backendAuthed) {
    return const NotificationsResult(
        notifications: [], announcements: [], unreadCount: 0, total: 0);
  }
  final res = await _authedWithRefresh((token) => _client
      .get(
          Uri.parse('$_backendBase/api/v1/me/notifications')
              .replace(queryParameters: {
            'limit': '$limit',
            'offset': '$offset',
          }),
          headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          })
      .timeout(requestTimeout));
  if (res.statusCode != 200) {
    throw HenrikException(_kindForStatus(res.statusCode),
        'Fetch notifications failed (HTTP ${res.statusCode})',
        statusCode: res.statusCode);
  }
  final decoded = jsonDecode(res.body);
  if (decoded is! Map<String, dynamic>) {
    throw const HenrikException(
        HenrikErrorKind.server, 'Bad notifications response');
  }
  return NotificationsResult.fromJson(decoded);
}

/// POST /api/v1/me/notifications/:id/read — 标为已读 (幂等).
/// 404 (不存在或不是我的) 抛 notFound; 未登录抛 unauthorized.
Future<AppNotification> markNotificationRead(String id) async {
  if (!_backendAuthed) {
    throw const HenrikException(
        HenrikErrorKind.unauthorized, 'Backend login required');
  }
  final res = await _authedWithRefresh((token) => _client
      .post(
          Uri.parse(
              '$_backendBase/api/v1/me/notifications/${Uri.encodeComponent(id)}/read'),
          headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          })
      .timeout(requestTimeout));
  if (res.statusCode != 200) {
    throw HenrikException(_kindForStatus(res.statusCode),
        'Mark notification read failed (HTTP ${res.statusCode})',
        statusCode: res.statusCode);
  }
  final decoded = jsonDecode(res.body);
  final n = (decoded as Map<String, dynamic>)['notification'];
  if (n is! Map<String, dynamic>) {
    throw const HenrikException(
        HenrikErrorKind.server, 'Bad notification response');
  }
  return AppNotification.fromJson(n);
}

/// DELETE /api/v1/me/notifications/:id — 删除一条我的通知.
/// 成功返回 true; 404 返回 false (不存在或不是我的); 其它失败抛错.
Future<bool> deleteNotification(String id) async {
  if (!_backendAuthed) {
    throw const HenrikException(
        HenrikErrorKind.unauthorized, 'Backend login required');
  }
  final res = await _authedWithRefresh((token) => _client
      .delete(
          Uri.parse(
              '$_backendBase/api/v1/me/notifications/${Uri.encodeComponent(id)}'),
          headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          })
      .timeout(requestTimeout));
  if (res.statusCode == 200) return true;
  if (res.statusCode == 404) return false;
  throw HenrikException(_kindForStatus(res.statusCode),
      'Delete notification failed (HTTP ${res.statusCode})',
      statusCode: res.statusCode);
}

// ---- 排行榜 v1.4.8 (V2.0 排行榜模块) ----
  // GET /api/v1/leaderboard/{region} 读后端快照 (每赛区前 500 名),
  // 不扣配额、不直连 Henrik. status 'syncing' 表示该区尚无快照
  // (首次同步中), 客户端显示"排行榜同步中, 请稍后再试".
  Future<LeaderboardSnapshot?> fetchLeaderboard(String region) async {
    if (!_backendAuthed) return null;
    try {
      final res = await _authedWithRefresh((token) => _client
          .get(
              Uri.parse(
                  '$_backendBase/api/v1/leaderboard/${Uri.encodeComponent(region)}'),
              headers: {
                'Accept': 'application/json',
                'Authorization': 'Bearer $token',
              }).timeout(requestTimeout));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return LeaderboardSnapshot.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// GET /api/v1/leaderboard/{region}/search?q= — 在已载入的快照内
  /// 按 Riot ID 子字串搜寻 (大小写不敏感), 不扣配额. 失败返回 null.
  Future<List<LeaderboardEntry>?> searchLeaderboard(
      String region, String query) async {
    if (!_backendAuthed) return null;
    try {
      final res = await _authedWithRefresh((token) => _client
          .get(
              Uri.parse(
                  '$_backendBase/api/v1/leaderboard/${Uri.encodeComponent(region)}/search')
              .replace(queryParameters: {'q': query}),
              headers: {
                'Accept': 'application/json',
                'Authorization': 'Bearer $token',
              }).timeout(requestTimeout));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final raw = decoded['players'] as List<dynamic>? ?? [];
      return raw
          .map((e) => LeaderboardEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return null;
    }
  }

  // ---- 会员系统 v1.3 (契约 §1.3-1.4) ----
  // 价格、有效期、联系方式一律来自后端; 销售关闭时下单返回 503.

  String get _backendBase =>
      backendBaseUrl!.trim().replaceAll(RegExp(r'/+$'), '');

  bool get _backendAuthed =>
      useBackend &&
      backendToken != null &&
      backendToken!.trim().isNotEmpty;

  /// GET /api/v1/membership-plans (公开, 无需登录).
  /// 只返回 enabled=true 的套餐. 未配置后端时返回 null.
  Future<MembershipPlansResult?> fetchMembershipPlans() async {
    if (!useBackend) return null;
    try {
      final res = await _client
          .get(Uri.parse('$_backendBase/api/v1/membership-plans'),
              headers: {'Accept': 'application/json'})
          .timeout(requestTimeout);
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      return MembershipPlansResult.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// GET /api/v1/contact-methods (公开, 无需登录).
  /// 顺序固定 discord -> wechat -> qq. 未配置后端时返回 null.
  Future<List<ContactMethod>?> fetchContactMethods() async {
    if (!useBackend) return null;
    try {
      final res = await _client
          .get(Uri.parse('$_backendBase/api/v1/contact-methods'),
              headers: {'Accept': 'application/json'})
          .timeout(requestTimeout);
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final raw = decoded['contacts'] as List<dynamic>? ?? [];
      final contacts = raw
          .map((e) => ContactMethod.fromJson(e as Map<String, dynamic>))
          .toList();
      return sortContacts(contacts);
    } catch (_) {
      return null;
    }
  }

  /// POST /api/v1/orders (需登录).
  /// 成功 201 返回订单 (含 applicationNo, 如 VIP-20261203-XXXXXX).
  /// 销售关闭时后端返回 503 VIP_SALES_DISABLED; 套餐非法/停用 400.
  /// 金额由服务端按套餐表取, 客户端不传金额.
  /// 失败时抛 HenrikException (statusCode 带真实 HTTP 状态).
  /// 401 时自动刷新 Token 重试一次.
  Future<VipOrder> submitOrder({
    required String planCode,
    required String paymentMethod, // 'alipay' | 'wechat'
    String? paymentRef,
    String? riotId,
  }) async {
    if (!_backendAuthed) {
      throw const HenrikException(
          HenrikErrorKind.unauthorized, 'Backend login required');
    }
    final res = await _authedWithRefresh((token) => _client
        .post(Uri.parse('$_backendBase/api/v1/orders'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'planCode': planCode,
              'paymentMethod': paymentMethod,
              if (paymentRef != null && paymentRef.trim().isNotEmpty)
                'paymentRef': paymentRef.trim(),
              if (riotId != null && riotId.trim().isNotEmpty)
                'riotId': riotId.trim(),
            }))
        .timeout(requestTimeout));
    final decoded = _decodeJsonOrNull(res.body);
    if (res.statusCode == 201 && decoded != null) {
      return VipOrder.fromJson(decoded);
    }
    final code = decoded?['error']?.toString();
    throw HenrikException(
      res.statusCode == 503
          ? HenrikErrorKind.server
          : res.statusCode == 401
              ? HenrikErrorKind.unauthorized
              : HenrikErrorKind.server,
      code ?? 'HTTP ${res.statusCode}',
      statusCode: res.statusCode,
    );
  }

  /// GET /api/v1/users/me/orders (需登录): 我的申请列表.
  /// 401 时自动刷新 Token 重试一次; 任何失败仍返回空列表.
  Future<List<VipOrder>> fetchMyOrders() async {
    if (!_backendAuthed) return [];
    try {
      final res = await _authedWithRefresh((token) => _client
          .get(Uri.parse('$_backendBase/api/v1/users/me/orders'), headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $token',
          })
          .timeout(requestTimeout));
      if (res.statusCode != 200) return [];
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return [];
      final raw = decoded['orders'] as List<dynamic>? ??
          (decoded['data'] as List<dynamic>?) ??
          [];
      return raw
          .map((e) => VipOrder.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Map<String, dynamic>? _decodeJsonOrNull(String body) {
    try {
      final d = jsonDecode(body);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  /// 一次完整查询 (走 POST /api/v1/query/complete).
  ///
  /// 计次口径 (用户 2026-12-03 09:49 正式决定, 2026-12-03 10:00 最终锁定):
  /// - 新查询 (refresh=false): 用户主动发起一次完整查询, 成功后后端扣
  ///   1 次 (无论后端内部调了几次 API); 失败不扣次.
  /// - 刷新 (refresh=true): 读已完成的查询结果, 不扣次, 后端不调 Henrik.
  /// v1.2 正式版: 未配置后端时直接拒绝, 不回落直连. 直连路径只在
  /// 开发者测试模式 (directModeEnabled=true) 下可用, 且无服务端计次.
  Future<CompleteLookupResult> lookupComplete(String name, String tag,
      String affinity, {bool refresh = false}) async {
    if (useBackend) {
      return _lookupCompleteViaBackend(name, tag, affinity,
          refresh: refresh);
    }
    if (!directModeEnabled) {
      throw const HenrikException(
          HenrikErrorKind.noKey, 'Backend required (backend-only build)');
    }
    var prof = await getAccount(name, tag);
    try {
      prof = await getMmr(prof, affinity, name, tag);
    } on HenrikException catch (e) {
      // Phase 5 (截图问题 8): MMR 404 = 无段位记录, 显示「未定级」;
      // 其它失败仍记为暂无数据, 不阻塞主流程.
      if (e.statusCode == 404) prof = prof.withMmrUnranked();
    } catch (_) {
      // MMR 失败不阻塞主流程: 段位记为暂无数据, 其余继续.
    }
    final list = await getMatches(affinity, name, tag,
        size: 10, puuid: prof.puuid.isEmpty ? null : prof.puuid);
    return CompleteLookupResult(
        profile: prof,
        matches: list,
        cached: false,
        cacheStale: false,
        cacheAgeMs: 0,
        updatedAt: DateTime.now());
  }

  /// 幂等键 (Phase 5): 微秒时间戳 + 随机数, 一次调用内唯一;
  /// 不依赖 uuid 包. 后端用 (user_id, key) 去重, 碰撞概率可忽略.
  static String _newIdempotencyKey() {
    final r = Random();
    final rand = List.generate(4, (_) => r.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')).join();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}-$rand';
  }

  Future<CompleteLookupResult> _lookupCompleteViaBackend(String name,
      String tag, String affinity, {bool refresh = false}) async {
    if (backendToken == null || backendToken!.trim().isEmpty) {
      throw const HenrikException(HenrikErrorKind.unauthorized,
          'Backend login required (no user token)');
    }
    // Phase 5: 每次主动查询带一个幂等键 (同一次调用内重试共用同一键,
    // 刷新不带键); 后端用它去重 — 客户端重试 (401 刷新、5xx、断网)
    // 不会重复扣次. 每次新查询生成新键, 同一天内特意重查同一人仍扣 1 次.
    final idempotencyKey = refresh ? null : _newIdempotencyKey();
    final base = backendBaseUrl!.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/v1/query/complete');
    final endpoint = 'POST /api/v1/query/complete${refresh ? ' (refresh)' : ''}';
    final stopwatch = Stopwatch()..start();
    // 本次请求实际用的 Token: 401 刷新后换新值重试, 其余逻辑不变.
    var token = backendToken!.trim();
    var refreshed = false;
    var attempts = 0;
    while (true) {
      attempts++;
      http.Response res;
      try {
        res = await _client
            .post(uri,
                headers: {
                  'Content-Type': 'application/json',
                  'Accept': 'application/json',
                  'Authorization': 'Bearer $token',
                },
                body: jsonEncode({
                  'riotName': name,
                  'riotTag': tag,
                  'affinity': affinity,
                  // 2.1.3: 服务器 (目前恒为 'gl' 国际服), GL 请求除
                  // 多出此字段外与之前完全一致.
                  'server': server,
                  'refresh': refresh,
                  if (idempotencyKey != null)
                    'idempotencyKey': idempotencyKey,
                }))
            .timeout(requestTimeout);
      } catch (e) {
        final kind = classifyError(e);
        if (attempts < maxAttempts) continue;
        final ms = stopwatch.elapsedMilliseconds;
        lastDiag = NetworkDiag(
          endpoint: endpoint,
          durationMs: ms,
          attempts: attempts,
          kind: kind,
          detail: _shortDetail(e),
        );
        throw HenrikException(kind, _shortDetail(e),
            durationMs: ms, attempts: attempts);
      }
      final ms = stopwatch.elapsedMilliseconds;
      if (res.statusCode == 200) {
        lastDiag = NetworkDiag(
          endpoint: endpoint,
          durationMs: ms,
          attempts: attempts,
          statusCode: 200,
        );
        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) {
          throw HenrikException(HenrikErrorKind.server, 'Bad response',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
        final data = decoded['data'] as Map<String, dynamic>? ?? {};
        final quotaJson = decoded['membership'] as Map<String, dynamic>?;
        final quota =
            quotaJson == null ? null : MembershipQuota.fromJson(quotaJson);
        final cached = decoded['cached'] == true;
        // 后端聚合格式: {account, mmr, matches, mmrUnavailable}.
        final accountJson = data['account'] as Map<String, dynamic>? ?? {};
        var prof = PlayerProfile.fromAccountJson(accountJson);
        final mmrJson = data['mmr'];
        if (mmrJson is Map<String, dynamic>) {
          prof = prof.withMmr(mmrJson);
        } else if (data['mmrUnranked'] == true) {
          // Phase 5 (截图问题 8): 后端明确说该玩家无段位记录
          // (MMR 404) — 显示「未定级」, 而不是「暂无数据」.
          prof = prof.withMmrUnranked();
        }
        final matchesJson = data['matches'];
        final list = matchesJson is Map<String, dynamic>
            ? parseMatches(matchesJson, name, tag)
            : <MatchSummary>[];
        // v1.4.6: 后端返回的 updatedAt (completed_lookups.updated_at),
        // 即这份数据的实际拉取时间; 解析失败则为 null (不显示, 不编造).
        final updatedAtRaw = decoded['updatedAt'];
        final updatedAt = updatedAtRaw is String
            ? DateTime.tryParse(updatedAtRaw)
            : null;
        return CompleteLookupResult(
            profile: prof,
            matches: list,
            cached: cached,
            quota: quota,
            cacheStale: decoded['cacheStale'] == true,
            cacheAgeMs: decoded['cacheAgeMs'] is num
                ? (decoded['cacheAgeMs'] as num).toInt()
                : 0,
            updatedAt: updatedAt);
      }
      // 401 (access token 15 分钟过期): 刷新一次并用新 Token 重试,
      // 仅一次; 刷新失败时走下面原有 401 逻辑 (unauthorized).
      if (res.statusCode == 401 && !refreshed && onRefreshToken != null) {
        final fresh = await onRefreshToken!();
        if (fresh != null && fresh.isNotEmpty) {
          token = fresh;
          refreshed = true;
          continue;
        }
      }
      final code = () {
        try {
          final d = jsonDecode(res.body);
          if (d is Map<String, dynamic>) return d['error']?.toString();
        } catch (_) {}
        return null;
      }();
      final HenrikErrorKind kind;
      final int? retryAfter;
      switch (res.statusCode) {
        case 401:
          kind = HenrikErrorKind.unauthorized;
          retryAfter = null;
        case 403:
          // v1.4.10: 同 _postQueryBody — 免费次数用完 (FREE_DAILY_*)
          // 仍算限流; 守卫拒绝 (COMPLETED_LOOKUP_REQUIRED) 归 forbidden.
          kind = (code != null && code.contains('FREE_DAILY'))
              ? HenrikErrorKind.rateLimited
              : HenrikErrorKind.forbidden;
          retryAfter = null;
        case 404:
          kind = HenrikErrorKind.notFound;
          retryAfter = null;
        case 429:
          kind = HenrikErrorKind.rateLimited;
          retryAfter = _parseRetryAfter(res.headers);
        default:
          // 2.1.0: Henrik 数据服务故障 (后端 HENRIK_DOWN 等) 单独
          // 归类, 界面显示友好提示; 其它 5xx/未知状态仍归 server.
          kind = isHenrikDown(code, res.statusCode)
              ? HenrikErrorKind.serviceDown
              : HenrikErrorKind.server;
          retryAfter = null;
      }
      if (res.statusCode >= 500 && attempts < maxAttempts) continue;
      lastDiag = NetworkDiag(
        endpoint: endpoint,
        durationMs: ms,
        attempts: attempts,
        kind: kind,
        statusCode: res.statusCode,
        detail: 'HTTP ${res.statusCode}${code != null ? ' $code' : ''}',
      );
      throw HenrikException(
        kind,
        'HTTP ${res.statusCode}${code != null ? ' ($code)' : ''}${retryAfter != null ? ' (retry after ${retryAfter}s)' : ''}',
        retryAfterSeconds: retryAfter,
        statusCode: res.statusCode,
        durationMs: ms,
        attempts: attempts,
      );
    }
  }

  /// H2 (2.0.0): 向后端 /api/v1/users/* 直发一次带用户 token 的请求.
  /// 后端只接受 JSON (反馈) 或 image/* 原始字节 (截图), 不走
  /// /api/v1/query 代理; 401 时用 onRefreshToken 刷新一次后重试.
  /// 非 2xx 按后端 code 映射成 HenrikException, 不造假成功.
  Future<http.Response> _callUsersApi(
    String method,
    String path, {
    Map<String, dynamic>? jsonBody,
    List<int>? rawBody,
    String? contentType,
  }) async {
    if (backendToken == null || backendToken!.trim().isEmpty) {
      throw const HenrikException(HenrikErrorKind.unauthorized,
          'Backend login required (no user token)');
    }
    final base = backendBaseUrl!.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base$path');
    var token = backendToken!.trim();
    var refreshed = false;
    while (true) {
      http.Response res;
      try {
        final headers = <String, String>{
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        };
        if (jsonBody != null) {
          headers['Content-Type'] = 'application/json';
          res = method == 'POST'
              ? await _client.post(uri, headers: headers, body: jsonEncode(jsonBody)).timeout(requestTimeout)
              : await _client.patch(uri, headers: headers, body: jsonEncode(jsonBody)).timeout(requestTimeout);
        } else if (method == 'GET') {
          res = await _client.get(uri, headers: headers).timeout(requestTimeout);
        } else {
          headers['Content-Type'] = contentType ?? 'application/octet-stream';
          res = await _client.post(uri, headers: headers, body: rawBody ?? []).timeout(requestTimeout);
        }
      } catch (e) {
        throw HenrikException(classifyError(e), _shortDetail(e));
      }
      if (res.statusCode == 401 && !refreshed && onRefreshToken != null) {
        final next = await onRefreshToken!();
        if (next != null && next.trim().isNotEmpty) {
          token = next.trim();
          refreshed = true;
          continue;
        }
      }
      if (res.statusCode >= 200 && res.statusCode < 300) return res;
      final kind = switch (res.statusCode) {
        401 => HenrikErrorKind.unauthorized,
        403 => HenrikErrorKind.forbidden,
        404 => HenrikErrorKind.notFound,
        429 => HenrikErrorKind.rateLimited,
        _ => HenrikErrorKind.server,
      };
      String? code;
      try {
        final d = jsonDecode(res.body);
        if (d is Map<String, dynamic>) code = d['code']?.toString();
      } catch (_) {}
      throw HenrikException(kind,
          'HTTP ${res.statusCode}${code != null ? ' ($code)' : ''}',
          statusCode: res.statusCode);
    }
  }

  /// H2 (2.0.0): 提交用户反馈 (标题 + 内容 + 可选联系方式).
  /// 返回新建反馈的 id; 截图另外用 uploadFeedbackScreenshot 上传.
  Future<String> submitFeedback({
    required String title,
    required String body,
    String? contact,
  }) async {
    final res = await _callUsersApi('POST', '/api/v1/users/me/feedback',
        jsonBody: {
          'title': title,
          'body': body,
          if (contact != null && contact.trim().isNotEmpty) 'contact': contact.trim(),
        });
    final decoded = jsonDecode(res.body);
    if (decoded is Map<String, dynamic> && decoded['feedback'] is Map<String, dynamic>) {
      return (decoded['feedback'] as Map<String, dynamic>)['id']?.toString() ?? '';
    }
    return '';
  }

  /// H2 (2.0.0): 给已创建的反馈上传截图 (PNG/JPEG/WebP, 后端限 5 MB).
  Future<void> uploadFeedbackScreenshot(
      String feedbackId, List<int> bytes, String contentType) async {
    await _callUsersApi('POST',
        '/api/v1/users/me/feedback/${Uri.encodeComponent(feedbackId)}/screenshot',
        rawBody: bytes, contentType: contentType);
  }

  /// H2 (2.0.0): 取某玩家的生涯累积摘要 (后端自首次查询起累积).
  /// 失败时抛错, 调用方按 best-effort 处理 (不阻塞玩家页).
  Future<LifetimeSummary> getLifetime(String puuid) async {
    final res = await _callUsersApi(
        'GET', '/api/v1/users/me/lifetime/${Uri.encodeComponent(puuid)}');
    final decoded = jsonDecode(res.body);
    if (decoded is Map<String, dynamic> && decoded['lifetime'] is Map<String, dynamic>) {
      return LifetimeSummary.fromJson(decoded['lifetime'] as Map<String, dynamic>);
    }
    throw const HenrikException(HenrikErrorKind.server, 'Bad lifetime response');
  }

  /// GET /v1/account/{name}/{tag} — 玩家账号 (头像卡面、等级).
  Future<PlayerProfile> getAccount(String name, String tag) async {
    final j = await _get(
        '/v1/account/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}');
    return PlayerProfile.fromAccountJson(j);
  }

  /// GET /v2/mmr/{affinity}/{name}/{tag} — 当前段位、RR、历史最高.
  /// v1.4.4: 改用 v2 (不用 v3): current_data / highest_rank /
  /// by_season (当前赛季与历史最高分开标注, 见 withMmr).
  Future<PlayerProfile> getMmr(
      PlayerProfile base, String affinity, String name, String tag) async {
    final j = await _get(
        '/v2/mmr/$affinity/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}');
    return base.withMmr(j);
  }

  /// 轻量玩家档案 (v1.4.4): account + MMR v2 + matches, 全部走附属
  /// /api/v1/query 调用 (charged=FALSE), 不扣完整查询次数.
  /// 前提: 该玩家必须出现在请求者一次已完成查询的对局里 (后端
  /// COMPLETED_LOOKUP_REQUIRED 守卫会拒绝未覆盖的玩家, 抛 403);
  /// 调用方捕获 403 后回退到完整查询 lookupComplete (扣 1 次).
  /// 不改 AppState 的当前档案, 只返回数据, 供关注列表与点人进档案复用.
  Future<LightProfileResult> getLightProfile(
      String name, String tag, String affinity) async {
    var prof = await getAccount(name, tag);
    try {
      prof = await getMmr(prof, affinity, name, tag);
    } on HenrikException catch (e) {
      // Phase 5 (截图问题 8): MMR 404 = 无段位记录, 显示「未定级」;
      // 其它失败仍记为暂无数据, 不阻塞主流程.
      if (e.statusCode == 404) prof = prof.withMmrUnranked();
    } catch (_) {
      // MMR 失败不阻塞: 段位记为暂无数据, 其余继续.
    }
    final list = await getMatches(affinity, name, tag,
        size: 10, puuid: prof.puuid.isEmpty ? null : prof.puuid);
    return LightProfileResult(
        profile: prof, matches: list, updatedAt: DateTime.now());
  }

  /// 轻量玩家档案 (by-puuid, v1.4.5): 与 getLightProfile 相同的三件套,
  /// 但以 puuid 为身份键, 不受改名影响, 适合从对局详情点人进档案.
  /// 后端走 /api/v1/query 附属端点 by-puuid-account / by-puuid-mmr /
  /// by-puuid-matches (charged=FALSE, 与 match detail 同样的守卫原则:
  /// 需先有已完成查询覆盖该玩家, 否则后端 403, 调用方捕获 403/404
  /// 后回退 name+tag 路径); 直连模式走 Henrik 原生
  /// /v1/by-puuid/account、/v3/by-puuid/mmr、/v4/by-puuid/matches.
  /// MMR 失败不阻塞主流程 (段位记为暂无数据).
  Future<LightProfileResult> getLightProfileByPuuid(
      String puuid, String affinity,
      {String platform = 'pc'}) async {
    if (useBackend) {
      final accountJson = await _postQueryBody(
        {'endpoint': 'by-puuid-account', 'puuid': puuid},
        'POST /api/v1/query (by-puuid-account)',
      );
      var prof = PlayerProfile.fromAccountJson(accountJson);
      try {
        final mmrJson = await _postQueryBody(
          {
            'endpoint': 'by-puuid-mmr',
            'puuid': puuid,
            'affinity': affinity,
            'platform': platform,
          },
          'POST /api/v1/query (by-puuid-mmr)',
        );
        prof = prof.withMmr(mmrJson);
      } on HenrikException catch (e) {
        // Phase 5 (截图问题 8): MMR 404 = 无段位记录, 显示「未定级」;
        // 其它失败仍记为暂无数据, 不阻塞主流程.
        if (e.statusCode == 404) prof = prof.withMmrUnranked();
      } catch (_) {
        // MMR 失败不阻塞: 段位记为暂无数据, 其余继续.
      }
      final matchesJson = await _postQueryBody(
        {
          'endpoint': 'by-puuid-matches',
          'puuid': puuid,
          'affinity': affinity,
          'platform': platform,
          'size': 10,
        },
        'POST /api/v1/query (by-puuid-matches)',
      );
      // Phase 5 (截图问题 8): puuid 必须传进 parseMatches — 只按
      // name/tag 认本人, 对方改过名就会整页找不到人 (KDA 全 null、
      // 胜负全判 null → 全算平局). puuid 优先, 改名也不怕.
      final list =
          parseMatches(matchesJson, prof.name, prof.tag, puuid: puuid);
      return LightProfileResult(
          profile: prof, matches: list, updatedAt: DateTime.now());
    }
    if (!directModeEnabled) {
      throw const HenrikException(
          HenrikErrorKind.noKey, 'Backend required (backend-only build)');
    }
    var prof = PlayerProfile.fromAccountJson(await _get(
        '/v1/by-puuid/account/${Uri.encodeComponent(puuid)}'));
    try {
      prof = prof.withMmr(await _get(
          '/v3/by-puuid/mmr/$affinity/${Uri.encodeComponent(platform)}/${Uri.encodeComponent(puuid)}'));
    } on HenrikException catch (e) {
      // Phase 5 (截图问题 8): 同上, MMR 404 = 未定级.
      if (e.statusCode == 404) prof = prof.withMmrUnranked();
    } catch (_) {
      // MMR 失败不阻塞: 段位记为暂无数据, 其余继续.
    }
    final matchesJson = await _get(
      '/v4/by-puuid/matches/$affinity/${Uri.encodeComponent(platform)}/${Uri.encodeComponent(puuid)}',
      query: {'size': '10'},
    );
    final list =
        parseMatches(matchesJson, prof.name, prof.tag, puuid: puuid);
    return LightProfileResult(
        profile: prof, matches: list, updatedAt: DateTime.now());
  }

  /// GET /v4/matches/{affinity}/pc/{name}/{tag} — 历史对局 (v1.4.11:
  /// v3 无分页且单次最多 10 场, 之前 size 50 也只回 10 场;
  /// v4 size 上限 10 + start 零基偏移分页, 每次取 10 场).
  /// 直连走 Henrik v4; 后端模式经 _backendBodyFor 转 /api/v1/query
  /// (endpoint matches, size + start). puuid 已知时传进
  /// parseMatches, 按 puuid 认本人 (改名也不怕); 不传时按 name/tag 认.
  Future<List<MatchSummary>> getMatches(String affinity, String name,
      String tag, {int size = 10, int start = 0, String? puuid}) async {
    final j = await _get(
      '/v4/matches/$affinity/pc/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}',
      query: {'size': '$size', 'start': '$start'},
    );
    return parseMatches(j, name, tag, puuid: puuid);
  }

  /// 安全取 Map/List (v1.4.6): JSON 解码得到的是 Map<String, dynamic>,
  /// 但畸形响应里字段可能是任意类型; 直接 `as` 会抛 TypeError, 这里
  /// 一律返回 null/空列表, 让调用方跳过该条目而不是整页崩溃.
  static Map<String, dynamic>? _asMap(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : null;
  static List<dynamic> _asList(dynamic v) =>
      v is List ? v : <dynamic>[];
  static String? _asString(dynamic v) => v is String ? v : null;
  static num? _asNum(dynamic v) => v is num ? v : null;

  /// 对局时长单位换算 (v1.4.8, 截图问题 5): Henrik 官方发布说明
  /// 明确写明 `metadata.game_length` 以**秒**为单位 (与 game_start
  /// 一致); 旧代码直接当毫秒用, 2400 秒的比赛被显示成 0:02.
  /// 阈值 10000: 真实比赛秒数 < 10000 (2.7 小时, 不可能更长),
  /// 毫秒数 >= 10000 (10 秒以下的比赛不存在) — 两区间无重叠.
  static int? _gameLengthToMs(dynamic v) {
    final n = _asNum(v)?.toInt();
    if (n == null) return null;
    if (n < 10000) return n * 1000;
    return n;
  }

  /// 比赛开始时间 (v1.4.8): v3/v4 的 game_start 是秒级时间戳;
  /// 也接受 ISO 字符串与 Henrik 的 game_start_patched
  /// ("Saturday, November 19, 2022 11:04 PM", UTC); 都没有则 null.
  /// v2.0.2: 数字字符串 ("1764800000") 也接受 — 个别场次的时间
  /// 可能以字符串形态返回, 之前会被 DateTime.tryParse 丢掉.
  static DateTime? _parseGameStart(dynamic v) {
    if (v is num) {
      final sec = v.toInt();
      if (sec <= 0) return null;
      // 秒 (< 1e11) 或毫秒 (>= 1e11, 容错).
      final ms = sec < 100000000000 ? sec * 1000 : sec;
      return DateTime.fromMillisecondsSinceEpoch(ms);
    }
    if (v is String && v.isNotEmpty) {
      final asInt = int.tryParse(v.trim());
      if (asInt != null) return _parseGameStart(asInt);
      final iso = DateTime.tryParse(v);
      if (iso != null) return iso;
      // "Saturday, November 19, 2022 11:04 PM"
      final m = RegExp(
              r'^\w+, (\w+) (\d{1,2}), (\d{4}) (\d{1,2}):(\d{2}) (AM|PM)$')
          .firstMatch(v.trim());
      if (m != null) {
        const months = {
          'January': 1, 'February': 2, 'March': 3, 'April': 4,
          'May': 5, 'June': 6, 'July': 7, 'August': 8,
          'September': 9, 'October': 10, 'November': 11, 'December': 12,
        };
        final month = months[m.group(1)];
        if (month != null) {
          var hour = int.parse(m.group(4)!);
          if (m.group(6) == 'PM' && hour < 12) hour += 12;
          if (m.group(6) == 'AM' && hour == 12) hour = 0;
          return DateTime.utc(
            int.parse(m.group(3)!),
            month,
            int.parse(m.group(2)!),
            hour,
            int.parse(m.group(5)!),
          ).toLocal();
        }
      }
    }
    return null;
  }

  /// 命中数 (v1.4.8, 截图问题 2/3): Henrik 实际返回的是平铺字段
  /// headshots / bodyshots / legshots (Phase 1 报告 §二#12 与
  /// v4 zod schema 一致); 旧代码只读 stats['shots']['head'...],
  /// 该对象不存在 -> 爆头率与命中分布全空. 平铺优先, shots 兜底.
  static ({int? head, int? body, int? leg}) _readShots(
      Map<String, dynamic>? stats) {
    if (stats == null) return (head: null, body: null, leg: null);
    final head = _asNum(stats['headshots'])?.toInt();
    final body = _asNum(stats['bodyshots'])?.toInt();
    final leg = _asNum(stats['legshots'])?.toInt();
    if (head != null || body != null || leg != null) {
      return (head: head, body: body, leg: leg);
    }
    final shots = _asMap(stats['shots']);
    if (shots == null) return (head: null, body: null, leg: null);
    return (
      head: _asNum(shots['head'])?.toInt(),
      body: _asNum(shots['body'])?.toInt(),
      leg: _asNum(shots['leg'])?.toInt(),
    );
  }

  /// 地图名: 字符串, 或 {name} 对象 (v4 metadata.map 是对象).
  static String? _readMapName(dynamic v) {
    if (v is String) return v;
    return _asString(_asMap(v)?['name']);
  }

  /// 模式名: 字符串, 或 {name} 对象; 兜底 queue.name.
  static String? _readModeName(Map<String, dynamic> meta) {
    final mode = meta['mode'];
    if (mode is String) return mode;
    final name = _asString(_asMap(mode)?['name']);
    if (name != null) return name;
    final queue = _asMap(meta['queue']);
    return _asString(queue?['name']);
  }

  /// 对局 id: matchid / match_id (meta 或顶层).
  static String _readMatchId(Map<String, dynamic> m, Map<String, dynamic> meta) {
    final v = meta['matchid'] ?? meta['match_id'] ?? m['match_id'] ?? m['id'];
    return (v ?? '').toString();
  }

  /// 是否队伍模式 (v1.4.8): 死斗 / 升级模式是自由混战, 没有队伍
  /// 胜负; 其它 (含未知模式) 默认按队伍模式, 不改变旧行为.
  /// 注意 'Team Deathmatch' 是队伍模式, 必须先排除.
  static bool _isTeamMode(String? mode) {
    final lower = (mode ?? '').toLowerCase();
    if (lower.contains('team deathmatch')) return true;
    if (lower.contains('deathmatch') || lower.contains('escalation')) {
      return false;
    }
    return true;
  }

  /// 一队的回合胜场: v4 是 rounds:{won,lost} 对象, v3 是 rounds_won
  /// 平铺字段 — 前者优先, 后者兜底; 都没有则 null.
  static int? _readOneTeamRounds(Map<String, dynamic> t) {
    final rounds = _asMap(t['rounds']);
    return _asNum(rounds?['won'])?.toInt() ?? _asNum(t['rounds_won'])?.toInt();
  }

  /// 双方回合数: teams 可能是 v3 的 {red: {rounds_won}, blue: {...}}
  /// 或 v4 的 [{team_id: 'Red', rounds: {won, lost}, won}, ...] 列表.
  /// 1.3.2/2.0.3 (真机根因): 真实 v4 列表项根本没有 rounds_won —
  /// 回合数在 rounds.won 里, 旧代码只读 rounds_won, 两队恒为 null,
  /// 于是 won 全 null、ACS/ADR 全空. 两种键名都认.
  static ({int? my, int? other}) _readTeamRounds(
      dynamic teamsRaw, String team) {
    int? red;
    int? blue;
    final teamsMap = _asMap(teamsRaw);
    if (teamsMap != null) {
      red = _readOneTeamRounds(_asMap(teamsMap['red']) ?? {});
      blue = _readOneTeamRounds(_asMap(teamsMap['blue']) ?? {});
    } else {
      for (final raw in _asList(teamsRaw)) {
        final t = _asMap(raw);
        if (t == null) continue;
        final id = (_asString(t['team_id']) ?? _asString(t['team']) ?? '')
            .toLowerCase();
        final won = _readOneTeamRounds(t);
        if (id == 'red') red = won;
        if (id == 'blue') blue = won;
      }
    }
    final t = team.toLowerCase();
    // 本人没在对局里找到时 team 为 '' (或非法值): 哪队都不是,
    // 回合数一律 null, 不默认归到蓝队 (否则会凭空多一场败仗).
    if (t != 'red' && t != 'blue') return (my: null, other: null);
    final mine = t == 'red' ? red : blue;
    final other = t == 'red' ? blue : red;
    return (my: mine, other: other);
  }

  /// 一队的胜负布尔: v4 列表项的 won, v3 map 项的 has_won.
  /// 仅当回合数未知时作 won 的兜底 (回合数已知时以比分推导为准,
  /// 平局仍按比分判, 不被布尔带偏).
  static bool? _readTeamWon(dynamic teamsRaw, String team) {
    final t = team.toLowerCase();
    if (t != 'red' && t != 'blue') return null;
    final teamsMap = _asMap(teamsRaw);
    if (teamsMap != null) {
      final entry = _asMap(teamsMap[t]);
      final v = entry?['has_won'] ?? entry?['won'];
      return v is bool ? v : null;
    }
    for (final raw in _asList(teamsRaw)) {
      final m = _asMap(raw);
      if (m == null) continue;
      final id = (_asString(m['team_id']) ?? _asString(m['team']) ?? '')
          .toLowerCase();
      if (id == t) {
        final v = m['won'] ?? m['has_won'];
        return v is bool ? v : null;
      }
    }
    return null;
  }

  /// 回合内击杀时间 (v1.4.8, 截图问题 1): Phase 1 报告 §四证实
  /// 真实键名是 kill_time_in_round, 旧代码只读 time_in_round
  /// (不存在) -> 全部 null. 按候选键宽容读取, 都没有即 null.
  static int? _readKillTimeInRound(Map<String, dynamic> ke) {
    for (final k in const [
      'kill_time_in_round', // Henrik 实际键名 (Phase 1 报告 §四)
      'time_in_round',
      'round_time_in_ms',
      'round_time',
      'time',
    ]) {
      final v = _asNum(ke[k])?.toInt();
      if (v != null) return v;
    }
    return null;
  }

  /// 全场击杀时间: kill_time_in_match / time_in_match.
  static int? _readKillTimeInMatch(Map<String, dynamic> ke) {
    for (final k in const ['kill_time_in_match', 'time_in_match']) {
      final v = _asNum(ke[k])?.toInt();
      if (v != null) return v;
    }
    return null;
  }

  /// 击杀位置 (v1.4.10, 回合事件击杀距离): 击杀者坐标取
  /// player_locations_on_kill[] 里 killer_puuid 的那条 (location {x,y}
  /// 或平铺 x/y, 键名 player_puuid / puuid 两种都认); 受害者死亡坐标取
  /// victim_death_location / death_location {x,y}, 再兜底
  /// victim 对象内的 death_location, 最后兜底 player_locations_on_kill[]
  /// 里 victim_puuid 的那条. 任一坐标缺失时对应项为 null, 不编造.
  /// 返回 (killerX, killerY, victimX, victimY).
  static ({int? kx, int? ky, int? vx, int? vy}) _readKillLocations(
      Map<String, dynamic> ke, String killerPuuid, String victimPuuid) {
    int? kx;
    int? ky;
    int? vx;
    int? vy;
    // 位置点可能是 {x, y} 或 {location: {x, y}}.
    (int?, int?) readPoint(dynamic raw) {
      final m = _asMap(raw);
      if (m == null) return (null, null);
      final inner = _asMap(m['location']) ?? m;
      return (_asNum(inner['x'])?.toInt(), _asNum(inner['y'])?.toInt());
    }

    for (final raw in _asList(ke['player_locations_on_kill'])) {
      final m = _asMap(raw);
      if (m == null) continue;
      final puuid =
          (m['player_puuid'] ?? m['puuid'] ?? '').toString();
      final (x, y) = readPoint(m);
      if (x == null || y == null) continue;
      if (puuid.isNotEmpty && puuid == killerPuuid && kx == null) {
        kx = x;
        ky = y;
      }
      if (puuid.isNotEmpty && puuid == victimPuuid && vx == null) {
        vx = x;
        vy = y;
      }
    }
    // 受害者死亡坐标优先用专用的 death_location (更准: 死亡瞬间位置).
    if (vx == null || vy == null) {
      final deathLoc = _asMap(ke['victim_death_location']) ??
          _asMap(ke['death_location']) ??
          _asMap(_asMap(ke['victim'])?['death_location']);
      if (deathLoc != null) {
        final (x, y) = readPoint(deathLoc);
        vx ??= x;
        vy ??= y;
      }
    }
    return (kx: kx, ky: ky, vx: vx, vy: vy);
  }

  /// 解析 matches 响应体 (Henrik v3/v4) 为对局列表.
  /// getMatches 与完整查询 lookupComplete 共用, 保证两路口径一致.
  /// v1.4.6: 畸形 JSON 不抛错 — 结构不对的条目直接跳过 (而非 `as`
  /// 强制转型抛 TypeError 让整页崩溃); head/body/leg 命中数一并
  /// 保留, 供加权总爆头率计算.
  /// v1.4.8 (截图问题: 跨玩家个人页全空): v4 by-puuid matches
  /// 的形状与 v3 不同 — players 是列表 (不是 {all_players}),
  /// 队伍是 team_id (不是 team), teams 是列表, map 是对象,
  /// damage 是 {dealt} 对象, headshots 是平铺字段, game_length
  /// 是秒. 旧代码只认 v3 形状, 导致 by-puuid 路径下每场都找不
  /// 到本人 (KDA 全 null、胜负全判 null → 全算平局、startedAt
  /// 全 null → 最近活跃「尚無比賽紀錄」). 这里两种形状都认.
  /// puuid 已知时优先按 puuid 认本人 (改名也不怕), 否则按 name/tag.
  static List<MatchSummary> parseMatches(
      Map<String, dynamic> j, String name, String tag,
      {String? puuid}) {
    final data = _asList(j['data']);
    final out = <MatchSummary>[];
    for (final raw in data) {
      final m = _asMap(raw);
      if (m == null) continue;
      final meta = _asMap(m['metadata']) ?? _asMap(m['meta']) ?? {};
      // v3: players.all_players; v4: players 本身就是列表.
      final playersRaw = m['players'];
      final all = playersRaw is List
          ? playersRaw
          : _asList(_asMap(playersRaw)?['all_players']);
      // 找到查询玩家本人: puuid 优先, 否则 name/tag 精确匹配;
      // 匹配不上则该场 KDA 等记为 null, 不猜.
      Map<String, dynamic>? me;
      if (puuid != null && puuid.isNotEmpty) {
        for (final p in all) {
          final pm = _asMap(p);
          if (pm == null) continue;
          if (_asString(pm['puuid']) == puuid) {
            me = pm;
            break;
          }
        }
      }
      me ??= () {
        for (final p in all) {
          final pm = _asMap(p);
          if (pm == null) continue;
          if (_asString(pm['name'])?.toLowerCase() == name.toLowerCase() &&
              _asString(pm['tag'])?.toLowerCase() == tag.toLowerCase()) {
            return pm;
          }
        }
        return null;
      }();
      final stats = _asMap(me?['stats']);
      // 特工: v3 character 字符串; v4 agent: {name}.
      final character = _asString(me?['character']) ??
          _asString(_asMap(me?['agent'])?['name']) ??
          _asString(me?['agent_name']);
      // 特工图: v3 响应自带 assets.agent.small (无需 UUID 查表).
      final assets = _asMap(me?['assets']);
      final agentAssets = _asMap(assets?['agent']);
      final agentImage = _asString(agentAssets?['small']);
      // 队伍: v3 team ('Red'/'Blue'); v4 team_id.
      final team = _asString(me?['team']) ?? _asString(me?['team_id']) ?? '';
      final teamRounds = _readTeamRounds(m['teams'], team);
      final myRounds = teamRounds.my;
      final otherRounds = teamRounds.other;
      final kills = _asNum(stats?['kills'])?.toInt();
      final deaths = _asNum(stats?['deaths'])?.toInt();
      final assists = _asNum(stats?['assists'])?.toInt();
      final score = _asNum(stats?['score'])?.toInt();
      final roundsPlayed = (myRounds ?? 0) + (otherRounds ?? 0);
      // 爆头率: 平铺 headshots/bodyshots/legshots 优先 (v1.4.8),
      // 旧 shots.head 形态兜底; 都没有则为 null (暂无数据).
      // head/body/leg 原始命中数一并保留 (v1.4.6): 总爆头率按总命中数
      // 加权, 不再对每场百分比取算术平均.
      final shots = _readShots(stats);
      final headshots = shots.head;
      final body = shots.body;
      final leg = shots.leg;
      double? hsPct;
      final totalShots = (headshots ?? 0) + (body ?? 0) + (leg ?? 0);
      if (headshots != null && totalShots > 0) {
        hsPct = headshots / totalShots * 100;
      }
      // 伤害 (v1.4.9, 缺陷 A): 真实 v3/v2 响应里 damage_made 在玩家
      // 对象顶层 (与 stats 同级, 见 Henrik issue #62 真实响应),
      // 不是 stats 里面 — 旧代码只读 stats.damage_made, 真机
      // damage 恒为 null, 个人页场均 ADR 恒为「尚无资料」.
      // 宽容读取: 顶层优先, 再兜底 stats 内各形态 (v4 damage.dealt).
      final damageMade = _asNum(me?['damage_made'])?.toInt() ??
          _asNum(_asMap(me?['damage'])?['dealt'])?.toInt() ??
          _asNum(stats?['damage_made'])?.toInt() ??
          _asNum(_asMap(stats?['damage'])?['dealt'])?.toInt() ??
          _asNum(stats?['damage_dealt'])?.toInt();
      final mode = _readModeName(meta);
      final teamMode = _isTeamMode(mode);
      out.add(MatchSummary(
        matchId: _readMatchId(m, meta),
        mapName: _readMapName(meta['map']),
        mode: mode,
        agentName: character,
        agentImage: agentImage,
        // v2.0.2: 时间键名兜底 — 标准是 meta.game_start, 个别场次
        // 可能只在 started_at / start_time, 或直接挂在场次顶层.
        // v2.0.3: 真实 v4 只有 meta.started_at (ISO 字符串), 已在链内.
        startedAt: _parseGameStart(meta['game_start'] ??
            meta['game_start_patched'] ??
            meta['started_at'] ??
            meta['start_time'] ??
            m['game_start'] ??
            m['game_start_patched'] ??
            m['started_at']),
        // v2.0.3: 真实 v4 只有 game_length_in_ms (毫秒), v3 是
        // game_length (秒); _gameLengthToMs 按 <10000 判秒, 其余当毫秒.
        durationMs: _gameLengthToMs(
            meta['game_length_in_ms'] ?? meta['game_length']),
        teamScore: myRounds,
        enemyScore: otherRounds,
        // v1.4.6 (Bug #3b): 平局 (双方回合数相等) 记为 null — 既不算胜
        // 也不算负; 与「回合数未知」同为 null, 界面统一显示 —,
        // 统计里单独记 draws (见 _aggregate).
        // v1.4.8: 非队伍模式 (死斗/升级) 本来就没有胜负, won 同样
        // 为 null, 但 isTeamMode=false 让统计不把它算成平局.
        // v2.0.1: 回合数未知时 won 也是 null, 但那不是平局 —
        // isDraw 只有回合数已知且相等时才为 true, 统计只认 isDraw.
        // v2.0.3: 回合数未知时退到本队的 won 布尔 (真实 v4 每队都带),
        // 否则仍为 null (暂无数据, 不编造).
        won: !teamMode
            ? null
            : (myRounds != null && otherRounds != null)
                ? (myRounds == otherRounds ? null : myRounds > otherRounds)
                : _readTeamWon(m['teams'], team),
        isDraw: teamMode &&
            myRounds != null &&
            otherRounds != null &&
            myRounds == otherRounds,
        kills: kills,
        deaths: deaths,
        assists: assists,
        // ACS = 总战斗分 / 回合数 (回合数 = 双方 rounds_won 之和).
        acs: computeAcs(score, roundsPlayed),
        combatScore: score,
        roundsPlayed: roundsPlayed > 0 ? roundsPlayed : null,
        damageMade: damageMade,
        headshotPct: hsPct,
        headShots: headshots,
        bodyShots: body,
        legShots: leg,
        isTeamMode: teamMode,
      ));
    }
    return out;
  }

  /// 解析 rounds[] 里的 plant_events / defuse_events (v1.4.8).
  ///
  /// 字段核对状态 (2026-12-04, 诚实记录): 数组本身的存在已由 Phase 1
  /// 检查报告 (TECHNICAL_INSPECTION_REPORT_PHASE1.md §二#20、§四,
  /// 以真实响应核对) 与 HF 真实对局数据集
  /// (slay048/valorant-random-matches-detailed, rounds 里确实出现
  /// plant_events 键) 双重证实; 但事件内部的键名没有一份可直接读取
  /// 的权威文档 (Henrik 文档站不可达、SwaggerHub 旧链接 404),
  /// 因此这里按以下有来源的候选键名宽容读取, 任一字段缺失即为
  /// null (界面只显示事件本身, 不编造时间/位置/人名):
  /// - 安装者/拆除者: Riot 官方 VAL-MATCH-V1 的 bomb_planter /
  ///   bomb_defuser; Henrik v4 公开 schema 的 player 对象
  ///   ({puuid, display_name}); 以及 player_puuid / puuid 平铺字段.
  /// - 回合内时间: Riot 官方 plant_round_time / defuse_round_time;
  ///   Henrik v4 的 round_time_in_ms; 以及 time_in_round / time.
  /// - 点位: Riot 官方 plant_site; Henrik v4 的 site.
  /// - 位置: 只有字符串才保留; {x, y} 坐标不对用户显示.
  /// 玩家名优先用 puuid 查本场映射 (namesByPuuid, 与击杀事件同源),
  /// 只有 display_name 时按 'Name#Tag' 拆分; 两者都没有则只留 puuid.
  static List<SpikeEvent> parseSpikeEvents(List<dynamic> raw, bool isPlant,
      Map<String, Map<String, String>> namesByPuuid) {
    final out = <SpikeEvent>[];
    final timeKeys = isPlant
        ? const [
            'plant_round_time', // Riot 官方 VAL-MATCH-V1
            'plant_time_in_round',
            'round_time_in_ms',
            'time_in_round',
            'round_time',
            'time',
          ]
        : const [
            'defuse_round_time', // Riot 官方 VAL-MATCH-V1
            'defuse_time_in_round',
            'round_time_in_ms',
            'time_in_round',
            'round_time',
            'time',
          ];
    final playerKeys = isPlant
        ? const ['planted_by', 'planter', 'player', 'bomb_planter']
        : const ['defused_by', 'defuser', 'player', 'bomb_defuser'];
    final siteKeys =
        isPlant ? const ['plant_site', 'site'] : const ['site'];
    final locationKeys = isPlant
        ? const ['plant_location', 'location']
        : const ['defuse_location', 'location'];
    for (final item in raw) {
      final e = _asMap(item);
      if (e == null) continue;
      // 玩家: 对象 (planted_by/player 等) 或平铺 puuid/display_name.
      Map<String, dynamic>? playerObj;
      for (final k in playerKeys) {
        final v = _asMap(e[k]);
        if (v != null) {
          playerObj = v;
          break;
        }
      }
      var puuid = _asString(e['player_puuid']) ?? _asString(e['puuid']);
      var displayName = _asString(e['display_name']);
      if (playerObj != null) {
        puuid ??= _asString(playerObj['puuid']);
        displayName ??= _asString(playerObj['display_name']);
      }
      // v1.4.8: 裸字符串玩家字段 — Riot 官方 VAL-MATCH-V1 的
      // bomb_planter / bomb_defuser 本身就是 puuid 字符串 (不是对象),
      // 之前只认对象会把安装者丢成空. 含 '#' 的当 display_name,
      // 否则当 puuid (再走本场映射还原名字).
      for (final k in playerKeys) {
        final v = e[k];
        if (v is String && v.isNotEmpty) {
          if (v.contains('#')) {
            displayName ??= v;
          } else {
            puuid ??= v;
          }
          break;
        }
      }
      String? playerName;
      String? playerTag;
      if (puuid != null && namesByPuuid.containsKey(puuid)) {
        playerName = namesByPuuid[puuid]!['name'];
        playerTag = namesByPuuid[puuid]!['tag'];
      } else if (displayName != null && displayName.isNotEmpty) {
        final parts = displayName.split('#');
        playerName = parts.first;
        playerTag = parts.length > 1 ? parts.sublist(1).join('#') : null;
      }
      int? timeMs;
      for (final k in timeKeys) {
        final v = _asNum(e[k])?.toInt();
        if (v != null) {
          timeMs = v;
          break;
        }
      }
      String? site;
      for (final k in siteKeys) {
        final v = _asString(e[k]);
        if (v != null && v.isNotEmpty) {
          site = v;
          break;
        }
      }
      // 位置: 只保留字符串点位说明; {x, y} 坐标不对用户显示.
      for (final k in locationKeys) {
        final v = e[k];
        if (v is String && v.isNotEmpty) {
          site ??= v;
          break;
        }
      }
      out.add(SpikeEvent(
        isPlant: isPlant,
        puuid: (puuid == null || puuid.isEmpty) ? null : puuid,
        playerName: playerName,
        playerTag: playerTag,
        site: site,
        timeInRoundMs: timeMs,
      ));
    }
    return out;
  }

  /// GET /v2/match/{match_id} — 完整对局详情.
  /// v1.4.4: ACS 修正为 score / 回合数 (之前误把 stats.score 总分当 ACS);
  /// 特工图取 assets.agent.small、卡面取 assets.card.small;
  /// 伤害优先用 rounds[] damage_events 求和 (口径说明见 match_stats);
  /// 解析 rounds[] (逐回合) 与 kills[] (武器击杀、首杀推导用).
  /// 非 5v5 模式按实际人数分组, 不强制 5v5.
  /// v1.4.8: currentName/currentTag 改为可选 — 从关注/对手个人页
  /// 点进某场比赛时, 共享档案可能是别人或为空; 为空时不标记任何人
  /// 为「本人」, 但详情照常返回 (见 AppState.fetchMatchDetail).
  Future<MatchDetail> getMatchDetail(String matchId,
      {String currentName = '', String currentTag = ''}) async {
    final j = await _get('/v2/match/${Uri.encodeComponent(matchId)}');
    return parseMatchDetail(j, matchId,
        currentName: currentName, currentTag: currentTag);
  }

  /// 解析 /v2/match 响应体为 MatchDetail (纯函数, v1.4.8 从
  /// getMatchDetail 抽出, 供测试直接覆盖, 不走网络).
  /// v1.4.6: 下面全部用 _asMap/_asList 安全取字段, 畸形 JSON 的坏条目
  /// 直接跳过, 不抛 TypeError (见 _load 的兜底与 fetchMatchDetail 的转换).
  static MatchDetail parseMatchDetail(Map<String, dynamic> j, String matchId,
      {String currentName = '', String currentTag = ''}) {
    // v1.4.6: 下面全部用 _asMap/_asList 安全取字段, 畸形 JSON 的坏条目
    // 直接跳过, 不抛 TypeError (见 _load 的兜底与 fetchMatchDetail 的转换).
    final data = _asMap(j['data']) ?? {};
    final meta = _asMap(data['metadata']) ?? _asMap(data['meta']) ?? {};
    // v2: players.all_players; v4: players 本身就是列表.
    final playersRaw = data['players'];
    final all = playersRaw is List
        ? _asList(playersRaw)
        : _asList(_asMap(playersRaw)?['all_players']);
    final teamsJson = data['teams'];
    final redRounds = _readTeamRounds(teamsJson, 'red').my;
    final blueRounds = _readTeamRounds(teamsJson, 'blue').my;
    final roundsPlayed =
        roundsPlayedFromTeams(redRounds?.toInt(), blueRounds?.toInt());

    // puuid -> (name, tag) 映射, 供击杀事件还原人名.
    final namesByPuuid = <String, Map<String, String>>{};
    for (final raw in all) {
      final p = _asMap(raw);
      if (p == null) continue;
      final puuid = (p['puuid'] ?? '').toString();
      if (puuid.isNotEmpty) {
        namesByPuuid[puuid] = {
          'name': (p['name'] ?? '').toString(),
          'tag': (p['tag'] ?? '').toString(),
        };
      }
    }

    // ---- 逐回合 + 击杀事件 (rounds[]) ----
    final roundsRaw = _asList(data['rounds']);
    final rounds = <MatchRound>[];
    final allKills = <KillEvent>[];
    // v1.4.10 (武器击杀翻倍): 击杀去重只认 baseKey
    // (回合|杀者|受害者|武器), 不含时间 — 同一击杀在杀者侧与受害者侧
    // player_stats 里各出现一次时时间可能不同, 含时间的键会漏去重;
    // 顶层 kills[] 与 rounds 的时间/回合号也可能不一致. 同一回合内
    // 同一杀者不可能用同一武器杀同一受害者两次, baseKey 本身就是
    // 安全身份. 顶层 kills[] 只给已有条目补缺失的时间/位置, 绝不
    // 多加一条 (见下面顶层循环).
    final killIndexByBase = <String, int>{};
    // 用新条目补旧条目的缺失字段 (时间/位置/武器图标), 只补不加.
    KillEvent fillMissing(KillEvent old, KillEvent fresh) => KillEvent(
          roundNumber: old.roundNumber,
          killerName: old.killerName,
          killerTag: old.killerTag,
          killerPuuid: old.killerPuuid,
          victimName: old.victimName,
          victimTag: old.victimTag,
          victimPuuid: old.victimPuuid,
          weaponName: old.weaponName ?? fresh.weaponName,
          weaponId: old.weaponId ?? fresh.weaponId,
          weaponIconUrl: old.weaponIconUrl ?? fresh.weaponIconUrl,
          timeInRoundMs: old.timeInRoundMs ?? fresh.timeInRoundMs,
          timeInMatchMs: old.timeInMatchMs ?? fresh.timeInMatchMs,
          assistants:
              old.assistants.isEmpty ? fresh.assistants : old.assistants,
          killerX: old.killerX ?? fresh.killerX,
          killerY: old.killerY ?? fresh.killerY,
          victimX: old.victimX ?? fresh.victimX,
          victimY: old.victimY ?? fresh.victimY,
        );
    // 每名玩家的 rounds damage_events 求和 (key: puuid).
    final roundsDamageByPuuid = <String, int>{};
    final hasDamageEvents = <String>{};
    for (var i = 0; i < roundsRaw.length; i++) {
      final r = _asMap(roundsRaw[i]);
      if (r == null) continue;
      final roundNumber = i + 1; // Henrik rounds[] 无回合号字段, 按顺序编号.
      final playerStatsRaw =
          _asList(r['player_stats']);
      final roundStats = <RoundPlayerStat>[];
      for (final rawPs in playerStatsRaw) {
        final ps = _asMap(rawPs);
        if (ps == null) continue;
        final puuid = (ps['player_puuid'] ?? '').toString();
        final economy = _asMap(ps['economy']);
        final loadoutValue =
            economy?['loadout_value'] is num
                ? (economy!['loadout_value'] as num).toInt()
                : null;
        // damage_events 求和 (排除尖刺自伤 999, 见 match_stats).
        final damageEventsRaw =
            _asList(ps['damage_events']);
        final damageEvents = <DamageEvent>[];
        for (final rawDe in damageEventsRaw) {
          final de = _asMap(rawDe);
          if (de == null) continue;
          damageEvents.add(DamageEvent(
            receiverPuuid: (de['receiver_puuid'] ?? '').toString(),
            damage: _asNum(de['damage'])?.toInt() ?? 0,
          ));
        }
        if (damageEvents.isNotEmpty) {
          hasDamageEvents.add(puuid);
          roundsDamageByPuuid[puuid] =
              (roundsDamageByPuuid[puuid] ?? 0) +
                  sumDamageEvents(damageEvents, puuid);
        }
        roundStats.add(RoundPlayerStat(
          puuid: puuid.isEmpty ? null : puuid,
          name: namesByPuuid[puuid]?['name'],
          tag: namesByPuuid[puuid]?['tag'],
          damage: _asNum(ps['damage'])?.toInt(),
          damageEventsSum: damageEvents.isEmpty
              ? null
              : sumDamageEvents(damageEvents, puuid),
          kills: _asNum(ps['kills'])?.toInt(),
          score: _asNum(ps['score'])?.toInt(),
          loadoutValue: loadoutValue,
          weapon: _asString(economy?['weapon']),
          armor: _asString(economy?['armor']),
          credits: _asNum(economy?['remaining'])?.toInt(),
        ));
        // kill_events (归属击杀者的逐回合击杀记录).
        final killEventsRaw = _asList(ps['kill_events']);
        for (final rawKe in killEventsRaw) {
          final ke = _asMap(rawKe);
          if (ke == null) continue;
          final killerPuuid = (ke['killer_puuid'] ?? '').toString();
          final victimPuuid = (ke['victim_puuid'] ?? '').toString();
          // v1.4.8 (截图问题 1): 回合内时间只认 time_in_round 是错的,
          // 真实键名是 kill_time_in_round (Phase 1 报告 §四).
          final timeMs = _readKillTimeInRound(ke);
          final weaponId = (ke['damage_weapon_id'] ?? '').toString();
          // 同一击杀可能在击杀者与受害者两侧各出现一次: 只认 baseKey
          // 去重 (同回合同对杀手用不同武器杀两次不能合并, baseKey 含武器).
          final baseKey =
              '$roundNumber|$killerPuuid|$victimPuuid|$weaponId';
          final weaponAssets =
              _asMap(ke['damage_weapon_assets']);
          final loc = _readKillLocations(ke, killerPuuid, victimPuuid);
          final fresh = KillEvent(
            roundNumber: roundNumber,
            killerPuuid: killerPuuid.isEmpty ? null : killerPuuid,
            killerName: namesByPuuid[killerPuuid]?['name'],
            killerTag: namesByPuuid[killerPuuid]?['tag'],
            victimPuuid: victimPuuid.isEmpty ? null : victimPuuid,
            victimName: namesByPuuid[victimPuuid]?['name'],
            victimTag: namesByPuuid[victimPuuid]?['tag'],
            weaponName: _asString(ke['damage_weapon_name']),
            weaponId: weaponId.isEmpty ? null : weaponId,
            weaponIconUrl: _asString(weaponAssets?['display_icon']) ??
                _asString(weaponAssets?['killfeed_icon']),
            timeInRoundMs: timeMs,
            timeInMatchMs: _readKillTimeInMatch(ke),
            assistants: _asList(ke['assistants'])
                .map((e) => e.toString())
                .toList(),
            killerX: loc.kx,
            killerY: loc.ky,
            victimX: loc.vx,
            victimY: loc.vy,
          );
          final existingIdx = killIndexByBase[baseKey];
          if (existingIdx != null) {
            // 两侧重复出现: 只补缺失字段, 不多加一条.
            allKills[existingIdx] =
                fillMissing(allKills[existingIdx], fresh);
            continue;
          }
          killIndexByBase[baseKey] = allKills.length;
          allKills.add(fresh);
        }
      }
      rounds.add(MatchRound(
        roundNumber: roundNumber,
        winningTeam: _asString(r['winning_team']),
        endType: _asString(r['end_type']),
        bombPlanted: r['bomb_planted'] == true,
        bombDefused: r['bomb_defused'] == true,
        playerStats: roundStats,
        plantEvents: parseSpikeEvents(
            _asList(r['plant_events']), true, namesByPuuid),
        defuseEvents: parseSpikeEvents(
            _asList(r['defuse_events']), false, namesByPuuid),
      ));
    }
    // 顶层 kills[] (v1.4.10): 只补 rounds 里没有的击杀, 或给已有条目
    // 补缺失的时间/位置 — 绝不因时间/回合号不一致而多加一条 (之前
    // dedup 键含时间, 且已有时间时仍会 add, 导致每杀记两次).
    // 顶层 'round' 若与 rounds 的 i+1 差 1 (0 起编号), 用 ±1 兜底
    // 匹配: 只用于补字段, 不新增, 不会吃掉真实击杀 (rounds 里的
    // 条目全部保留).
    final topKills = _asList(data['kills']);
    for (final rawKe in topKills) {
      final ke = _asMap(rawKe);
      if (ke == null) continue;
      final killerPuuid = (ke['killer_puuid'] ?? '').toString();
      final victimPuuid = (ke['victim_puuid'] ?? '').toString();
      final timeMs = _readKillTimeInRound(ke);
      final timeInMatchMs = _readKillTimeInMatch(ke);
      final roundNumber = _asNum(ke['round'])?.toInt() ?? 0;
      final weaponId = (ke['damage_weapon_id'] ?? '').toString();
      final baseKey = '$roundNumber|$killerPuuid|$victimPuuid|$weaponId';
      final weaponAssets = _asMap(ke['damage_weapon_assets']);
      final loc = _readKillLocations(ke, killerPuuid, victimPuuid);
      final fresh = KillEvent(
        roundNumber: roundNumber,
        killerPuuid: killerPuuid.isEmpty ? null : killerPuuid,
        killerName: namesByPuuid[killerPuuid]?['name'],
        killerTag: namesByPuuid[killerPuuid]?['tag'],
        victimPuuid: victimPuuid.isEmpty ? null : victimPuuid,
        victimName: namesByPuuid[victimPuuid]?['name'],
        victimTag: namesByPuuid[victimPuuid]?['tag'],
        weaponName: _asString(ke['damage_weapon_name']),
        weaponId: weaponId.isEmpty ? null : weaponId,
        weaponIconUrl: _asString(weaponAssets?['display_icon']) ??
            _asString(weaponAssets?['killfeed_icon']),
        timeInRoundMs: timeMs,
        timeInMatchMs: timeInMatchMs,
        assistants: _asList(ke['assistants'])
            .map((e) => e.toString())
            .toList(),
        killerX: loc.kx,
        killerY: loc.ky,
        victimX: loc.vx,
        victimY: loc.vy,
      );
      // 已有同条击杀: 只补缺失字段, 不新增. 回合号先精确匹配,
      // 再用 ±1 兜底 (顶层 round 可能是 0 起编号).
      var existingIdx = killIndexByBase[baseKey];
      existingIdx ??= killIndexByBase[
          '${roundNumber + 1}|$killerPuuid|$victimPuuid|$weaponId'];
      existingIdx ??= killIndexByBase[
          '${roundNumber - 1}|$killerPuuid|$victimPuuid|$weaponId'];
      if (existingIdx != null) {
        allKills[existingIdx] = fillMissing(allKills[existingIdx], fresh);
        continue;
      }
      killIndexByBase[baseKey] = allKills.length;
      allKills.add(fresh);
    }

    final parsed = <MatchPlayer>[];
    for (final raw in all) {
      final p = _asMap(raw);
      if (p == null) continue;
      final stats = _asMap(p['stats']);
      // Phase 5 (截图问题 2/3): 命中数用 _readShots 统一读 — 平铺
      // headshots/bodyshots/legshots 优先, 旧 shots.head 形态兜底.
      // 之前只读嵌套 shots, 平铺形态的比赛里每人爆头率全是 "—",
      // 命中分布整张卡都是「尚无资料」.
      final shots = _readShots(stats);
      final headshots = shots.head;
      final body = shots.body;
      final leg = shots.leg;
      double? hsPct;
      final totalShots = (headshots ?? 0) + (body ?? 0) + (leg ?? 0);
      if (headshots != null && totalShots > 0) {
        hsPct = headshots / totalShots * 100;
      }
      final kills = _asNum(stats?['kills'])?.toInt();
      final deaths = _asNum(stats?['deaths'])?.toInt();
      final score = _asNum(stats?['score'])?.toInt();
      final puuid = (p['puuid'] ?? '').toString();
      // 该局段位 (v1.4.9, 记分板队员行): v2/v3 响应自带 currenttier
      // (数字) 与 currenttier_patched (名字); 有名字优先用名字,
      // 只有数字时按段位表回退; 都没有为 null (不显示段位, 不猜).
      final currentTier = _asNum(p['currenttier'])?.toInt();
      final currentTierName = _asString(p['currenttier_patched']) ??
          (currentTier != null ? tierNameFromId(currentTier) : null);
      // 特工图与卡面: 直接取响应里的 assets (无需 UUID 查表).
      final assets = _asMap(p['assets']);
      final agentAssets = _asMap(assets?['agent']);
      final cardAssets = _asMap(assets?['card']);
      final economy = _asMap(p['economy']);
      final spent = _asMap(economy?['spent']);
      final loadout = _asMap(economy?['loadout_value']);
      // 伤害: rounds damage_events 求和优先 (更准), 无逐回合数据时
      // 回退玩家顶层 damage_made (真实 v2 响应位置, 见 Henrik
      // issue #62), 再兜底 stats 内各形态; 都没有则为 null (暂无数据).
      final fromRounds = hasDamageEvents.contains(puuid);
      final damageMade = fromRounds
          ? roundsDamageByPuuid[puuid]
          : _asNum(p['damage_made'])?.toInt() ??
              _asNum(_asMap(p['damage'])?['dealt'])?.toInt() ??
              _asNum(stats?['damage_made'])?.toInt() ??
              _asNum(_asMap(stats?['damage'])?['dealt'])?.toInt();
      parsed.add(MatchPlayer(
        name: (p['name'] ?? '').toString(),
        tag: (p['tag'] ?? '').toString(),
        puuid: puuid,
        teamId: (p['team'] ?? '').toString(),
        agentName: _asString(p['character']),
        agentImage: _asString(agentAssets?['small']),
        characterId: _asString(p['character']),
        cardSmallImage: _asString(cardAssets?['small']),
        kills: kills,
        deaths: deaths,
        assists: _asNum(stats?['assists'])?.toInt(),
        // ACS = 总战斗分 / 回合数 (不是 score 本身).
        acs: computeAcs(score, roundsPlayed),
        combatScore: score,
        damageMade: damageMade,
        damageReceived: _asNum(p['damage_received'])?.toInt() ??
            _asNum(_asMap(p['damage'])?['received'])?.toInt() ??
            _asNum(stats?['damage_received'])?.toInt() ??
            _asNum(_asMap(stats?['damage'])?['received'])?.toInt(),
        roundsDamage:
            fromRounds ? roundsDamageByPuuid[puuid] : null,
        currentTier: currentTier,
        currentTierName: currentTierName,
        damageFromRounds: fromRounds,
        headShots: headshots,
        bodyShots: body,
        legShots: leg,
        kd: _kdRatio(stats),
        headshotPct: hsPct,
        economySpent: _asNum(spent?['overall'])?.toInt(),
        loadoutValue: _asNum(loadout?['overall'])?.toInt(),
        isCurrentUser: _asString(p['name'])?.toLowerCase() ==
                currentName.toLowerCase() &&
            _asString(p['tag'])?.toLowerCase() == currentTag.toLowerCase(),
      ));
    }
    // MVP: ACS 最高者 (仅当 ACS 字段存在时).
    MatchPlayer? mvp;
    int bestAcs = -1;
    for (final p in parsed) {
      if ((p.acs ?? -1) > bestAcs) {
        bestAcs = p.acs!;
        mvp = p;
      }
    }
    final withMvp = parsed
        .map((p) => MatchPlayer(
              name: p.name,
              tag: p.tag,
              puuid: p.puuid,
              teamId: p.teamId,
              agentName: p.agentName,
              agentImage: p.agentImage,
              characterId: p.characterId,
              cardSmallImage: p.cardSmallImage,
              kills: p.kills,
              deaths: p.deaths,
              assists: p.assists,
              acs: p.acs,
              combatScore: p.combatScore,
              damageMade: p.damageMade,
              damageReceived: p.damageReceived,
              roundsDamage: p.roundsDamage,
              damageFromRounds: p.damageFromRounds,
              currentTier: p.currentTier,
              currentTierName: p.currentTierName,
              kd: p.kd,
              headshotPct: p.headshotPct,
              headShots: p.headShots,
              bodyShots: p.bodyShots,
              legShots: p.legShots,
              economySpent: p.economySpent,
              loadoutValue: p.loadoutValue,
              primaryWeapon: p.primaryWeapon,
              isMvp: identical(p, mvp),
              isCurrentUser: p.isCurrentUser,
            ))
        .toList();
    // Red 队 = 进攻方配色, Blue 队 = 防守方配色 (按用户确认的红攻绿守).
    // 注意: 实际攻守会随半场互换; 分栏标题写「进攻方 (红队)」「防守方
    // (蓝队)」并以比分段落为准, 攻守拆分见 attackDefenseSplit 推导.
    // 非红/蓝队伍 (其它模式) 不强制归入两队, 单独列在进攻方栏下方
    // —— 由 MatchDetailPage 按实际 team 分组渲染, 此处保留原分组
    // 以兼容旧调用, others 仍并入 attackers.
    final attackers =
        withMvp.where((p) => p.teamId.toLowerCase() == 'red').toList();
    final defenders =
        withMvp.where((p) => p.teamId.toLowerCase() == 'blue').toList();
    final others =
        withMvp.where((p) => p.teamId.toLowerCase() != 'red' && p.teamId.toLowerCase() != 'blue').toList();
    // v1.4.6: 响应是否携带安包/拆除事件字段 — 任意一回合含
    // bomb_planted/bomb_defused 键即为 true.
    final bombEventsAvailable = roundsRaw.any((r) {
      final m = _asMap(r);
      return m != null &&
          (m.containsKey('bomb_planted') || m.containsKey('bomb_defused'));
    });
    return MatchDetail(
      matchId: matchId,
      mapName: _asString(meta['map']),
      mode: _asString(meta['mode']),
      // 游戏时间 (v1.4.9, 记分板头): metadata.game_start (秒级时间戳).
      // v2.0.2: 与 parseMatches 同款键名兜底.
      startedAt: _parseGameStart(meta['game_start'] ??
          meta['game_start_patched'] ??
          meta['started_at'] ??
          meta['start_time'] ??
          data['game_start'] ??
          data['game_start_patched']),
      // Phase 5 (截图问题 5): game_length 以秒为单位, 统一换算成毫秒
      // (之前直接当毫秒用, 对局详情页顶的时长同样显示成 0:02).
      // v2.0.3: 真实 v4 只有 game_length_in_ms (毫秒).
      durationMs: _gameLengthToMs(
          meta['game_length_in_ms'] ?? meta['game_length']),
      roundsAttackWon: redRounds?.toInt(),
      roundsDefenseWon: blueRounds?.toInt(),
      roundsPlayed: roundsPlayed,
      attackers: [...attackers, ...others],
      defenders: defenders,
      mvp: mvp,
      rounds: rounds,
      kills: allKills,
      weaponKills: aggregateWeaponKills(allKills),
      firstBloods: firstBloodsOfMatch(allKills),
      bombEventsAvailable: bombEventsAvailable,
    );
  }

  static double? _kdRatio(Map<String, dynamic>? stats) {
    final kills = _asNum(stats?['kills']);
    final deaths = _asNum(stats?['deaths']);
    if (kills == null || deaths == null || deaths == 0) return null;
    return kills / deaths;
  }

  /// GET /v1/content?locale=xx — 特工/地图/段位等官方内容 (名称以官方译名为准).
  Future<Map<String, dynamic>> getContent({String locale = 'en-US'}) async {
    final j = await _get('/v1/content', query: {'locale': locale});
    return (j['data'] as Map<String, dynamic>?) ?? {};
  }

  void dispose() => _client.close();
}
