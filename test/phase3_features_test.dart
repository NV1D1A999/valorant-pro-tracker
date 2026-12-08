// V2.0 Phase 3 测试 (by_season 全表 / 赛季胜率 / 筛选 / 分页去重 /
// 每场 ADR / RR 历史累积 / 安包拆包事件解析 / 回合事件流 /
// 无共享档案时对战详情不抛错).
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/history_filters.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';
const _updatedAt = '2026-12-04T01:00:00.000Z';

Future<(AppState, SharedPreferences)> _backendState(
    Future<http.Response> Function(http.Request) handler) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.backendLoggedIn, true);
  state.testHttpClient = MockClient(handler);
  return (state, prefs);
}

Map<String, dynamic> _matchJson({
  required String matchId,
  required int redWon,
  required int blueWon,
  required String team,
  int damageMade = 1500,
  int startEpochSec = 1700000000,
}) {
  return {
    'metadata': {
      'matchid': matchId,
      'map': 'Ascent',
      'mode': 'Competitive',
      'game_start': startEpochSec,
      'game_length': 1800000,
    },
    'players': {
      'all_players': [
        {
          'name': 'Alice',
          'tag': '1111',
          'puuid': 'puuid-alice',
          'team': team,
          'character': 'Jett',
          'stats': {
            'kills': 10,
            'deaths': 5,
            'assists': 2,
            'score': 2000,
            'damage_made': damageMade,
            'shots': {'head': 5, 'body': 5, 'leg': 0},
          },
        },
      ],
    },
    'teams': {
      'red': {'rounds_won': redWon},
      'blue': {'rounds_won': blueWon},
    },
  };
}

/// 完整查询 Mock: 两赛季 by_season + 两场对局 (伤害/回合数已知).
String _completeBody() => jsonEncode({
      'data': {
        'account': {
          'data': {
            'name': 'Alice',
            'tag': '1111',
            'puuid': 'puuid-alice',
            'account_level': 100,
          },
        },
        'mmr': {
          'data': {
            'current_data': {
              'season_id': 's1',
              'currenttier': 24,
              'ranking_in_tier': 50,
              'mmr_change_to_last_game': 12,
              'elo': 1000,
            },
            'highest_rank': {'tier': 24, 'season': 's0'},
            'by_season': {
              // 当前赛季: 10 场 6 胜; 上赛季: 40 场 22 胜 (场次更多,
              // 排在前面 — 按场次降序, 不是按赛季新旧).
              's1': {
                'wins': 6,
                'number_of_games': 10,
                'final_rank': 24,
              },
              's0': {
                'wins': 22,
                'number_of_games': 40,
                'final_rank': 21,
              },
            },
          },
        },
        'matches': {
          'data': [
            _matchJson(
                matchId: 'm1', redWon: 13, blueWon: 11, team: 'Red',
                damageMade: 1500),
            _matchJson(
                matchId: 'm2', redWon: 13, blueWon: 7, team: 'Blue',
                damageMade: 2400, startEpochSec: 1700100000),
          ],
        },
        'mmrUnavailable': false,
      },
      'cached': false,
      'updatedAt': _updatedAt,
      'membership': {
        'plan': 'free',
        'queriesUsedToday': 1,
        'queriesRemainingToday': 4,
        'dailyLimit': 5,
      },
    });

