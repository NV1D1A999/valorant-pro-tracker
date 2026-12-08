// 数据模型 — 全部字段按 HenrikDev API v4.6.0 (Swagger) 的实际返回解析.
// 任何字段缺失 -> null -> 界面显示「暂无数据」, 绝不用假数据填充.
// 字段级验证待 Key: 爆头率/ACS/经济等是否真实返回, 拿到 Key 后真调用一次才能定.
import 'dart:math' as math;

import 'valorant_assets.dart';

/// 玩家身份 (v1.4.5): PlayerPage 的路由参数, 与共享 AppState 解耦.
/// puuid 是身份稳定键 (对局详情自带, 不受改名影响); 无 puuid 时
/// 用 name+tag 回退 (如关注列表、v3 对局列表只有 name+tag).
class PlayerIdentity {
  final String? puuid;
  final String name;
  final String tag;
  const PlayerIdentity({this.puuid, required this.name, required this.tag});

  factory PlayerIdentity.fromRiotId(String riotId, {String? puuid}) {
    final parts = riotId.split('#');
    return PlayerIdentity(
      puuid: (puuid == null || puuid.isEmpty) ? null : puuid,
      name: parts.isNotEmpty ? parts[0] : '',
      tag: parts.length > 1 ? parts[1] : '',
    );
  }

  String get riotId => '$name#$tag';

  bool get hasPuuid => puuid != null && puuid!.isNotEmpty;
}

/// 生涯累积口径 (H2, 2.0.0): 后端自首次查询起累积的对局, 不是
/// Henrik 一次能取回的全部历史, 更不是"完整生涯". firstMatchAt 为
/// 空表示该玩家尚未累积任何对局.
class LifetimeSummary {
  final String puuid;
  final DateTime? firstMatchAt;
  final DateTime? lastMatchAt;
  final int matchCount;
  final int wins;
  final int losses;
  final DateTime? lastSyncedAt;
  const LifetimeSummary({
    required this.puuid,
    required this.firstMatchAt,
    required this.lastMatchAt,
    required this.matchCount,
    required this.wins,
    required this.losses,
    required this.lastSyncedAt,
  });

  factory LifetimeSummary.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic v) => v is String ? DateTime.tryParse(v) : null;
    int parseInt(dynamic v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0;
    return LifetimeSummary(
      puuid: json['puuid']?.toString() ?? '',
      firstMatchAt: parseDate(json['firstMatchAt']),
      lastMatchAt: parseDate(json['lastMatchAt']),
      matchCount: parseInt(json['matchCount']),
      wins: parseInt(json['wins']),
      losses: parseInt(json['losses']),
      lastSyncedAt: parseDate(json['lastSyncedAt']),
    );
  }
}

/// 一页玩家档案的数据快照 (v1.4.5): PlayerPage 每页自持,
/// 不写共享 AppState, 返回时上层页面数据不受影响.
/// dataUpdatedAt: 这份数据最后一次从服务器取回的时间 (v1.4.6, 用于
/// 「数据更新于」显示; 后端返回 completed_lookups.updated_at, 轻量
/// 档案取本次拉取完成时间).
/// cacheStale (H2, 2.0.0): 后端缓存已超过 6 小时 TTL, 数据仍可看,
/// 但要标"数据可能过期"; 轻量档案 (本次刚拉取) 恒为 false.
/// lifetime (H2): 后端自首次查询起累积的生涯摘要; 失败或未查询时
/// 为 null, 页面显示"暂无数据", 绝不把最近 50 场说成生涯.
class PlayerPageData {
  final PlayerProfile profile;
  final List<MatchSummary> matches;
  final PlayerStats stats;
  final DateTime? dataUpdatedAt;
  final bool cacheStale;
  final LifetimeSummary? lifetime;

  /// 数据是否来自完整查询 (v2.0.1): true = 已存/刚做的完整查询,
  /// false = 轻量路径 (ACS / 胜负 / ADR 可能缺失, 需要补全).
  final bool fromComplete;
  const PlayerPageData({
    required this.profile,
    required this.matches,
    required this.stats,
    this.dataUpdatedAt,
    this.cacheStale = false,
    this.lifetime,
    this.fromComplete = false,
  });

  /// 是否需要补全 (v2.0.1): 轻量路径来的数据, 且 ACS / 胜率 / 场均
  /// ADR 任一缺失时需要一次完整查询补全; 完整查询来的数据永不补全.
  bool get needsCompletion =>
      !fromComplete &&
      (stats.winRate == null ||
          stats.avgAcs == null ||
          stats.avgAdr == null);
}

