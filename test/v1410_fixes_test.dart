// v1.4.10 回归测试 (2026-12-04 真机问题):
//  (1) 武器击杀数翻倍 — rounds kill_events 与顶层 kills[] 描述同一击杀,
//      时间/回合号不一致时被记两次 (24 回合出现 62 杀, 死亡 32 超过
//      回合上限); 顶层只能补缺失字段, 绝不新增.
//  (9) 击杀距离 — kills[] 的 player_locations_on_kill[] +
//      victim death_location 算欧氏距离 /100 (米), 应在 1-30m 内.
//  (8) 「资料更新于」UTC -> 北京时间.
// 不发真实网络请求 (解析层用纯函数).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/services/time_format.dart';

Map<String, dynamic> _player(String puuid, String name, String tag,
    String agent, String team, int kills, int deaths) {
  return {
    'puuid': puuid,
    'name': name,
    'tag': tag,
    'character': agent,
    'team': team,
    'stats': {
      'kills': kills,
      'deaths': deaths,
      'assists': 0,
      'score': 1000,
      'damage_made': 500,
    },
    'assets': {
      'agent': {'small': 'https://x/agent.png'},
      'card': {'small': 'https://x/card.png'},
    },
    'economy': {},
  };
}

/// 两回合对局: 第 1 回合 Alice 杀 Bob (Vandal), 第 2 回合 Alice 杀
/// Carol (Phantom, rounds 里无时间) + 顶层独有的 Dave 杀 Eve (Sheriff).
/// 同一击杀在三处出现, 时间/回合号各不相同:
/// - rounds 击杀者侧: A->B 3000ms; 受害者侧: A->B 5000ms (两侧重复)
/// - 顶层: A->B round 0 (0 起编号) 3500ms; A->C round 2 8500ms;
///   D->E round 2 12000ms.
Map<String, dynamic> _doubledKillsDetail() {
  return {
    'data': {
      'metadata': {
        'matchid': 'match-dedup',
        'map': 'Bind',
        'mode': 'Unrated',
        'game_length': 1500,
      },
      'players': {
        'all_players': [
          _player('p-a', 'Alice', '1111', 'Jett', 'Red', 2, 0),
          _player('p-b', 'Bob', '2222', 'Sova', 'Blue', 0, 1),
          _player('p-c', 'Carol', '3333', 'Reyna', 'Blue', 0, 1),
          _player('p-d', 'Dave', '4444', 'Killjoy', 'Red', 1, 0),
          _player('p-e', 'Eve', '5555', 'Sage', 'Blue', 0, 1),
        ],
      },
      'teams': {
        'red': {'rounds_won': 13},
        'blue': {'rounds_won': 11},
      },
      'rounds': [
        {
          'winning_team': 'Red',
          'end_type': 'Eliminated',
          'bomb_planted': false,
          'bomb_defused': false,
          'player_stats': [
            {
              'player_puuid': 'p-a',
              'damage': 300,
              'damage_events': [],
              'kills': 1,
              'score': 500,
              'economy': {'loadout_value': 4000},
              'kill_events': [
                {
                  'killer_puuid': 'p-a',
                  'victim_puuid': 'p-b',
                  'damage_weapon_id': 'w-vandal',
                  'damage_weapon_name': 'Vandal',
                  'kill_time_in_round': 3000,
                  'assistants': [],
                },
              ],
            },
            {
              // 受害者侧同一击杀, 时间不同 (5000ms) — 必须去重.
              'player_puuid': 'p-b',
              'damage': 0,
              'damage_events': [],
              'kills': 0,
              'score': 0,
              'economy': {'loadout_value': 4000},
              'kill_events': [
                {
                  'killer_puuid': 'p-a',
                  'victim_puuid': 'p-b',
                  'damage_weapon_id': 'w-vandal',
                  'damage_weapon_name': 'Vandal',
                  'kill_time_in_round': 5000,
                  'assistants': [],
                },
              ],
            },
          ],
          'plant_events': [],
          'defuse_events': [],
        },
        {
          'winning_team': 'Blue',
          'end_type': 'Eliminated',
          'bomb_planted': false,
          'bomb_defused': false,
          'player_stats': [
            {
              'player_puuid': 'p-a',
              'damage': 200,
              'damage_events': [],
              'kills': 1,
              'score': 400,
              'economy': {'loadout_value': 4000},
              // rounds 里无时间 — 由顶层 8500ms 补.
              'kill_events': [
                {
                  'killer_puuid': 'p-a',
                  'victim_puuid': 'p-c',
                  'damage_weapon_id': 'w-phantom',
                  'damage_weapon_name': 'Phantom',
                  'assistants': [],
                },
              ],
            },
            {
              'player_puuid': 'p-d',
              'damage': 0,
              'damage_events': [],
              'kills': 0,
              'score': 0,
              'economy': {'loadout_value': 4000},
              'kill_events': [],
            },
          ],
          'plant_events': [],
          'defuse_events': [],
        },
      ],
      'kills': [
        {
          'killer_puuid': 'p-a',
          'victim_puuid': 'p-b',
          'damage_weapon_id': 'w-vandal',
          'damage_weapon_name': 'Vandal',
          'round': 0,
          'kill_time_in_round': 3500,
          'assistants': [],
          'player_locations_on_kill': [
            {
              'player_puuid': 'p-a',
              'location': {'x': 1000, 'y': 2000},
            },
            {
              'player_puuid': 'p-b',
              'location': {'x': 1300, 'y': 2400},
            },
          ],
          'victim_death_location': {'x': 1300, 'y': 2400},
        },
        {
          'killer_puuid': 'p-a',
          'victim_puuid': 'p-c',
          'damage_weapon_id': 'w-phantom',
          'damage_weapon_name': 'Phantom',
          'round': 2,
          'kill_time_in_round': 8500,
          'assistants': [],
          'player_locations_on_kill': [
            {
              'player_puuid': 'p-a',
              'location': {'x': 0, 'y': 0},
            },
            {
              'player_puuid': 'p-c',
              'location': {'x': 1200, 'y': 900},
            },
          ],
          'victim_death_location': {'x': 1200, 'y': 900},
        },
        {
          // 顶层独有: rounds 里没有, 必须新增 (不是重复).
          'killer_puuid': 'p-d',
          'victim_puuid': 'p-e',
          'damage_weapon_id': 'w-sheriff',
          'damage_weapon_name': 'Sheriff',
          'round': 2,
          'kill_time_in_round': 12000,
          'assistants': [],
          'player_locations_on_kill': [
            {
              'player_puuid': 'p-d',
              'location': {'x': 0, 'y': 0},
            },
            {
              'player_puuid': 'p-e',
              'location': {'x': 2300, 'y': 0},
            },
          ],
          'victim_death_location': {'x': 2300, 'y': 0},
        },
      ],
    },
  };
}

