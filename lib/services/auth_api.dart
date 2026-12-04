// 邮箱认证 API 客户端 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.3-1.4).
//
// 端点 (后端实现见契约 §1, 与旧 /api/v1/users/login 并存, 后者为别名):
//   POST /api/v1/auth/register | verify-email | resend-code | login
//   POST /api/v1/auth/forgot-password | reset-password | logout | refresh
//   GET  /api/v1/users/me/sessions | DELETE /api/v1/users/me/sessions/:id
//   POST /api/v1/users/me/email/change-request | verify-current
//        | send-new-code | change-confirm
//   GET  /api/v1/notices?audience=tracker
// 登录/注册/刷新随请求带 X-Device-Id / X-Device-Name / X-Device-Type.
// 验证码、密码、Key 绝不写入日志; 错误原样透传后端 error 码, 界面按码翻译.

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'auth_models.dart';
import 'proxy_client.dart';

/// 刷新 access token 的回调 (由 AppState 实现): 调
/// POST /api/v1/auth/refresh, 成功返回新 access token 并已持久化,
/// 刷新失败 (refresh token 被撤销/过期) 返回 null.
typedef TokenRefreshCallback = Future<String?> Function();

/// 后端 error 码 (原样透传, 界面按码显示真实文案, 不编造).
class AuthException implements Exception {
  final String code; // 如 EMAIL_NOT_CONFIGURED / EMAIL_NOT_VERIFIED / EMAIL_TAKEN
  final String message; // 后端 message 或 HTTP 状态
  final int? statusCode;
  final int? retryAfterSeconds;
  final int? attemptsLeft; // 验证码错误时服务端返回的剩余尝试次数
  const AuthException(this.code, this.message,
      {this.statusCode, this.retryAfterSeconds, this.attemptsLeft});

  /// 邮件服务未配置 (503 EMAIL_NOT_CONFIGURED): 界面显示真实文案,
  /// 绝不谎称验证码已发送.
  bool get mailNotConfigured => code == 'EMAIL_NOT_CONFIGURED';

  /// 邮箱未验证 (403 EMAIL_NOT_VERIFIED): 界面引导去验证 (含重发码入口).
  bool get emailNotVerified => code == 'EMAIL_NOT_VERIFIED';

  /// 邮箱已被注册 (409 EMAIL_TAKEN).
  bool get emailTaken => code == 'EMAIL_TAKEN';

  /// 验证码错误 (400, 后端返回 attemptsLeft 时界面显示剩余次数).
  bool get codeWrong => code == 'INVALID_CODE';

  /// 验证码过期/作废 (400/410).
  bool get codeExpired =>
      code == 'CODE_EXPIRED' || code == 'CODE_CONSUMED';
}

class AuthApi {
  final String backendBaseUrl;
  final http.Client _client;
  final Map<String, String> Function()? deviceHeadersProvider;

  /// 401 自动刷新回调 (AppState 注入): access token 15 分钟过期,
  /// 后端认证请求收到 401 时调它换新 Token 重试一次. 为 null 时不重试.
  final TokenRefreshCallback? onRefreshToken;

  static const Duration requestTimeout = Duration(seconds: 60);

  AuthApi({
    required this.backendBaseUrl,
    http.Client? client,
    this.deviceHeadersProvider,
    this.onRefreshToken,
  }) : _client = client ?? ProxyHttpClient();

  String get _base => backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> get _jsonHeaders => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  /// 设备头 (登录/注册/刷新时带; 未提供时为空, 不阻塞请求).
  Map<String, String> get _deviceHeaders =>
      deviceHeadersProvider?.call() ?? {};

  Map<String, String> _authHeaders(String token) => {
        ..._jsonHeaders,
        'Authorization': 'Bearer $token',
      };

