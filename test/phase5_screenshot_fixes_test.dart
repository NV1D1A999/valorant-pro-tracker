// Phase 5 + 截图问题 (2026-12-04, 1.4.7 真机验证):
//  (1) 击杀时间线时间全是「尚无资料」
//  (2) 命中分布「尚无资料」
//  (3) 爆头率个人页/对局详情都看不到
//  (4) 个人页「资料更新于」尚无资料 (搜索页漏传 dataUpdatedAt)
//  (5) 对局时长 0:01/0:02 (game_length 秒被当毫秒)
//  (6) 场次只能看到 10 场 (他人玩家页没有加载更多)
//  (7) 击杀时间线名字截断 (布局, 见 widget 测试, 此处只测解析层)
//  (8) 点开其他玩家几乎全空 (v4 形状 + puuid 认人 + 非队伍模式算平局
//      + 未定级 + 最近活跃自相矛盾)
//  (A) 阶段 5: searchPlayer 重入守卫 + 幂等键.
// 不发真实网络请求 (解析层用纯函数; AppState 用 MockClient).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/services/season_table.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

/// v3 对局 (matches) 的一场比赛.
Map<String, dynamic> matchV3({
  required String id,
  String name = 'Alice',
  String tag = '1111',
  String puuid = 'puuid-alice',
  String mode = 'Competitive',
  int gameLength = 2400,
  int? gameStart = 1700000000,
  int kills = 20,
  int deaths = 10,
  int? headshots = 8,
  int? bodyshots = 12,
  int? legshots = 4,
  int myRounds = 13,
  int otherRounds = 11,
}) => {
      'metadata': {
        'matchid': id,
        'map': 'Ascent',
        'mode': mode,
        'game_start': gameStart,
        'game_length': gameLength,
      },
      'players': {
        'all_players': [
          {
            'name': name,
            'tag': tag,
            'puuid': puuid,
            'character': 'Jett',
            'team': 'Red',
            'stats': {
              'kills': kills,
              'deaths': deaths,
              'assists': 5,
              'score': 5000,
              'damage_made': 3000,
              if (headshots != null) 'headshots': headshots,
              if (bodyshots != null) 'bodyshots': bodyshots,
              if (legshots != null) 'legshots': legshots,
            },
          },
          {
            'name': 'Bob',
            'tag': '2222',
            'puuid': 'puuid-bob',
            'character': 'Sova',
            'team': 'Blue',
            'stats': {
              'kills': 5,
              'deaths': 12,
              'assists': 2,
              'score': 2000,
              'damage_made': 1000,
            },
          },
        ],
      },
      'teams': {
        'red': {'rounds_won': myRounds},
        'blue': {'rounds_won': otherRounds},
      },
    };

/// v4 by-puuid 对局: players 是列表、队伍是 team_id、teams 是列表、
/// map 是对象、damage 是 {dealt} 对象、headshots 平铺、game_length 是秒.
Map<String, dynamic> matchV4({
  required String id,
  String name = 'Bob',
  String tag = '2222',
  String puuid = 'puuid-bob',
}) => {
      'metadata': {
        'matchid': id,
        'map': {'name': 'Haven'},
        'mode': 'Competitive',
        'game_start': 1700000000,
        'game_length': 1800,
      },
      'players': [
        {
          'name': name,
          'tag': tag,
          'puuid': puuid,
          'character': 'Sova',
          'team_id': 'Blue',
          'stats': {
            'kills': 5,
            'deaths': 15,
            'assists': 2,
            'score': 1000,
            'damage': {'dealt': 1200},
            'headshots': 2,
            'bodyshots': 8,
            'legshots': 0,
          },
        },
        {
          'name': 'Alice',
          'tag': '1111',
          'puuid': 'puuid-alice',
          'character': 'Jett',
          'team_id': 'Red',
          'stats': {
            'kills': 18,
            'deaths': 8,
            'assists': 4,
            'score': 4500,
            'damage': {'dealt': 2800},
            'headshots': 6,
            'bodyshots': 9,
            'legshots': 1,
          },
        },
      ],
      'teams': [
        {'team_id': 'Red', 'rounds_won': 13},
        {'team_id': 'Blue', 'rounds_won': 4},
      ],
    };

