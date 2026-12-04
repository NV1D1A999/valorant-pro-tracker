// v2.0.2: 玩家页点对局 + 自动补全.
// 测: (1) 一次打开页面只自动补全一次; (2) 补全失败留可重试的错误态,
// 点重试再跑一次; (3) 自动补全失败后点对局: 先补全, 成功才进详情页,
// 全程不给用户看原始 "HTTP 403 (COMPLETED_LOOKUP_REQUIRED)";
// (4) 补全一直失败时点对局: 显示真实原因 SnackBar, 不进详情页.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/match_detail_page.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/models.dart';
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
            // 注意: 这里故意不带 currenttier / highest_rank tier —
            // 带段位会在测试里触发 Image.network 加载真实段位图标
            // (测试环境 HttpClient 一律 400, 会以未捕获异常失败测试).
            'current_data': {
              'ranking_in_tier': 50,
              'elo': 1000,
            },
            'highest_rank': {},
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
                      'headshots': 10,
                      'bodyshots': 30,
                      'legshots': 5,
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

Map<String, dynamic> _detailPayload(String matchId) => {
      'metadata': {
        'matchid': matchId,
        'map': 'Ascent',
        'mode': 'Competitive',
        'game_start': 1700000000,
        'game_length': 2400,
      },
      'players': {
        'all_players': [
          {
            'puuid': 'puuid-kiasaa',
            'name': 'KiasaaToT',
            'tag': 'impig',
            'character': 'Jett',
            'team': 'Red',
            'damage_made': 2500,
            'stats': {
              'kills': 10,
              'deaths': 5,
              'assists': 3,
              'score': 3000,
              'headshots': 10,
              'bodyshots': 20,
              'legshots': 5,
            },
            // 注意: 这里故意不带 assets (特工/卡面图 URL) —
            // 带图会在测试里触发 Image.network 加载真实图片
            // (测试环境 HttpClient 一律 400, 会以未捕获异常失败测试).
            'economy': {},
          },
          {
            'puuid': 'p-b',
            'name': 'Bob',
            'tag': '2222',
            'character': 'Sage',
            'team': 'Blue',
            'damage_made': 2000,
            'stats': {
              'kills': 8,
              'deaths': 10,
              'assists': 2,
              'score': 2400,
              'headshots': 5,
              'bodyshots': 20,
              'legshots': 5,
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
              'player_puuid': 'puuid-kiasaa',
              'damage': 300,
              'damage_events': [],
              'kills': 2,
              'score': 500,
              'economy': {'loadout_value': 4000},
              'kill_events': [],
            },
            {
              'player_puuid': 'p-b',
              'damage': 200,
              'damage_events': [],
              'kills': 1,
              'score': 300,
              'economy': {'loadout_value': 4000},
              'kill_events': [],
            },
          ],
        },
      ],
    };

/// 轻量快照: 只有 K/D/A, 无比分/伤害/ACS, 需要补全.
PlayerPageData _lightSnapshot() {
  final matches = [
    const MatchSummary(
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
  // 按幂等键计逻辑补全次数: 一次补全内部 5xx 会重试 (同键), 只算一次.
  final Set<String> completeKeys = {};
  int get completeCalls => completeKeys.length;
  _Harness(this.state, this.prefs);
}

Future<_Harness> _pumpPage(
  WidgetTester tester, {
  int failCompleteTimes = 0,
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
  final harness = _Harness(state, prefs);
  state.testHttpClient = MockClient((req) async {
    if (req.url.path == '/api/v1/query/complete') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final key = body['idempotencyKey'] as String? ?? 'no-key';
      harness.completeKeys.add(key);
      if (harness.completeKeys.length <= failCompleteTimes) {
        return http.Response(jsonEncode({'error': 'UPSTREAM_ERROR'}), 500,
            headers: {'content-type': 'application/json'});
      }
      return http.Response(_completeBody(), 200,
          headers: {'content-type': 'application/json'});
    }
    if (req.url.path == '/api/v1/query') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      if (body['endpoint'] == 'match') {
        final matchId = body['matchId'] as String? ?? 'm-light-1';
        return http.Response(
            jsonEncode({
              'data': {'status': 200, 'data': _detailPayload(matchId)}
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

  testWidgets('一次打开页面只自动补全一次, 成功后数据显示完整', (tester) async {
    final h = await _pumpPage(tester);
    expect(h.completeCalls, 1);
    // 补全后胜率出现 (完整数据 1 胜 0 负).
    expect(find.text('100.0%'), findsWidgets);
    // 再多刷几次也不会多触发.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(h.completeCalls, 1);
    // 无错误横幅 (无重试按钮).
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('补全失败留可重试的错误态, 点重试再跑一次', (tester) async {
    final h = await _pumpPage(tester, failCompleteTimes: 99);
    expect(h.completeCalls, 1);
    // 横幅显示失败 + 重试按钮.
    expect(find.text('重试'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(h.completeCalls, 2);
    // 仍失败, 横幅还在.
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets('自动补全失败后点对局: 先补全, 成功才进详情页, 无原始 403',
      (tester) async {
    final h = await _pumpPage(tester, failCompleteTimes: 1);
    expect(h.completeCalls, 1);
    expect(find.text('重试'), findsOneWidget);
    // 点对局卡片 (轻量快照 25/18/5).
    await tester.ensureVisible(find.text('25/18/5'));
    await tester.tap(find.text('25/18/5'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // 点对局又触发了一次补全 (第 2 次成功), 然后才进详情页.
    expect(h.completeCalls, 2);
    expect(find.byType(MatchDetailPage), findsOneWidget);
    expect(find.textContaining('COMPLETED_LOOKUP_REQUIRED'), findsNothing);
    expect(find.textContaining('HTTP 403'), findsNothing);
  });

  testWidgets('补全一直失败时点对局: 显示原因 SnackBar, 不进详情页',
      (tester) async {
    final h = await _pumpPage(tester, failCompleteTimes: 99);
    expect(h.completeCalls, 1);
    await tester.ensureVisible(find.text('25/18/5'));
    await tester.tap(find.text('25/18/5'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(h.completeCalls, 2);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byType(MatchDetailPage), findsNothing);
    expect(find.textContaining('COMPLETED_LOOKUP_REQUIRED'), findsNothing);
    expect(find.textContaining('HTTP 403'), findsNothing);
  });
}