/// MMR v2 by_season 里单个赛季的统计 (wins / number_of_games / final_rank).
class SeasonStats {
  final String seasonId;
  final int? wins;
  final int? games;
  final int? finalRank; // tier id
  final String? finalRankName;
  const SeasonStats({
    required this.seasonId,
    this.wins,
    this.games,
    this.finalRank,
    this.finalRankName,
  });

  double? get winRate =>
      (wins != null && games != null && games! > 0) ? wins! / games! : null;
}

class PlayerProfile {
  final String name;
  final String tag;
  final String puuid;
  final String? cardImage; // player card wide image
  final String? cardSmallImage;
  /// 玩家卡面 UUID (v1.4.12): Henrik v1 account 的 card 是 UUID 字符串,
  /// v3 是 {id, small, large, wide} 对象; 两种形态都取 id, 供最近查询
  /// 列表存卡面、排行榜同款渲染用. 无卡面时为 null, 不编造.
  final String? cardId;
  final int? accountLevel;
  final String? region;

  // MMR (v1/v2/v3 /mmr)
  final String? currentTierName; // e.g. Immortal 3
  final int? currentTier; // tier id
  final int? rankingInTier; // RR
  final int? mmrChangeToLastGame;
  final String? peakTierName;
  final int? peakTier;
  /// 最高段位的 RR — 只有最高段位就是当前段位时才有 (即当前 RR);
  /// 历史最高没有 RR 数据, 不编造 (2.1.7).
  final int? peakRankingInTier;
  final int? elo; // v2/v3
  /// MMR 端点是否成功返回过数据 (v1.4.8, 截图问题: 区分「未定级」
  /// 与「没拉到」— 404 无记录时 withMmrUnranked() 置 true;
  /// 其它失败 (网络/限流) 保持 false, 界面仍显示「暂无数据」).
  final bool mmrLoaded;

  // MMR v2 by_season (当前赛季与历史最高是两个独立字段, 界面分别标注赛季).
  final String? currentSeasonId;
  final SeasonStats? currentSeason; // 当前赛季统计 (by_season 中取到的那一项)
  final String? peakSeasonId; // highest_rank.season (历史最高所属赛季)
  /// v1.4.8 (Phase 3): by_season 全表 — 不再只保留当前赛季.
  /// 按场次降序排列 (当前赛季通常场次最多, 排在最前面);
  /// 为空表示上游未返回赛季数据, 界面显示「暂无数据」, 不编造.
  final List<SeasonStats> seasons;

  const PlayerProfile({
    required this.name,
    required this.tag,
    required this.puuid,
    this.cardImage,
    this.cardSmallImage,
    this.cardId,
    this.accountLevel,
    this.region,
    this.currentTierName,
    this.currentTier,
    this.rankingInTier,
    this.mmrChangeToLastGame,
    this.peakTierName,
    this.peakTier,
    this.peakRankingInTier,
    this.elo,
    this.mmrLoaded = false,
    this.currentSeasonId,
    this.currentSeason,
    this.peakSeasonId,
    this.seasons = const [],
  });

  String get riotId => '$name#$tag';

