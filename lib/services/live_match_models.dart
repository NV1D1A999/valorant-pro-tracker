// 正在对局中 (Live Match, 2.1.3): 数据模型.
// 数据来源三类, 每类数据都必须标注来源与更新时间, 绝不混淆:
//   (A) localRealtime — PC Companion 读本地客户端上报的实时数据;
//   (B) henrikHistorical — HenrikDev 历史统计 (经后端代理);
//   (C) cache — 本地缓存 (带缓存时间).
// 缺失数据一律显示暂无数据, 绝不以 0 或估算值冒充.

import 'dart:convert';

/// 对局状态 (后端契约; 未知字符串解析为 null, 界面按未知处理, 不编造).
enum LiveMatchStatus {
  notStarted,
  lobby,
  agentSelect,
  selectComplete,
  mapLoading,
  inGame,
  postGame,
  abnormalExit,
}

LiveMatchStatus? parseLiveMatchStatus(String? raw) {
  switch (raw) {
    case 'not_started':
      return LiveMatchStatus.notStarted;
    case 'lobby':
      return LiveMatchStatus.lobby;
    case 'agent_select':
      return LiveMatchStatus.agentSelect;
    case 'select_complete':
      return LiveMatchStatus.selectComplete;
    case 'map_loading':
      return LiveMatchStatus.mapLoading;
    case 'in_game':
      return LiveMatchStatus.inGame;
    case 'post_game':
      return LiveMatchStatus.postGame;
    case 'abnormal_exit':
      return LiveMatchStatus.abnormalExit;
    default:
      return null;
  }
}

/// 数据来源 (每条数据都带来源 + 更新时间).
enum LiveDataSource {
  /// PC Companion 本地客户端实时数据.
  localRealtime,

  /// HenrikDev 历史统计 (经后端代理).
  henrikHistorical,

  /// 本地缓存.
  cache,
}

/// 来源对应的 l10n key.
extension LiveDataSourceLabel on LiveDataSource {
  String get labelKey => switch (this) {
        LiveDataSource.localRealtime => 'lmSrcRealtime',
        LiveDataSource.henrikHistorical => 'lmSrcHenrik',
        LiveDataSource.cache => 'lmSrcCache',
      };
}

/// 实时快照里的一名玩家.
/// rank/rr/kd/winRate 仅在 Companion 上报时才有 (可选); 缺失即暂无数据.
/// riotId 为空表示客户端隐藏了名字 (主播模式等), 绝不编造一个名字.
/// puuid/isSelf 由后端提供时才有; 没有时不猜测谁是本人.
class LiveMatchPlayer {
  final String team; // 'ally' | 'enemy'
  final String? riotId;
  final String? agent;
  final String? rank;
  final int? rr;
  final double? kd;
  final double? winRate;
  final String? puuid;
  final bool isSelf;

  const LiveMatchPlayer({
    required this.team,
    this.riotId,
    this.agent,
    this.rank,
    this.rr,
    this.kd,
    this.winRate,
    this.puuid,
    this.isSelf = false,
  });

  /// 名字被隐藏 (客户端未提供 Riot ID).
  bool get nameHidden => riotId == null || riotId!.trim().isEmpty;

  /// 显示用名字; 隐藏时返回空串, 调用方显示「匿名玩家」.
  String get displayName => nameHidden ? '' : riotId!.trim();

  String? get riotName {
    if (nameHidden) return null;
    final parts = riotId!.split('#');
    return parts.first.trim().isEmpty ? null : parts.first.trim();
  }

  String? get riotTag {
    if (nameHidden) return null;
    final parts = riotId!.split('#');
    if (parts.length != 2 || parts[1].trim().isEmpty) return null;
    return parts[1].trim();
  }

  /// 能否按名字查 Henrik 历史 (需要完整 Riot ID).
  bool get canLookupHenrik => riotName != null && riotTag != null;

