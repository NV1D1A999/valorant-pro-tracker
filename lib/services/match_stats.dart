// 纯函数统计工具 (v1.4.4): ACS / 特工胜率 / 首杀推导 / 队伍分组 /
// 攻守拆分 / 武器击杀聚合. 全部为纯函数, 不发请求、不读存储,
// 缺失数据返回 null 或空列表, 绝不编造数字. 单元测试见
// test/match_stats_test.dart.
import '../l10n/game_terms.dart';
import 'models.dart';

/// ACS = 总战斗分 / 回合数, 四舍五入取整.
/// score 或 roundsPlayed 缺失 / 回合数 <= 0 时返回 null (暂无数据).
int? computeAcs(int? score, int? roundsPlayed) {
  if (score == null || roundsPlayed == null || roundsPlayed <= 0) return null;
  return (score / roundsPlayed).round();
}

/// ADR = 总伤害 / 回合数, 四舍五入取整.
/// damage 或 roundsPlayed 缺失 / 回合数 <= 0 时返回 null (暂无数据).
int? computeAdr(int? damage, int? roundsPlayed) {
  if (damage == null || roundsPlayed == null || roundsPlayed <= 0) return null;
  return (damage / roundsPlayed).round();
}

/// 某场比赛的回合数 = 双方 rounds_won 之和.
/// 任一队缺失时按已知的那队计, 两队都缺失返回 null.
int? roundsPlayedFromTeams(int? redWon, int? blueWon) {
  if (redWon == null && blueWon == null) return null;
  return (redWon ?? 0) + (blueWon ?? 0);
}

/// 单个特工的出场 + 胜率聚合.
/// v2.0.2: 胜率 = 胜场 / 有胜负场次 (decided), 与总胜率同一口径;
/// 无有胜负场次时 winRate 为 null (界面显示暂无数据), 绝不把未知
/// 结果当成败场读成 0%. matches 仍为总出场数 (含胜负未知的场次).
class AgentWinRate {
  final String agent;
  final int matches;
  final int wins;
  final int losses;
  final int decided;
  const AgentWinRate({
    required this.agent,
    required this.matches,
    required this.wins,
    this.losses = 0,
    this.decided = 0,
  });

  double? get winRate => decided > 0 ? wins / decided : null;
}

/// 按对局列表聚合每名特工的场次与胜场 (只计 won != null 的胜负).
/// 按场次降序, 场次相同按胜率降序. 无数据返回空列表.
List<AgentWinRate> agentWinRates(List<MatchSummary> matches) {
  final played = <String, int>{};
  final won = <String, int>{};
  final lost = <String, int>{};
  final decided = <String, int>{};
  for (final m in matches) {
    final agent = m.agentName;
    if (agent == null || agent.isEmpty) continue;
    played[agent] = (played[agent] ?? 0) + 1;
    if (m.won != null) {
      decided[agent] = (decided[agent] ?? 0) + 1;
      if (m.won == true) {
        won[agent] = (won[agent] ?? 0) + 1;
      } else {
        lost[agent] = (lost[agent] ?? 0) + 1;
      }
    }
  }
  final out = played.entries
      .map((e) => AgentWinRate(
            agent: e.key,
            matches: e.value,
            wins: won[e.key] ?? 0,
            losses: lost[e.key] ?? 0,
            decided: decided[e.key] ?? 0,
          ))
      .toList();
  out.sort((a, b) {
    final byMatches = b.matches.compareTo(a.matches);
    if (byMatches != 0) return byMatches;
    return (b.winRate ?? 0).compareTo(a.winRate ?? 0);
  });
  return out;
}

/// 按 teamId 分组 (保留 API 原始 team 值, 不强制 5v5, 不补人数).
/// 未分组 (teamId 为空) 的玩家单独归入 '' 组, 调用方自行决定是否展示.
Map<String, List<MatchPlayer>> groupPlayersByTeam(
    List<MatchPlayer> players) {
  final groups = <String, List<MatchPlayer>>{};
  for (final p in players) {
    groups.putIfAbsent(p.teamId, () => []).add(p);
  }
  return groups;
}

/// 单队合计 (只对已返回的字段求和, 任一字段缺失则该合计为 null).
class TeamTotals {
  final String teamId;
  final int playerCount;
  final int? kills;
  final int? deaths;
  final int? assists;
  final int? damage;
  final double? avgAcs; // 队内有 ACS 的玩家均值
  const TeamTotals({
    required this.teamId,
    required this.playerCount,
    this.kills,
    this.deaths,
    this.assists,
    this.damage,
    this.avgAcs,
  });
}

