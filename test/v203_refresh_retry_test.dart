// v2.0.3: 刷新重试补全.
// 场景 (2.0.2 的 bug, 04:43 用户实测): 首次自动补全失败 (500) 后,
// 点右上角刷新应再跑一次完整查询并成功, 而不是永远卡在暂无数据 —
// _refresh 从不重置 _completeAttempted, 同页实例里刷新永远无法重试.
// 测: 自动补全失败一次 -> 点刷新 -> 完整查询再跑一次并成功, 胜率出现.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

/// 完整查询成功体: v4 形状, KiasaaToT 在 Red 队 13-11 赢 -> 胜率 100%.
String _completeBodyV4() => jsonEncode({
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
            'current_data': {'ranking_in_tier': 50, 'elo': 1000},
            'highest_rank': {},
            'by_season': {},
          },
        },
        'matches': {
          'data': [
            {
              'metadata': {
                'match_id': 'm-v4-win',
                'map': {'name': 'Ascent'},
                'game_length_in_ms': 2400000,
                'started_at': '2026-12-04T12:00:00.000Z',
                'queue': {'name': 'Competitive'},
              },
              'teams': [
                {
                  'team_id': 'Red',
                  'rounds': {'won': 13, 'lost': 11},
                  'won': true,
                },
                {
                  'team_id': 'Blue',
                  'rounds': {'won': 11, 'lost': 13},
                  'won': false,
                },
              ],
              'players': [
                {
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'puuid': 'puuid-kiasaa',
                  'team_id': 'Red',
                  'agent': {'name': 'Jett'},
                  'stats': {
                    'kills': 25,
                    'deaths': 18,
                    'assists': 5,
                    'score': 5000,
                    'damage': {'dealt': 3200},
                    'headshots': 10,
                    'bodyshots': 30,
                    'legshots': 5,
                  },
                },
              ],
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

/// 轻量快照: 只有 K/D/A, 无比分/伤害/ACS, 需要补全.
PlayerPageData _lightSnapshot() {
  const matches = [
    MatchSummary(
      matchId: 'm-light-1',
      mapName: 'Bind',
      mode: 'Unrated',
      agentName: 'Jett',
      won: null,
      kills: 25,
      deaths: 18,
      assists: 5,
    ),
  ];
  return PlayerPageData(
    profile: const PlayerProfile(
        name: 'KiasaaToT', tag: 'impig', puuid: 'puuid-kiasaa'),
    matches: matches,
    stats: AppState().aggregateMatches(matches),
  );
}

class _Harness {
  final AppState state;
  final SharedPreferences prefs;
  // 非刷新完整查询的幂等键 (一次补全内部 5xx 重试共用同一键, 只算一次).
  final Set<String> newCompleteKeys = {};
  int get newCompleteCalls => newCompleteKeys.length;
  _Harness(this.state, this.prefs);
}

Future<_Harness> _pumpPage(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  final harness = _Harness(state, prefs);
  state.testHttpClient = MockClient((req) async {
    if (req.url.path == '/api/v1/query/complete') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      // 刷新读已存结果: 本场景后端无已存结果 -> 404, 回退轻量 + 新查询.
      if (body['refresh'] == true) {
        return http.Response(jsonEncode({'error': 'NOT_FOUND'}), 404,
            headers: {'content-type': 'application/json'});
      }
      final key = body['idempotencyKey'] as String? ?? 'no-key';
      harness.newCompleteKeys.add(key);
      // 第一个新完整查询 (含客户端内部同键重试) 全部失败 (500),
      // 之后的新查询成功. 按去重后的键数判断, 与 v202 夹具同款.
      if (harness.newCompleteKeys.length <= 1) {
        return http.Response(jsonEncode({'error': 'UPSTREAM_ERROR'}), 500,
            headers: {'content-type': 'application/json'});
      }
      return http.Response(_completeBodyV4(), 200,
          headers: {'content-type': 'application/json'});
    }
    if (req.url.path == '/api/v1/query') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final endpoint = body['endpoint'] as String?;
      if (endpoint == 'account') {
        return http.Response(
            jsonEncode({
              'data': {
                'status': 200,
                'data': {
                  'puuid': 'puuid-kiasaa',
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'account_level': 523,
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
      if (endpoint == 'mmr') {
        return http.Response(
            jsonEncode({
              'data': {
                'status': 200,
                'data': {
                  'current_data': {'ranking_in_tier': 50, 'elo': 1000},
                  'highest_rank': {},
                  'by_season': {},
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
      if (endpoint == 'matches') {
        // 轻量对局: 有 K/D/A, 无队伍比分 -> won/ACS 仍为空, 需要补全.
        return http.Response(
            jsonEncode({
              'data': {
                'status': 200,
                'data': [
                  {
                    'metadata': {
                      'match_id': 'm-light-1',
                      'map': 'Bind',
                      'game_length_in_ms': 1800000,
                      'started_at': '2026-12-04T10:00:00.000Z',
                      'queue': {'name': 'Unrated'},
                    },
                    'teams': [],
                    'players': [
                      {
                        'name': 'KiasaaToT',
                        'tag': 'impig',
                        'puuid': 'puuid-kiasaa',
                        'team_id': 'Red',
                        'agent': {'name': 'Jett'},
                        'stats': {
                          'kills': 25,
                          'deaths': 18,
                          'assists': 5,
                          'score': 5000,
                          'damage': {'dealt': 3200},
                          'headshots': 10,
                          'bodyshots': 30,
                          'legshots': 5,
                        },
                      },
                    ],
                  },
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
    }
    return http.Response('{}', 404);
  });
  await tester.pumpWidget(MaterialApp(
    home: PlayerPage(
      state: state,
      prefs: prefs,
      identity: const PlayerIdentity(name: 'KiasaaToT', tag: 'impig'),
      initialData: _lightSnapshot(),
      region: 'ap',
    ),
  ));
  // 让 initState 的自动补全跑完 (含代理探测的等待).
  await tester.pump();
  await tester.pump(const Duration(seconds: 3));
  await tester.pump();
  return harness;
}

void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'),
            (_) async => null);
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'), null);
  });

  testWidgets('自动补全失败一次后, 点右上角刷新会再跑一次完整查询并成功',
      (tester) async {
    final h = await _pumpPage(tester);
    // 首次自动补全失败: 只跑过一次新完整查询, 仍是暂无数据.
    expect(h.newCompleteCalls, 1);
    expect(find.text('100.0%'), findsNothing);
    // 失败横幅带重试按钮 (补全失败态).
    expect(find.text('重试'), findsWidgets);

    // 点右上角刷新.
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // 刷新后完整查询又跑了一次 (新幂等键) 并成功: 胜率出现.
    expect(h.newCompleteCalls, 2);
    expect(find.text('100.0%'), findsWidgets);
    // 失败横幅消失.
    expect(find.text('重试'), findsNothing);
  });
}
