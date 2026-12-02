// 数据模型 — 全部字段按 HenrikDev API v4.6.0 (Swagger) 的实际返回解析.
// 任何字段缺失 -> null -> 界面显示「暂无数据」, 绝不用假数据填充.
// 字段级验证待 Key: 爆头率/ACS/经济等是否真实返回, 拿到 Key 后真调用一次才能定.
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
  });

  String get riotId => '$name#$tag';

  factory PlayerProfile.fromAccountJson(Map<String, dynamic> j) {
    final data = (j['data'] as Map<String, dynamic>?) ?? {};
    final card = data['card'] as Map<String, dynamic>?;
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
    final data = (j['data'] as Map<String, dynamic>?) ?? {};
    final current = data['current_data'] as Map<String, dynamic>?;
    final peak = data['highest_rank'] as Map<String, dynamic>?;
    String? tierName(int? id) => id == null ? null : _tierName(id);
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
  final int? acs; // score per round (score / rounds)
  final double? headshotPct; // 待字段验证: 若 API 未返回则为 null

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
  final String? primaryWeapon; // 待字段验证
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
    this.primaryWeapon,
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
  final List<MatchPlayer> attackers; // 进攻方 (红)
  final List<MatchPlayer> defenders; // 防守方 (绿)
  final MatchPlayer? mvp;

  const MatchDetail({
    required this.matchId,
    this.mapName,
    this.mapImage,
    this.mode,
    this.durationMs,
    this.roundsAttackWon,
    this.roundsDefenseWon,
    required this.attackers,
    required this.defenders,
    this.mvp,
  });

  List<MatchPlayer> get allPlayers => [...attackers, ...defenders];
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
  final double? winRate; // 0..1
  final int totalMatches;
  final int wins;
  final int losses;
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
    this.winRate,
    this.totalMatches = 0,
    this.wins = 0,
    this.losses = 0,
    this.avgKd,
    this.avgAcs,
    this.headshotPct,
    this.avgKills,
  });

  bool get hasData => totalMatches > 0;
}