Map<String, TeamTotals> teamTotals(List<MatchPlayer> players) {
  final groups = groupPlayersByTeam(players);
  final out = <String, TeamTotals>{};
  for (final entry in groups.entries) {
    final list = entry.value;
    int? sum(int? Function(MatchPlayer) pick) {
      var total = 0;
      var seen = false;
      for (final p in list) {
        final v = pick(p);
        if (v != null) {
          total += v;
          seen = true;
        }
      }
      return seen ? total : null;
    }

    final acsValues =
        list.map((p) => p.acs).whereType<int>().toList();
    out[entry.key] = TeamTotals(
      teamId: entry.key,
      playerCount: list.length,
      kills: sum((p) => p.kills),
      deaths: sum((p) => p.deaths),
      assists: sum((p) => p.assists),
      damage: sum((p) => p.damageMade),
      avgAcs: acsValues.isEmpty
          ? null
          : acsValues.reduce((a, b) => a + b) / acsValues.length,
    );
  }
  return out;
}

/// 某回合的首杀: 该回合 kills[] 中 time_in_round 最小的一条.
/// Henrik 没有首杀原生字段, 只能这样推导; 时间缺失的击杀不参与比较.
/// 若该回合无带时间的击杀记录, 返回 null.
FirstBloodEvent? firstBloodOfRound(int roundNumber, List<KillEvent> kills) {
  KillEvent? earliest;
  for (final k in kills) {
    if (k.roundNumber != roundNumber) continue;
    final t = k.timeInRoundMs;
    if (t == null) continue;
    if (earliest == null ||
        (earliest.timeInRoundMs ?? 1 << 62) > t) {
      earliest = k;
    }
  }
  if (earliest == null) return null;
  return FirstBloodEvent(
    roundNumber: roundNumber,
    killerName: earliest.killerName,
    killerTag: earliest.killerTag,
    victimName: earliest.victimName,
    victimTag: earliest.victimTag,
    timeInRoundMs: earliest.timeInRoundMs!,
  );
}

/// 全场每回合的首杀 (只含能推导出的回合, 其余回合不补假数据).
List<FirstBloodEvent> firstBloodsOfMatch(List<KillEvent> kills) {
  final rounds = kills.map((k) => k.roundNumber).toSet().toList()..sort();
  final out = <FirstBloodEvent>[];
  for (final r in rounds) {
    final fb = firstBloodOfRound(r, kills);
    if (fb != null) out.add(fb);
  }
  return out;
}

/// 某玩家的每武器击杀统计 (v1.4.9 补漏, 选手页武器表用): 只计该
/// 玩家为杀者的击杀, 复用 aggregateWeaponKills 的聚合逻辑 (与旧
/// 1.4.8 武器击杀卡同一数据源: kills[] 的 damage_weapon_name).
/// puuid 优先匹配, puuid 为空时回退名字#标签匹配. 无武器名的击杀
/// 不计入 (aggregateWeaponKills 已跳过).
/// 注意: Henrik 击杀事件无爆头标记、伤害事件无武器字段, 故每武器
/// 爆头/伤害无法推导, 武器表里这两列只能显示 —, 不编数据.
List<WeaponKillStat> playerWeaponKills(
    List<KillEvent> kills, MatchPlayer player) {
  final puuid = player.puuid;
  final mine = kills.where((k) {
    if (puuid.isNotEmpty &&
        k.killerPuuid != null &&
        k.killerPuuid!.isNotEmpty) {
      return k.killerPuuid == puuid;
    }
    return k.killerName == player.name && k.killerTag == player.tag;
  }).toList();
  return aggregateWeaponKills(mine);
}

