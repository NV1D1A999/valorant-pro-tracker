// 2.1.2 牌階未定修复: 一般對戰 (Unrated) 里 Henrik 对全场都返回
// currenttier=0, 逐个显示「牌階未定」只是噪音 — 该模式下记分板
// 队员行与选手卡都不显示段位后缀. 競技對戰里 tier 0 是真实的
// 「未定级」, 仍照常显示; 有真实段位时显示真实段位名.
// 测的是页面行为 (不是解析层): 用 Mock 后端喂整局详情,
// 直接断言界面上有没有「牌階未定」.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/match_detail_page.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

/// 用户截图的原样: 一般對戰, 全场 currenttier=0.
Map<String, dynamic> _detailPayload({
  required String mode,
  required int currentTier,
}) =>
    {
      'metadata': {
        'matchid': 'm-1',
        'map': 'Ascent',
        'mode': mode,
        'game_start': 1764800000,
        'game_length': 2400000,
      },
      'players': {
        'all_players': [
          {
            'puuid': 'p-a',
            'name': 'Alice',
            'tag': '1111',
            'character': 'Jett',
            'team': 'Red',
            'currenttier': currentTier,
            'stats': {
              'kills': 10,
              'deaths': 5,
              'assists': 3,
              'score': 3000,
              'damage_made': 2500,
              'headshots': 10,
              'bodyshots': 20,
              'legshots': 5,
            },
            'economy': {},
          },
          {
            'puuid': 'p-b',
            'name': 'Bob',
            'tag': '2222',
            'character': 'Sage',
            'team': 'Blue',
            'currenttier': currentTier,
            'stats': {
              'kills': 8,
              'deaths': 10,
              'assists': 2,
              'score': 2400,
              'damage_made': 2000,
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
              'player_puuid': 'p-a',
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
          'plant_events': [],
          'defuse_events': [],
        },
      ],
      'kills': [],
    };

Future<void> _pumpDetail(
  WidgetTester tester, {
  required String mode,
  required int currentTier,
}) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
    // 繁中: tier 0 显示「牌階未定」, 与用户截图一致.
    'locale': 'zh-Hant',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  state.testHttpClient = MockClient((req) async {
    if (req.url.path == '/api/v1/query') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      if (body['endpoint'] == 'match') {
        return http.Response(
            jsonEncode({
              'data': {
                'status': 200,
                'data':
                    _detailPayload(mode: mode, currentTier: currentTier),
              }
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
    }
    return http.Response('{}', 404);
  });
  await tester.pumpWidget(MaterialApp(
    home: MatchDetailPage(
      state: state,
      prefs: prefs,
      matchId: 'm-1',
      currentName: 'Alice',
      currentTag: '1111',
    ),
  ));
  // 让 initState 的详情拉取跑完 (含代理探测的等待).
  await tester.pump();
  await tester.pump(const Duration(seconds: 3));
}

void main() {
  group('2.1.2 牌階未定修复 (Unrated 不显示段位后缀)', () {
    testWidgets('一般對戰 + 全场 tier 0: 记分板与选手卡都不显示牌階未定',
        (tester) async {
      await _pumpDetail(tester, mode: 'Unrated', currentTier: 0);
      // 记分板 (默认页): 两名队员行都不带段位后缀.
      expect(find.textContaining('牌階未定'), findsNothing);
      // 选手卡 (第 2 个页签): 选中队员也不带段位后缀.
      await tester.tap(find.byType(Tab).at(1));
      await tester.pumpAndSettle();
      expect(find.textContaining('牌階未定'), findsNothing);
    });

    testWidgets('競技對戰 + 全场 tier 0: 仍显示牌階未定 (真实未定级)',
        (tester) async {
      await _pumpDetail(tester, mode: 'Competitive', currentTier: 0);
      expect(find.textContaining('牌階未定'), findsWidgets);
      await tester.tap(find.byType(Tab).at(1));
      await tester.pumpAndSettle();
      expect(find.textContaining('牌階未定'), findsWidgets);
    });

    testWidgets('競技對戰 + 真实段位: 显示真实段位名, 不显示牌階未定',
        (tester) async {
      await _pumpDetail(tester, mode: 'Competitive', currentTier: 24);
      expect(find.textContaining('牌階未定'), findsNothing);
      expect(find.textContaining('神話1'), findsWidgets);
    });
  });
}
