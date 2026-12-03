// V2.0 Phase 2 修复测试 (Bugs #1/#2/#3/#5 前半 + ADR + 安包事件).
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';
const _updatedAt = '2026-12-04T01:00:00.000Z';

/// v3 对局条目 (供 parseMatches / 完整查询 Mock).
Map<String, dynamic> _matchJson({
  required String matchId,
  required int redWon,
  required int blueWon,
  required String team,
  int kills = 10,
  int deaths = 5,
  int assists = 2,
  int score = 2000,
  int? head,
  int? body,
  int? leg,
  dynamic shotsOverride,
}) {
  final stats = <String, dynamic>{
    'kills': kills,
    'deaths': deaths,
    'assists': assists,
    'score': score,
    'damage_made': 1500,
  };
  if (shotsOverride != null) {
    stats['shots'] = shotsOverride;
  } else if (head != null || body != null || leg != null) {
    stats['shots'] = {'head': head, 'body': body, 'leg': leg};
  }
  return {
    'metadata': {
      'matchid': matchId,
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
          'team': team,
          'character': 'Jett',
          'stats': stats,
        },
      ],
    },
    'teams': {
      'red': {'rounds_won': redWon},
      'blue': {'rounds_won': blueWon},
    },
  };
}

/// Henrik v2 对局详情响应体 (直连 _get 的信封).
String _detailBody({
  required List<dynamic> rounds,
  dynamic players,
  dynamic teams,
  dynamic meta,
}) =>
    jsonEncode({
      'status': 200,
      'data': {
        'metadata': meta ??
            {
              'map': 'Ascent',
              'mode': 'Competitive',
              'game_length': 1800000,
              'game_start': 1700000000,
            },
        'players': {
          'all_players': players ??
              [
                {
                  'name': 'Alice',
                  'tag': '1111',
                  'puuid': 'puuid-alice',
                  'team': 'Red',
                  'character': 'Jett',
                  'assets': {
                    'agent': {'small': 'https://example.com/jett.png'},
                    'card': {'small': 'https://example.com/card.png'},
                  },
                  'stats': {
                    'kills': 10,
                    'deaths': 8,
                    'assists': 3,
                    'score': 2400,
                    'damage_made': 2000,
                    'damage_received': 1500,
                    'shots': {'head': 10, 'body': 20, 'leg': 5},
                  },
                  'economy': {
                    'spent': {'overall': 5000},
                    'loadout_value': {'overall': 4500},
                  },
                },
              ],
        },
        'teams': teams ??
            {
              'red': {'rounds_won': 13},
              'blue': {'rounds_won': 11},
            },
        'rounds': rounds,
      },
    });

Map<String, dynamic> _roundJson({
  required int number,
  bool? bombPlanted,
  bool? bombDefused,
}) {
  final r = <String, dynamic>{
    'winning_team': 'Red',
    'end_type': 'Eliminated',
    'player_stats': [
      {
        'player_puuid': 'puuid-alice',
        'damage': 100,
        'kills': 1,
        'score': 200,
        'economy': {
          'remaining': 1000,
          'weapon': 'Vandal',
          'armor': 'Heavy Shields',
          'loadout_value': 3900,
        },
        'damage_events': [
          {'receiver_puuid': 'puuid-bob', 'damage': 100},
        ],
        'kill_events': [
          {
            'killer_puuid': 'puuid-alice',
            'victim_puuid': 'puuid-bob',
            'time_in_round': 5000,
            'damage_weapon_name': 'Vandal',
            'damage_weapon_id': 'w1',
            'damage_weapon_assets': {
              'display_icon': 'https://example.com/vandal.png',
            },
            'assistants': [],
          },
        ],
      },
    ],
  };
  if (bombPlanted != null) r['bomb_planted'] = bombPlanted;
  if (bombDefused != null) r['bomb_defused'] = bombDefused;
  return r;
}

HenrikApi _directApi(Future<http.Response> Function(http.Request) handler) =>
    HenrikApi(
        apiKey: 'test-key',
        directModeEnabled: true,
        client: MockClient(handler));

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