  // 安全取 Map: JSON 解码得到的是 Map<String, dynamic>, 但手写字面量
  // / 其它来源可能是 Map<dynamic, dynamic>, 直接 as 会抛错; 这里统一转换.
  static Map<String, dynamic>? _asMap(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : null;

  factory PlayerProfile.fromAccountJson(Map<String, dynamic> j) {
    final data = _asMap(j['data']) ?? {};
    // 卡面两种形态 (v1.4.12): v1 account 的 card 是 UUID 字符串;
    // v3 account 的 card 是 {id, small, large, wide} 对象.
    // 字符串形态下 small 图按 valorant-api.com 的 smallart 规则拼出
    // (与排行榜 displayicon 同源, 只是小图版本).
    final cardRaw = data['card'];
    final String? cardId;
    final String? cardImage;
    final String? cardSmallImage;
    if (cardRaw is String && cardRaw.isNotEmpty) {
      cardId = cardRaw;
      cardImage = null;
      cardSmallImage = ValorantAssets.playerCardSmallArt(cardId);
    } else {
      final card = _asMap(cardRaw);
      cardId = card?['id'] as String?;
      cardImage = card?['wide'] as String?;
      cardSmallImage = card?['small'] as String?;
    }
    return PlayerProfile(
      name: (data['name'] ?? '').toString(),
      tag: (data['tag'] ?? '').toString(),
      puuid: (data['puuid'] ?? '').toString(),
      cardImage: cardImage,
      cardSmallImage: cardSmallImage,
      cardId: cardId,
      accountLevel: (data['account_level'] as num?)?.toInt(),
      region: data['region'] as String?,
    );
  }

  /// MMR 404 (无记录) 时的档案: 已确认该玩家没有段位记录,
  /// 界面显示「未定级」而不是「暂无数据」.
  PlayerProfile withMmrUnranked() {
    return PlayerProfile(
      name: name,
      tag: tag,
      puuid: puuid,
      cardImage: cardImage,
      cardSmallImage: cardSmallImage,
      cardId: cardId,
      accountLevel: accountLevel,
      region: region,
      currentTier: 0,
      currentTierName: _tierName(0),
      mmrLoaded: true,
    );
  }

  PlayerProfile withMmr(Map<String, dynamic> j) {
    final data = _asMap(j['data']) ?? {};
    // v2 形态: current_data / highest_rank / by_season (map).
    // v3 形态 (Henrik PHP SDK DTO 佐证: current.tier.name、
    // peak.season): current / peak / seasons; 任一缺失即回退,
    // 全程只用安全读取, 绝不 `as` 强制转型 (畸形 MMR 不能拖垮
    // 整次查询 — _lookupCompleteViaBackend 里 withMmr 不在 try 内).
    final current = _asMap(data['current_data']) ?? _asMap(data['current']);
    final peak = _asMap(data['highest_rank']) ?? _asMap(data['peak']);
    String? tierName(int? id) => id == null ? null : _tierName(id);
    int? asInt(dynamic v) => v is num ? v.toInt() : null;
    String? asStr(dynamic v) => v is String ? v : null;
    // 当前段位 id: v2 currenttier; v3 current.tier.id 或 tier 名反查.
    var currentTier = asInt(current?['currenttier']);
    var currentTierName = tierName(currentTier);
    final currentTierObj = _asMap(current?['tier']);
    if (currentTier == null && currentTierObj != null) {
      currentTier = asInt(currentTierObj['id']) ??
          asInt(currentTierObj['tier']) ??
          _tierIdByName(asStr(currentTierObj['name']));
      currentTierName = asStr(currentTierObj['name']) ?? tierName(currentTier);
    }
    // 当前段位名: v2 currenttierpatched; v3 tier.name (上面已取).
    currentTierName ??= asStr(current?['currenttierpatched']);
    // RR: v2 ranking_in_tier; v3 rr / ranking_in_tier.
    final rankingInTier = asInt(current?['ranking_in_tier']) ??
        asInt(current?['rr']);
    // Henrik 给的最高段位 (原始值): v2 highest_rank.tier (num);
    // v3 peak.tier.id 或名反查. 注意 Henrik 的 highest_rank 是按
    // RR 排的, 低段位高 RR 会压过高段位, 不能直接当最高段位用;
    // 真正的最高段位在下面 (2.1.7) 从所有段位数据里按段位 id 取最大.
    var henrikPeakTier = asInt(peak?['tier']);
    var henrikPeakTierName = tierName(henrikPeakTier);
    final peakTierObj = _asMap(peak?['tier']);
    if (henrikPeakTier == null && peakTierObj != null) {
      henrikPeakTier = asInt(peakTierObj['id']) ??
          asInt(peakTierObj['tier']) ??
          _tierIdByName(asStr(peakTierObj['name']));
      henrikPeakTierName =
          asStr(peakTierObj['name']) ?? tierName(henrikPeakTier);
    }
    henrikPeakTierName ??= asStr(peak?['patched_tier']);
    final peakSeasonRaw = peak?['season'] ?? peak?['season_id'];
    final henrikPeakSeasonId = asStr(peakSeasonRaw) ??
        asStr(_asMap(peakSeasonRaw)?['id']) ??
        asStr(_asMap(peakSeasonRaw)?['short']);
    // by_season: v2 是 {seasonId: {...}}; v3 可能是 [{season_id, ...}].
    final bySeason = <String, SeasonStats>{};
    final bySeasonRaw = _asMap(data['by_season']);
    if (bySeasonRaw != null) {
      for (final entry in bySeasonRaw.entries) {
        final s = _asMap(entry.value) ?? {};
        final finalRank = asInt(s['final_rank']);
        bySeason[entry.key] = SeasonStats(
          seasonId: entry.key,
          wins: asInt(s['wins']),
          games: asInt(s['number_of_games']),
          finalRank: finalRank,
          finalRankName: tierName(finalRank),
        );
      }
    } else {
      for (final raw in _asList(data['seasons'])) {
        final s = _asMap(raw);
        if (s == null) continue;
        final sid = asStr(s['season_id']) ?? asStr(s['season']);
        if (sid == null) continue;
        final finalRank = asInt(s['final_rank']);
        bySeason[sid] = SeasonStats(
          seasonId: sid,
          wins: asInt(s['wins']),
          games: asInt(s['number_of_games']),
          finalRank: finalRank,
          finalRankName: tierName(finalRank),
        );
      }
    }
    var seasonId = asStr(current?['season_id']) ?? asStr(current?['season']);
    SeasonStats? season;
    if (seasonId != null && bySeason.containsKey(seasonId)) {
      season = bySeason[seasonId];
    } else if (bySeason.isNotEmpty) {
      // 无明确赛季 id: 取场次最多的赛季 (最可能是当前赛季).
      season = bySeason.values.reduce((a, b) =>
          (b.games ?? 0) > (a.games ?? 0) ? b : a);
      seasonId = season.seasonId;
    }
    // v1.4.8 (Phase 3): 保留 by_season 全表 (按场次降序), 供
    // 「历史赛季表现」使用; 只保留当前赛季是 Phase 2 之前的做法.
    final seasons = bySeason.values.toList()
      ..sort((a, b) => (b.games ?? 0).compareTo(a.games ?? 0));
    // 历史最高段位 (2.1.7): 按段位 id 取最大, 不按 RR.
    // Henrik 的 highest_rank 是按 RR 排的, 低段位高 RR 会压过高段位
    // (例: 当前 Radiant 1243 RR, Henrik 最高却给 Immortal 1, 只因
    // EPISODE 1 ACT II 也有 1243 RR). 这里从所有可用段位数据里取
    // 最高段位 id: 当前段位 / Henrik 最高 / 各赛季 final_rank.
    // 段位 id 越大段位越高 (Radiant=27); 只认 Iron 1 (3) 及以上,
    // Unranked (0-2) 不算段位. 同段位时当前优先 (最高就是现在).
    // 最高段位的 RR 只有最高就是当前段位时才有 (即当前 RR); 历史
    // 最高没有 RR 数据, 不编造.
    int? peakTier;
    String? peakTierName;
    String? peakSeasonId;
    int? peakRankingInTier;
    bool ranked(int? t) => t != null && t >= 3;
    void consider(int? tier, String? sid, String? name, int? rr) {
      if (!ranked(tier)) return;
      if (peakTier == null || tier! > peakTier!) {
        peakTier = tier;
        peakTierName = name;
        peakSeasonId = sid;
        peakRankingInTier = rr;
      }
    }

    consider(currentTier, seasonId, currentTierName, rankingInTier);
    consider(henrikPeakTier, henrikPeakSeasonId, henrikPeakTierName, null);
    for (final s in seasons) {
      consider(s.finalRank, s.seasonId, s.finalRankName, null);
    }
    peakTierName ??= peakTier == null ? null : _tierName(peakTier!);
    return PlayerProfile(
      name: name,
      tag: tag,
      puuid: puuid,
      cardImage: cardImage,
      cardSmallImage: cardSmallImage,
      cardId: cardId,
      accountLevel: accountLevel,
      region: region,
      currentTier: currentTier,
      currentTierName: currentTierName,
      rankingInTier: rankingInTier,
      mmrChangeToLastGame: asInt(current?['mmr_change_to_last_game']),
      elo: asInt(current?['elo']),
      peakTier: peakTier,
      peakTierName: peakTierName,
      peakRankingInTier: peakRankingInTier,
      peakSeasonId: peakSeasonId,
      currentSeasonId: seasonId,
      currentSeason: season,
      seasons: seasons,
      mmrLoaded: true,
    );
  }

  static List<dynamic> _asList(dynamic v) =>
      v is List ? v : <dynamic>[];

  /// 段位名 -> id 反查 (v3 MMR 只给 tier 名时用; 名称唯一, 精确匹配,
  /// 忽略大小写; 查不到返回 null, 不猜).
  static int? _tierIdByName(String? name) {
    if (name == null || name.isEmpty) return null;
    final lower = name.toLowerCase();
    for (var i = 0; i < 28; i++) {
      if (_tierName(i).toLowerCase() == lower) return i;
    }
    return null;
  }

  // 段位 id -> 名称 (Henrik v3 currenttier; 名称以 valorant-api.com / content 为准).
  static String _tierName(int id) {
    const tiers = [
      'Unranked', 'Unranked', 'Unranked', // 0-2
      'Iron 1', 'Iron 2', 'Iron 3',
      'Bronze 1', 'Bronze 2', 'Bronze 3',
      'Silver 1', 'Silver 2', 'Silver 3',
      'Gold 1', 'Gold 2', 'Gold 3',
      'Platinum 1', 'Platinum 2', 'Platinum 3',
      'Diamond 1', 'Diamond 2', 'Diamond 3',
      'Ascendant 1', 'Ascendant 2', 'Ascendant 3',
      'Immortal 1', 'Immortal 2', 'Immortal 3',
      'Radiant',
    ];
    if (id >= 0 && id < tiers.length) return tiers[id];
    return 'Unranked';
  }
}

/// 段位 id -> 名称 (Henrik v3/v2 currenttier; 名称以
/// valorant-api.com / content 为准). 与 PlayerProfile._tierName
/// 同表, 供对局详情 (MatchPlayer) 共用; 有 currenttier_patched
/// 时优先用接口给的名字, 这里只作回退.
String tierNameFromId(int? id) {
  const tiers = [
    'Unranked', 'Unranked', 'Unranked', // 0-2
    'Iron 1', 'Iron 2', 'Iron 3',
    'Bronze 1', 'Bronze 2', 'Bronze 3',
    'Silver 1', 'Silver 2', 'Silver 3',
    'Gold 1', 'Gold 2', 'Gold 3',
    'Platinum 1', 'Platinum 2', 'Platinum 3',
    'Diamond 1', 'Diamond 2', 'Diamond 3',
    'Ascendant 1', 'Ascendant 2', 'Ascendant 3',
    'Immortal 1', 'Immortal 2', 'Immortal 3',
    'Radiant',
  ];
  if (id == null) return 'Unranked';
  if (id >= 0 && id < tiers.length) return tiers[id];
  return 'Unranked';
}

/// 单场对局摘要 (matches v3/v4).
class MatchSummary {
  final String matchId;
  final String? mapName;
  final String? mapImage;
  final String? mode;
  final String? agentName;
  final String? agentImage;
  final DateTime? startedAt;
  final int? durationMs;
  final int? teamScore; // 己方比分 (rounds_won)
  final int? enemyScore;
  final bool? won;
  final int? kills;
  final int? deaths;
  final int? assists;
  final double? kd;
  final int? acs; // score per round (score / rounds), 四舍五入取整
  final double? headshotPct; // 待字段验证: 若 API 未返回则为 null
  final int? headShots; // shots.head (命中头部数, 用于加权总爆头率)
  final int? bodyShots; // shots.body
  final int? legShots; // shots.leg
  final int? combatScore; // stats.score 原始总战斗分 (ACS = 它 / 回合数)
  final int? roundsPlayed; // 双方 rounds_won 之和
  final int? damageMade; // 玩家对象顶层 damage_made (真实 v3 位置;
  // v4 为 stats.damage.dealt; 旧代码只读 stats.damage_made 是错的)
  /// 队伍模式 (v1.4.8): 死斗 / 升级模式等自由混战没有队伍胜负,
  /// won 为 null 时不计入平局 (见 _aggregate); 未知模式默认按队伍模式.
  final bool isTeamMode;