/// 按武器名聚合击杀 (只计 damage_weapon_name 已返回的击杀).
/// 图标取该武器出现过的第一张 display_icon (响应里有才有, 没有为 null).
/// 2.1.2: 聚合键一律是规范英文 id (GameTerms.canonicalWeaponId):
/// 暴徒 / 狂徒 / Vandal / 武器 UUID 都归一到 Vandal, 同一把武器
/// 绝不因名字写法不同拆成两行. WeaponKillStat.weaponName 即规范 id
/// (调用方再用 GameTerms.localizeWeapon 按语言显示).
List<WeaponKillStat> aggregateWeaponKills(List<KillEvent> kills) {
  final counts = <String, int>{};
  final icons = <String, String?>{};
  for (final k in kills) {
    final name = GameTerms.canonicalWeaponId(
        k.weaponName ?? k.weaponId);
    if (name.isEmpty) continue;
    counts[name] = (counts[name] ?? 0) + 1;
    icons.putIfAbsent(name, () => k.weaponIconUrl);
  }
  final out = counts.entries
      .map((e) => WeaponKillStat(
          weaponName: e.key, kills: e.value, iconUrl: icons[e.key]))
      .toList();
  out.sort((a, b) => b.kills.compareTo(a.kills));
  return out;
}

/// 武器分类 (valorant-api.com /v1/weapons 的 category 字段,
/// 2026-12-06 实测; 键为规范英文 id).
/// Heavy = 机枪 (Odin / Ares); Sidearm = 手枪; Melee = 近战武器.
enum WeaponCategory { rifle, sniper, smg, shotgun, heavy, sidearm, melee }

WeaponCategory? weaponCategoryOf(String canonicalId) {
  switch (canonicalId) {
    case 'Vandal':
    case 'Phantom':
    case 'Bulldog':
    case 'Guardian':
    case 'Warden':
      return WeaponCategory.rifle;
    case 'Operator':
    case 'Marshal':
    case 'Outlaw':
      return WeaponCategory.sniper;
    case 'Spectre':
    case 'Stinger':
      return WeaponCategory.smg;
    case 'Judge':
    case 'Bucky':
      return WeaponCategory.shotgun;
    case 'Odin':
    case 'Ares':
      return WeaponCategory.heavy;
    case 'Classic':
    case 'Ghost':
    case 'Sheriff':
    case 'Frenzy':
    case 'Shorty':
    case 'Bandit':
      return WeaponCategory.sidearm;
    case 'Melee':
      return WeaponCategory.melee;
    default:
      return null; // 未知武器不硬分 (不编造分类).
  }
}

/// 跨场武器统计 (2.1.2, 武器数据分析页): 一把武器在多场比赛里的
/// 汇总. [matchesUsed] = 用该武器拿到过击杀的场次数 (不是击杀数);
/// [usageFrequency] = matchesUsed / 已聚合场次;
/// [killShare] = 该武器击杀 / 全部武器击杀;
/// [trend]: 最近一半已聚合场次 vs 之前一半的击杀数比较
/// (多 >= 2 杀为上升, 少 >= 2 杀为下降, 否则平稳; 样本不足时平稳).
/// 注意: Henrik 不提供每武器爆头数 / 伤害 / 命中率, 本类不含这三项.
class CrossMatchWeaponStat {
  final String canonicalId;
  final int kills;
  final int matchesUsed;
  final int matchesAggregated;
  final int totalKills;
  final String trend; // 'up' / 'down' / 'stable'
  final String? iconUrl;
  const CrossMatchWeaponStat({
    required this.canonicalId,
    required this.kills,
    required this.matchesUsed,
    required this.matchesAggregated,
    required this.totalKills,
    required this.trend,
    this.iconUrl,
  });

  double get usageFrequency =>
      matchesAggregated > 0 ? matchesUsed / matchesAggregated : 0;
  double get killShare => totalKills > 0 ? kills / totalKills : 0;
  WeaponCategory? get category => weaponCategoryOf(canonicalId);
}

