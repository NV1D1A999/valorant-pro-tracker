// v1.4.4 统计工具测试: ACS / 特工胜率 / 首杀推导 / 队伍分组 /
// 武器聚合 / 攻守拆分 / 伤害求和. 全部用虚构但结构真实的输入,
// 不发任何网络请求.
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';

MatchSummary summary({
  required String agent,
  bool? won,
  int? score,
  int? rounds,
}) =>
    MatchSummary(
      matchId: 'm-${agent.hashCode}-$won-$score',
      agentName: agent,
      won: won,
      combatScore: score,
      roundsPlayed: rounds,
      acs: computeAcs(score, rounds),
    );

MatchPlayer player({
  required String name,
  required String team,
  int? kills,
  int? deaths,
  int? assists,
  int? damage,
  int? acs,
}) =>
    MatchPlayer(
      name: name,
      tag: 'tag',
      puuid: 'puuid-$name',
      teamId: team,
      kills: kills,
      deaths: deaths,
      assists: assists,
      damageMade: damage,
      acs: acs,
    );

KillEvent kill({
  required int round,
  required String killer,
  required String victim,
  int? timeMs,
  String? weapon,
}) =>
    KillEvent(
      roundNumber: round,
      killerName: killer,
      killerTag: 't',
      killerPuuid: 'p-$killer',
      victimName: victim,
      victimTag: 't',
      victimPuuid: 'p-$victim',
      weaponName: weapon,
      timeInRoundMs: timeMs,
    );