  /// 真平局 (2.0.1): 只有队伍模式且双方回合数已知且相等时才为 true.
  /// 回合数未知时 won 为 null 但 isDraw 为 false — 绝不能算平局.
  final bool isDraw;

  const MatchSummary({
    required this.matchId,
    this.mapName,
    this.mapImage,
    this.mode,
    this.agentName,
    this.agentImage,
    this.startedAt,
    this.durationMs,
    this.teamScore,
    this.enemyScore,
    this.won,
    this.kills,
    this.deaths,
    this.assists,
    this.kd,
    this.acs,
    this.headshotPct,
    this.headShots,
    this.bodyShots,
    this.legShots,
    this.combatScore,
    this.roundsPlayed,
    this.damageMade,
    this.isTeamMode = true,
    this.isDraw = false,
  });

  double? get kdRatio {
    if (kd != null) return kd;
    if (kills != null && deaths != null && deaths! > 0) {
      return kills! / deaths!;
    }
    return null;
  }

  /// 每场 ADR = 总伤害 / 回合数 (Phase 3, v1.4.8).
  /// damage_made 或回合数缺失时为 null (暂无数据), 不用 0 冒充.
  double? get adr {
    if (damageMade == null || roundsPlayed == null || roundsPlayed! <= 0) {
      return null;
    }
    return damageMade! / roundsPlayed!;
  }
}

/// 对局详情中的一名玩家 (match v2/v4).
class MatchPlayer {
  final String name;
  final String tag;
  final String puuid;
  final String teamId; // 'Red' / 'Blue' (API 原始值) —— 界面按攻守分栏, 不按红蓝
  final String? agentName;
  final String? agentImage;
  final String? characterId;
  final int? kills;
  final int? deaths;
  final int? assists;
  final int? acs;
  final double? kd;
  final double? headshotPct; // 待字段验证
  final int? headShots; // 命中头部数 (shots.head), 用于命中分布
  final int? bodyShots; // shots.body
  final int? legShots; // shots.leg
  final int? economySpent; // 待字段验证
  final int? loadoutValue; // economy.loadout_value.overall (若返回)
  final String? primaryWeapon; // 待字段验证
  final String? cardSmallImage; // assets.card.small (玩家卡面, 作头像)
  final int? damageMade; // 玩家对象顶层 damage_made (真实 v2 位置)
  final int? damageReceived; // stats.damage_received (若返回)
  final int? combatScore; // stats.score 原始总战斗分 (ACS = 它 / 回合数)
  /// 该局段位 (v1.4.9): Henrik 对局响应的 currenttier /
  /// currenttier_patched; 缺失时为 null (界面不显示段位, 不猜).
  final int? currentTier;
  final String? currentTierName;
  final int? roundsDamage; // rounds[] damage_events 求和 (更准, 见 match_stats)
  final bool damageFromRounds; // damageMade 是否来自 rounds 求和
  final bool isMvp;
  final bool isCurrentUser;