/// 跨场聚合: [perMatch] 为每场比赛该玩家的武器击杀表
/// (playerWeaponKills 的结果), 顺序为最新在前 (与 AppState.matches
/// 一致). 击杀数为 0 的比赛不计入 matchesUsed. 按击杀数降序.
List<CrossMatchWeaponStat> aggregateCrossMatchWeapons(
    List<List<WeaponKillStat>> perMatch) {
  final killsByWeapon = <String, int>{};
  final usedByWeapon = <String, int>{};
  final icons = <String, String?>{};
  var totalKills = 0;
  for (final matchStats in perMatch) {
    for (final w in matchStats) {
      killsByWeapon[w.weaponName] =
          (killsByWeapon[w.weaponName] ?? 0) + w.kills;
      usedByWeapon[w.weaponName] =
          (usedByWeapon[w.weaponName] ?? 0) + 1;
      icons.putIfAbsent(w.weaponName, () => w.iconUrl);
      totalKills += w.kills;
    }
  }
  // 趋势: 最近一半场次 vs 之前一半 (perMatch 最新在前).
  final half = perMatch.length ~/ 2;
  final recentKills = <String, int>{};
  final earlierKills = <String, int>{};
  for (var i = 0; i < perMatch.length; i++) {
    for (final w in perMatch[i]) {
      if (i < half) {
        recentKills[w.weaponName] =
            (recentKills[w.weaponName] ?? 0) + w.kills;
      } else {
        earlierKills[w.weaponName] =
            (earlierKills[w.weaponName] ?? 0) + w.kills;
      }
    }
  }
  final out = killsByWeapon.entries.map((e) {
    final diff = (recentKills[e.key] ?? 0) - (earlierKills[e.key] ?? 0);
    final trend = diff >= 2
        ? 'up'
        : diff <= -2
            ? 'down'
            : 'stable';
    return CrossMatchWeaponStat(
      canonicalId: e.key,
      kills: e.value,
      matchesUsed: usedByWeapon[e.key] ?? 0,
      matchesAggregated: perMatch.length,
      totalKills: totalKills,
      trend: trend,
      iconUrl: icons[e.key],
    );
  }).toList();
  out.sort((a, b) => b.kills.compareTo(a.kills));
  return out;
}

/// 某玩家在 rounds[] 里的逐回合 damage_events 求和.
/// 准确性说明: Henrik v3 的 damage_made 与 tracker.gg 等站点的统计口径
/// 已知存在差异; 直接对 rounds[].player_stats[].damage_events 求和
/// 更接近实际造成的伤害, 但仍以 Henrik 返回为准.
/// 排除尖刺自伤: receiver 为本人且 damage == 999 的事件 (尖刺爆炸自伤),
/// 不计入总伤害.
int sumDamageEvents(
    List<DamageEvent> events, String selfPuuid) {
  var total = 0;
  for (final e in events) {
    if (e.receiverPuuid == selfPuuid && e.damage >= 999) continue;
    total += e.damage;
  }
  return total;
}

/// 攻守拆分: 按 rounds[] 的 winning_team + 玩家所在队伍推导.
/// Henrik 不给每回合攻守原生字段, 按标准规则推导: 上半场 (1-12 回合)
/// Red 为进攻方、Blue 为防守方, 下半场 (13-24 回合) 互换;
/// 加时 (25 回合起) 攻守轮换规则不固定, 不猜, 计入 unknown 不参与拆分.
/// 返回该玩家队伍在攻 / 守回合的胜负场; 无法推导的回合不计入.
class AttackDefenseSplit {
  final int attackRounds;
  final int attackWon;
  final int defenseRounds;
  final int defenseWon;
  const AttackDefenseSplit({
    required this.attackRounds,
    required this.attackWon,
    required this.defenseRounds,
    required this.defenseWon,
  });
}

AttackDefenseSplit attackDefenseSplit(
    List<MatchRound> rounds, String playerTeamId) {
  var attackRounds = 0;
  var attackWon = 0;
  var defenseRounds = 0;
  var defenseWon = 0;
  final team = playerTeamId.toLowerCase();
  if (team.isEmpty) {
    return const AttackDefenseSplit(
        attackRounds: 0,
        attackWon: 0,
        defenseRounds: 0,
        defenseWon: 0);
  }
  for (final r in rounds) {
    final winner = r.winningTeam?.toLowerCase();
    if (winner == null || winner.isEmpty) continue;
    // 攻守归属: 1-12 回合 Red 攻 / Blue 守, 13-24 回合互换, 25+ 不推导.
    bool? isAttack;
    if (r.roundNumber >= 1 && r.roundNumber <= 12) {
      isAttack = team == 'red';
    } else if (r.roundNumber >= 13 && r.roundNumber <= 24) {
      isAttack = team == 'blue';
    } else {
      isAttack = null;
    }
    if (isAttack == null) continue;
    final won = winner == team;
    if (isAttack) {
      attackRounds++;
      if (won) attackWon++;
    } else {
      defenseRounds++;
      if (won) defenseWon++;
    }
  }
  return AttackDefenseSplit(
    attackRounds: attackRounds,
    attackWon: attackWon,
    defenseRounds: defenseRounds,
    defenseWon: defenseWon,
  );
}

