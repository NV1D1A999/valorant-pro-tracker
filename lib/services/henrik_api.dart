import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'models.dart';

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
}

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
    }
  }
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

class HenrikApi {
  static const String baseUrl = 'https://api.henrikdev.xyz/valorant';

  /// v1.1: 超时 20s -> 60s. Henrik 服务器在境外, 国内直连常需 10s 以上,
  /// 20s 在弱网/VPN 下极易误判为“网络连接失败”.
  static const Duration requestTimeout = Duration(seconds: 60);

  /// 失败自动重试一次 (仅 timeout / dns / tls / network / 5xx;
  /// 401/403/404/429 不重试, 重试也解决不了).
  static const int maxAttempts = 2;

  final String? apiKey;
  final http.Client _client;

  /// 最后一次请求的诊断 (成功与失败都记录).
  NetworkDiag? lastDiag;

  HenrikApi({required this.apiKey, http.Client? client})
      : _client = client ?? http.Client();

  bool get hasKey => apiKey != null && apiKey!.trim().isNotEmpty;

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
        final decoded = jsonDecode(res.body);
        if (decoded is! Map<String, dynamic>) {
          throw HenrikException(HenrikErrorKind.server, 'Bad response',
              statusCode: 200, durationMs: ms, attempts: attempts);
        }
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

  /// GET /v1/account/{name}/{tag} — 玩家账号 (头像卡面、等级).
  Future<PlayerProfile> getAccount(String name, String tag) async {
    final j = await _get(
        '/v1/account/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}');
    return PlayerProfile.fromAccountJson(j);
  }

  /// GET /v1/mmr/{affinity}/{name}/{tag} — 当前段位、RR、历史最高.
  Future<PlayerProfile> getMmr(
      PlayerProfile base, String affinity, String name, String tag) async {
    final j = await _get(
        '/v1/mmr/$affinity/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}');
    return base.withMmr(j);
  }

  /// GET /v3/matches/{affinity}/{name}/{tag} — 历史对局 (分页 size, 默认 20).
  Future<List<MatchSummary>> getMatches(String affinity, String name,
      String tag, {int size = 20}) async {
    final j = await _get(
      '/v3/matches/$affinity/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}',
      query: {'size': '$size'},
    );
    final data = j['data'] as List<dynamic>? ?? [];
    final out = <MatchSummary>[];
    for (final raw in data) {
      final m = raw as Map<String, dynamic>;
      final meta = m['metadata'] as Map<String, dynamic>? ?? {};
      final players = m['players'] as Map<String, dynamic>? ?? {};
      final all = players['all_players'] as List<dynamic>? ?? [];
      // 找到查询玩家本人 (按 puuid 无法在此处匹配; 用第一条玩家数据兜底时
      // 必须以 name/tag 精确匹配, 匹配不上则该场 KDA 等记为 null, 不猜).
      Map<String, dynamic>? me;
      for (final p in all) {
        final pm = p as Map<String, dynamic>;
        if ((pm['name'] as String?)?.toLowerCase() == name.toLowerCase() &&
            (pm['tag'] as String?)?.toLowerCase() == tag.toLowerCase()) {
          me = pm;
          break;
        }
      }
      final stats = me?['stats'] as Map<String, dynamic>?;
      final character = me?['character'] as String?;
      final team = (me?['team'] as String?) ?? '';
      final roundsWon = (m['teams'] as Map<String, dynamic>?)?[team.toLowerCase()]
          as Map<String, dynamic>?;
      final redWon =
          ((m['teams'] as Map<String, dynamic>?)?['red'] as Map<String, dynamic>?)?['rounds_won']
              as num?;
      final blueWon =
          ((m['teams'] as Map<String, dynamic>?)?['blue'] as Map<String, dynamic>?)?['rounds_won']
              as num?;
      final myRounds = (roundsWon?['rounds_won'] as num?)?.toInt();
      final otherRounds = team.toLowerCase() == 'red'
          ? blueWon?.toInt()
          : redWon?.toInt();
      final kills = (stats?['kills'] as num?)?.toInt();
      final deaths = (stats?['deaths'] as num?)?.toInt();
      final assists = (stats?['assists'] as num?)?.toInt();
      final score = (stats?['score'] as num?)?.toInt();
      final roundsPlayed =
          (myRounds ?? 0) + (otherRounds ?? 0);
      // 爆头率: v3 matches 不一定返回; 若无 headshots 字段则为 null (暂无数据).
      // 注意: 字段级验证待 Key, 此处只解析明确存在的字段.
      final shots = stats?['shots'] as Map<String, dynamic>?;
      final headshots = (shots?['head'] as num?)?.toInt();
      final body = (shots?['body'] as num?)?.toInt();
      final leg = (shots?['leg'] as num?)?.toInt();
      double? hsPct;
      final totalShots = (headshots ?? 0) + (body ?? 0) + (leg ?? 0);
      if (headshots != null && totalShots > 0) {
        hsPct = headshots / totalShots * 100;
      }
      out.add(MatchSummary(
        matchId: (meta['matchid'] ?? '').toString(),
        mapName: meta['map'] as String?,
        mode: meta['mode'] as String?,
        agentName: character,
        startedAt: meta['game_start'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (meta['game_start'] as num).toInt() * 1000)
            : null,
        durationMs: (meta['game_length'] is num)
            ? (meta['game_length'] as num).toInt()
            : null,
        teamScore: myRounds,
        enemyScore: otherRounds,
        won: (myRounds != null && otherRounds != null)
            ? myRounds > otherRounds
            : null,
        kills: kills,
        deaths: deaths,
        assists: assists,
        acs: (score != null && roundsPlayed > 0)
            ? (score / roundsPlayed).round()
            : null,
        headshotPct: hsPct,
      ));
    }
    return out;
  }