  const MatchPlayer({
    required this.name,
    required this.tag,
    required this.puuid,
    required this.teamId,
    this.agentName,
    this.agentImage,
    this.characterId,
    this.kills,
    this.deaths,
    this.assists,
    this.acs,
    this.kd,
    this.headshotPct,
    this.headShots,
    this.bodyShots,
    this.legShots,
    this.economySpent,
    this.loadoutValue,
    this.primaryWeapon,
    this.cardSmallImage,
    this.damageMade,
    this.damageReceived,
    this.combatScore,
    this.currentTier,
    this.currentTierName,
    this.roundsDamage,
    this.damageFromRounds = false,
    this.isMvp = false,
    this.isCurrentUser = false,
  });

  String get riotId => '$name#$tag';
}

/// 完整对局详情.
class MatchDetail {
  final String matchId;
  final String? mapName;
  final String? mapImage;
  final String? mode;
  /// 对局开始时间 (v1.4.9, 记分板头「游戏时间」): metadata.game_start
  /// (秒级时间戳); 缺失时为 null (界面不显示, 不编造).
  final DateTime? startedAt;
  final int? durationMs;
  final int? roundsAttackWon;
  final int? roundsDefenseWon;
  final int? roundsPlayed; // 双方 rounds_won 之和 (ACS 分母)
  final List<MatchPlayer> attackers; // 进攻方 (红)
  final List<MatchPlayer> defenders; // 防守方 (绿)
  final MatchPlayer? mvp;
  // v1.4.4 新增: 逐回合 / 击杀事件 (全部来自 Henrik v2 原始返回,
  // 缺失时为空列表 -> 界面显示「暂无数据」).
  final List<MatchRound> rounds;
  final List<KillEvent> kills;
  final List<WeaponKillStat> weaponKills; // 全场按武器聚合
  final List<FirstBloodEvent> firstBloods; // 每回合首杀 (推导)
  /// 响应是否携带安包/拆除事件字段 (v1.4.6): rounds[] 任意一回合含
  /// bomb_planted/bomb_defused 键即为 true; 为 false 时页面显示
  /// 「无事件数据」, 而不是把「没有安包」当成「有安包但未拆除」.
  final bool bombEventsAvailable;

