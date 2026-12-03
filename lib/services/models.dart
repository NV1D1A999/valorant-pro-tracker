// 数据模型 — 全部字段按 HenrikDev API v4.6.0 (Swagger) 的实际返回解析.
// 任何字段缺失 -> null -> 界面显示「暂无数据」, 绝不用假数据填充.
// 字段级验证待 Key: 爆头率/ACS/经济等是否真实返回, 拿到 Key 后真调用一次才能定.

/// 玩家身份 (v1.4.5): PlayerPage 的路由参数, 与共享 AppState 解耦.
/// puuid 是身份稳定键 (对局详情自带, 不受改名影响); 无 puuid 时
/// 用 name+tag 回退 (如好友列表、v3 对局列表只有 name+tag).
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

/// 一页玩家档案的数据快照 (v1.4.5): PlayerPage 每页自持,
/// 不写共享 AppState, 返回时上层页面数据不受影响.
/// dataUpdatedAt: 这份数据最后一次从服务器取回的时间 (v1.4.6, 用于
/// 「数据更新于」显示; 后端返回 completed_lookups.updated_at, 轻量
/// 档案取本次拉取完成时间).
class PlayerPageData {
  final PlayerProfile profile;
  final List<MatchSummary> matches;
  final PlayerStats stats;
  final DateTime? dataUpdatedAt;
  const PlayerPageData({
    required this.profile,
    required this.matches,
    required this.stats,
    this.dataUpdatedAt,
  });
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
  final int? accountLevel;
  final String? region;

  // MMR (v1/v2/v3 /mmr)
  final String? currentTierName; // e.g. Immortal 3
  final int? currentTier; // tier id
  final int? rankingInTier; // RR
  final int? mmrChangeToLastGame;
  final String? peakTierName;
  final int? peakTier;
  final int? elo; // v2/v3

  // MMR v2 by_season (当前赛季与历史最高是两个独立字段, 界面分别标注赛季).
  final String? currentSeasonId;
  final SeasonStats? currentSeason; // 当前赛季统计 (by_season 中取到的那一项)
  final String? peakSeasonId; // highest_rank.season (历史最高所属赛季)

  const PlayerProfile({
    required this.name,
    required this.tag,
    required this.puuid,
    this.cardImage,
    this.cardSmallImage,
    this.accountLevel,
    this.region,
    this.currentTierName,
    this.currentTier,
    this.rankingInTier,
    this.mmrChangeToLastGame,
    this.peakTierName,
    this.peakTier,
    this.elo,
    this.currentSeasonId,
    this.currentSeason,
    this.peakSeasonId,
  });

  String get riotId => '$name#$tag';