  /// GET /v2/match/{match_id} — 完整对局详情 (5v5, 双方各 5 人).
  Future<MatchDetail> getMatchDetail(String matchId,
      {required String currentName, required String currentTag}) async {
    final j = await _get('/v2/match/${Uri.encodeComponent(matchId)}');
    final data = j['data'] as Map<String, dynamic>? ?? {};
    final meta = data['metadata'] as Map<String, dynamic>? ?? {};
    final players = data['players'] as Map<String, dynamic>? ?? {};
    final all = players['all_players'] as List<dynamic>? ?? [];
    // 攻守: v2 详情按 rounds 段落无法直接区分攻守方; 用 team (Red/Blue) 分组,
    // 界面按「进攻方/防守方」分栏时以 match 实际 rounds 为准, 此处先按 API 的
    // Red/Blue 分组并在界面注明; 若 API 返回 teams 含 rounds 信息则以其为准.
    // 注: 用户已确认红=进攻、绿=防守的配色, 分栏标题以攻守为准.
    final teamsJson = data['teams'] as Map<String, dynamic>? ?? {};
    final redRounds =
        (teamsJson['red'] as Map<String, dynamic>?)?['rounds_won'] as num?;
    final blueRounds =
        (teamsJson['blue'] as Map<String, dynamic>?)?['rounds_won'] as num?;
    final parsed = <MatchPlayer>[];
    for (final raw in all) {
      final p = raw as Map<String, dynamic>;
      final stats = p['stats'] as Map<String, dynamic>?;
      final shots = stats?['shots'] as Map<String, dynamic>?;
      final headshots = (shots?['head'] as num?)?.toInt();
      final body = (shots?['body'] as num?)?.toInt();
      final leg = (shots?['leg'] as num?)?.toInt();
      double? hsPct;
      final totalShots = (headshots ?? 0) + (body ?? 0) + (leg ?? 0);
      if (headshots != null && totalShots > 0) {
        hsPct = headshots / totalShots * 100;
      }
      final kills = (stats?['kills'] as num?)?.toInt();
      final deaths = (stats?['deaths'] as num?)?.toInt();
      parsed.add(MatchPlayer(
        name: (p['name'] ?? '').toString(),
        tag: (p['tag'] ?? '').toString(),
        puuid: (p['puuid'] ?? '').toString(),
        teamId: (p['team'] ?? '').toString(),
        agentName: p['character'] as String?,
        kills: kills,
        deaths: deaths,
        assists: (stats?['assists'] as num?)?.toInt(),
        acs: (stats?['score'] as num?)?.toInt(),
        headShots: headshots,
        bodyShots: body,
        legShots: leg,
        kd: _kdRatio(stats),
        headshotPct: hsPct,
        economySpent: (p['economy'] as Map<String, dynamic>?)?['spent'] is num
            ? ((p['economy'] as Map<String, dynamic>)['spent'] as num).toInt()
            : null,
        isCurrentUser: (p['name'] as String?)?.toLowerCase() ==
                currentName.toLowerCase() &&
            (p['tag'] as String?)?.toLowerCase() == currentTag.toLowerCase(),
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
              kills: p.kills,
              deaths: p.deaths,
              assists: p.assists,
              acs: p.acs,
              kd: p.kd,
              headshotPct: p.headshotPct,
              headShots: p.headShots,
              bodyShots: p.bodyShots,
              legShots: p.legShots,
              economySpent: p.economySpent,
              primaryWeapon: p.primaryWeapon,
              isMvp: identical(p, mvp),
              isCurrentUser: p.isCurrentUser,
            ))
        .toList();
    // Red 队 = 进攻方配色, Blue 队 = 防守方配色 (按用户确认的红攻绿守).
    // 注意: 实际攻守会随半场互换; v2 详情不直接给攻守归属, 因此分栏标题
    // 写「进攻方 (红队)」「防守方 (蓝队)」并以比分段落为准, 不伪造归属.
    final attackers =
        withMvp.where((p) => p.teamId.toLowerCase() == 'red').toList();
    final defenders =
        withMvp.where((p) => p.teamId.toLowerCase() == 'blue').toList();
    final others =
        withMvp.where((p) => p.teamId.toLowerCase() != 'red' && p.teamId.toLowerCase() != 'blue').toList();
    return MatchDetail(
      matchId: matchId,
      mapName: meta['map'] as String?,
      mode: meta['mode'] as String?,
      durationMs: (meta['game_length'] is num)
          ? (meta['game_length'] as num).toInt()
          : null,
      roundsAttackWon: redRounds?.toInt(),
      roundsDefenseWon: blueRounds?.toInt(),
      attackers: [...attackers, ...others],
      defenders: defenders,
      mvp: mvp,
    );
  }

  static double? _kdRatio(Map<String, dynamic>? stats) {
    final kills = stats?['kills'] as num?;
    final deaths = stats?['deaths'] as num?;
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