  const MatchDetail({
    required this.matchId,
    this.mapName,
    this.mapImage,
    this.mode,
    this.startedAt,
    this.durationMs,
    this.roundsAttackWon,
    this.roundsDefenseWon,
    this.roundsPlayed,
    required this.attackers,
    required this.defenders,
    this.mvp,
    this.rounds = const [],
    this.kills = const [],
    this.weaponKills = const [],
    this.firstBloods = const [],
    this.bombEventsAvailable = false,
  });

  List<MatchPlayer> get allPlayers => [...attackers, ...defenders];
}

/// 单次伤害事件 (rounds[].player_stats[].damage_events[]).
class DamageEvent {
  final String? receiverPuuid;
  final int damage;
  const DamageEvent({this.receiverPuuid, required this.damage});
}

/// 单次击杀事件 (rounds[].player_stats[].kill_events[] 或顶层 kills[]).
class KillEvent {
  final int roundNumber;
  final String? killerName;
  final String? killerTag;
  final String? killerPuuid;
  final String? victimName;
  final String? victimTag;
  final String? victimPuuid;
  final String? weaponName; // damage_weapon_name
  final String? weaponId; // damage_weapon_id
  final String? weaponIconUrl; // damage_weapon_assets.display_icon
  final int? timeInRoundMs; // time_in_round (毫秒, 回合内相对时间)
  final int? timeInMatchMs; // kill_time_in_match (毫秒, 全场相对时间, 若返回)
  final List<String> assistants; // 助攻者 puuid
  // 击杀位置 (v1.4.10, 回合事件击杀距离): 击杀者与受害者的地图坐标
  // (Henrik kills[] 的 player_locations_on_kill[] / death_location,
  // 单位为游戏内坐标, 100 单位 ≈ 1 米); 任一缺失时距离为 null, 不编造.
  final int? killerX;
  final int? killerY;
  final int? victimX;
  final int? victimY;
  const KillEvent({
    required this.roundNumber,
    this.killerName,
    this.killerTag,
    this.killerPuuid,
    this.victimName,
    this.victimTag,
    this.victimPuuid,
    this.weaponName,
    this.weaponId,
    this.weaponIconUrl,
    this.timeInRoundMs,
    this.timeInMatchMs,
    this.assistants = const [],
    this.killerX,
    this.killerY,
    this.victimX,
    this.victimY,
  });