/// 某玩家在某回合的首死: 该回合中最早被击杀且受害者为该玩家的事件.
/// 返回 null 表示该回合无该玩家的首死记录 (不是“没死过”的证明,
/// 只是 kills[] 里没有这条记录).
FirstBloodEvent? firstDeathOfPlayerInRound(
    int roundNumber, List<KillEvent> kills, String playerPuuid) {
  KillEvent? earliest;
  for (final k in kills) {
    if (k.roundNumber != roundNumber) continue;
    if (k.victimPuuid != playerPuuid) continue;
    final t = k.timeInRoundMs;
    if (t == null) continue;
    if (earliest == null ||
        (earliest.timeInRoundMs ?? 1 << 62) > t) {
      earliest = k;
    }
  }
  if (earliest == null) return null;
  return FirstBloodEvent(
    roundNumber: roundNumber,
    killerName: earliest.killerName,
    killerTag: earliest.killerTag,
    victimName: earliest.victimName,
    victimTag: earliest.victimTag,
    timeInRoundMs: earliest.timeInRoundMs!,
  );
}

// ---- 击杀时间线 (v1.4.5) ----
// 时间一律是比赛相对时间 (kill_time_in_round / kill_time_in_match),
// 绝不显示真实时钟时间. 缺失时间返回 null -> 界面显示「暂无数据」.

/// 回合内时间格式化: 毫秒 -> "m:ss" (如 0:23、1:05), 即回合开始后第几秒.
/// ms 为 null 或负数时返回 null (暂无数据, 不编造).
String? formatTimeInRound(int? ms) {
  if (ms == null || ms < 0) return null;
  final totalSeconds = ms ~/ 1000;
  return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
}

/// 回合内时间短格式 (v1.4.10, 回合事件行): 毫秒 -> "0m3s" / "1m5s"
/// (对照国服参考 App 的 0m3s 样式). ms 为 null 或负数时返回 null.
String? formatTimeInRoundShort(int? ms) {
  if (ms == null || ms < 0) return null;
  final totalSeconds = ms ~/ 1000;
  return '${totalSeconds ~/ 60}m${totalSeconds % 60}s';
}

/// 玩家筛选键: 有 puuid 用 puuid, 否则用小写 name#tag.
/// 击杀者与受害者用同一规则取键, 保证筛选能命中两侧.
String killPlayerKey({String? puuid, String? name, String? tag}) {
  if (puuid != null && puuid.isNotEmpty) return 'puuid:$puuid';
  return 'riot:${(name ?? '').toLowerCase()}#${(tag ?? '').toLowerCase()}';
}

/// 击杀事件排序 (时间线顺序): 回合升序, 同回合按回合内时间升序,
/// 无时间的事件排在同回合最后. 不丢弃任何事件.
List<KillEvent> sortKillsChronologically(List<KillEvent> kills) {
  final out = [...kills];
  out.sort((a, b) {
    final byRound = a.roundNumber.compareTo(b.roundNumber);
    if (byRound != 0) return byRound;
    final ta = a.timeInRoundMs;
    final tb = b.timeInRoundMs;
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return ta.compareTo(tb);
  });
  return out;
}

/// 击杀事件筛选: 回合 / 玩家 / 武器, 全部可选、可组合.
/// 玩家筛选命中击杀者或受害者任一侧 (该玩家的全部相关事件);
/// 武器按武器名精确匹配; 条件组合为“与”. 无匹配时返回空列表.
List<KillEvent> filterKills(
  List<KillEvent> kills, {
  int? round,
  String? playerKey,
  String? weaponName,
}) {
  return kills.where((k) {
    if (round != null && k.roundNumber != round) return false;
    if (playerKey != null) {
      final killerKey = killPlayerKey(
          puuid: k.killerPuuid, name: k.killerName, tag: k.killerTag);
      final victimKey = killPlayerKey(
          puuid: k.victimPuuid, name: k.victimName, tag: k.victimTag);
      if (killerKey != playerKey && victimKey != playerKey) return false;
    }
    if (weaponName != null && k.weaponName != weaponName) return false;
    return true;
  }).toList();
}