  factory LiveMatchPlayer.fromJson(Map<String, dynamic> j) {
    double? asDouble(dynamic v) =>
        v is num ? v.toDouble() : double.tryParse('$v');
    int? asInt(dynamic v) => v is num ? v.toInt() : int.tryParse('$v');
    final rawId = (j['riotId'] as String?)?.trim();
    return LiveMatchPlayer(
      team: (j['team'] as String?) ?? 'ally',
      riotId: (rawId == null || rawId.isEmpty) ? null : rawId,
      agent: (j['agent'] as String?)?.trim(),
      rank: (j['rank'] as String?)?.trim(),
      rr: asInt(j['rr']),
      kd: asDouble(j['kd']),
      winRate: asDouble(j['winRate']),
      puuid: (j['puuid'] as String?)?.trim(),
      isSelf: j['isSelf'] == true || j['self'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'team': team,
        if (riotId != null) 'riotId': riotId,
        if (agent != null) 'agent': agent,
        if (rank != null) 'rank': rank,
        if (rr != null) 'rr': rr,
        if (kd != null) 'kd': kd,
        if (winRate != null) 'winRate': winRate,
        if (puuid != null) 'puuid': puuid,
        if (isSelf) 'isSelf': true,
      };
}

/// 一次实时对局快照 (GET /api/v1/live-match/current 与 WS 推送共用).
/// 后端契约暂无 matchId 字段: matchKey 由客户端从
/// (map + mode + 双方玩家集合) 派生, 用于识别「新一局」与共享缓存;
/// 若后端后续下发 matchId, 优先用它.
class LiveMatchSnapshot {
  final String region;
  final LiveMatchStatus? status;
  final String? statusRaw;
  final String? map;
  final String? mode;
  final List<LiveMatchPlayer> players;
  final DateTime? updatedAt;
  final String? matchId;

  const LiveMatchSnapshot({
    required this.region,
    this.status,
    this.statusRaw,
    this.map,
    this.mode,
    required this.players,
    this.updatedAt,
    this.matchId,
  });

  List<LiveMatchPlayer> get allies =>
      players.where((p) => p.team != 'enemy').toList();
  List<LiveMatchPlayer> get enemies =>
      players.where((p) => p.team == 'enemy').toList();

  bool get isPostGame => status == LiveMatchStatus.postGame;
  bool get isLive =>
      status == LiveMatchStatus.agentSelect ||
      status == LiveMatchStatus.selectComplete ||
      status == LiveMatchStatus.mapLoading ||
      status == LiveMatchStatus.inGame;
  bool get isAgentSelect => status == LiveMatchStatus.agentSelect;

  /// 派生对局键: 后端 matchId 优先, 否则 map + mode + 玩家集合.
  /// 玩家集合变化 (新一局) 时键随之变化, 旧局缓存不再复用.
  String get matchKey {
    if (matchId != null && matchId!.isNotEmpty) return 'id:${matchId!}';
    final ids = players.map((p) => p.displayName.toLowerCase()).toList()
      ..sort();
    return 'derived:${map ?? ''}|${mode ?? ''}|${ids.join(',')}';
  }

  /// 宽容解析: 接受快照本体, 或包在 data / match / snapshot 里.
  static Map<String, dynamic>? _unwrap(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      for (final key in ['data', 'match', 'snapshot', 'liveMatch']) {
        final inner = decoded[key];
        if (inner is Map<String, dynamic>) return inner;
      }
      // 本体就是快照 (含 players 或 status 即认).
      if (decoded.containsKey('players') || decoded.containsKey('status')) {
        return decoded;
      }
    }
    return null;
  }

  static LiveMatchSnapshot? tryParse(dynamic decoded) {
    final j = _unwrap(decoded);
    if (j == null) return null;
    final rawPlayers = j['players'];
    final players = <LiveMatchPlayer>[];
    if (rawPlayers is List) {
      for (final e in rawPlayers) {
        if (e is Map<String, dynamic>) {
          try {
            players.add(LiveMatchPlayer.fromJson(e));
          } catch (_) {
            // 单个玩家解析失败不毁掉整局快照.
          }
        }
      }
    }
    final statusRaw = (j['status'] as String?)?.trim();
    DateTime? updatedAt;
    final rawUpdated = j['updatedAt'];
    if (rawUpdated is String) updatedAt = DateTime.tryParse(rawUpdated);
    return LiveMatchSnapshot(
      region: (j['region'] as String?) ?? 'ap',
      status: parseLiveMatchStatus(statusRaw),
      statusRaw: statusRaw,
      map: (j['map'] as String?)?.trim(),
      mode: (j['mode'] as String?)?.trim(),
      players: players,
      updatedAt: updatedAt,
      matchId: (j['matchId'] as String?)?.trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'region': region,
        if (statusRaw != null) 'status': statusRaw,
        if (map != null) 'map': map,
        if (mode != null) 'mode': mode,
        'players': players.map((p) => p.toJson()).toList(),
        if (updatedAt != null)
          'updatedAt': updatedAt!.toIso8601String(),
        if (matchId != null) 'matchId': matchId,
      };

  String toJsonString() => jsonEncode(toJson());

  static LiveMatchSnapshot? tryParseString(String raw) {
    try {
      return tryParse(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }
}

/// 已绑定的 PC 设备 (GET /api/v1/companion/devices).
class CompanionDevice {
  final String id;
  final String name;
  final String? platform;
  final DateTime? lastSeenAt;
  final DateTime? createdAt;
  final bool? online;

  const CompanionDevice({
    required this.id,
    required this.name,
    this.platform,
    this.lastSeenAt,
    this.createdAt,
    this.online,
  });

  /// 后端未下发 online 时, 用最近上线时间推断 (10 分钟内视为在线);
  /// 无任何时间信息时视为离线, 不假装在线.
  bool get isOnline {
    if (online != null) return online!;
    if (lastSeenAt == null) return false;
    return DateTime.now().difference(lastSeenAt!).inMinutes < 10;
  }

  factory CompanionDevice.fromJson(Map<String, dynamic> j) {
    DateTime? asTime(dynamic v) =>
        v is String ? DateTime.tryParse(v) : null;
    return CompanionDevice(
      id: (j['id'] as String?) ?? '',
      name: (j['name'] as String?) ??
          (j['deviceName'] as String?) ??
          (j['id'] as String?) ??
          '',
      platform: (j['platform'] as String?)?.trim(),
      lastSeenAt: asTime(j['lastSeenAt']),
      createdAt: asTime(j['createdAt']),
      online: j['online'] is bool ? j['online'] as bool : null,
    );
  }
}

/// 配对结果 (POST /api/v1/companion/pair).
class PairingInfo {
  final String pairingCode;
  final DateTime? expiresAt;
  final String qrPayload;

  const PairingInfo({
    required this.pairingCode,
    this.expiresAt,
    required this.qrPayload,
  });

  factory PairingInfo.fromJson(Map<String, dynamic> j) {
    final data = (j['data'] is Map<String, dynamic>)
        ? j['data'] as Map<String, dynamic>
        : j;
    final code = (data['pairing_code'] as String?) ??
        (data['pairingCode'] as String?) ??
        (data['code'] as String?) ??
        '';
    final payload = (data['qr_payload'] as String?) ??
        (data['qrPayload'] as String?) ??
        code;
    DateTime? expiresAt;
    final rawExp = data['expires_at'] ?? data['expiresAt'];
    if (rawExp is String) expiresAt = DateTime.tryParse(rawExp);
    return PairingInfo(
      pairingCode: code,
      expiresAt: expiresAt,
      qrPayload: payload,
    );
  }
}

/// 赛后自动保存的一局 (本地 SharedPreferences, 仅本机).
class LiveMatchHistoryEntry {
  final LiveMatchSnapshot snapshot;
  final DateTime savedAt;

  const LiveMatchHistoryEntry({required this.snapshot, required this.savedAt});

  String get matchKey => snapshot.matchKey;

  Map<String, dynamic> toJson() => {
        'snapshot': snapshot.toJson(),
        'savedAt': savedAt.toIso8601String(),
      };

  static LiveMatchHistoryEntry? tryParse(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) return null;
    final snap = LiveMatchSnapshot.tryParse(decoded['snapshot']);
    if (snap == null) return null;
    final rawSaved = decoded['savedAt'];
    final savedAt = rawSaved is String
        ? DateTime.tryParse(rawSaved) ?? DateTime.now()
        : DateTime.now();
    return LiveMatchHistoryEntry(snapshot: snap, savedAt: savedAt);
  }

  String toJsonString() => jsonEncode(toJson());
}
