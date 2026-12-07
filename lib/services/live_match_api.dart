// 正在对局中 (Live Match, 2.1.3): 后端 API 客户端.
// 端点 (后端契约, 与 Rust Companion 共用):
//   POST   /api/v1/companion/pair            配对码 + 二维码载荷
//   GET    /api/v1/companion/devices         已绑定设备列表
//   DELETE /api/v1/companion/devices/:id     解绑设备
//   GET    /api/v1/live-match/current        当前实时对局 (无对局时为 null)
//   WS     /api/v1/live-match/stream         实时快照推送 (见 live_ws.dart)
// 全部请求带用户 Token; 401 时用 onRefreshToken 刷新一次后重试.
// 未登录 (token 为空) 时直接抛 LiveMatchException(UNAUTHORIZED),
// 不发请求. 错误原样透传后端 error 码, 不编造成功.

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'auth_api.dart';
import 'live_match_models.dart';
import 'proxy_client.dart';

class LiveMatchException implements Exception {
  final String code;
  final String message;
  final int? statusCode;
  const LiveMatchException(this.code, this.message, {this.statusCode});

  bool get unauthorized => code == 'UNAUTHORIZED' || statusCode == 401;
  bool get notFound => statusCode == 404;
}

class LiveMatchApi {
  final String baseUrl;
  final String? token;
  final TokenRefreshCallback? onRefreshToken;
  final http.Client _client;

  static const Duration requestTimeout = Duration(seconds: 30);

  LiveMatchApi({
    required this.baseUrl,
    required this.token,
    this.onRefreshToken,
    http.Client? client,
  }) : _client = client ?? ProxyHttpClient();

  String get _base => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> _authHeaders(String t) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $t',
      };

  static Map<String, dynamic>? _decode(String body) {
    try {
      final d = jsonDecode(body);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  LiveMatchException _asError(http.Response res) {
    final d = _decode(res.body);
    final code = d?['error']?.toString() ??
        d?['code']?.toString() ??
        'HTTP_${res.statusCode}';
    final message =
        d?['message']?.toString() ?? 'HTTP ${res.statusCode}';
    return LiveMatchException(code, message, statusCode: res.statusCode);
  }

  /// 401 时刷新一次 Token 并重试 (仅一次); 刷新失败原样抛 401.
  Future<T> _withRefresh<T>(Future<T> Function(String t) call) async {
    final t = token;
    if (t == null || t.trim().isEmpty) {
      throw const LiveMatchException('UNAUTHORIZED', 'Not logged in',
          statusCode: 401);
    }
    try {
      return await call(t.trim());
    } on LiveMatchException catch (e) {
      if (e.statusCode != 401 || onRefreshToken == null) rethrow;
      final fresh = await onRefreshToken!();
      if (fresh == null || fresh.isEmpty) rethrow;
      return await call(fresh);
    }
  }

  /// POST /api/v1/companion/pair — 取一次性配对码 (6 位, 10 分钟有效)
  /// 与二维码载荷. 用户在 PC Companion 里输入配对码完成绑定.
  Future<PairingInfo> pairCompanion() async {
    return _withRefresh((t) async {
      final res = await _client
          .post(Uri.parse('$_base/api/v1/companion/pair'),
              headers: _authHeaders(t), body: jsonEncode({}))
          .timeout(requestTimeout);
      if (res.statusCode == 200 || res.statusCode == 201) {
        final d = _decode(res.body);
        if (d == null) {
          throw const LiveMatchException('BAD_RESPONSE', 'Bad response',
              statusCode: 200);
        }
        final info = PairingInfo.fromJson(d);
        if (info.pairingCode.isEmpty) {
          throw const LiveMatchException(
              'BAD_RESPONSE', 'Empty pairing code',
              statusCode: 200);
        }
        return info;
      }
      throw _asError(res);
    });
  }

  /// GET /api/v1/companion/devices — 已绑定设备列表.
  Future<List<CompanionDevice>> listDevices() async {
    return _withRefresh((t) async {
      final res = await _client
          .get(Uri.parse('$_base/api/v1/companion/devices'),
              headers: _authHeaders(t))
          .timeout(requestTimeout);
      if (res.statusCode != 200) throw _asError(res);
      final d = _decode(res.body);
      if (d == null) {
        throw const LiveMatchException('BAD_RESPONSE', 'Bad response',
            statusCode: 200);
      }
      final raw = d['devices'] ?? d['data'];
      if (raw is! List) return <CompanionDevice>[];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(CompanionDevice.fromJson)
          .where((e) => e.id.isNotEmpty)
          .toList();
    });
  }

  /// DELETE /api/v1/companion/devices/:id — 解绑一台设备.
  Future<void> revokeDevice(String deviceId) async {
    return _withRefresh((t) async {
      final res = await _client
          .delete(
              Uri.parse(
                  '$_base/api/v1/companion/devices/${Uri.encodeComponent(deviceId)}'),
              headers: _authHeaders(t))
          .timeout(requestTimeout);
      if (res.statusCode != 200 && res.statusCode != 204) {
        throw _asError(res);
      }
    });
  }

  /// GET /api/v1/live-match/current — 当前实时对局, 无对局时返回 null
  /// (后端返回 {match: null} / {data: null} / 404 都按「无对局」处理,
  /// 不抛错; 其它失败才抛).
  Future<LiveMatchSnapshot?> fetchCurrent() async {
    return _withRefresh((t) async {
      final res = await _client
          .get(Uri.parse('$_base/api/v1/live-match/current'),
              headers: _authHeaders(t))
          .timeout(requestTimeout);
      if (res.statusCode == 404) return null;
      if (res.statusCode != 200) throw _asError(res);
      final d = _decode(res.body);
      if (d == null) return null;
      // {match: null} / {data: null} / {} 都是「无对局」.
      if (d['match'] == null &&
          d['data'] == null &&
          !d.containsKey('players') &&
          !d.containsKey('status')) {
        return null;
      }
      return LiveMatchSnapshot.tryParse(d);
    });
  }

  /// WS 推送地址: http->ws, https->wss, 路径固定.
  /// Web 端无法在 WebSocket 握手里带 Authorization 头, token 改走
  /// ?token= 查询参数 (见 live_ws_web.dart); 后端须接受该方式,
  /// 否则 Web 端收不到推送 (此时仍可用 GET 轮询 + 下拉刷新).
  Uri streamUri({String? token}) {
    final base = Uri.parse(_base);
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    final query = <String, String>{...base.queryParameters};
    if (token != null && token.isNotEmpty) query['token'] = token;
    return base.replace(
      scheme: scheme,
      path: '/api/v1/live-match/stream',
      queryParameters: query.isEmpty ? null : query,
    );
  }
}