/// 对战详情 Mock (v2): 两名玩家 + 一回合 (2 击杀 + 1 安包事件).
Map<String, dynamic> _matchDetailJson() => {
      'data': {
        'metadata': {
          'matchid': 'md1',
          'map': 'Ascent',
          'mode': 'Competitive',
          'game_start': 1700000000,
          'game_length': 1800000,
        },
        'players': {
          'all_players': [
            {
              'name': 'Alice',
              'tag': '1111',
              'puuid': 'puuid-alice',
              'team': 'Red',
              'character': 'Jett',
              'stats': {'kills': 10, 'deaths': 5, 'assists': 2, 'score': 2000},
            },
            {
              'name': 'Bob',
              'tag': '2222',
              'puuid': 'puuid-bob',
              'team': 'Blue',
              'character': 'Sova',
              'stats': {'kills': 8, 'deaths': 10, 'assists': 1, 'score': 1500},
            },
          ],
        },
        'teams': {
          'red': {'rounds_won': 13},
          'blue': {'rounds_won': 7},
        },
        'rounds': [
          {
            'winning_team': 'Red',
            'end_type': 'Bomb detonated',
            'bomb_planted': true,
            // 击杀事件在 rounds[].player_stats[].kill_events 里
            // (Henrik v2 结构), 不在 rounds[].kills 下.
            'player_stats': [
              {
                'player_puuid': 'puuid-alice',
                'damage': 100,
                'kills': 1,
                'score': 200,
                'kill_events': [
                  {
                    'killer_puuid': 'puuid-alice',
                    'victim_puuid': 'puuid-bob',
                    'time_in_round': 5000,
                    'damage_weapon_name': 'Vandal',
                    'damage_weapon_id': 'w1',
                    'damage_weapon_assets': {
                      'display_icon':
                          'https://example.com/vandal.png',
                    },
                    'assistants': [],
                  },
                ],
              },
              {
                'player_puuid': 'puuid-bob',
                'damage': 80,
                'kills': 1,
                'score': 150,
                'kill_events': [
                  {
                    'killer_puuid': 'puuid-bob',
                    'victim_puuid': 'puuid-alice',
                    'time_in_round': 45000,
                    'damage_weapon_name': 'Operator',
                    'damage_weapon_id': 'w2',
                    'damage_weapon_assets': {},
                    'assistants': [],
                  },
                ],
              },
            ],
            'plant_events': [
              {
                'bomb_planter': 'puuid-alice',
                'plant_round_time': 32000,
                'plant_site': 'A',
              },
            ],
          },
        ],
      },
    };