  /// 击杀距离 (米) = 击杀者与受害者坐标的欧氏距离 / 100.
  /// 任一坐标缺失时为 null. 真实对局里多为 1-30 米 (见测试断言).
  double? get killDistanceM {
    if (killerX == null ||
        killerY == null ||
        victimX == null ||
        victimY == null) {
      return null;
    }
    final dx = (killerX! - victimX!).toDouble();
    final dy = (killerY! - victimY!).toDouble();
    return math.sqrt(dx * dx + dy * dy) / 100;
  }
}

/// 首杀 / 首死事件 (Henrik 无原生字段, 由 kills[] 最早 time_in_round 推导).
class FirstBloodEvent {
  final int roundNumber;
  final String? killerName;
  final String? killerTag;
  final String? victimName;
  final String? victimTag;
  final int timeInRoundMs;
  const FirstBloodEvent({
    required this.roundNumber,
    this.killerName,
    this.killerTag,
    this.victimName,
    this.victimTag,
    required this.timeInRoundMs,
  });
}

/// 按武器聚合的击杀统计.
class WeaponKillStat {
  final String weaponName;
  final int kills;
  final String? iconUrl;
  const WeaponKillStat({
    required this.weaponName,
    required this.kills,
    this.iconUrl,
  });
}

/// 某玩家在某回合的统计 (rounds[].player_stats[]).
class RoundPlayerStat {
  final String? puuid;
  final String? name;
  final String? tag;
  final String? teamId;
  final int? damage; // 该回合 damage (若返回)
  final int? damageEventsSum; // 该回合 damage_events 求和 (尖刺自伤已排除)
  final int? kills;
  final int? score;
  final int? loadoutValue; // economy.loadout_value
  final String? weapon; // economy.weapon
  final String? armor; // economy.armor
  final int? credits; // economy.remaining credits (若返回)
  const RoundPlayerStat({
    this.puuid,
    this.name,
    this.tag,
    this.teamId,
    this.damage,
    this.damageEventsSum,
    this.kills,
    this.score,
    this.loadoutValue,
    this.weapon,
    this.armor,
    this.credits,
  });
}

/// 单回合 (rounds[]).
class MatchRound {
  final int roundNumber;
  final String? winningTeam; // 'Red' / 'Blue'
  final String? endType; // e.g. 'Bomb detonated' / 'Eliminated'
  final bool bombPlanted;
  final bool bombDefused;
  final List<RoundPlayerStat> playerStats;
  /// v1.4.8: 安包/拆包事件 (rounds[].plant_events / defuse_events).
  /// 每条含安装者/拆除者、位置 (点位字母)、回合内时间; 任一字段
  /// 缺失即为 null, 界面只显示有的部分, 不编造.
  final List<SpikeEvent> plantEvents;
  final List<SpikeEvent> defuseEvents;
  const MatchRound({
    required this.roundNumber,
    this.winningTeam,
    this.endType,
    this.bombPlanted = false,
    this.bombDefused = false,
    this.playerStats = const [],
    this.plantEvents = const [],
    this.defuseEvents = const [],
  });
}

/// 安包/拆包事件 (rounds[].plant_events / defuse_events 中的一条).
/// isPlant=true 为安包, false 为拆包. timeInRoundMs 为回合内相对
/// 时间 (毫秒); 位置只取点位字母 (A/B/C), 原始 x/y 坐标不对用户
/// 显示 (无地图对照时坐标本身没有意义).
class SpikeEvent {
  final bool isPlant;
  final String? puuid;
  final String? playerName;
  final String? playerTag;
  final String? site;
  final int? timeInRoundMs;
  const SpikeEvent({
    required this.isPlant,
    this.puuid,
    this.playerName,
    this.playerTag,
    this.site,
    this.timeInRoundMs,
  });