/// /v2/match 详情响应.
Map<String, dynamic> matchDetail({
  int gameLength = 2400,
  List<Map<String, dynamic>>? killEvents,
  List<Map<String, dynamic>>? topKills,
  Map<String, dynamic>? playerStats,
}) {
  final stats = playerStats ??
      {
        'kills': 10,
        'deaths': 5,
        'assists': 3,
        'score': 3000,
        'damage_made': 2000,
        'headshots': 10,
        'bodyshots': 20,
        'legshots': 5,
      };
  return {
    'data': {
      'metadata': {
        'matchid': 'match-1',
        'map': 'Ascent',
        'mode': 'Competitive',
        'game_length': gameLength,
      },
      'players': {
        'all_players': [
          {
            'puuid': 'p-a',
            'name': 'Alice',
            'tag': '1111',
            'character': 'Jett',
            'team': 'Red',
            'stats': stats,
            'assets': {
              'agent': {'small': 'https://x/agent.png'},
              'card': {'small': 'https://x/card.png'},
            },
            'economy': {},
          },
          {
            'puuid': 'p-b',
            'name': 'Bob',
            'tag': '2222',
            'character': 'Sova',
            'team': 'Blue',
            'stats': {
              'kills': 5,
              'deaths': 12,
              'assists': 2,
              'score': 2000,
              'damage_made': 1000,
            },
            'assets': {
              'agent': {'small': 'https://x/agent.png'},
              'card': {'small': 'https://x/card.png'},
            },
            'economy': {},
          },
        ],
      },
      'teams': {
        'red': {'rounds_won': 13},
        'blue': {'rounds_won': 9},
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
              'kills': 2,
              'score': 500,
              'economy': {'loadout_value': 4000},
              'kill_events': killEvents ??
                  [
                    {
                      'killer_puuid': 'p-a',
                      'victim_puuid': 'p-b',
                      'damage_weapon_id': 'w-vandal',
                      'damage_weapon_name': 'Vandal',
                      'kill_time_in_round': 45000,
                      'assistants': [],
                    },
                  ],
            },
          ],
          'plant_events': [],
          'defuse_events': [],
        },
      ],
      'kills': topKills ?? [],
    },
  };
}

/// AppState + MockClient 测试: searchPlayer 重入守卫、幂等键、
// 资料更新于、他人玩家页加载更多、配额刷新.
class _CompleteMock {
  final Duration delay;
  final List<Map<String, dynamic>> completeBodies = [];
  int completeCalls = 0;
  final List<Map<String, dynamic>> matchesBodies = [];

  _CompleteMock({this.delay = Duration.zero});

  Map<String, dynamic> _matchJson(String id, {int kills = 10}) => {
        'metadata': {
          'matchid': id,
          'map': 'Ascent',
          'mode': 'Competitive',
          'game_start': 1700000000,
          'game_length': 2400,
        },
        'players': {
          'all_players': [
            {
              'name': 'Alice',
              'tag': '1111',
              'puuid': 'puuid-alice',
              'character': 'Jett',
              'team': 'Red',
              'stats': {
                'kills': kills,
                'deaths': 10,
                'assists': 5,
                'score': 4000,
                'damage_made': 2000,
                'headshots': 5,
                'bodyshots': 10,
                'legshots': 0,
              },
            },
          ],
        },
        'teams': {
          'red': {'rounds_won': 13},
          'blue': {'rounds_won': 9},
        },
      };

