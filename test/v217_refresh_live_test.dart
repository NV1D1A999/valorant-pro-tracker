// v2.1.7: 玩家页刷新改为先实时拉取 (LuoX#52025 等级 38/60 问题).
// 背景: 之前 refreshPlayerPage 只读已存结果 (refresh=true, 后端不调
// Henrik), 上游 Henrik 快照过期时 (等级 38、末场 09/23, DailyVal
// 显示 60) 点刷新也拿不到新数据. 新逻辑: 先实时做一次新的完整查询,
// 成功即返回新数据; 失败 (次数用完 / Henrik 故障 / 超时) 时回退读
// 已存结果, 页面仍有数据可看.
// 测: 实时成功返回新等级; 实时失败回退已存等级; 请求顺序是先实时后已存.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

String _completeBody({required int level, required String updatedAt, required bool cached}) {
  return jsonEncode({
    'data': {
      'account': {
        'data': {
          'name': 'LuoX',
          'tag': '52025',
          'puuid': 'puuid-luox',
          'account_level': level,
        },
      },
      'mmr': {
        'data': {
          'current_data': {
            'currenttier': 21,
            'ranking_in_tier': 20,
            'elo': 1000,
          },
          'highest_rank': {'tier': 21, 'season': 's1'},
          'by_season': {},
        },
      },
      'matches': {
        'data': [
          {
            'metadata': {
              'matchid': 'm-1',
              'map': 'Ascent',
              'mode': 'Competitive',
              'game_start': 1758600000,
              'game_length': 2400000,
            },
            'teams': {
              'red': {'rounds_won': 13},
              'blue': {'rounds_won': 11},
            },
            'players': {
              'all_players': [
                {
                  'name': 'LuoX',
                  'tag': '52025',
                  'puuid': 'puuid-luox',
                  'team': 'Red',
                  'character': 'Jett',
                  'stats': {
                    'kills': 20,
                    'deaths': 15,
                    'assists': 5,
                    'score': 4500,
                    'damage_made': 3000,
                    'shots': {'head': 8, 'body': 25, 'leg': 4},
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
    'cached': cached,
    'updatedAt': updatedAt,
  });
}

Future<(AppState, SharedPreferences, List<bool>)> _loggedInState({
  bool liveFail = false,
  int liveFailStatus = 500,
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
  // 记录每次完整查询的 refresh 标记, 验证先实时、后已存的顺序.
  final refreshFlags = <bool>[];
  state.testHttpClient = MockClient((req) async {
    if (req.url.path == '/api/v1/query/complete') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final refresh = body['refresh'] == true;
      refreshFlags.add(refresh);
      if (!refresh && liveFail) {
        return http.Response(
            jsonEncode({'error': 'HENRIK_DOWN'}), liveFailStatus,
            headers: {'content-type': 'application/json'});
      }
      if (refresh) {
        // 已存快照: 等级 38 (Henrik 旧快照), 更新于 11:09.
        return http.Response(
            _completeBody(
                level: 38,
                updatedAt: '2026-12-08T03:09:00.000Z',
                cached: true),
            200,
            headers: {'content-type': 'application/json'});
      }
      // 实时新数据: 等级 60.
      return http.Response(
          _completeBody(
              level: 60,
              updatedAt: '2026-12-08T06:00:00.000Z',
              cached: false),
          200,
          headers: {'content-type': 'application/json'});
    }
    return http.Response('{}', 404);
  });
  return (state, prefs, refreshFlags);
}

void main() {
  group('AppState.refreshPlayerPage (v2.1.7)', () {
    test('实时成功: 返回新等级 60, 先发实时请求', () async {
      final (state, prefs, flags) = await _loggedInState();
      final data = await state.refreshPlayerPage(
          const PlayerIdentity(name: 'LuoX', tag: '52025'), 'ap', prefs);
      expect(data.fromComplete, true);
      expect(data.profile.accountLevel, 60);
      // 只发了一次实时请求 (refresh=false), 没有读已存.
      expect(flags, [false]);
      expect(data.dataUpdatedAt?.toIso8601String(),
          '2026-12-08T06:00:00.000Z');
    });

    test('实时失败 (Henrik 故障): 回退已存快照, 等级 38', () async {
      final (state, prefs, flags) =
          await _loggedInState(liveFail: true, liveFailStatus: 500);
      final data = await state.refreshPlayerPage(
          const PlayerIdentity(name: 'LuoX', tag: '52025'), 'ap', prefs);
      expect(data.fromComplete, true);
      expect(data.profile.accountLevel, 38);
      // 先实时 (false) 失败, 再读已存 (true). 5xx 会重试一次
      // (maxAttempts=2), 所以实时请求出现两次.
      expect(flags, [false, false, true]);
      expect(data.dataUpdatedAt?.toIso8601String(),
          '2026-12-08T03:09:00.000Z');
    });

    test('实时失败 (次数用完 403): 回退已存快照, 不抛错', () async {
      final (state, prefs, flags) =
          await _loggedInState(liveFail: true, liveFailStatus: 403);
      final data = await state.refreshPlayerPage(
          const PlayerIdentity(name: 'LuoX', tag: '52025'), 'ap', prefs);
      expect(data.profile.accountLevel, 38);
      expect(flags, [false, true]);
    });
  });
}