  String get playerLabel {
    if (playerName != null && playerName!.isNotEmpty) {
      return playerTag != null && playerTag!.isNotEmpty
          ? '$playerName#$playerTag'
          : playerName!;
    }
    return '';
  }
}

/// 图表用的聚合数据 (全部来自真实对局, 无数据时为空列表 -> 空状态).
class PlayerStats {
  final List<double> kdTrend; // 每场 K/D
  final List<double> acsTrend; // 每场 ACS
  final List<double> adrTrend; // 每场 ADR (2.0.0 G, 时间顺序旧 -> 新)
  final List<bool> recentForm; // 近 10 场胜负
  final Map<String, double> mapWinRate; // 地图 -> 胜率 0..1
  final Map<String, int> mapMatches; // 地图 -> 场次
  final Map<String, double> mapKd; // 地图 -> K/D (2.0.0 G)
  final Map<String, int> mapWins; // 地图 -> 胜场 (2.0.0 G)
  final Map<String, double> agentUsage; // 特工 -> 使用占比 0..1
  final Map<String, int> agentMatches;
  final Map<String, int> agentWins; // 特工 -> 胜场 (v1.4.4, 用于特工胜率)
  final Map<String, double> agentWinRate; // 特工 -> 胜率 0..1 (2.0.0 G)
  final Map<String, double> agentKd; // 特工 -> K/D (2.0.0 G)
  final double? winRate; // 0..1
  final int totalMatches;
  final int wins;
  final int losses;
  final int draws; // 真平局场数 (isDraw 才算), 未知结果不计入 (v2.0.1)
  final double? avgKd;
  final double? avgAcs;
  final double? headshotPct; // 待字段验证
  final double? avgKills;
  /// Phase 3 (v1.4.8): 均 ADR / 均死亡 / 均助攻 — 均来自真实对局
  /// 的 damage_made 与 K/D/A; 缺失时为 null (暂无数据).
  final double? avgAdr;
  final double? avgDeaths;
  final double? avgAssists;

  const PlayerStats({
    this.kdTrend = const [],
    this.acsTrend = const [],
    this.adrTrend = const [],
    this.recentForm = const [],
    this.mapWinRate = const {},
    this.mapMatches = const {},
    this.mapKd = const {},
    this.mapWins = const {},
    this.agentUsage = const {},
    this.agentMatches = const {},
    this.agentWins = const {},
    this.agentWinRate = const {},
    this.agentKd = const {},
    this.winRate,
    this.totalMatches = 0,
    this.wins = 0,
    this.losses = 0,
    this.draws = 0,
    this.avgKd,
    this.avgAcs,
    this.headshotPct,
    this.avgKills,
    this.avgAdr,
    this.avgDeaths,
    this.avgAssists,
  });

  bool get hasData => totalMatches > 0;
}