/// 击杀事件按回合分组 (v1.4.8, 用户 2026-12-04 要求: 每回合点开
/// 就要看到这回合的击杀). 每组内按回合内时间升序, 无时间的排最后;
/// roundNumber <= 0 的事件归入 0 号组 (不丢弃, 界面不显示为某回合).
/// 返回 Map<回合号, 该回合击杀列表>.
Map<int, List<KillEvent>> groupKillsByRound(List<KillEvent> kills) {
  final grouped = <int, List<KillEvent>>{};
  for (final k in sortKillsChronologically(kills)) {
    grouped.putIfAbsent(k.roundNumber, () => []).add(k);
  }
  return grouped;
}

/// 单回合事件流里的一条 (v1.4.8): 击杀或安包/拆包, 二选一.
/// 时间一律是回合内相对时间 (毫秒), 缺失为 null (排在最后, 界面
/// 显示暂无数据, 不编造).
class RoundEventItem {
  final int? timeInRoundMs;
  final KillEvent? kill;
  final SpikeEvent? spike;
  const RoundEventItem._(this.timeInRoundMs, this.kill, this.spike);
  RoundEventItem.kill(KillEvent k)
      : this._(k.timeInRoundMs, k, null);
  RoundEventItem.spike(SpikeEvent s)
      : this._(s.timeInRoundMs, null, s);
}

/// 某回合的统一事件流 (v1.4.8): 本回合击杀 + 安包/拆包事件按回合内
/// 时间排成一条; 无时间的事件排在最后. kills 里 roundNumber 与本回合
/// 不符的事件不计入 (不串回合).
List<RoundEventItem> buildRoundEvents(
    MatchRound round, List<KillEvent> allKills) {
  final items = <RoundEventItem>[];
  for (final k in allKills) {
    if (k.roundNumber == round.roundNumber) {
      items.add(RoundEventItem.kill(k));
    }
  }
  for (final s in round.plantEvents) {
    items.add(RoundEventItem.spike(s));
  }
  for (final s in round.defuseEvents) {
    items.add(RoundEventItem.spike(s));
  }
  items.sort((a, b) {
    final ta = a.timeInRoundMs;
    final tb = b.timeInRoundMs;
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return ta.compareTo(tb);
  });
  return items;
}

/// 时间线里出现过的回合 (升序去重, 供回合筛选下拉用).
List<int> killRounds(List<KillEvent> kills) {
  final rounds = kills.map((k) => k.roundNumber).toSet().toList()..sort();
  return rounds;
}

/// 时间线里出现过的玩家选项 (供玩家筛选下拉与点名筛选共用).
/// key 与 killPlayerKey 同规则; label 为 Riot ID, 无名时用 puuid 短写.
class KillPlayerOption {
  final String key;
  final String label;
  const KillPlayerOption({required this.key, required this.label});
}

List<KillPlayerOption> killPlayerOptions(List<KillEvent> kills) {
  final seen = <String, String>{};
  void add(String? puuid, String? name, String? tag) {
    final key = killPlayerKey(puuid: puuid, name: name, tag: tag);
    if (seen.containsKey(key)) return;
    final riotId = '${name ?? ''}#${tag ?? ''}';
    final label = (name == null || name.isEmpty)
        ? (puuid != null && puuid.length > 8
            ? '…${puuid.substring(puuid.length - 8)}'
            : '—')
        : riotId;
    seen[key] = label;
  }

  for (final k in kills) {
    add(k.killerPuuid, k.killerName, k.killerTag);
    add(k.victimPuuid, k.victimName, k.victimTag);
  }
  final out = seen.entries
      .map((e) => KillPlayerOption(key: e.key, label: e.value))
      .toList();
  out.sort((a, b) => a.label.compareTo(b.label));
  return out;
}

/// 时间线里出现过的武器名 (按出现次数降序, 供武器筛选下拉用).
List<String> killWeapons(List<KillEvent> kills) {
  final counts = <String, int>{};
  for (final k in kills) {
    final w = k.weaponName;
    if (w == null || w.isEmpty) continue;
    counts[w] = (counts[w] ?? 0) + 1;
  }
  final out = counts.keys.toList();
  out.sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return out;
}

// ---- 击杀/阵亡区分 (v1.4.9, 用户反馈: 选人后时间线只看得出击杀,
// 阵亡混在里面认不出来) ----