void main() {
  group('computeAcs', () {
    test('score / rounds, rounded', () {
      // 250 分 / 20 回合 = 12.5 -> 13 (四舍五入).
      expect(computeAcs(250, 20), 13);
      expect(computeAcs(400, 20), 20);
      expect(computeAcs(0, 13), 0);
    });

    test('missing inputs give null, never a fake number', () {
      expect(computeAcs(null, 20), isNull);
      expect(computeAcs(300, null), isNull);
      expect(computeAcs(300, 0), isNull);
      expect(computeAcs(300, -5), isNull);
    });

    test('roundsPlayedFromTeams sums both teams', () {
      expect(roundsPlayedFromTeams(13, 11), 24);
      expect(roundsPlayedFromTeams(13, null), 13);
      expect(roundsPlayedFromTeams(null, null), isNull);
    });
  });

  group('agentWinRates', () {
    test('aggregates matches and wins per agent, sorted by matches', () {
      final list = [
        summary(agent: 'Jett', won: true),
        summary(agent: 'Jett', won: false),
        summary(agent: 'Jett', won: true),
        summary(agent: 'Sage', won: true),
        summary(agent: 'Sage', won: true),
        summary(agent: 'Reyna', won: null),
      ];
      final rates = agentWinRates(list);
      expect(rates.length, 3);
      expect(rates[0].agent, 'Jett');
      expect(rates[0].matches, 3);
      expect(rates[0].wins, 2);
      expect(rates[0].winRate, closeTo(2 / 3, 0.001));
      expect(rates[1].agent, 'Sage');
      expect(rates[1].winRate, 1.0);
      // won == null 的场次计场次, 不计胜场.
      expect(rates[2].agent, 'Reyna');
      expect(rates[2].matches, 1);
      expect(rates[2].wins, 0);
    });

    test('empty list gives empty result', () {
      expect(agentWinRates([]), isEmpty);
    });
  });

  group('first blood derivation', () {
    test('earliest time_in_round per round wins', () {
      final kills = [
        kill(round: 1, killer: 'A', victim: 'B', timeMs: 12000),
        kill(round: 1, killer: 'C', victim: 'D', timeMs: 4500),
        kill(round: 1, killer: 'E', victim: 'F', timeMs: 30000),
        kill(round: 2, killer: 'B', victim: 'A', timeMs: 8000),
      ];
      final fb1 = firstBloodOfRound(1, kills);
      expect(fb1, isNotNull);
      expect(fb1!.killerName, 'C');
      expect(fb1.victimName, 'D');
      expect(fb1.timeInRoundMs, 4500);
      final all = firstBloodsOfMatch(kills);
      expect(all.length, 2);
      expect(all[1].roundNumber, 2);
      expect(all[1].killerName, 'B');
    });

    test('kills without time are ignored; empty round gives null', () {
      final kills = [
        kill(round: 3, killer: 'A', victim: 'B', timeMs: null),
      ];
      expect(firstBloodOfRound(3, kills), isNull);
      expect(firstBloodsOfMatch(kills), isEmpty);
      expect(firstBloodOfRound(9, kills), isNull);
    });

    test('first death of a player is their earliest death in the round',
        () {
      final kills = [
        kill(round: 1, killer: 'A', victim: 'Me', timeMs: 20000),
        kill(round: 1, killer: 'B', victim: 'Me', timeMs: 9000),
        kill(round: 1, killer: 'C', victim: 'D', timeMs: 1000),
      ];
      final fd = firstDeathOfPlayerInRound(1, kills, 'p-Me');
      expect(fd, isNotNull);
      expect(fd!.killerName, 'B');
      expect(fd.timeInRoundMs, 9000);
      expect(firstDeathOfPlayerInRound(1, kills, 'p-Nobody'), isNull);
    });
  });

  group('team grouping and totals', () {
    test('groups by real team id, no forced 5v5', () {
      final players = [
        player(name: 'A', team: 'Red', kills: 10, damage: 1500, acs: 200),
        player(name: 'B', team: 'Red', kills: 5, damage: 800, acs: 100),
        player(name: 'C', team: 'Blue', kills: 7, damage: 1100, acs: 150),
        player(name: 'D', team: 'Green', kills: 3, damage: 400, acs: 80),
      ];
      final groups = groupPlayersByTeam(players);
      expect(groups.keys.toSet(), {'Red', 'Blue', 'Green'});
      expect(groups['Red']!.length, 2);
      expect(groups['Green']!.length, 1);

      final totals = teamTotals(players);
      expect(totals['Red']!.kills, 15);
      expect(totals['Red']!.damage, 2300);
      expect(totals['Red']!.avgAcs, 150.0);
      expect(totals['Blue']!.playerCount, 1);
      expect(totals['Green']!.kills, 3);
    });

    test('missing fields give null totals, not zero', () {
      final players = [
        player(name: 'A', team: 'Red'),
        player(name: 'B', team: 'Red'),
      ];
      final totals = teamTotals(players);
      expect(totals['Red']!.kills, isNull);
      expect(totals['Red']!.damage, isNull);
      expect(totals['Red']!.avgAcs, isNull);
      expect(totals['Red']!.playerCount, 2);
    });
  });

  group('weapon kill aggregation', () {
    test('groups by weapon name, most kills first', () {
      final kills = [
        kill(round: 1, killer: 'A', victim: 'B', weapon: 'Vandal'),
        kill(round: 1, killer: 'A', victim: 'C', weapon: 'Vandal'),
        kill(round: 2, killer: 'A', victim: 'D', weapon: 'Sheriff'),
        kill(round: 2, killer: 'A', victim: 'E'),
      ];
      final stats = aggregateWeaponKills(kills);
      expect(stats.length, 2);
      expect(stats[0].weaponName, 'Vandal');
      expect(stats[0].kills, 2);
      expect(stats[1].weaponName, 'Sheriff');
      expect(stats[1].kills, 1);
    });
  });

  group('attack/defense split', () {
    MatchRound round(int n, String winner) =>
        MatchRound(roundNumber: n, winningTeam: winner);

    test('red attacks rounds 1-12, defends 13-24', () {
      final rounds = [
        ...List.generate(12, (i) => round(i + 1, i < 7 ? 'Red' : 'Blue')),
        ...List.generate(12, (i) => round(i + 13, i < 5 ? 'Red' : 'Blue')),
      ];
      final split = attackDefenseSplit(rounds, 'Red');
      expect(split.attackRounds, 12);
      expect(split.attackWon, 7);
      expect(split.defenseRounds, 12);
      expect(split.defenseWon, 5);
      final blue = attackDefenseSplit(rounds, 'Blue');
      expect(blue.attackRounds, 12);
      expect(blue.attackWon, 7); // 下半场 Blue 进攻, 赢了 7 回合
      expect(blue.defenseWon, 5); // 上半场 Blue 防守, 赢了 5 回合
    });

    test('overtime rounds are not guessed', () {
      final rounds = [
        ...List.generate(24, (i) => round(i + 1, 'Red')),
        round(25, 'Red'),
        round(26, 'Blue'),
      ];
      final split = attackDefenseSplit(rounds, 'Red');
      expect(split.attackRounds, 12);
      expect(split.defenseRounds, 12);
    });
  });

  group('sumDamageEvents', () {
    test('excludes spike self-damage 999', () {
      final events = [
        const DamageEvent(receiverPuuid: 'enemy-1', damage: 120),
        const DamageEvent(receiverPuuid: 'enemy-2', damage: 80),
        const DamageEvent(receiverPuuid: 'self', damage: 999),
        const DamageEvent(receiverPuuid: 'self', damage: 40),
      ];
      expect(sumDamageEvents(events, 'self'), 240);
    });
  });

  group('parseMatches ACS', () {
    test('ACS is score/rounds, not raw score', () {
      // 最小真实结构的 Henrik v3 matches 样例.
      final parsed = HenrikApi.parseMatches({
        'data': [
          {
            'metadata': {
              'matchid': 'abc-123',
              'map': 'Ascent',
              'mode': 'Competitive',
              'game_start': 1764800000,
              'game_length': 2400000,
            },
            'teams': {
              'red': {'rounds_won': 13},
              'blue': {'rounds_won': 11},
            },
            'players': {
              'all_players': [
                {
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'team': 'Red',
                  'character': 'Jett',
                  'assets': {
                    'agent': {
                      'small': 'https://example.com/agent-small.png',
                    },
                  },
                  'stats': {
                    'kills': 25,
                    'deaths': 18,
                    'assists': 5,
                    'score': 5000,
                    'damage_made': 3200,
                    'shots': {'head': 10, 'body': 30, 'leg': 5},
                  },
                },
              ],
            },
          },
        ],
      }, 'KiasaaToT', 'impig');
      expect(parsed.length, 1);
      // score 5000 / (13+11) 回合 = 208.33 -> 208.
      expect(parsed.first.acs, 208);
      expect(parsed.first.combatScore, 5000);
      expect(parsed.first.roundsPlayed, 24);
      expect(parsed.first.agentImage,
          'https://example.com/agent-small.png');
      expect(parsed.first.damageMade, 3200);
      expect(parsed.first.won, true);
    });
  });
}