  // 安全取 Map: JSON 解码得到的是 Map<String, dynamic>, 但手写字面量
  // / 其它来源可能是 Map<dynamic, dynamic>, 直接 as 会抛错; 这里统一转换.
  static Map<String, dynamic>? _asMap(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : null;

  factory PlayerProfile.fromAccountJson(Map<String, dynamic> j) {
    final data = _asMap(j['data']) ?? {};
    final card = _asMap(data['card']);
    return PlayerProfile(
      name: (data['name'] ?? '').toString(),
      tag: (data['tag'] ?? '').toString(),
      puuid: (data['puuid'] ?? '').toString(),
      cardImage: card?['wide'] as String?,
      cardSmallImage: card?['small'] as String?,
      accountLevel: (data['account_level'] as num?)?.toInt(),
      region: data['region'] as String?,
    );
  }

  PlayerProfile withMmr(Map<String, dynamic> j) {
    final data = _asMap(j['data']) ?? {};
    final current = _asMap(data['current_data']);
    final peak = _asMap(data['highest_rank']);
    String? tierName(int? id) => id == null ? null : _tierName(id);
    // by_season: {seasonId: {wins, number_of_games, final_rank, ...}}.
    // 当前赛季 id: current_data.season_id (v2 有时给 season); 没有时取
    // 场次最多的赛季作为当前赛季 (启发式, 界面只标注赛季 id, 不编造名称).
    final bySeasonRaw = _asMap(data['by_season']) ?? {};
    final bySeason = <String, SeasonStats>{};
    for (final entry in bySeasonRaw.entries) {
      final s = _asMap(entry.value) ?? {};
      final finalRank = (s['final_rank'] as num?)?.toInt();
      bySeason[entry.key] = SeasonStats(
        seasonId: entry.key,
        wins: (s['wins'] as num?)?.toInt(),
        games: (s['number_of_games'] as num?)?.toInt(),
        finalRank: finalRank,
        finalRankName: tierName(finalRank),
      );
    }
    var seasonId =
        (current?['season_id'] ?? current?['season']) as String?;
    SeasonStats? season;
    if (seasonId != null && bySeason.containsKey(seasonId)) {
      season = bySeason[seasonId];
    } else if (bySeason.isNotEmpty) {
      // 无明确赛季 id: 取场次最多的赛季 (最可能是当前赛季).
      season = bySeason.values.reduce((a, b) =>
          (b.games ?? 0) > (a.games ?? 0) ? b : a);
      seasonId = season.seasonId;
    }
    return PlayerProfile(
      name: name,
      tag: tag,
      puuid: puuid,
      cardImage: cardImage,
      cardSmallImage: cardSmallImage,
      accountLevel: accountLevel,
      region: region,
      currentTier: (current?['currenttier'] as num?)?.toInt(),
      currentTierName: tierName((current?['currenttier'] as num?)?.toInt()),
      rankingInTier: (current?['ranking_in_tier'] as num?)?.toInt(),
      mmrChangeToLastGame:
          (current?['mmr_change_to_last_game'] as num?)?.toInt(),
      elo: (current?['elo'] as num?)?.toInt(),
      peakTier: (peak?['tier'] as num?)?.toInt(),
      peakTierName: tierName((peak?['tier'] as num?)?.toInt()),
      peakSeasonId: (peak?['season'] ?? peak?['season_id']) as String?,
      currentSeasonId: seasonId,
      currentSeason: season,
    );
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
  final int? damageMade; // v3 stats.damage_made (若返回)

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
  });

  double? get kdRatio {
    if (kd != null) return kd;
    if (kills != null && deaths != null && deaths! > 0) {
      return kills! / deaths!;
    }
    return null;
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
  final int? damageMade; // stats.damage_made (若返回)
  final int? damageReceived; // stats.damage_received (若返回)
  final int? combatScore; // stats.score 原始总战斗分 (ACS = 它 / 回合数)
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
  });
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
  const MatchRound({
    required this.roundNumber,
    this.winningTeam,
    this.endType,
    this.bombPlanted = false,
    this.bombDefused = false,
    this.playerStats = const [],
  });
}

/// 图表用的聚合数据 (全部来自真实对局, 无数据时为空列表 -> 空状态).
class PlayerStats {
  final List<double> kdTrend; // 每场 K/D
  final List<double> acsTrend; // 每场 ACS
  final List<bool> recentForm; // 近 10 场胜负
  final Map<String, double> mapWinRate; // 地图 -> 胜率 0..1
  final Map<String, int> mapMatches; // 地图 -> 场次
  final Map<String, double> agentUsage; // 特工 -> 使用占比 0..1
  final Map<String, int> agentMatches;
  final Map<String, int> agentWins; // 特工 -> 胜场 (v1.4.4, 用于特工胜率)
  final double? winRate; // 0..1
  final int totalMatches;
  final int wins;
  final int losses;
  final int draws; // 平局/无结果 (won == null), 不计入败场 (v1.4.6)
  final double? avgKd;
  final double? avgAcs;
  final double? headshotPct; // 待字段验证
  final double? avgKills;

  const PlayerStats({
    this.kdTrend = const [],
    this.acsTrend = const [],
    this.recentForm = const [],
    this.mapWinRate = const {},
    this.mapMatches = const {},
    this.agentUsage = const {},
    this.agentMatches = const {},
    this.agentWins = const {},
    this.winRate,
    this.totalMatches = 0,
    this.wins = 0,
    this.losses = 0,
    this.draws = 0,
    this.avgKd,
    this.avgAcs,
    this.headshotPct,
    this.avgKills,
  });

  bool get hasData => totalMatches > 0;
}