String _completeBody(List<Map<String, dynamic>> matches) => jsonEncode({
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
              'elo': 1000,
            },
            'highest_rank': {'tier': 24, 'season': 's0'},
            'by_season': {
              's1': {
                'wins': 6,
                'number_of_games': 10,
                'final_rank': 24,
              },
            },
          },
        },
        'matches': {
          'data': matches,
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

void main() {
  group('Bug #1: 畸形 JSON 不崩溃', () {
    test('parseMatches: 坏条目跳过, 好条目照常解析', () {
      final parsed = HenrikApi.parseMatches({
        'data': [
          'garbage-string',
          _matchJson(
              matchId: 'm1', redWon: 13, blueWon: 11, team: 'Red',
              head: 9, body: 1, leg: 0),
          // shots 是字符串: 不抛错, 命中数记 null.
          // Alice 在蓝队 11-13 告负 (redWon 13 > blueWon 11).
          _matchJson(
              matchId: 'm2', redWon: 13, blueWon: 11, team: 'Blue',
              shotsOverride: 'oops'),
          // teams 是字符串: 回合数未知, won 为 null, 不抛错.
          {
            'metadata': {'matchid': 'm3', 'map': 'Ascent'},
            'players': {
              'all_players': [
                {
                  'name': 'Alice',
                  'tag': '1111',
                  'team': 'Red',
                  'stats': {'kills': 1},
                },
              ],
            },
            'teams': 'oops',
          },
        ],
      }, 'Alice', '1111');
      expect(parsed.length, 3);
      expect(parsed[0].won, true);
      expect(parsed[0].headShots, 9);
      expect(parsed[1].won, false);
      expect(parsed[1].headShots, isNull);
      expect(parsed[2].won, isNull);
    });

    test('parseMatches: 平局 (13-13) 的 won 为 null, 不是 false', () {
      final parsed = HenrikApi.parseMatches({
        'data': [
          _matchJson(
              matchId: 'draw', redWon: 13, blueWon: 13, team: 'Red'),
        ],
      }, 'Alice', '1111');
      expect(parsed.length, 1);
      expect(parsed.first.won, isNull);
    });

    test('getMatchDetail: 畸形 players/teams/rounds 不抛错', () async {
      final api = _directApi((req) async => http.Response(
          _detailBody(
            rounds: [
              'garbage-round',
              {'winning_team': 'Red', 'player_stats': 'oops'},
            ],
            players: [
              'garbage-player',
              {
                'name': 'Alice',
                'tag': '1111',
                'puuid': 'puuid-alice',
                'team': 'Red',
                'stats': 'oops',
              },
            ],
            teams: 'oops',
            meta: {'map': 123, 'mode': 'Competitive'},
          ),
          200,
          headers: {'content-type': 'application/json'}));
      final detail = await api.getMatchDetail('match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(detail.mapName, isNull);
      expect(detail.bombEventsAvailable, false);
      expect(detail.rounds.length, 1);
      expect(detail.rounds.first.playerStats, isEmpty);
    });

    test('getMatchDetail: 非 JSON 响应体抛 HenrikException, 不是 FormatException',
        () async {
      final api = _directApi((req) async => http.Response(
          '<html><body>proxy error</body></html>', 200,
          headers: {'content-type': 'text/html'}));
      expect(
          () => api.getMatchDetail('match-1',
              currentName: 'Alice', currentTag: '1111'),
          throwsA(isA<HenrikException>()));
    });
  });

  group('Bug #2: 赛季胜率只用当前赛季数据', () {
    test('currentSeason.winRate 来自 by_season 的当前赛季, 不是其它赛季', () {
      const base = PlayerProfile(name: 'Alice', tag: '1111', puuid: 'p1');
      final prof = base.withMmr({
        'data': {
          'current_data': {
            'season_id': 's1',
            'currenttier': 24,
            'ranking_in_tier': 50,
          },
          'highest_rank': {'tier': 24, 'season': 's0'},
          'by_season': {
            's1': {'wins': 6, 'number_of_games': 10, 'final_rank': 24},
            's0': {'wins': 2, 'number_of_games': 10, 'final_rank': 21},
          },
        },
      });
      expect(prof.currentSeasonId, 's1');
      expect(prof.currentSeason?.winRate, closeTo(0.6, 0.001));
      expect(prof.currentSeason?.games, 10);
    });

    test('by_season 为空时 currentSeason 为 null (页面显示暂无数据)', () {
      const base = PlayerProfile(name: 'Alice', tag: '1111', puuid: 'p1');
      final prof = base.withMmr({
        'data': {
          'current_data': {},
          'by_season': {},
        },
      });
      expect(prof.currentSeason, isNull);
      expect(prof.currentSeason?.winRate, isNull);
    });
  });

  group('Bug #3: 平局与加权爆头率', () {
    test('searchPlayer: 平局不计入败场; 胜率分母只含胜负场; 爆头率按命中数加权',
        () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(
              _completeBody([
                // 胜: 9/10 爆头.
                _matchJson(
                    matchId: 'm1', redWon: 13, blueWon: 11, team: 'Red',
                    head: 9, body: 1, leg: 0),
                // 负: 1/100 爆头 (Alice 蓝队 11-13).
                _matchJson(
                    matchId: 'm2', redWon: 13, blueWon: 11, team: 'Blue',
                    head: 1, body: 99, leg: 0),
                // 平局 13-13: 0/10 爆头.
                _matchJson(
                    matchId: 'm3', redWon: 13, blueWon: 13, team: 'Red',
                    head: 0, body: 10, leg: 0),
              ]),
              200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.stats.wins, 1);
      expect(state.stats.losses, 1);
      expect(state.stats.draws, 1);
      // 胜率 = 1 / (1 胜 + 1 负) = 0.5, 不是旧口径的 1/3.
      expect(state.stats.winRate, closeTo(0.5, 0.001));
      // 加权爆头率 = (9+1+0) / (10+100+10) = 8.33%, 不是
      // 逐场平均 (90+1+0)/3 = 30.33%.
      expect(state.stats.headshotPct, closeTo(10 / 120 * 100, 0.01));
    });

    test('searchPlayer: 无命中数据时 headshotPct 为 null (暂无数据)', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(
              _completeBody([
                _matchJson(
                    matchId: 'm1', redWon: 13, blueWon: 11, team: 'Red'),
              ]),
              200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.stats.headshotPct, isNull);
    });
  });

  group('Bug #5: 赛区错误 + 数据更新时间', () {
    test('searchPlayer: 错赛区 404 -> notFound, 客户端显示赛区提示', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(
              jsonEncode({
                'error': 'PLAYER_NOT_FOUND_IN_REGION',
                'message':
                    'No player Alice#1111 in region eu. Please check the selected region or try another region.',
              }),
              404,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'eu', prefs);
      expect(ok, false);
      expect(state.lastError?.kind, HenrikErrorKind.notFound);
      expect(state.lastError?.message, contains('PLAYER_NOT_FOUND_IN_REGION'));
    });

    test('searchPlayer: 成功后 dataUpdatedAt 为后端返回的时间', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(
              _completeBody([
                _matchJson(
                    matchId: 'm1', redWon: 13, blueWon: 11, team: 'Red',
                    head: 9, body: 1, leg: 0),
              ]),
              200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.dataUpdatedAt, DateTime.parse(_updatedAt));
    });

    test('fetchPlayerPage: 轻量路径同样带回 dataUpdatedAt', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path != '/api/v1/query') {
          return http.Response('{}', 404);
        }
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final endpoint = body['endpoint'] as String? ?? '';
        switch (endpoint) {
          case 'account':
            return http.Response(
                jsonEncode({
                  'data': {
                    'status': 200,
                    'data': {
                      'name': 'Alice',
                      'tag': '1111',
                      'puuid': 'puuid-alice',
                      'account_level': 100,
                    },
                  },
                }),
                200,
                headers: {'content-type': 'application/json'});
          case 'mmr':
            return http.Response(
                jsonEncode({
                  'data': {
                    'status': 200,
                    'data': {
                      'current_data': {'currenttier': 24},
                      'by_season': {},
                    },
                  },
                }),
                200,
                headers: {'content-type': 'application/json'});
          case 'matches':
            return http.Response(
                jsonEncode({
                  'data': {
                    'status': 200,
                    'data': [
                      _matchJson(
                          matchId: 'm1', redWon: 13, blueWon: 11,
                          team: 'Red', head: 9, body: 1, leg: 0),
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json'});
          default:
            return http.Response('{}', 404);
        }
      });
      final data = await state.fetchPlayerPage(
        const PlayerIdentity(name: 'Alice', tag: '1111'),
        'ap',
        prefs,
      );
      expect(data.profile.riotId, 'Alice#1111');
      // 轻量路径实时拉取: updatedAt 为本次拉取时间 (非 null 即可).
      expect(data.dataUpdatedAt, isNotNull);
    });
  });

  group('ADR 与安包事件', () {
    test('computeAdr: 伤害 / 回合数, 缺失时为 null', () {
      expect(computeAdr(2000, 20), 100);
      expect(computeAdr(1500, 20), 75);
      expect(computeAdr(null, 20), isNull);
      expect(computeAdr(1000, null), isNull);
      expect(computeAdr(1000, 0), isNull);
      expect(computeAdr(1000, -5), isNull);
    });

    test('getMatchDetail: 安包/拆除事件正确解析', () async {
      final api = _directApi((req) async => http.Response(
          _detailBody(rounds: [
            _roundJson(number: 1, bombPlanted: true, bombDefused: false),
            _roundJson(number: 2, bombPlanted: true, bombDefused: true),
            _roundJson(number: 3),
          ]),
          200,
          headers: {'content-type': 'application/json'}));
      final detail = await api.getMatchDetail('match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(detail.bombEventsAvailable, true);
      expect(detail.rounds.length, 3);
      expect(detail.rounds[0].bombPlanted, true);
      expect(detail.rounds[0].bombDefused, false);
      expect(detail.rounds[1].bombPlanted, true);
      expect(detail.rounds[1].bombDefused, true);
      expect(detail.rounds[2].bombPlanted, false);
      expect(detail.rounds[2].bombDefused, false);
    });

    test('getMatchDetail: 响应不带安包字段时 bombEventsAvailable 为 false',
        () async {
      final api = _directApi((req) async => http.Response(
          _detailBody(rounds: [
            _roundJson(number: 1),
            _roundJson(number: 2),
          ]),
          200,
          headers: {'content-type': 'application/json'}));
      final detail = await api.getMatchDetail('match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(detail.bombEventsAvailable, false);
    });
  });
}
