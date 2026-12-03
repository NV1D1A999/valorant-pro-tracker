import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config.dart';
import 'auth_api.dart';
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
  const CompleteLookupResult({
    required this.profile,
    required this.matches,
    required this.cached,
    this.quota,
    this.updatedAt,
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

  HenrikApi(
      {required this.apiKey,
      this.backendBaseUrl,
      this.backendToken,
      this.onRefreshToken,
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
      return {
        'endpoint': 'matches',
        'affinity': seg[2],
        'riotName': Uri.decodeComponent(seg[3]),
        'riotTag': Uri.decodeComponent(seg[4]),
        'size': int.tryParse(query?['size'] ?? '20') ?? 20,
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
  /// 与直连 _get 的返回约定一致. 后端错误码映射:
  /// 401 -> unauthorized (未登录/Token 失效), 403 免费次数用完 ->
  /// rateLimited, 404 -> notFound, 503 未配 Key -> server.
  /// 注意: 403 的 kind 统一为 rateLimited, 但 statusCode 保留真实值,
  /// 守卫拒绝 (COMPLETED_LOOKUP_REQUIRED, 403) 的调用方一律按
  /// statusCode == 403 判断回退, 不按 kind 判断.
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
                body: jsonEncode(body))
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
          // 后端 403 主要为免费每日次数用完 (FREE_DAILY_QUOTA_EXCEEDED).
          kind = HenrikErrorKind.rateLimited;
          retryAfter = null;
        case 404:
          kind = HenrikErrorKind.notFound;
          retryAfter = null;
        case 429:
          kind = HenrikErrorKind.rateLimited;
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
    } catch (_) {
      // MMR 失败不阻塞主流程: 段位记为暂无数据, 其余继续.
    }
    final list = await getMatches(affinity, name, tag, size: 20);
    return CompleteLookupResult(
        profile: prof,
        matches: list,
        cached: false,
        updatedAt: DateTime.now());
  }

  Future<CompleteLookupResult> _lookupCompleteViaBackend(String name,
      String tag, String affinity, {bool refresh = false}) async {
    if (backendToken == null || backendToken!.trim().isEmpty) {
      throw const HenrikException(HenrikErrorKind.unauthorized,
          'Backend login required (no user token)');
    }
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
                  'refresh': refresh,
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
          // 403 主要为免费每日 5 次完整查询用完 (FREE_DAILY_LIMIT_REACHED)
          // 或附属调用缺已完成查询 (COMPLETED_LOOKUP_REQUIRED).
          kind = HenrikErrorKind.rateLimited;
          retryAfter = null;
        case 404:
          kind = HenrikErrorKind.notFound;
          retryAfter = null;
        case 429:
          kind = HenrikErrorKind.rateLimited;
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
  /// 不改 AppState 的当前档案, 只返回数据, 供好友列表与点人进档案复用.
  Future<LightProfileResult> getLightProfile(
      String name, String tag, String affinity) async {
    var prof = await getAccount(name, tag);
    try {
      prof = await getMmr(prof, affinity, name, tag);
    } catch (_) {
      // MMR 失败不阻塞: 段位记为暂无数据, 其余继续.
    }
    final list = await getMatches(affinity, name, tag, size: 20);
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
      } catch (_) {
        // MMR 失败不阻塞: 段位记为暂无数据, 其余继续.
      }
      final matchesJson = await _postQueryBody(
        {
          'endpoint': 'by-puuid-matches',
          'puuid': puuid,
          'affinity': affinity,
          'platform': platform,
          'size': 20,
        },
        'POST /api/v1/query (by-puuid-matches)',
      );
      final list = parseMatches(matchesJson, prof.name, prof.tag);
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
    } catch (_) {
      // MMR 失败不阻塞: 段位记为暂无数据, 其余继续.
    }
    final matchesJson = await _get(
      '/v4/by-puuid/matches/$affinity/${Uri.encodeComponent(platform)}/${Uri.encodeComponent(puuid)}',
      query: {'size': '20'},
    );
    final list = parseMatches(matchesJson, prof.name, prof.tag);
    return LightProfileResult(
        profile: prof, matches: list, updatedAt: DateTime.now());
  }

  /// GET /v3/matches/{affinity}/{name}/{tag} — 历史对局 (分页 size, 默认 20).
  Future<List<MatchSummary>> getMatches(String affinity, String name,
      String tag, {int size = 20}) async {
    final j = await _get(
      '/v3/matches/$affinity/${Uri.encodeComponent(name)}/${Uri.encodeComponent(tag)}',
      query: {'size': '$size'},
    );
    return parseMatches(j, name, tag);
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

  /// 解析 matches 响应体 (Henrik v3 格式) 为对局列表.
  /// getMatches 与完整查询 lookupComplete 共用, 保证两路口径一致.
  /// v1.4.6: 畸形 JSON 不抛错 — 结构不对的条目直接跳过 (而非 `as`
  /// 强制转型抛 TypeError 让整页崩溃); head/body/leg 命中数一并
  /// 保留, 供加权总爆头率计算.
  static List<MatchSummary> parseMatches(
      Map<String, dynamic> j, String name, String tag) {
    final data = _asList(j['data']);
    final out = <MatchSummary>[];
    for (final raw in data) {
      final m = _asMap(raw);
      if (m == null) continue;
      final meta = _asMap(m['metadata']) ?? {};
      final players = _asMap(m['players']) ?? {};
      final all = _asList(players['all_players']);
      // 找到查询玩家本人 (按 puuid 无法在此处匹配; 用第一条玩家数据兜底时
      // 必须以 name/tag 精确匹配, 匹配不上则该场 KDA 等记为 null, 不猜).
      Map<String, dynamic>? me;
      for (final p in all) {
        final pm = _asMap(p);
        if (pm == null) continue;
        if (_asString(pm['name'])?.toLowerCase() == name.toLowerCase() &&
            _asString(pm['tag'])?.toLowerCase() == tag.toLowerCase()) {
          me = pm;
          break;
        }
      }
      final stats = _asMap(me?['stats']);
      final character = _asString(me?['character']);
      // 特工图: v3 响应自带 assets.agent.small (无需 UUID 查表).
      final assets = _asMap(me?['assets']);
      final agentAssets = _asMap(assets?['agent']);
      final agentImage = _asString(agentAssets?['small']);
      final team = _asString(me?['team']) ?? '';
      final teams = _asMap(m['teams']);
      final roundsWon = _asMap(teams?[team.toLowerCase()]);
      final redWon =
          _asNum((_asMap(teams?['red']))?['rounds_won']);
      final blueWon =
          _asNum((_asMap(teams?['blue']))?['rounds_won']);
      final myRounds = _asNum(roundsWon?['rounds_won'])?.toInt();
      final otherRounds = team.toLowerCase() == 'red'
          ? blueWon?.toInt()
          : redWon?.toInt();
      final kills = _asNum(stats?['kills'])?.toInt();
      final deaths = _asNum(stats?['deaths'])?.toInt();
      final assists = _asNum(stats?['assists'])?.toInt();
      final score = _asNum(stats?['score'])?.toInt();
      final roundsPlayed =
          (myRounds ?? 0) + (otherRounds ?? 0);
      // 爆头率: v3 matches 不一定返回; 若无 headshots 字段则为 null (暂无数据).
      // 注意: 字段级验证待 Key, 此处只解析明确存在的字段.
      // head/body/leg 原始命中数一并保留 (v1.4.6): 总爆头率按总命中数
      // 加权, 不再对每场百分比取算术平均.
      final shots = _asMap(stats?['shots']);
      final headshots = _asNum(shots?['head'])?.toInt();
      final body = _asNum(shots?['body'])?.toInt();
      final leg = _asNum(shots?['leg'])?.toInt();
      double? hsPct;
      final totalShots = (headshots ?? 0) + (body ?? 0) + (leg ?? 0);
      if (headshots != null && totalShots > 0) {
        hsPct = headshots / totalShots * 100;
      }
      out.add(MatchSummary(
        matchId: (meta['matchid'] ?? '').toString(),
        mapName: _asString(meta['map']),
        mode: _asString(meta['mode']),
        agentName: character,
        agentImage: agentImage,
        startedAt: meta['game_start'] is num
            ? DateTime.fromMillisecondsSinceEpoch(
                (meta['game_start'] as num).toInt() * 1000)
            : null,
        durationMs: (meta['game_length'] is num)
            ? (meta['game_length'] as num).toInt()
            : null,
        teamScore: myRounds,
        enemyScore: otherRounds,
        // v1.4.6 (Bug #3b): 平局 (双方回合数相等) 记为 null — 既不算胜
        // 也不算负; 与「回合数未知」同为 null, 界面统一显示 —,
        // 统计里单独记 draws (见 _aggregate).
        won: (myRounds != null && otherRounds != null)
            ? (myRounds == otherRounds ? null : myRounds > otherRounds)
            : null,
        kills: kills,
        deaths: deaths,
        assists: assists,
        // ACS = 总战斗分 / 回合数 (回合数 = 双方 rounds_won 之和).
        acs: computeAcs(score, roundsPlayed),
        combatScore: score,
        roundsPlayed: roundsPlayed > 0 ? roundsPlayed : null,
        damageMade: _asNum(stats?['damage_made'])?.toInt(),
        headshotPct: hsPct,
        headShots: headshots,
        bodyShots: body,
        legShots: leg,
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
  Future<MatchDetail> getMatchDetail(String matchId,
      {required String currentName, required String currentTag}) async {
    final j = await _get('/v2/match/${Uri.encodeComponent(matchId)}');
    // v1.4.6: 下面全部用 _asMap/_asList 安全取字段, 畸形 JSON 的坏条目
    // 直接跳过, 不抛 TypeError (见 _load 的兜底与 fetchMatchDetail 的转换).
    final data = _asMap(j['data']) ?? {};
    final meta = _asMap(data['metadata']) ?? {};
    final players = _asMap(data['players']) ?? {};
    final all = _asList(players['all_players']);
    final teamsJson = _asMap(data['teams']) ?? {};
    final redRounds =
        _asNum((_asMap(teamsJson['red']))?['rounds_won']);
    final blueRounds =
        _asNum((_asMap(teamsJson['blue']))?['rounds_won']);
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
    final seenKills = <String>{};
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
          final timeMs = _asNum(ke['time_in_round'])?.toInt();
          // 同一击杀可能在击杀者与受害者两侧各出现一次: 去重.
          final dedupKey =
              '$roundNumber|$killerPuuid|$victimPuuid|${timeMs ?? ''}';
          if (!seenKills.add(dedupKey)) continue;
          final weaponAssets =
              _asMap(ke['damage_weapon_assets']);
          allKills.add(KillEvent(
            roundNumber: roundNumber,
            killerPuuid: killerPuuid.isEmpty ? null : killerPuuid,
            killerName: namesByPuuid[killerPuuid]?['name'],
            killerTag: namesByPuuid[killerPuuid]?['tag'],
            victimPuuid: victimPuuid.isEmpty ? null : victimPuuid,
            victimName: namesByPuuid[victimPuuid]?['name'],
            victimTag: namesByPuuid[victimPuuid]?['tag'],
            weaponName: _asString(ke['damage_weapon_name']),
            weaponId: (ke['damage_weapon_id'] ?? '').toString().isEmpty
                ? null
                : (ke['damage_weapon_id'] ?? '').toString(),
            weaponIconUrl: _asString(weaponAssets?['display_icon']) ??
                _asString(weaponAssets?['killfeed_icon']),
            timeInRoundMs: timeMs,
            timeInMatchMs: _asNum(ke['kill_time_in_match'])?.toInt() ?? _asNum(ke['time_in_match'])?.toInt(),
            assistants: _asList(ke['assistants'])
                .map((e) => e.toString())
                .toList(),
          ));
        }
      }
      rounds.add(MatchRound(
        roundNumber: roundNumber,
        winningTeam: _asString(r['winning_team']),
        endType: _asString(r['end_type']),
        bombPlanted: r['bomb_planted'] == true,
        bombDefused: r['bomb_defused'] == true,
        playerStats: roundStats,
      ));
    }
    // 顶层 kills[] (若 rounds 里没有 kill_events, 用它补; 同样去重).
    final topKills = _asList(data['kills']);
    for (final rawKe in topKills) {
      final ke = _asMap(rawKe);
      if (ke == null) continue;
      final killerPuuid = (ke['killer_puuid'] ?? '').toString();
      final victimPuuid = (ke['victim_puuid'] ?? '').toString();
      final timeMs = _asNum(ke['time_in_round'])?.toInt();
      final roundNumber = _asNum(ke['round'])?.toInt() ?? 0;
      final dedupKey =
          '$roundNumber|$killerPuuid|$victimPuuid|${timeMs ?? ''}';
      if (!seenKills.add(dedupKey)) continue;
      final weaponAssets =
          _asMap(ke['damage_weapon_assets']);
      allKills.add(KillEvent(
        roundNumber: roundNumber,
        killerPuuid: killerPuuid.isEmpty ? null : killerPuuid,
        killerName: namesByPuuid[killerPuuid]?['name'],
        killerTag: namesByPuuid[killerPuuid]?['tag'],
        victimPuuid: victimPuuid.isEmpty ? null : victimPuuid,
        victimName: namesByPuuid[victimPuuid]?['name'],
        victimTag: namesByPuuid[victimPuuid]?['tag'],
        weaponName: _asString(ke['damage_weapon_name']),
        weaponId: (ke['damage_weapon_id'] ?? '').toString().isEmpty
            ? null
            : (ke['damage_weapon_id'] ?? '').toString(),
        weaponIconUrl: _asString(weaponAssets?['display_icon']) ??
            _asString(weaponAssets?['killfeed_icon']),
        timeInRoundMs: timeMs,
        timeInMatchMs: _asNum(ke['kill_time_in_match'])?.toInt() ?? _asNum(ke['time_in_match'])?.toInt(),
        assistants: _asList(ke['assistants'])
            .map((e) => e.toString())
            .toList(),
      ));
    }

    final parsed = <MatchPlayer>[];
    for (final raw in all) {
      final p = _asMap(raw);
      if (p == null) continue;
      final stats = _asMap(p['stats']);
      final shots = _asMap(stats?['shots']);
      final headshots = _asNum(shots?['head'])?.toInt();
      final body = _asNum(shots?['body'])?.toInt();
      final leg = _asNum(shots?['leg'])?.toInt();
      double? hsPct;
      final totalShots = (headshots ?? 0) + (body ?? 0) + (leg ?? 0);
      if (headshots != null && totalShots > 0) {
        hsPct = headshots / totalShots * 100;
      }
      final kills = _asNum(stats?['kills'])?.toInt();
      final deaths = _asNum(stats?['deaths'])?.toInt();
      final score = _asNum(stats?['score'])?.toInt();
      final puuid = (p['puuid'] ?? '').toString();
      // 特工图与卡面: 直接取响应里的 assets (无需 UUID 查表).
      final assets = _asMap(p['assets']);
      final agentAssets = _asMap(assets?['agent']);
      final cardAssets = _asMap(assets?['card']);
      final economy = _asMap(p['economy']);
      final spent = _asMap(economy?['spent']);
      final loadout = _asMap(economy?['loadout_value']);
      // 伤害: rounds damage_events 求和优先 (更准), 无逐回合数据时
      // 回退 stats.damage_made; 两者都没有则为 null (暂无数据).
      final fromRounds = hasDamageEvents.contains(puuid);
      final damageMade = fromRounds
          ? roundsDamageByPuuid[puuid]
          : _asNum(stats?['damage_made'])?.toInt();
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
        damageReceived: _asNum(stats?['damage_received'])?.toInt(),
        roundsDamage:
            fromRounds ? roundsDamageByPuuid[puuid] : null,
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
      durationMs: (meta['game_length'] is num)
          ? (meta['game_length'] as num).toInt()
          : null,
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