void main() {
  group('v1.4.10 击杀去重 (武器击杀数翻倍)', () {
    test('同一击杀在 rounds 两侧 + 顶层各出现一次, 只记一次', () {
      final d =
          HenrikApi.parseMatchDetail(_doubledKillsDetail(), 'match-dedup');
      // 3 次真实击杀, 不是 3 (rounds) + 3 (顶层) = 6.
      expect(d.kills.length, 3);
      final baseKeys = d.kills
          .map((k) =>
              '${k.roundNumber}|${k.killerPuuid}|${k.victimPuuid}|${k.weaponId}')
          .toSet();
      expect(baseKeys.length, 3);
    });

    test('武器表总数 == 该玩家回合击杀数, 每人死亡数 <= 回合数', () {
      final d =
          HenrikApi.parseMatchDetail(_doubledKillsDetail(), 'match-dedup');
      final alice = d.allPlayers.firstWhere((p) => p.puuid == 'p-a');
      final weaponKills = playerWeaponKills(d.kills, alice);
      final weaponTotal = weaponKills.fold<int>(0, (sum, w) => sum + w.kills);
      // Alice 回合击杀: 第 1 回合 1 + 第 2 回合 1 = 2 (rounds player_stats).
      final roundsKills = d.rounds
          .expand((r) => r.playerStats)
          .where((s) => s.puuid == 'p-a')
          .fold<int>(0, (sum, s) => sum + (s.kills ?? 0));
      expect(weaponTotal, 2);
      expect(weaponTotal, roundsKills);
      expect(
          weaponKills.map((w) => w.weaponName).toSet(), {'Vandal', 'Phantom'});
      // 死亡数: 每人最多死 1 次, 不超过 2 回合.
      for (final victim in ['p-b', 'p-c', 'p-e']) {
        final deaths = d.kills.where((k) => k.victimPuuid == victim).length;
        expect(deaths, 1);
        expect(deaths, lessThanOrEqualTo(d.rounds.length));
      }
    });

    test('顶层只补缺失的时间, 不覆盖已有时间', () {
      final d =
          HenrikApi.parseMatchDetail(_doubledKillsDetail(), 'match-dedup');
      final ab = d.kills
          .firstWhere((k) => k.killerPuuid == 'p-a' && k.victimPuuid == 'p-b');
      // rounds 击杀者侧已有 3000ms, 顶层 3500ms 不得覆盖.
      expect(ab.timeInRoundMs, 3000);
      final ac = d.kills
          .firstWhere((k) => k.killerPuuid == 'p-a' && k.victimPuuid == 'p-c');
      // rounds 里无时间, 由顶层 8500ms 补.
      expect(ac.timeInRoundMs, 8500);
    });
  });

  group('v1.4.10 击杀距离 (回合事件行)', () {
    test('坐标距离 /100 为米, 均在 1-30m 合理区间', () {
      final d =
          HenrikApi.parseMatchDetail(_doubledKillsDetail(), 'match-dedup');
      final byVictim = {
        for (final k in d.kills) k.victimPuuid: k.killDistanceM,
      };
      // (300,400) -> 5m; (1200,900) -> 15m; (2300,0) -> 23m.
      expect(byVictim['p-b'], closeTo(5.0, 0.01));
      expect(byVictim['p-c'], closeTo(15.0, 0.01));
      expect(byVictim['p-e'], closeTo(23.0, 0.01));
      for (final dist in byVictim.values) {
        expect(dist, isNotNull);
        expect(dist!, greaterThan(0));
        expect(dist, lessThanOrEqualTo(30));
      }
    });

    test('缺坐标时距离为 null, 不编造', () {
      const k = KillEvent(
        roundNumber: 1,
        killerPuuid: 'p-a',
        victimPuuid: 'p-b',
      );
      expect(k.killDistanceM, isNull);
    });

    test('回合内时间短格式 0m3s', () {
      expect(formatTimeInRoundShort(3000), '0m3s');
      expect(formatTimeInRoundShort(8500), '0m8s');
      expect(formatTimeInRoundShort(65000), '1m5s');
      expect(formatTimeInRoundShort(0), '0m0s');
      expect(formatTimeInRoundShort(null), isNull);
      expect(formatTimeInRoundShort(-1), isNull);
    });
  });

  group('v1.4.10 资料更新于时区', () {
    test('UTC 时间 +8 转北京时间, 本地时间不动', () {
      final utc = DateTime.utc(2026, 12, 4, 2, 2);
      final shanghai = toShanghai(utc);
      expect(shanghai.hour, 10);
      expect(shanghai.minute, 2);
      expect(shanghai.day, 4);
      final local = DateTime(2026, 12, 4, 10, 2);
      expect(toShanghai(local), local);
    });
  });
}