/// 时间线一行与选中玩家的关系: isKill = 该玩家是击杀者,
/// isDeath = 该玩家是受害者; 两者可同时为真 (自杀/尖刺自伤等
/// 同人击杀同人的极少数情况); 都为假表示该行与选中玩家无关.
({bool isKill, bool isDeath}) timelineRowRelation(
    KillEvent k, String playerKey) {
  final killerKey = killPlayerKey(
      puuid: k.killerPuuid, name: k.killerName, tag: k.killerTag);
  final victimKey = killPlayerKey(
      puuid: k.victimPuuid, name: k.victimName, tag: k.victimTag);
  return (
    isKill: killerKey == playerKey,
    isDeath: victimKey == playerKey,
  );
}

/// 已筛选时间线里选中玩家的击杀数与阵亡数 (供筛选摘要行显示).
/// 同一事件既是击杀又是阵亡时 (自杀) 两边各计 1.
({int kills, int deaths}) timelineKillDeathCounts(
    List<KillEvent> filtered, String playerKey) {
  var kills = 0;
  var deaths = 0;
  for (final k in filtered) {
    final r = timelineRowRelation(k, playerKey);
    if (r.isKill) kills++;
    if (r.isDeath) deaths++;
  }
  return (kills: kills, deaths: deaths);
}

// ---- 对局详情四页签 (v1.4.9) ----

/// 队伍均值 (记分板展开「个人 vs 团队均值」): 对指定字段取有值的
/// 队员求平均; 全缺失为 null (该条不显示, 不补 0).
double? teamMean(
    List<MatchPlayer> team, int? Function(MatchPlayer) pick) {
  var sum = 0;
  var count = 0;
  for (final p in team) {
    final v = pick(p);
    if (v != null) {
      sum += v;
      count++;
    }
  }
  if (count == 0) return null;
  return sum / count;
}

/// 单侧 (攻/守) 的 K/D/A/回合伤害 (选手页攻防分表).
class SidePlayerStats {
  final int rounds;
  final int kills;
  final int deaths;
  final int assists;
  final int damage;
  const SidePlayerStats({
    required this.rounds,
    required this.kills,
    required this.deaths,
    required this.assists,
    required this.damage,
  });

  /// 回合均伤 = 总伤害 / 回合数; 无回合时为 null (不显示, 不补 0).
  double? get adr => rounds > 0 ? damage / rounds : null;
}

/// 某玩家按攻/守拆分的统计 (选手页攻防分表).
class AttackDefensePlayerStats {
  final SidePlayerStats attack;
  final SidePlayerStats defense;
  const AttackDefensePlayerStats({
    required this.attack,
    required this.defense,
  });
}

/// 攻防分表 (v1.4.9): 某玩家按攻/守拆分的 K/D/A/回合伤害.
/// 攻守归属与 attackDefenseSplit 同规则 (1-12 回合 Red 攻 / Blue 守,
/// 13-24 互换, 25+ 不推导、不计入). 击杀/伤害取 rounds[] 的
/// player_stats (kills / damageEventsSum, 缺 damageEventsSum 时用
/// damage); 死亡取 kills[] (受害者为该玩家); 助攻取 kills[]
/// (assistants 含该玩家 puuid). 均无数据时对应项为 0, 不编造.
AttackDefensePlayerStats attackDefensePlayerStats(
    List<MatchRound> rounds,
    List<KillEvent> kills,
    String playerPuuid,
    String playerTeamId) {
  const empty = SidePlayerStats(
      rounds: 0, kills: 0, deaths: 0, assists: 0, damage: 0);
  final team = playerTeamId.toLowerCase();
  if (team.isEmpty || playerPuuid.isEmpty) {
    return const AttackDefensePlayerStats(attack: empty, defense: empty);
  }
  // 回合号 -> 是否进攻方 (与 attackDefenseSplit 同规则).
  bool? sideIsAttack(int roundNumber) {
    if (roundNumber >= 1 && roundNumber <= 12) return team == 'red';
    if (roundNumber >= 13 && roundNumber <= 24) return team == 'blue';
    return null;
  }

  var attackRounds = 0;
  var attackKills = 0;
  var attackDamage = 0;
  var defenseRounds = 0;
  var defenseKills = 0;
  var defenseDamage = 0;
  for (final r in rounds) {
    final isAttack = sideIsAttack(r.roundNumber);
    if (isAttack == null) continue;
    RoundPlayerStat? stat;
    for (final s in r.playerStats) {
      if (s.puuid == playerPuuid) {
        stat = s;
        break;
      }
    }
    if (isAttack) {
      attackRounds++;
      attackKills += stat?.kills ?? 0;
      attackDamage += stat?.damageEventsSum ?? stat?.damage ?? 0;
    } else {
      defenseRounds++;
      defenseKills += stat?.kills ?? 0;
      defenseDamage += stat?.damageEventsSum ?? stat?.damage ?? 0;
    }
  }
  var attackDeaths = 0;
  var attackAssists = 0;
  var defenseDeaths = 0;
  var defenseAssists = 0;
  for (final k in kills) {
    final isAttack = sideIsAttack(k.roundNumber);
    if (isAttack == null) continue;
    if (k.victimPuuid == playerPuuid) {
      if (isAttack) {
        attackDeaths++;
      } else {
        defenseDeaths++;
      }
    }
    if (k.assistants.contains(playerPuuid)) {
      if (isAttack) {
        attackAssists++;
      } else {
        defenseAssists++;
      }
    }
  }
  return AttackDefensePlayerStats(
    attack: SidePlayerStats(
      rounds: attackRounds,
      kills: attackKills,
      deaths: attackDeaths,
      assists: attackAssists,
      damage: attackDamage,
    ),
    defense: SidePlayerStats(
      rounds: defenseRounds,
      kills: defenseKills,
      deaths: defenseDeaths,
      assists: defenseAssists,
      damage: defenseDamage,
    ),
  );
}