  static Map<String, dynamic>? _decode(String body) {
    try {
      final d = jsonDecode(body);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  static int? _retryAfter(Map<String, String> headers) {
    final v = headers['retry-after'] ?? headers['Retry-After'];
    return v == null ? null : int.tryParse(v);
  }

  AuthException _asError(http.Response res, {String fallback = 'HTTP'}) {
    final d = _decode(res.body);
    final code = d?['error']?.toString() ??
        d?['code']?.toString() ??
        'HTTP_${res.statusCode}';
    final message = d?['message']?.toString() ?? '$fallback ${res.statusCode}';
    final retry = _retryAfter(res.headers) ??
        (d?['retryAfterSeconds'] as num?)?.toInt();
    final attemptsLeft = (d?['attemptsLeft'] as num?)?.toInt() ??
        (d?['remainingAttempts'] as num?)?.toInt();
    return AuthException(code, message,
        statusCode: res.statusCode,
        retryAfterSeconds: retry,
        attemptsLeft: attemptsLeft);
  }

  Future<http.Response> _post(String path, Map<String, dynamic> body,
      {Map<String, String>? extraHeaders}) async {
    final uri = Uri.parse('$_base$path');
    return _client
        .post(uri,
            headers: {..._jsonHeaders, ...?extraHeaders},
            body: jsonEncode(body))
        .timeout(requestTimeout);
  }

  Future<http.Response> _get(String path, {required String token}) async {
    final uri = Uri.parse('$_base$path');
    return _client
        .get(uri, headers: _authHeaders(token))
        .timeout(requestTimeout);
  }

  /// 后端认证请求 401 时刷新一次 Token 并重试 (仅一次).
  /// 刷新失败 (回调返回 null) 或重试仍 401 时原样抛 401, 不循环重试.
  /// 非 401 错误、或未注入 onRefreshToken 时直接抛原错.
  Future<T> _withRefresh<T>(
      String token, Future<T> Function(String t) call) async {
    try {
      return await call(token);
    } on AuthException catch (e) {
      if (e.statusCode != 401 || onRefreshToken == null) rethrow;
      final fresh = await onRefreshToken!();
      if (fresh == null || fresh.isEmpty) rethrow;
      return await call(fresh);
    }
  }

  /// POST /api/v1/auth/register {email, password}
  /// 成功 201 {userId, email, verificationRequired:true, resendAfterSeconds:60}.
  /// 邮箱已被已验证用户占用 -> 409 EMAIL_TAKEN; 存在但未验证 -> 重发注册码.
  Future<RegisterResult> register(String email, String password) async {
    final res = await _post('/api/v1/auth/register',
        {'email': email.trim(), 'password': password},
        extraHeaders: _deviceHeaders);
    if (res.statusCode == 201) {
      final d = _decode(res.body);
      if (d == null) throw const AuthException('BAD_RESPONSE', 'Bad response');
      return RegisterResult.fromJson(d);
    }
    throw _asError(res);
  }

  /// POST /api/v1/auth/verify-email {email, code, purpose}
  /// 成功 200 {verified:true}. 失败按服务端计错次 (5 次作废).
  Future<bool> verifyEmail(String email, String code,
      {String purpose = 'register'}) async {
    final res = await _post('/api/v1/auth/verify-email',
        {'email': email.trim(), 'code': code.trim(), 'purpose': purpose});
    if (res.statusCode == 200) return true;
    throw _asError(res);
  }

  /// POST /api/v1/auth/resend-code {email, purpose}
  /// 返回 resendAfterSeconds (60 秒内重发 -> 429 + retryAfterSeconds).
  Future<int> resendCode(String email, {String purpose = 'register'}) async {
    final res = await _post('/api/v1/auth/resend-code',
        {'email': email.trim(), 'purpose': purpose});
    if (res.statusCode == 200) {
      final d = _decode(res.body);
      return (d?['resendAfterSeconds'] as num?)?.toInt() ?? 60;
    }
    throw _asError(res);
  }

  /// POST /api/v1/auth/login {email, password} (带设备头).
  /// 未验证邮箱 -> 403 EMAIL_NOT_VERIFIED; 密码错 -> 401.
  Future<LoginResult> login(String email, String password) async {
    final res = await _post('/api/v1/auth/login',
        {'email': email.trim(), 'password': password},
        extraHeaders: _deviceHeaders);
    if (res.statusCode == 200) {
      final d = _decode(res.body);
      if (d == null) throw const AuthException('BAD_RESPONSE', 'Bad response');
      return LoginResult.fromJson(d);
    }
    throw _asError(res);
  }

  /// POST /api/v1/auth/refresh {refreshToken} (带设备头, 刷新时更新 last_seen_at).
  Future<String?> refresh(String refreshToken) async {
    final res = await _post('/api/v1/auth/refresh',
        {'refreshToken': refreshToken},
        extraHeaders: _deviceHeaders);
    if (res.statusCode == 200) {
      final d = _decode(res.body);
      return d?['accessToken'] as String?;
    }
    return null;
  }

  /// POST /api/v1/auth/logout {refreshToken} (尽力调用, 失败也不阻塞本地退出).
  Future<void> logout(String? refreshToken) async {
    if (refreshToken == null || refreshToken.isEmpty) return;
    try {
      await _post('/api/v1/auth/logout', {'refreshToken': refreshToken});
    } catch (_) {
      // 登出失败不阻塞本地清态.
    }
  }

  /// POST /api/v1/auth/forgot-password {email}
  /// 恒返回 200 通用文案 (绝不泄露邮箱是否注册); 仅已验证用户才真实发码.
  Future<void> forgotPassword(String email) async {
    final res = await _post(
        '/api/v1/auth/forgot-password', {'email': email.trim()});
    if (res.statusCode == 200) return;
    throw _asError(res);
  }

  /// POST /api/v1/auth/reset-password {email, code, newPassword, newPasswordConfirm}
  /// 成功后服务端撤销该用户全部会话 (含当前), VIP 状态与到期日不受影响.
  Future<void> resetPassword({
    required String email,
    required String code,
    required String newPassword,
    required String newPasswordConfirm,
  }) async {
    final res = await _post('/api/v1/auth/reset-password', {
      'email': email.trim(),
      'code': code.trim(),
      'newPassword': newPassword,
      'newPasswordConfirm': newPasswordConfirm,
    });
    if (res.statusCode == 200) return;
    throw _asError(res);
  }

  /// GET /api/v1/users/me/sessions (需登录).
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<List<UserSession>> fetchSessions(String token) async {
    return _withRefresh(token, (t) async {
      final res = await _get('/api/v1/users/me/sessions', token: t);
      if (res.statusCode != 200) throw _asError(res);
      final d = _decode(res.body);
      final raw = (d?['sessions'] as List<dynamic>?) ??
          (d?['data'] as List<dynamic>?) ??
          [];
      return raw
          .map((e) => UserSession.fromJson(e as Map<String, dynamic>))
          .toList();
    });
  }

  /// GET /api/v1/me (需登录, v2.0.1 / 后端 1.3.1).
  /// 返回软件账号档案 {id, email, riotName, riotTag, affinity,
  /// emailVerified, avatarDataUrl}; 无头像时 avatarDataUrl 为 null.
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<Map<String, dynamic>?> fetchMyProfile(String token) async {
    return _withRefresh(token, (t) async {
      final res = await _get('/api/v1/me', token: t);
      if (res.statusCode != 200) throw _asError(res);
      return _decode(res.body);
    });
  }

  /// POST /api/v1/me/avatar {imageBase64, mimeType} (需登录, v2.0.1 / 1.3.1).
  /// imageBase64 为不带 data: 前缀的原始 base64; mimeType 仅 image/jpeg /
  /// image/png. 成功 200 返回 {avatarDataUrl}. 失败按服务端错误码抛
  /// AuthException (AVATAR_INVALID_TYPE / AVATAR_TOO_LARGE 等).
  Future<String?> uploadAvatar(
      String token, String imageBase64, String mimeType) async {
    return _withRefresh(token, (t) async {
      final res = await _post('/api/v1/me/avatar',
          {'imageBase64': imageBase64, 'mimeType': mimeType},
          extraHeaders: _authHeaders(t));
      if (res.statusCode != 200) throw _asError(res);
      final d = _decode(res.body);
      return d?['avatarDataUrl'] as String?;
    });
  }

  /// DELETE /api/v1/me/avatar (需登录, v2.0.1 / 后端 1.3.1).
  /// 清除云端头像, 恢复默认红底首字母; 成功 200 返回 {avatarDataUrl: null}.
  Future<void> deleteAvatar(String token) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/me/avatar');
      final res = await _client
          .delete(uri, headers: _authHeaders(t))
          .timeout(requestTimeout);
      if (res.statusCode != 200) throw _asError(res);
    });
  }

  /// DELETE /api/v1/users/me/sessions/:id (需登录).
  /// 撤销当前会话 = 退出登录, 调用方据此清本地态.
  /// 返回 true 表示被撤销的是当前会话.
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<bool> revokeSession(String token, String sessionId) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/users/me/sessions/$sessionId');
      final res = await _client
          .delete(uri, headers: _authHeaders(t))
          .timeout(requestTimeout);
      if (res.statusCode == 200) {
        final d = _decode(res.body);
        return d?['revokedCurrent'] == true ||
            d?['currentRevoked'] == true ||
            d?['isCurrent'] == true;
      }
      throw _asError(res);
    });
  }

  /// POST /api/v1/users/me/email/change-request {newEmail}
  /// 向当前邮箱发验证码 (purpose=change_email, 验当前邮箱所有权).
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<void> requestEmailChange(String token, String newEmail) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/users/me/email/change-request');
      final res = await _client
          .post(uri,
              headers: _authHeaders(t),
              body: jsonEncode({'newEmail': newEmail.trim()}))
          .timeout(requestTimeout);
      if (res.statusCode == 200) return;
      throw _asError(res);
    });
  }

  /// POST /api/v1/users/me/email/verify-current {code}
  /// 验当前邮箱码, 成功后 10 分钟内有效 (服务端会话内标记).
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<void> verifyCurrentEmail(String token, String code) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/users/me/email/verify-current');
      final res = await _client
          .post(uri,
              headers: _authHeaders(t),
              body: jsonEncode({'code': code.trim()}))
          .timeout(requestTimeout);
      if (res.statusCode == 200) return;
      throw _asError(res);
    });
  }

  /// POST /api/v1/users/me/email/send-new-code {newEmail}
  /// 向新邮箱发验证码 (purpose=change_email).
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<int> sendNewEmailCode(String token, String newEmail) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/users/me/email/send-new-code');
      final res = await _client
          .post(uri,
              headers: _authHeaders(t),
              body: jsonEncode({'newEmail': newEmail.trim()}))
          .timeout(requestTimeout);
      if (res.statusCode == 200) {
        final d = _decode(res.body);
        return (d?['resendAfterSeconds'] as num?)?.toInt() ?? 60;
      }
      throw _asError(res);
    });
  }

  /// POST /api/v1/users/me/email/change-confirm {newEmail, code}
  /// 一次调用内完成"验新邮箱码 + 改邮箱"; 保留 user id、会员、订单、查询记录.
  /// 401 时自动刷新 Token 重试一次 (见 _withRefresh).
  Future<void> confirmEmailChange(
      String token, String newEmail, String code) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/users/me/email/change-confirm');
      final res = await _client
          .post(uri,
              headers: _authHeaders(t),
              body: jsonEncode(
                  {'newEmail': newEmail.trim(), 'code': code.trim()}))
          .timeout(requestTimeout);
      if (res.statusCode == 200) return;
      throw _asError(res);
    });
  }

  /// POST /api/v1/me/change-password {currentPassword, newPassword, newPasswordConfirm}
  /// (H1 2.0.0). 成功后其他设备会话被撤销, 当前会话保留 (后端返回
  /// currentSessionRevoked=true 时是旧 Token 无 sid 的极少数情况,
  /// 调用方据此本地退出). 失败按后端 error 码抛 AuthException:
  /// UNAUTHORIZED = 当前密码不对, VALIDATION_ERROR = 新密码太弱 /
  /// 与当前相同 / 两次输入不一致. 401 时自动刷新 Token 重试一次.
  Future<({int otherSessionsRevoked, bool currentSessionRevoked})>
      changePassword(
    String token, {
    required String currentPassword,
    required String newPassword,
    required String newPasswordConfirm,
  }) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/me/change-password');
      final res = await _client
          .post(uri,
              headers: _authHeaders(t),
              body: jsonEncode({
                'currentPassword': currentPassword,
                'newPassword': newPassword,
                'newPasswordConfirm': newPasswordConfirm,
              }))
          .timeout(requestTimeout);
      if (res.statusCode == 200) {
        final d = _decode(res.body);
        return (
          otherSessionsRevoked:
              (d?['otherSessionsRevoked'] as num?)?.toInt() ?? 0,
          currentSessionRevoked: d?['currentSessionRevoked'] == true,
        );
      }
      throw _asError(res);
    });
  }

  /// DELETE /api/v1/me/account {password} (H1 2.0.0).
  /// 密码是软件账号密码 (确认用); 错了抛 401 UNAUTHORIZED, 什么都不会删.
  /// 成功后调用方必须本地退出登录 (服务端会话已随账号删除).
  /// 401 时自动刷新 Token 重试一次.
  Future<void> deleteAccount(String token, String password) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse('$_base/api/v1/me/account');
      final res = await _client
          .delete(uri,
              headers: _authHeaders(t),
              body: jsonEncode({'password': password}))
          .timeout(requestTimeout);
      if (res.statusCode == 200) return;
      throw _asError(res);
    });
  }

  /// GET /api/v1/me/query-history?limit=&offset= (H1 2.0.0).
  /// 本人的成功完整查询, 最新在前, 分页. 401 时自动刷新 Token 重试一次.
  Future<QueryHistoryResult> fetchQueryHistory(String token,
      {int limit = 20, int offset = 0}) async {
    return _withRefresh(token, (t) async {
      final uri = Uri.parse(
          '$_base/api/v1/me/query-history?limit=$limit&offset=$offset');
      final res = await _client
          .get(uri, headers: _authHeaders(t))
          .timeout(requestTimeout);
      if (res.statusCode != 200) throw _asError(res);
      final d = _decode(res.body);
      final raw = (d?['items'] as List<dynamic>?) ?? [];
      return QueryHistoryResult(
        items: raw
            .map((e) => QueryHistoryItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        total: (d?['total'] as num?)?.toInt() ?? 0,
        limit: (d?['limit'] as num?)?.toInt() ?? limit,
        offset: (d?['offset'] as num?)?.toInt() ?? offset,
      );
    });
  }

  /// GET /api/v1/notices?audience=tracker (公开, 只返回已发布未撤回的).
  Future<List<SystemNotice>> fetchNotices(
      {String audience = 'tracker'}) async {
    final uri = Uri.parse('$_base/api/v1/notices?audience=$audience');
    final res = await _client
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(requestTimeout);
    if (res.statusCode != 200) throw _asError(res);
    final d = _decode(res.body);
    final raw = (d?['notices'] as List<dynamic>?) ??
        (d?['data'] as List<dynamic>?) ??
        [];
    return raw
        .map((e) => SystemNotice.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  void dispose() => _client.close();
}
