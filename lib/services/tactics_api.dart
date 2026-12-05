// 战术地图 API 客户端 (后端 /api/v1/tactics).
// 失败时抛 TacticsException (带后端 error 码, 界面按码显示真实文案,
// 不编造); 401 时调 onRefreshToken 换新 Token 重试一次.
// 服务端返回格式错误 (BAD_RESPONSE) 的文案按 localeProvider 的语言
// 本地化; 服务端返回的原始错误信息原样显示, 不翻译.
// 新建方案每次生成一个 UUID 幂等键 (idempotencyKey) 随请求带上,
// 服务端唯一索引保证双击 / 卡顿重发只扣一次.
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../l10n/localization.dart';
import '../models/tactics.dart';
import 'auth_api.dart' show TokenRefreshCallback;
import 'proxy_client.dart';

class TacticsException implements Exception {
  final String code;
  final String message;
  final int? statusCode;
  final int? remaining;
  final String? resetAt;
  const TacticsException(this.code, this.message, {this.statusCode, this.remaining, this.resetAt});

  bool get limitReached => code == 'TACTICS_DAILY_LIMIT_REACHED';
  bool get versionConflict => code == 'VERSION_CONFLICT';
  bool get notFound => code == 'NOT_FOUND';
  bool get forbidden => code == 'FORBIDDEN';
}

class TacticsPlanDetailResult {
  final TacticsPlan plan;
  final List<TacticsPage> pages;
  final bool deduped;
  const TacticsPlanDetailResult({required this.plan, required this.pages, this.deduped = false});
}

class TacticsApi {
  final String backendBaseUrl;
  final String? Function() tokenProvider;
  final TokenRefreshCallback? onRefreshToken;
  final String Function() localeProvider;
  final http.Client _client;

  static const Duration requestTimeout = Duration(seconds: 60);

  static String _defaultLocale() => 'en';

  TacticsApi({
    required this.backendBaseUrl,
    required this.tokenProvider,
    this.onRefreshToken,
    this.localeProvider = _defaultLocale,
    http.Client? client,
  }) : _client = client ?? ProxyHttpClient();