  Map<String, dynamic> _completeBody({bool cached = false}) => {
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
                'currenttier': 24,
                'ranking_in_tier': 50,
                'elo': 1000,
              },
              'highest_rank': {'tier': 24, 'season': 's1'},
              'by_season': {},
            },
          },
          'matches': {
            'status': 200,
            'data': [_matchJson('m1'), _matchJson('m2')],
          },
          'mmrUnavailable': false,
          'mmrUnranked': false,
        },
        'cached': cached,
        'updatedAt': '2026-12-04T05:27:00.000Z',
        'membership': {
          'plan': 'free',
          'queriesUsedToday': 1,
          'queriesRemainingToday': 4,
          'dailyLimit': 5,
          'resetAt': '2026-12-05T16:00:00.000Z',
          'day': '2026-12-04',
          'quotaUnit': 'complete_lookup',
          'isExpired': false,
          'daysRemaining': 0,
          'suspended': false,
          'remind3Days': false,
          'remind1Day': false,
        },
      };

  Future<http.Response> handler(http.Request req) async {
    final path = req.url.path;
    if (path == '/api/v1/query/complete') {
      completeCalls++;
      if (delay > Duration.zero) await Future.delayed(delay);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      completeBodies.add(body);
      return http.Response(
          jsonEncode(_completeBody(cached: body['refresh'] == true)), 200,
          headers: {'content-type': 'application/json'});
    }
    if (path == '/api/v1/query') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      matchesBodies.add(body);
      if (body['endpoint'] == 'matches') {
        return http.Response(
            jsonEncode({
              'data': {
                'status': 200,
                'data': [
                  _matchJson('m2'), // 与已有 m2 去重
                  _matchJson('m3', kills: 15),
                  _matchJson('m4', kills: 8),
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{}', 404);
    }
    if (path == '/api/v1/users/me/membership') {
      return http.Response(
          jsonEncode({
            'plan': 'free',
            'queriesUsedToday': 2,
            'queriesRemainingToday': 3,
            'dailyLimit': 5,
            'resetAt': '2026-12-05T16:00:00.000Z',
            'day': '2026-12-04',
            'quotaUnit': 'complete_lookup',
            'isExpired': false,
            'daysRemaining': 0,
            'suspended': false,
            'remind3Days': false,
            'remind1Day': false,
          }),
          200,
          headers: {'content-type': 'application/json'});
    }
    return http.Response('{}', 404);
  }
}

Future<(AppState, SharedPreferences, _CompleteMock)> _stateWithMock({
  Duration delay = Duration.zero,
}) async {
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
  final mock = _CompleteMock(delay: delay);
  state.testHttpClient = MockClient(mock.handler);
  return (state, prefs, mock);
}

void main() {
  group('截图问题 1: 击杀时间 (kill_time_in_round)', () {
    test('rounds kill_events 的 kill_time_in_round 被读到', () {
      final d = HenrikApi.parseMatchDetail(matchDetail(), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.kills.length, 1);
      expect(d.kills.first.timeInRoundMs, 45000);
    });

    test('time_in_round 旧键名兜底', () {
      final d = HenrikApi.parseMatchDetail(
          matchDetail(killEvents: [
            {
              'killer_puuid': 'p-a',
              'victim_puuid': 'p-b',
              'damage_weapon_id': 'w-vandal',
              'damage_weapon_name': 'Vandal',
              'time_in_round': 12000,
              'assistants': [],
            },
          ]),
          'match-1');
      expect(d.kills.length, 1);
      expect(d.kills.first.timeInRoundMs, 12000);
    });

    test('rounds 里没时间时, 顶层 kills[] 的同条击杀把时间补上 (不重复记)', () {
      final d = HenrikApi.parseMatchDetail(
          matchDetail(
            killEvents: [
              {
                'killer_puuid': 'p-a',
                'victim_puuid': 'p-b',
                'damage_weapon_id': 'w-vandal',
                'damage_weapon_name': 'Vandal',
                'assistants': [],
              },
            ],
            topKills: [
              {
                'killer_puuid': 'p-a',
                'victim_puuid': 'p-b',
                'damage_weapon_id': 'w-vandal',
                'damage_weapon_name': 'Vandal',
                'round': 1,
                'kill_time_in_round': 30000,
                'kill_time_in_match': 90000,
                'assistants': [],
              },
            ],
          ),
          'match-1');
      expect(d.kills.length, 1);
      expect(d.kills.first.timeInRoundMs, 30000);
    });

    test('两处都没有时间时为 null (暂无数据, 不编造)', () {
      final d = HenrikApi.parseMatchDetail(
          matchDetail(
            killEvents: [
              {
                'killer_puuid': 'p-a',
                'victim_puuid': 'p-b',
                'damage_weapon_id': 'w-vandal',
                'damage_weapon_name': 'Vandal',
                'assistants': [],
              },
            ],
          ),
          'match-1');
      expect(d.kills.length, 1);
      expect(d.kills.first.timeInRoundMs, isNull);
    });
  });

  group('截图问题 5: 对局时长 game_length 单位', () {
    test('matches: 秒 -> 毫秒 (2400 秒的比赛不再显示 0:02)', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV3(id: 'm1', gameLength: 2400)]}, 'Alice', '1111');
      expect(list.length, 1);
      expect(list.first.durationMs, 2400000);
    });

    test('matches: 本来就是毫秒时不重复乘', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV3(id: 'm1', gameLength: 2400000)]},
          'Alice',
          '1111');
      expect(list.first.durationMs, 2400000);
    });

    test('对局详情页顶时长同样换算', () {
      final d =
          HenrikApi.parseMatchDetail(matchDetail(gameLength: 2400), 'match-1');
      expect(d.durationMs, 2400000);
    });
  });

  group('截图问题 2/3: 命中数与爆头率 (对局详情)', () {
    test('平铺 headshots/bodyshots/legshots 被读到, 爆头率算出', () {
      final d =
          HenrikApi.parseMatchDetail(matchDetail(), 'match-1');
      final alice =
          d.attackers.firstWhere((p) => p.name == 'Alice');
      expect(alice.headShots, 10);
      expect(alice.bodyShots, 20);
      expect(alice.legShots, 5);
      expect(alice.headshotPct, closeTo(10 / 35 * 100, 0.001));
    });

    test('嵌套 shots.head 形态兜底', () {
      final d = HenrikApi.parseMatchDetail(
          matchDetail(playerStats: {
            'kills': 8,
            'deaths': 6,
            'assists': 1,
            'score': 2500,
            'damage_made': 1500,
            'shots': {'head': 4, 'body': 6, 'leg': 0},
          }),
          'match-1');
      final alice =
          d.attackers.firstWhere((p) => p.name == 'Alice');
      expect(alice.headShots, 4);
      expect(alice.headshotPct, closeTo(40.0, 0.001));
    });

    test('两处都没有命中数时为 null (不编造)', () {
      final d = HenrikApi.parseMatchDetail(
          matchDetail(playerStats: {
            'kills': 8,
            'deaths': 6,
            'assists': 1,
            'score': 2500,
            'damage_made': 1500,
          }),
          'match-1');
      final alice =
          d.attackers.firstWhere((p) => p.name == 'Alice');
      expect(alice.headshotPct, isNull);
    });
  });

  group('截图问题 3: 爆头率 (个人页, matches 列表)', () {
    test('平铺 headshots 被读到, 加权总爆头率有数', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV3(id: 'm1'), matchV3(id: 'm2', headshots: 4, bodyshots: 6, legshots: 0)]},
          'Alice',
          '1111');
      expect(list[0].headshotPct, closeTo(8 / 24 * 100, 0.001));
      final stats = AppState().aggregateMatches(list);
      // 加权: (8+4)/(24+10) = 12/34.
      expect(stats.headshotPct, closeTo(12 / 34 * 100, 0.001));
    });

    test('命中数缺失的场次不计入, 全部缺失时为 null', () {
      final list = HenrikApi.parseMatches(
          {
            'data': [
              matchV3(
                  id: 'm1', headshots: null, bodyshots: null, legshots: null)
            ]
          },
          'Alice',
          '1111');
      expect(list.first.headshotPct, isNull);
      expect(AppState().aggregateMatches(list).headshotPct, isNull);
    });
  });

  group('截图问题 8: 跨玩家个人页 (v4 形状 + puuid 认人)', () {
    test('v4 形状: 传 puuid 能认出本人 (KDA/胜负/时间全有)', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV4(id: 'm1')]},
          'Bob',
          '2222',
          puuid: 'puuid-bob');
      expect(list.length, 1);
      final m = list.first;
      expect(m.kills, 5);
      expect(m.deaths, 15);
      expect(m.won, false); // Blue 4 < Red 13
      expect(m.startedAt, isNotNull);
      expect(m.durationMs, 1800000); // 1800 秒 -> 毫秒
      expect(m.damageMade, 1200); // damage.dealt
      expect(m.headshotPct, closeTo(20.0, 0.001));
      expect(m.mapName, 'Haven'); // map 是对象
    });

    test('只按 name/tag 认人时, 对方改过名就整页找不到人 (bug 复现)', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV4(id: 'm1')]},
          'Robert', // 改名后的名字, 旧对局里还是 Bob
          '2222');
      expect(list.length, 1);
      expect(list.first.kills, isNull);
      expect(list.first.won, isNull);
      // 队伍比分也不归属到任何一方 (旧代码默认归蓝队, 凭空多败场).
      expect(list.first.teamScore, isNull);
      expect(list.first.enemyScore, isNull);
    });

    test('改名后传 puuid 仍能认出本人', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV4(id: 'm1')]},
          'Robert',
          '2222',
          puuid: 'puuid-bob');
      expect(list.first.kills, 5);
      expect(list.first.won, false);
    });
  });

  group('截图问题 8: 非队伍模式不算平局', () {
    test('死斗 (won null, 非队伍模式) 不计入胜/负/平, 胜率分母不含它', () {
      const won = MatchSummary(matchId: 'm1', won: true);
      const lost = MatchSummary(matchId: 'm2', won: false);
      // v2.0.1: 真平局必须 isDraw=true (回合数已知且相等);
      // won 为 null 但 isDraw 为 false 的是未知结果, 不是平局.
      const drawn = MatchSummary(matchId: 'm3', won: null, isDraw: true);
      const dm = MatchSummary(matchId: 'm4', won: null, isTeamMode: false);
      const unknown =
          MatchSummary(matchId: 'm5', won: null, isTeamMode: true);
      final stats =
          AppState().aggregateMatches([won, lost, drawn, dm, unknown]);
      expect(stats.totalMatches, 5);
      expect(stats.wins, 1);
      expect(stats.losses, 1);
      expect(stats.draws, 1);
      expect(stats.winRate, 0.5);
    });
  });

  group('截图问题 8: 最近活跃取第一个有时间的', () {
    test('首场时间缺失时用下一场的时间, 不直接说尚無比賽紀錄', () {
      final state = AppState();
      state.matches = const [
        MatchSummary(matchId: 'm1', startedAt: null),
        MatchSummary(
            matchId: 'm2', startedAt: null),
      ];
      expect(state.lastMatchTime, isNull);
      state.matches = [
        const MatchSummary(matchId: 'm1', startedAt: null),
        MatchSummary(
            matchId: 'm2',
            startedAt: DateTime.utc(2026, 11, 21, 11, 41)),
      ];
      expect(state.lastMatchTime, DateTime.utc(2026, 11, 21, 11, 41));
    });
  });

  group('截图问题 8: 未定级 (MMR 404)', () {
    test('withMmrUnranked: tier 0 + mmrLoaded, 界面可据此显示未定级', () {
      const prof = PlayerProfile(name: 'Bob', tag: '2222', puuid: 'puuid-bob');
      final unranked = prof.withMmrUnranked();
      expect(unranked.mmrLoaded, true);
      expect(unranked.currentTier, 0);
      expect(unranked.currentTierName, 'Unranked');
      expect(unranked.name, 'Bob');
    });
  });

  group('截图问题 D9: 原始赛季 id 转人话名', () {
    test('截图里的 e11a6 就是当前赛季 V26 ACT VI', () {
      expect(seasonDisplayName('e11a6', kBundledSeasonActs), 'V26 ACT VI');
      expect(seasonDisplayName('E11A6', kBundledSeasonActs), 'V26 ACT VI');
    });

    test('早期 Episode 与 V25 映射', () {
      expect(seasonDisplayName('e1a1', kBundledSeasonActs), 'EPISODE 1 ACT I');
      expect(seasonDisplayName('e9a3', kBundledSeasonActs),
          'EPISODE 9 ACT III');
      expect(seasonDisplayName('e10a4', kBundledSeasonActs), 'V25 ACT IV');
      expect(seasonDisplayName('e10a6', kBundledSeasonActs), 'V25 ACT VI');
      expect(seasonDisplayName('e11a1', kBundledSeasonActs), 'V26 ACT I');
    });

    test('UUID 直接查表', () {
      expect(
          seasonDisplayName(
              'd816f426-48ea-f052-117f-9697a155b319', kBundledSeasonActs),
          'V26 ACT VI');
    });

    test('映射不上时显示未知赛季, 绝不把原始 id 给用户看 (v2.0.2)', () {
      expect(seasonDisplayName('xyz', kBundledSeasonActs), '未知赛季');
      expect(seasonDisplayName('e99a1', kBundledSeasonActs), '未知赛季');
      expect(seasonDisplayName('e11a9', kBundledSeasonActs), '未知赛季');
      expect(seasonDisplayName('e0a1', kBundledSeasonActs), '未知赛季');
      expect(seasonDisplayName('e12aV27', kBundledSeasonActs), '未知赛季');
    });
  });

  group('阶段 5: searchPlayer 重入守卫 + 幂等键', () {
    test('两次并发 searchPlayer 只发一次完整查询 (第二次直接返回 false)', () async {
      final (state, prefs, mock) =
          await _stateWithMock(delay: const Duration(milliseconds: 150));
      final results = await Future.wait([
        state.searchPlayer('Alice#1111', 'ap', prefs),
        state.searchPlayer('Alice#1111', 'ap', prefs),
      ]);
      expect(results.where((r) => r).length, 1);
      expect(results.where((r) => !r).length, 1);
      expect(mock.completeCalls, 1);
    });

    test('每次主动查询带一个幂等键, 两次查询的键不同; 刷新不带键', () async {
      final (state, prefs, mock) = await _stateWithMock();
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(mock.completeBodies.length, 1);
      final key1 = mock.completeBodies[0]['idempotencyKey'];
      expect(key1, isA<String>());
      expect((key1 as String).isNotEmpty, true);

      final ok2 = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok2, true);
      expect(mock.completeBodies.length, 2);
      final key2 = mock.completeBodies[1]['idempotencyKey'] as String;
      expect(key2.isNotEmpty, true);
      expect(key2, isNot(key1));

      // 刷新 (refresh=true) 不带幂等键.
      final refreshed = await state.refreshPlayer('Alice#1111', 'ap', prefs);
      expect(refreshed, true);
      expect(mock.completeBodies.length, 3);
      expect(mock.completeBodies[2].containsKey('idempotencyKey'), false);
    });

    test('截图问题 4: searchPlayer 后 AppState.dataUpdatedAt 有值', () async {
      final (state, prefs, mock) = await _stateWithMock();
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.dataUpdatedAt, isNotNull);
      expect(state.dataUpdatedAt,
          DateTime.parse('2026-12-04T05:27:00.000Z'));
      expect(mock.completeCalls, 1);
    });

    test('阶段 5: fetchQuota 拉到后端剩余次数', () async {
      final (state, prefs, mock) = await _stateWithMock();
      await state.fetchQuota();
      expect(state.quotaRemaining, 3);
      expect(state.quotaTotal, 5);
      expect(state.quotaPlan, 'free');
      expect(mock.completeCalls, 0);
    });
  });

  group('截图问题 6: 他人玩家页加载更多', () {
    test('v4 分页取下一页 + 去重合并, 统计随之重算', () async {
      final (state, prefs, mock) = await _stateWithMock();
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.matches.length, 2);
      final result = await state.loadMoreMatchesForPlayer(
        name: 'Alice',
        tag: '1111',
        regionCode: 'ap',
        current: state.matches,
        puuid: 'puuid-alice',
      );
      final merged = result.merged;
      // m2 重复去重, 新增 m3/m4.
      expect(merged.length, 4);
      expect(result.fetched, 3);
      expect(merged.map((m) => m.matchId).toSet(),
          {'m1', 'm2', 'm3', 'm4'});
      final stats = state.aggregateMatches(merged);
      expect(stats.totalMatches, 4);
      // 附属调用不扣次: 完整查询只发过 1 次.
      expect(mock.completeCalls, 1);
      expect(mock.matchesBodies.length, 1);
      expect(mock.matchesBodies[0]['endpoint'], 'matches');
      // v1.4.11: 每页 10 场, start = 已载入场次 (2).
      expect(mock.matchesBodies[0]['size'], 10);
      expect(mock.matchesBodies[0]['start'], 2);
    });
  });
}
