// v2.0.1: 玩家页轻量数据不全时后台自动做一次完整查询补全.
// 测: needsCompletion 判定 + completePlayerPage 成功/失败.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

String _completeBody({bool fail = false}) {
  if (fail) return jsonEncode({'error': 'UPSTREAM_ERROR'});
  return jsonEncode({
    'data': {
      'account': {
        'data': {
          'name': 'KiasaaToT',
          'tag': 'impig',
          'puuid': 'puuid-kiasaa',
          'account_level': 523,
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
        'data': [
          {
            'metadata': {
              'matchid': 'm-win',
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
                  'puuid': 'puuid-kiasaa',
                  'team': 'Red',
                  'character': 'Jett',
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
      },
    },
    'membership': {
      'plan': 'pro',
      'queriesUsedToday': 0,
      'queriesRemainingToday': null,
      'dailyLimit': 5,
    },
    'cached': false,
    'updatedAt': '2026-12-05T00:00:00.000Z',
  });
}

Future<(AppState, SharedPreferences)> _loggedInState(
    {bool fail = false}) async {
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
  state.testHttpClient = MockClient((req) async {
    if (req.url.path == '/api/v1/query/complete') {
      return http.Response(_completeBody(fail: fail), fail ? 500 : 200,
          headers: {'content-type': 'application/json'});
    }
    return http.Response('{}', 404);
  });
  return (state, prefs);
}

PlayerPageData _pageData(List<MatchSummary> matches,
    {bool fromComplete = false}) {
  final stats = AppState().aggregateMatches(matches);
  return PlayerPageData(
      profile: const PlayerProfile(
          name: 'KiasaaToT', tag: 'impig', puuid: 'puuid-kiasaa'),
      matches: matches,
      stats: stats,
      fromComplete: fromComplete);
}

void main() {
  group('PlayerPageData.needsCompletion', () {
    test('轻量数据缺 ACS/胜率/ADR 时需要补全', () {
      // 用户截图场景: 轻量对局只有 K/D/A, 无比分/伤害/ACS.
      final data = _pageData([
        const MatchSummary(matchId: 'm1', won: null, kills: 10, deaths: 5),
        const MatchSummary(matchId: 'm2', won: null, kills: 8, deaths: 9),
      ]);
      expect(data.fromComplete, false);
      expect(data.stats.winRate, isNull);
      expect(data.stats.avgAcs, isNull);
      expect(data.stats.avgAdr, isNull);
      expect(data.needsCompletion, true);
    });

    test('轻量数据关键字段齐全时不需要补全', () {
      final data = _pageData([
        const MatchSummary(
            matchId: 'm1',
            won: true,
            kills: 20,
            deaths: 10,
            acs: 250,
            damageMade: 3000,
            roundsPlayed: 20),
      ]);
      expect(data.stats.winRate, 1.0);
      expect(data.stats.avgAcs, 250);
      expect(data.stats.avgAdr, 150);
      expect(data.needsCompletion, false);
    });

    test('完整查询来的数据永不补全', () {
      final data = _pageData(
          [const MatchSummary(matchId: 'm1', won: null, kills: 10)],
          fromComplete: true);
      expect(data.needsCompletion, false);
    });
  });

  group('AppState.completePlayerPage', () {
    test('成功: 返回完整数据, fromComplete 为 true, 统计齐全', () async {
      final (state, prefs) = await _loggedInState();
      final data = await state.completePlayerPage(
          const PlayerIdentity(name: 'KiasaaToT', tag: 'impig'), 'ap', prefs);
      expect(data.fromComplete, true);
      expect(data.profile.name, 'KiasaaToT');
      expect(data.matches.length, 1);
      expect(data.matches.first.won, true);
      expect(data.stats.winRate, 1.0);
      expect(data.stats.avgAcs, 208);
      expect(data.stats.avgAdr, closeTo(3200 / 24, 0.01));
      expect(data.needsCompletion, false);
    });

    test('失败: 抛 HenrikException (页面显示原因 + 重试)', () async {
      final (state, prefs) = await _loggedInState(fail: true);
      expect(
          () => state.completePlayerPage(
              const PlayerIdentity(name: 'KiasaaToT', tag: 'impig'),
              'ap',
              prefs),
          throwsA(isA<HenrikException>()));
    });
  });
}