  String get _base => backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> _headers(String? token) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  Never _throwFor(http.Response res) {
    String code = 'REQUEST_FAILED';
    String message = 'HTTP ${res.statusCode}';
    int? remaining;
    String? resetAt;
    try {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        code = body['error'] as String? ?? code;
        message = body['message'] as String? ?? message;
        remaining = (body['remaining'] as num?)?.toInt();
        resetAt = body['resetAt'] as String?;
      }
    } catch (_) {
      // 非 JSON 错误体: 保留 HTTP 状态码.
    }
    throw TacticsException(code, message, statusCode: res.statusCode, remaining: remaining, resetAt: resetAt);
  }

  Future<http.Response> _send(Future<http.Response> Function(String? token) call) async {
    var token = tokenProvider();
    var res = await call(token).timeout(requestTimeout);
    if (res.statusCode == 401 && onRefreshToken != null) {
      final fresh = await onRefreshToken!();
      if (fresh != null && fresh.isNotEmpty) {
        token = fresh;
        res = await call(token).timeout(requestTimeout);
      }
    }
    return res;
  }

  Future<Map<String, dynamic>> _getJson(String path, {Map<String, String>? query}) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: query);
    final res = await _send((token) => _client.get(uri, headers: _headers(token)));
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic>) {
      throw TacticsException('BAD_RESPONSE', tr(localeProvider(), 'tacticsErrBadResponse'));
    }
    return body;
  }

  Future<Map<String, dynamic>> _sendJson(String method, String path, Map<String, dynamic> body) async {
    final uri = Uri.parse('$_base$path');
    Future<http.Response> call(String? token) {
      final headers = _headers(token);
      final payload = jsonEncode(body);
      return switch (method) {
        'POST' => _client.post(uri, headers: headers, body: payload),
        'PATCH' => _client.patch(uri, headers: headers, body: payload),
        'PUT' => _client.put(uri, headers: headers, body: payload),
        _ => _client.post(uri, headers: headers, body: payload),
      };
    }

    final res = await _send(call);
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) {
      throw TacticsException('BAD_RESPONSE', tr(localeProvider(), 'tacticsErrBadResponse'));
    }
    return decoded;
  }

  Future<void> _delete(String path) async {
    final uri = Uri.parse('$_base$path');
    final res = await _send((token) => _client.delete(uri, headers: _headers(token)));
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
  }

  static TacticsPlanDetailResult _parseDetail(Map<String, dynamic> json) {
    final plan = TacticsPlan.fromJson(json['plan'] as Map<String, dynamic>? ?? {});
    final pagesRaw = json['pages'] as List<dynamic>? ?? [];
    final pages = pagesRaw.whereType<Map<String, dynamic>>().map(TacticsPage.fromJson).toList();
    return TacticsPlanDetailResult(
      plan: plan,
      pages: pages,
      deduped: json['deduped'] as bool? ?? false,
    );
  }

  Future<TacticsLimits> getLimits() async {
    final json = await _getJson('/api/v1/tactics/limits');
    return TacticsLimits.fromJson(json);
  }

  Future<({List<TacticsPlan> plans, int total})> listPlans({
    String? mapUuid,
    String? side,
    String? category,
    String? folderId,
    bool? favorite,
    String? search,
    bool? sharedWithMe,
    int limit = 20,
    int offset = 0,
  }) async {
    final query = <String, String>{
      'limit': '$limit',
      'offset': '$offset',
      if (mapUuid != null) 'mapUuid': mapUuid,
      if (side != null) 'side': side,
      if (category != null) 'category': category,
      if (folderId != null) 'folderId': folderId,
      if (favorite == true) 'favorite': 'true',
      if (search != null && search.isNotEmpty) 'search': search,
      if (sharedWithMe == true) 'sharedWithMe': 'true',
    };
    final json = await _getJson('/api/v1/tactics', query: query);
    final raw = json['plans'] as List<dynamic>? ?? [];
    return (
      plans: raw.whereType<Map<String, dynamic>>().map(TacticsPlan.fromJson).toList(),
      total: (json['total'] as num? ?? 0).toInt(),
    );
  }

  Future<TacticsPlanDetailResult> getPlan(String planId) async {
    final json = await _getJson('/api/v1/tactics/$planId');
    return _parseDetail(json);
  }

  Future<TacticsPlanDetailResult> getSharedPlan(String token) async {
    final json = await _getJson('/api/v1/tactics/shared/$token');
    return _parseDetail(json);
  }

  Future<TacticsPlanDetailResult> createPlan({
    required String name,
    required String mapUuid,
    required String mapName,
    String? mapAssetVersion,
    required String side,
    String category = 'custom',
    String? folderId,
    List<TacticsPage> pages = const [],
    String? idempotencyKey,
  }) async {
    final json = await _sendJson('POST', '/api/v1/tactics', {
      'name': name,
      'mapUuid': mapUuid,
      'mapName': mapName,
      if (mapAssetVersion != null) 'mapAssetVersion': mapAssetVersion,
      'side': side,
      'category': category,
      if (folderId != null) 'folderId': folderId,
      'pages': pages.map((p) => p.toJson()).toList(),
      'idempotencyKey': idempotencyKey ?? newIdempotencyKey(),
    });
    return _parseDetail(json);
  }

  Future<TacticsPlan> updatePlan(
    String planId, {
    String? name,
    String? category,
    String? folderId,
    bool clearFolder = false,
    bool? isFavorite,
    String? side,
    int? version,
  }) async {
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (category != null) body['category'] = category;
    if (clearFolder) {
      body['folderId'] = null;
    } else if (folderId != null) {
      body['folderId'] = folderId;
    }
    if (isFavorite != null) body['isFavorite'] = isFavorite;
    if (side != null) body['side'] = side;
    if (version != null) body['version'] = version;
    final json = await _sendJson('PATCH', '/api/v1/tactics/$planId', body);
    return TacticsPlan.fromJson(json['plan'] as Map<String, dynamic>? ?? {});
  }

  /// 编辑器保存: 整体替换 pages (不扣次数). 返回新版本号.
  Future<({TacticsPlan plan, List<TacticsPage> pages})> savePages(
    String planId,
    List<TacticsPage> pages, {
    int? version,
  }) async {
    final json = await _sendJson('PUT', '/api/v1/tactics/$planId/pages', {
      'pages': pages.map((p) => p.toJson()).toList(),
      if (version != null) 'version': version,
    });
    final plan = TacticsPlan.fromJson(json['plan'] as Map<String, dynamic>? ?? {});
    final raw = json['pages'] as List<dynamic>? ?? [];
    return (plan: plan, pages: raw.whereType<Map<String, dynamic>>().map(TacticsPage.fromJson).toList());
  }

  Future<void> deletePlan(String planId) async {
    await _delete('/api/v1/tactics/$planId');
  }

  Future<TacticsPlanDetailResult> duplicatePlan(String planId, {String? idempotencyKey}) async {
    final json = await _sendJson('POST', '/api/v1/tactics/$planId/duplicate', {
      'idempotencyKey': idempotencyKey ?? newIdempotencyKey(),
    });
    return _parseDetail(json);
  }

  Future<({String shareToken, String shareUrl})> sharePlan(String planId) async {
    final json = await _sendJson('POST', '/api/v1/tactics/$planId/share', {});
    final share = json['share'] as Map<String, dynamic>? ?? {};
    return (
      shareToken: share['shareToken'] as String? ?? '',
      shareUrl: json['shareUrl'] as String? ?? '',
    );
  }

  Future<void> revokeShare(String planId, String shareId) async {
    await _delete('/api/v1/tactics/$planId/shares/$shareId');
  }

  Future<void> grantEdit(String planId, String userId) async {
    await _sendJson('POST', '/api/v1/tactics/$planId/grants', {'userId': userId});
  }

  Future<void> revokeGrant(String planId, String userId) async {
    await _delete('/api/v1/tactics/$planId/grants/$userId');
  }

  Future<List<Map<String, dynamic>>> listVersions(String planId) async {
    final json = await _getJson('/api/v1/tactics/$planId/versions');
    final raw = json['versions'] as List<dynamic>? ?? [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> listFolders() async {
    final json = await _getJson('/api/v1/tactics/folders');
    final raw = json['folders'] as List<dynamic>? ?? [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  Future<Map<String, dynamic>> createFolder(String name) async {
    final json = await _sendJson('POST', '/api/v1/tactics/folders', {'name': name});
    return json['folder'] as Map<String, dynamic>? ?? {};
  }

  Future<void> deleteFolder(String folderId) async {
    await _delete('/api/v1/tactics/folders/$folderId');
  }
}
