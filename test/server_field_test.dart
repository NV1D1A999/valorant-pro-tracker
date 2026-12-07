// 2.1.3: 查询服务器字段 (GL-only, 无可见 UI 变化).
//
// 覆盖 (修订版范围: 不加任何 CN 选项/选择器/暂未开放 UI):
// (a) 默认服务器是 'gl' (全新 AppState 与无保存值时 load 后均为 'gl');
//     setServer 持久化, 非法值忽略, load 时非法保存值回退 GL.
// (b) 查询请求体带 server:'gl': 完整查询 POST /api/v1/query/complete
//     与附属查询 POST /api/v1/query 两条路径.
// (c) GL 查询路径与查询页不变: 完整查询成功 (profile/quota 正常),
//     查询页仍只有 6 个地区芯片 (AP/EU/NA/KR/LATAM/BR), 无任何
//     服务器选择器文案 (国际服/国服/服务器均不出现).
// MockClient 拦截全部请求, 不发真实请求.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/search_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

String _completeBody() => jsonEncode({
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
        'plan': 'free',
        'queriesUsedToday': 1,
        'queriesRemainingToday': 4,
        'dailyLimit': 5,
      },
      'cached': false,
      'updatedAt': '2026-12-05T00:00:00.000Z',
    });

Future<(AppState, SharedPreferences)> _loggedInState(
    MockClientHandler handler) async {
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

void main() {
  group('server default + persistence', () {
    test('全新 AppState 默认 GL', () {
      expect(AppState().server, 'gl');
      expect(AppState.servers, ['gl']);
    });

    test('无保存值时 load 后仍为 GL', () async {
      final (state, _) = await _loggedInState((_) async {
        return http.Response('{}', 404);
      });
      expect(state.server, 'gl');
    });

    test('setServer 持久化: 保存后新实例 load 回来', () async {
      final (state, prefs) = await _loggedInState((_) async {
        return http.Response('{}', 404);
      });
      await state.setServer('gl', prefs);
      expect(state.server, 'gl');
      expect(prefs.getString('server'), 'gl');
      final reloaded = AppState();
      await reloaded.load(prefs);
      expect(reloaded.server, 'gl');
    });

    test('非法值忽略: setServer 与 load 时的脏保存值都回退 GL', () async {
      SharedPreferences.setMockInitialValues({'server': 'xx'});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      expect(state.server, 'gl');
      await state.setServer('xx', prefs);
      expect(state.server, 'gl');
      // setServer 未写入任何新值, 保存值保持原样 (不被脏数据覆盖).
      expect(prefs.getString('server'), 'xx');
    });

    test('HenrikApi 默认 server 为 gl', () {
      final api = HenrikApi(
        apiKey: null,
        backendBaseUrl: _base,
        backendToken: 'tok-1',
      );
      expect(api.server, 'gl');
    });
  });

  group('query bodies carry server=gl', () {
    test('完整查询 POST /api/v1/query/complete 的 body 含 server=gl',
        () async {
      Map<String, dynamic>? completeBody;
      final (state, prefs) = await _loggedInState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          completeBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(_completeBody(), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
      expect(ok, true);
      expect(completeBody, isNotNull);
      expect(completeBody!['server'], 'gl');
      // 其余字段与之前一致.
      expect(completeBody!['riotName'], 'KiasaaToT');
      expect(completeBody!['riotTag'], 'impig');
      expect(completeBody!['affinity'], 'ap');
      expect(completeBody!['refresh'], false);
      expect(completeBody!.containsKey('idempotencyKey'), true);
    });

    test('附属查询 POST /api/v1/query 的 body 同样带 server=gl', () async {
      Map<String, dynamic>? captured;
      final api = HenrikApi(
        apiKey: null,
        backendBaseUrl: _base,
        backendToken: 'tok-1',
        client: MockClient((req) async {
          captured = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
              jsonEncode({
                'data': {
                  'status': 200,
                  'data': {
                    'name': 'KiasaaToT',
                    'tag': 'impig',
                    'puuid': 'puuid-kiasaa',
                    'account_level': 523,
                  },
                },
              }),
              200,
              headers: {'content-type': 'application/json'});
        }),
      );
      await api.getAccount('KiasaaToT', 'impig');
      expect(captured, isNotNull);
      expect(captured!['server'], 'gl');
      expect(captured!['endpoint'], 'account');
    });

    test('不同赛区查询 body 仍带 server=gl', () async {
      Map<String, dynamic>? completeBody;
      final (state, prefs) = await _loggedInState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          completeBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(_completeBody(), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      expect(await state.searchPlayer('KiasaaToT#impig', 'eu', prefs),
          true);
      expect(completeBody!['server'], 'gl');
      expect(completeBody!['affinity'], 'eu');
    });
  });

  group('GL query path unchanged', () {
    test('searchPlayer 成功, profile 与 quota 正常回填', () async {
      final (state, prefs) = await _loggedInState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(_completeBody(), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
      expect(ok, true);
      expect(state.profile, isNotNull);
      expect(state.profile!.name, 'KiasaaToT');
      expect(state.profile!.puuid, 'puuid-kiasaa');
      expect(state.matches.length, 1);
      expect(state.quotaRemaining, 4);
      expect(state.quotaTotal, 5);
      expect(state.lastError, isNull);
    });
  });

  group('query page unchanged (GL-only, no server selector)', () {
    testWidgets('只有 6 个地区芯片, 无任何服务器选择器文案',
        (tester) async {
      final (state, prefs) = await _loggedInState((_) async {
        return http.Response('{}', 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      // 6 个地区芯片都在.
      for (final r in ['AP', 'EU', 'NA', 'KR', 'LATAM', 'BR']) {
        expect(find.text(r), findsOneWidget, reason: '地区芯片 $r 缺失');
      }
      // 查询页其余部分照常.
      expect(find.text(state.t('searchPlayer')), findsOneWidget);
      expect(find.text(state.t('searchButton')), findsOneWidget);
      // 没有任何服务器选择器: 国际服/国服/服务器文案均不出现.
      expect(find.text('国际服'), findsNothing);
      expect(find.text('国服'), findsNothing);
      expect(find.text('服务器'), findsNothing);
      // load() 时启动的后台代理探测带延时定时器, 需先放完,
      // 否则测试结束时仍有 Timer pending 会失败 (见 v2.0.7
      // 的 pump(Duration(seconds: 11)) 做法, 这里放 60 秒).
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });
  });
}