void main() {
  group('Phase 3: by_season 全表 + 赛季胜率', () {
    test('withMmr: 保留全部赛季, 按场次降序, 当前赛季正确', () {
      const base = PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice');
      final withMmr = base.withMmr({
        'data': {
          'current_data': {
            'season_id': 's1',
            'currenttier': 24,
            'ranking_in_tier': 50,
            'mmr_change_to_last_game': 12,
          },
          'highest_rank': {'tier': 24, 'season': 's0'},
          'by_season': {
            's1': {'wins': 6, 'number_of_games': 10, 'final_rank': 26},
            's0': {'wins': 22, 'number_of_games': 40, 'final_rank': 21},
          },
        },
      });
      expect(withMmr.seasons.length, 2);
      // 按场次降序: s0 (40 场) 在前, s1 (10 场) 在后.
      expect(withMmr.seasons.first.seasonId, 's0');
      expect(withMmr.seasons.first.winRate, closeTo(22 / 40, 0.001));
      expect(withMmr.currentSeasonId, 's1');
      expect(withMmr.currentSeason?.seasonId, 's1');
      expect(withMmr.currentSeason?.winRate, closeTo(0.6, 0.001));
      expect(withMmr.currentSeason?.finalRankName, 'Immortal 3');
    });

    test('withMmr: 无 by_season 时 seasons 为空 (不编造)', () {
      const base = PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice');
      final withMmr = base.withMmr({
        'data': {
          'current_data': {'currenttier': 24, 'ranking_in_tier': 50},
          'highest_rank': {'tier': 24, 'season': 's0'},
        },
      });
      expect(withMmr.seasons, isEmpty);
      expect(withMmr.currentSeason, isNull);
    });

    test('searchPlayer: 完整查询后 profile.seasons 与均 ADR 正确', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path.contains('/query/complete')) {
          return http.Response(_completeBody(), 200);
        }
        return http.Response('not found', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.profile?.seasons.length, 2);
      expect(state.profile?.currentSeason?.winRate, closeTo(0.6, 0.001));
      // 均 ADR = (1500+2400)/(24+20) = 3900/44.
      expect(state.stats.avgAdr, closeTo(3900 / 44, 0.01));
      // 均死亡/均助攻同样来自真实对局.
      expect(state.stats.avgDeaths, closeTo(5.0, 0.001));
      expect(state.stats.avgAssists, closeTo(2.0, 0.001));
    });
  });
  group('2.1.7 历史最高按段位不按 RR', () {
    test('(a) 当前 Radiant + Henrik 最高 Immortal 1 → 最高 Radiant', () {
      // 用户上报 (2026-12-09, 抖音Ruthlessness#1012): 当前 Radiant
      // 1243 RR, Henrik 最高却给 Immortal 1 (EPISODE 1 ACT II 也有
      // 1243 RR). 按段位排, Radiant 就是最高, 赛季取当前赛季.
      const base = PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice');
      final withMmr = base.withMmr({
        'data': {
          'current_data': {
            'season_id': 's-current',
            'currenttier': 27,
            'ranking_in_tier': 1243,
          },
          'highest_rank': {'tier': 24, 'season': 'ep1-act2'},
          'by_season': {
            's-current': {
              'wins': 10,
              'number_of_games': 50,
              'final_rank': 27,
            },
            'ep1-act2': {
              'wins': 5,
              'number_of_games': 30,
              'final_rank': 24,
            },
          },
        },
      });
      expect(withMmr.currentTier, 27);
      expect(withMmr.peakTier, 27);
      expect(withMmr.peakTierName, 'Radiant');
      expect(withMmr.peakSeasonId, 's-current');
      // 最高就是当前段位时, 当前 RR 就是最高的 RR.
      expect(withMmr.peakRankingInTier, 1243);
    });

    test('(b) Henrik 最高高于当前 → 最高保持 Henrik 的', () {
      const base = PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice');
      final withMmr = base.withMmr({
        'data': {
          'current_data': {
            'season_id': 's1',
            'currenttier': 21,
            'ranking_in_tier': 20,
          },
          'highest_rank': {'tier': 24, 'season': 's0'},
          'by_season': {
            's1': {'wins': 6, 'number_of_games': 10, 'final_rank': 21},
            's0': {'wins': 22, 'number_of_games': 40, 'final_rank': 24},
          },
        },
      });
      expect(withMmr.currentTier, 21);
      expect(withMmr.peakTier, 24);
      expect(withMmr.peakTierName, 'Immortal 1');
      expect(withMmr.peakSeasonId, 's0');
      // 历史最高没有 RR 数据, 不拿当前 RR 充数.
      expect(withMmr.peakRankingInTier, isNull);
    });

    test('(c) 某赛季终段位高于当前与 Henrik 最高 → 取该赛季', () {
      const base = PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice');
      final withMmr = base.withMmr({
        'data': {
          'current_data': {
            'season_id': 's1',
            'currenttier': 21,
            'ranking_in_tier': 20,
          },
          'highest_rank': {'tier': 24, 'season': 's0'},
          'by_season': {
            's1': {'wins': 6, 'number_of_games': 10, 'final_rank': 21},
            's0': {'wins': 22, 'number_of_games': 40, 'final_rank': 24},
            's-old': {'wins': 8, 'number_of_games': 25, 'final_rank': 27},
          },
        },
      });
      expect(withMmr.peakTier, 27);
      expect(withMmr.peakTierName, 'Radiant');
      expect(withMmr.peakSeasonId, 's-old');
      expect(withMmr.peakRankingInTier, isNull);
    });

    test('(d) 无段位数据 → 最高全空 (不编造)', () {
      const base = PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice');
      final withMmr = base.withMmr({
        'data': {
          'current_data': {'currenttier': 0},
        },
      });
      expect(withMmr.peakTier, isNull);
      expect(withMmr.peakTierName, isNull);
      expect(withMmr.peakSeasonId, isNull);
      expect(withMmr.peakRankingInTier, isNull);
    });
  });

  group('Phase 3: 每场 ADR', () {
    test('MatchSummary.adr: 伤害/回合数; 缺失为 null', () {
      expect(
          const MatchSummary(
                  matchId: 'm', damageMade: 1500, roundsPlayed: 24)
              .adr,
          closeTo(62.5, 0.001));
      expect(
          const MatchSummary(matchId: 'm', damageMade: 1500).adr, isNull);
      expect(
          const MatchSummary(
                  matchId: 'm', damageMade: 1500, roundsPlayed: 0)
              .adr,
          isNull);
      expect(
          const MatchSummary(matchId: 'm', roundsPlayed: 24).adr, isNull);
    });
  });

  group('Phase 3: 胜负/日期筛选 + 分页去重', () {
    final now = DateTime(2026, 12, 4, 12);
    MatchSummary m(String id, bool? won, DateTime? startedAt,
            {bool isDraw = false}) =>
        MatchSummary(
            matchId: id, won: won, startedAt: startedAt, isDraw: isDraw);
    final list = [
      m('win-recent', true, DateTime(2026, 12, 3)),
      m('loss-recent', false, DateTime(2026, 12, 1)),
      // v2.0.1: 真平局必须 isDraw=true; won 为 null 但 isDraw 为 false
      // 的是未知结果, 不进平局筛选.
      m('draw-old', null, DateTime(2026, 10, 1), isDraw: true),
      m('win-nodate', true, null),
    ];

    test('胜负筛选: 胜/负/平局各只取对应场', () {
      expect(
          HistoryFilters.apply(list, winLoss: WinLossFilter.win)
              .map((e) => e.matchId),
          ['win-recent', 'win-nodate']);
      expect(
          HistoryFilters.apply(list, winLoss: WinLossFilter.loss)
              .map((e) => e.matchId),
          ['loss-recent']);
      expect(
          HistoryFilters.apply(list, winLoss: WinLossFilter.draw)
              .map((e) => e.matchId),
          ['draw-old']);
    });

    test('日期筛选: 7 天内只取近场; 无 startedAt 的场次被排除', () {
      final got = HistoryFilters.apply(list,
          dateRange: DateRangeFilter.days7, now: now);
      expect(got.map((e) => e.matchId), ['win-recent', 'loss-recent']);
      final got90 = HistoryFilters.apply(list,
          dateRange: DateRangeFilter.days90, now: now);
      expect(got90.map((e) => e.matchId),
          ['win-recent', 'loss-recent', 'draw-old']);
    });

    test('mergeDeduped: 按 matchId 去重, 保持原顺序, 新场追加', () {
      final merged = HistoryFilters.mergeDeduped(
          [list[0], list[1]], [list[1], list[2]]);
      expect(merged.map((e) => e.matchId),
          ['win-recent', 'loss-recent', 'draw-old']);
    });
  });

  group('Phase 3: 安包/拆包事件解析 (plant_events / defuse_events)', () {
    const names = {
      'puuid-alice': {'name': 'Alice', 'tag': '1111'},
      'puuid-bob': {'name': 'Bob', 'tag': '2222'},
    };

    test('Riot 键名: bomb_planter + plant_round_time + plant_site', () {
      final events = HenrikApi.parseSpikeEvents([
        {
          'bomb_planter': 'puuid-alice',
          'plant_round_time': 32000,
          'plant_site': 'A',
        },
      ], true, names);
      expect(events.length, 1);
      expect(events.first.isPlant, true);
      expect(events.first.playerLabel, 'Alice#1111');
      expect(events.first.timeInRoundMs, 32000);
      expect(events.first.site, 'A');
    });

    test('Henrik v4 键名: player 对象 + round_time_in_ms + site', () {
      final events = HenrikApi.parseSpikeEvents([
        {
          'player': {'puuid': 'puuid-bob', 'display_name': 'Bob#2222'},
          'round_time_in_ms': 45000,
          'site': 'B',
        },
      ], false, names);
      expect(events.length, 1);
      expect(events.first.isPlant, false);
      expect(events.first.playerLabel, 'Bob#2222');
      expect(events.first.timeInRoundMs, 45000);
      expect(events.first.site, 'B');
    });

    test('字段缺失优雅降级: 空事件不抛错, 各字段为 null; 非 Map 跳过', () {
      final events = HenrikApi.parseSpikeEvents(
          ['garbage', {}, {'bomb_defuser': 'puuid-bob'}], false, names);
      expect(events.length, 2);
      expect(events.first.playerLabel, '');
      expect(events.first.timeInRoundMs, isNull);
      expect(events.first.site, isNull);
      expect(events.last.playerLabel, 'Bob#2222');
    });
  });

  group('Phase 3: 回合事件流', () {
    test('groupKillsByRound: 按回合分组, 回合内按时间升序', () {
      const k1 = KillEvent(
          roundNumber: 2,
          killerName: 'A',
          victimName: 'B',
          timeInRoundMs: 9000);
      const k2 = KillEvent(
          roundNumber: 1,
          killerName: 'C',
          victimName: 'D',
          timeInRoundMs: 3000);
      const k3 = KillEvent(
          roundNumber: 1,
          killerName: 'E',
          victimName: 'F',
          timeInRoundMs: 1000);
      final grouped = groupKillsByRound([k1, k2, k3]);
      expect(grouped.keys.toSet(), {1, 2});
      expect(grouped[1]!.map((k) => k.killerName), ['E', 'C']);
      expect(grouped[2]!.length, 1);
    });

    test('buildRoundEvents: 击杀+安包按回合内时间排成一条, 无时间的排最后, 不串回合',
        () {
      const round = MatchRound(
        roundNumber: 1,
        bombPlanted: true,
        plantEvents: [
          SpikeEvent(
              isPlant: true,
              playerName: 'Alice',
              playerTag: '1111',
              site: 'A',
              timeInRoundMs: 32000),
        ],
      );
      const kills = [
        KillEvent(
            roundNumber: 1,
            killerName: 'Alice',
            victimName: 'Bob',
            weaponName: 'Vandal',
            timeInRoundMs: 5000),
        KillEvent(
            roundNumber: 1,
            killerName: 'Bob',
            victimName: 'Alice',
            weaponName: 'Operator',
            timeInRoundMs: 45000),
        // 第 2 回合的击杀不属于本回合, 不计入.
        KillEvent(
            roundNumber: 2,
            killerName: 'Alice',
            victimName: 'Bob',
            timeInRoundMs: 1000),
        // 无时间的击杀排在最后.
        KillEvent(
            roundNumber: 1, killerName: 'Alice', victimName: 'Bob'),
      ];
      final items = buildRoundEvents(round, kills);
      expect(items.length, 4);
      expect(items[0].kill?.timeInRoundMs, 5000);
      expect(items[1].spike?.isPlant, true);
      expect(items[1].timeInRoundMs, 32000);
      expect(items[2].kill?.timeInRoundMs, 45000);
      expect(items[3].kill?.timeInRoundMs, isNull);
    });
  });

  group('Phase 3: 跳转链路 — 无共享档案时对战详情不抛错', () {
    test('fetchMatchDetail: 未搜过任何人 (profile 为空) 时照常返回详情', () async {
      final (state, prefs) = await _backendState((req) async {
        // 后端 /api/v1/query 信封: {data: <Henrik 响应体>},
        // Henrik 响应体本身又是 {status, data: {...}} — 双层包.
        return http.Response(
            jsonEncode({'data': _matchDetailJson()}), 200);
      });
      expect(state.profile, isNull);
      final detail = await state.fetchMatchDetail('md1');
      expect(detail.matchId, 'md1');
      expect(detail.rounds.length, 1);
      // 安包事件已解析进回合.
      expect(detail.rounds.first.plantEvents.length, 1);
      expect(detail.rounds.first.plantEvents.first.playerLabel,
          'Alice#1111');
      expect(detail.rounds.first.plantEvents.first.timeInRoundMs, 32000);
      // 两队玩家都有名字#标签 (跳转链路的另一端).
      expect(detail.attackers.length + detail.defenders.length, 2);
      final all = [...detail.attackers, ...detail.defenders];
      expect(all.map((p) => p.name).toSet(), {'Alice', 'Bob'});
      expect(all.every((p) => p.puuid.isNotEmpty), true);
      // 击杀事件已按回合内时间解析.
      expect(detail.kills.length, 2);
      expect(detail.kills.first.weaponName, 'Vandal');
    });

    test('fetchMatchDetail: 传入 currentName/currentTag 时用传入的 (不串人)',
        () async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response(
            jsonEncode({'data': _matchDetailJson()}), 200);
      });
      final detail = await state.fetchMatchDetail('md1',
          currentName: 'Bob', currentTag: '2222');
      expect(detail.matchId, 'md1');
      // 本人高亮以传入的 Bob 为准: 详情里 Bob 的击杀在 kills 中.
      expect(detail.kills.any((k) => k.killerName == 'Bob'), true);
    });
  });
}