/// 每回合助攻 (回合数据表 A 列): kills[] 里 assistants 含该玩家
/// puuid 的次数, 按 (回合号 -> puuid -> 次数) 汇总. assistants
/// 不是纯 puuid 字符串的条目 (个别 v4 形态) 匹配不上, 不计入、不猜.
Map<int, Map<String, int>> assistsByRoundAndPlayer(
    List<KillEvent> kills) {
  final out = <int, Map<String, int>>{};
  for (final k in kills) {
    for (final a in k.assistants) {
      if (a.isEmpty) continue;
      final perRound = out.putIfAbsent(k.roundNumber, () => {});
      perRound[a] = (perRound[a] ?? 0) + 1;
    }
  }
  return out;
}

/// 选手页每回合击杀条: 每回合该玩家的击杀数 (rounds[]
/// player_stats.kills; 该回合无该玩家统计行时为 null, 不补 0),
/// 附带回合胜负 (供条颜色区分胜/负回合) 与该玩家所在队伍.
class RoundKillCell {
  final int roundNumber;
  final int? kills;
  final String? winningTeam;
  const RoundKillCell({
    required this.roundNumber,
    this.kills,
    this.winningTeam,
  });
}

List<RoundKillCell> perRoundKills(
    List<MatchRound> rounds, String playerPuuid) {
  final sorted = [...rounds]
    ..sort((a, b) => a.roundNumber.compareTo(b.roundNumber));
  return sorted.map((r) {
    int? kills;
    for (final s in r.playerStats) {
      if (s.puuid == playerPuuid) {
        kills = s.kills;
        break;
      }
    }
    return RoundKillCell(
      roundNumber: r.roundNumber,
      kills: kills,
      winningTeam: r.winningTeam,
    );
  }).toList();
}

/// 某玩家本场首杀次数: firstBloods 里 killer 为该玩家的条数.
/// FirstBloodEvent 无 puuid 字段, 按 name#tag 匹配 (同源数据,
/// 与 firstBloodCard 的 involvesMe 同规则).
int countPlayerFirstBloods(
    List<FirstBloodEvent> fbs, String name, String tag) {
  var count = 0;
  for (final fb in fbs) {
    if (fb.killerName == name && fb.killerTag == tag) count++;
  }
  return count;
}

/// 某玩家本场下包/拆包次数: rounds[] plant_events / defuse_events
/// 里 puuid 为该玩家的条数.
({int plants, int defuses}) countPlayerSpikeEvents(
    List<MatchRound> rounds, String playerPuuid) {
  var plants = 0;
  var defuses = 0;
  if (playerPuuid.isEmpty) return (plants: 0, defuses: 0);
  for (final r in rounds) {
    for (final e in r.plantEvents) {
      if (e.puuid == playerPuuid) plants++;
    }
    for (final e in r.defuseEvents) {
      if (e.puuid == playerPuuid) defuses++;
    }
  }
  return (plants: plants, defuses: defuses);
}
