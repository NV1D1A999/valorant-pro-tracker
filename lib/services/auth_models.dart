// 邮箱认证数据模型 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.3-1.4).
//
// 所有邮箱/验证码/会话/公告数据一律来自后端, 客户端绝不编造.
// 验证码、密码、Key 绝不写入日志.

/// 邮箱格式校验 (标准格式, 不做后缀白名单, 契约 §1.3).
bool isValidEmail(String value) {
  final v = value.trim();
  if (v.isEmpty || v.length > 254 || v.contains(' ')) return false;
  return RegExp(r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$')
      .hasMatch(v);
}

/// 密码强度 (契约 §1.3): 至少 8 位, 含字母 + 数字.
bool isValidPassword(String value) {
  if (value.length < 8) return false;
  return RegExp(r'[A-Za-z]').hasMatch(value) &&
      RegExp(r'[0-9]').hasMatch(value);
}

/// 验证码格式: 恰好 6 位数字.
bool isValidCode(String value) =>
    RegExp(r'^[0-9]{6}$').hasMatch(value.trim());

/// 重发倒计时文案 (秒数 -> l10n 参数, 纯函数便于测试).
int resendCountdownSeconds(int? resendAfterSeconds) {
  final s = resendAfterSeconds ?? 60;
  return s < 0 ? 0 : s;
}

/// 注册结果 (POST /api/v1/auth/register).
class RegisterResult {
  final String? userId;
  final String email;
  final bool verificationRequired;
  final int resendAfterSeconds;
  const RegisterResult({
    this.userId,
    required this.email,
    required this.verificationRequired,
    this.resendAfterSeconds = 60,
  });

  factory RegisterResult.fromJson(Map<String, dynamic> j) => RegisterResult(
        userId: (j['userId'] ?? j['user_id'])?.toString(),
        email: (j['email'] as String?) ?? '',
        verificationRequired: j['verificationRequired'] != false,
        resendAfterSeconds:
            (j['resendAfterSeconds'] as num?)?.toInt() ?? 60,
      );
}

/// 登录结果 (POST /api/v1/auth/login).
class LoginResult {
  final String accessToken;
  final String? refreshToken;
  final String? userId;
  final String? email;

  /// 云端头像 data URL (v2.0.1 / 后端 1.3.1): 登录响应 user.avatarDataUrl,
  /// 无头像时为 null. 登录后 AppState 据此更新头像 (见 AppState.fetchMyAvatar).
  final String? avatarDataUrl;

  const LoginResult({
    required this.accessToken,
    this.refreshToken,
    this.userId,
    this.email,
    this.avatarDataUrl,
  });

  factory LoginResult.fromJson(Map<String, dynamic> j) {
    final user = j['user'] as Map<String, dynamic>?;
    return LoginResult(
      accessToken: (j['accessToken'] as String?) ?? '',
      refreshToken: (j['refreshToken'] as String?)?.toString(),
      userId: (user?['id'] ?? j['userId'])?.toString(),
      email: (user?['email'] as String?) ?? (j['email'] as String?),
      avatarDataUrl: user?['avatarDataUrl'] as String?,
    );
  }
}

/// 用户会话 (GET /api/v1/users/me/sessions).
class UserSession {
  final String id;
  final String deviceName;
  final String deviceType;
  final String deviceId;
  final String? lastSeenAt;
  final String? createdAt;
  final bool current;
  const UserSession({
    required this.id,
    required this.deviceName,
    required this.deviceType,
    required this.deviceId,
    this.lastSeenAt,
    this.createdAt,
    this.current = false,
  });

  factory UserSession.fromJson(Map<String, dynamic> j) => UserSession(
        id: (j['id'] ?? '').toString(),
        deviceName: (j['deviceName'] ?? j['device_name'] as String?) ??
            (j['deviceLabel'] as String?) ??
            '',
        deviceType: (j['deviceType'] ?? j['device_type'] as String?) ?? '',
        deviceId: (j['deviceId'] ?? j['device_id'] as String?) ?? '',
        lastSeenAt: (j['lastSeenAt'] ?? j['last_seen_at'])?.toString(),
        createdAt: (j['createdAt'] ?? j['created_at'])?.toString(),
        current: j['current'] == true || j['isCurrent'] == true,
      );

  /// 展示用设备名: 服务端没给时不编造型号, 只显示类型.
  String get displayName =>
      deviceName.trim().isNotEmpty ? deviceName : deviceType;
}

/// 系统公告 (GET /api/v1/notices).
class SystemNotice {
  final String id;
  final String title;
  final String body;
  final String level; // info | warning | maintenance
  final String? publishedAt;
  const SystemNotice({
    required this.id,
    required this.title,
    required this.body,
    required this.level,
    this.publishedAt,
  });

  factory SystemNotice.fromJson(Map<String, dynamic> j) => SystemNotice(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] as String?) ?? '',
        body: (j['body'] as String?) ?? '',
        level: (j['level'] as String?) ?? 'info',
        publishedAt: (j['publishedAt'] ?? j['published_at'])?.toString(),
      );

  bool get isWarning => level == 'warning';
  bool get isMaintenance => level == 'maintenance';
}

/// 查询记录 (GET /api/v1/me/query-history, H1 2.0.0).
/// 一行 = 一次成功的完整查询 (后端 query_usage, kind=complete,
/// status=succeeded). cached 恒为 false: 缓存命中的刷新不扣费、也不留
/// usage 行, 所以列表里的每一行都是一次实时、已扣费的完整查询.
class QueryHistoryItem {
  final String id;
  final String riotName;
  final String riotTag;
  final String affinity;
  final DateTime? createdAt;
  final bool cached;
  final bool charged;
  const QueryHistoryItem({
    required this.id,
    required this.riotName,
    required this.riotTag,
    required this.affinity,
    this.createdAt,
    this.cached = false,
    this.charged = true,
  });

  String get riotId => '$riotName#$riotTag';

  factory QueryHistoryItem.fromJson(Map<String, dynamic> j) =>
      QueryHistoryItem(
        id: (j['id'] ?? '').toString(),
        riotName: (j['riotName'] as String?) ?? '',
        riotTag: (j['riotTag'] as String?) ?? '',
        affinity: (j['affinity'] as String?) ?? 'ap',
        createdAt: j['createdAt'] == null
            ? null
            : DateTime.tryParse(j['createdAt'].toString()),
        cached: j['cached'] == true,
        charged: j['charged'] != false,
      );
}

/// 查询记录分页结果.
class QueryHistoryResult {
  final List<QueryHistoryItem> items;
  final int total;
  final int limit;
  final int offset;
  const QueryHistoryResult({
    required this.items,
    required this.total,
    required this.limit,
    required this.offset,
  });

  bool get hasMore => offset + items.length < total;
}
