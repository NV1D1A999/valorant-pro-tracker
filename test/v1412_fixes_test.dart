// v1.4.12 测试 (设置页清理 / 最近查询卡面头像).
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/search_page.dart';
import 'package:valorant_pro_tracker/pages/settings_page.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/widgets/agent_avatar.dart';

const _base = 'https://backend.example.com';
const _cardUuid = '9fb348bc-41a0-91ad-8a3b-123456789abc';
const _cardUuid2 = '11111111-2222-3333-4444-555555555555';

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

String _completeBody({String? card}) => jsonEncode({
      'data': {
        'account': {
          'data': {
            'name': 'Alice',
            'tag': '1111',
            'puuid': 'puuid-alice',
            'account_level': 100,
            if (card != null) 'card': card,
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
              's1': {'wins': 6, 'number_of_games': 10, 'final_rank': 24},
            },
          },
        },
        'matches': {'data': []},
        'mmrUnavailable': false,
      },
      'cached': false,
      'membership': {
        'plan': 'free',
        'queriesUsedToday': 1,
        'queriesRemainingToday': 4,
        'dailyLimit': 5,
      },
    });

void main() {
  group('卡面解析 (v1.4.12)', () {
    test('v1 account: card 是 UUID 字符串 -> cardId + smallart 图', () {
      final p = PlayerProfile.fromAccountJson({
        'data': {
          'name': 'Alice',
          'tag': '1111',
          'puuid': 'puuid-alice',
          'card': _cardUuid,
        }
      });
      expect(p.cardId, _cardUuid);
      expect(p.cardSmallImage,
          'https://media.valorant-api.com/playercards/$_cardUuid/smallart.png');
      expect(p.cardImage, isNull);
    });

    test('v3 account: card 是对象 -> cardId + small/wide 图', () {
      final p = PlayerProfile.fromAccountJson({
        'data': {
          'name': 'Alice',
          'tag': '1111',
          'puuid': 'puuid-alice',
          'card': {
            'id': _cardUuid,
            'small': 'https://x/small.png',
            'wide': 'https://x/wide.png',
          },
        }
      });
      expect(p.cardId, _cardUuid);
      expect(p.cardSmallImage, 'https://x/small.png');
      expect(p.cardImage, 'https://x/wide.png');
    });

    test('card 对象无 id -> cardId 为 null, small 图照常取', () {
      final p = PlayerProfile.fromAccountJson({
        'data': {
          'name': 'Alice',
          'tag': '1111',
          'puuid': 'puuid-alice',
          'card': {'small': 'https://x/card.png'},
        }
      });
      expect(p.cardId, isNull);
      expect(p.cardSmallImage, 'https://x/card.png');
    });

    test('无 card -> cardId 与卡面图均为 null, 不编造', () {
      final p = PlayerProfile.fromAccountJson({
        'data': {'name': 'Alice', 'tag': '1111', 'puuid': 'puuid-alice'}
      });
      expect(p.cardId, isNull);
      expect(p.cardSmallImage, isNull);
      expect(p.cardImage, isNull);
    });

    test('withMmr / withMmrUnranked 保留 cardId', () {
      final base = PlayerProfile.fromAccountJson({
        'data': {
          'name': 'Alice',
          'tag': '1111',
          'puuid': 'puuid-alice',
          'card': _cardUuid,
        }
      });
      final withMmr = base.withMmr({
        'data': {
          'current_data': {
            'currenttier': 15,
            'currenttierpatched': 'Platinum 1',
            'ranking_in_tier': 37,
          },
        }
      });
      expect(withMmr.cardId, _cardUuid);
      expect(withMmr.cardSmallImage, contains('smallart.png'));
      expect(base.withMmrUnranked().cardId, _cardUuid);
    });
  });

  group('最近查询存卡面 (v1.4.12)', () {
    test('searchPlayer: 最近条目存 "RiotID#tag|cardUuid"', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(_completeBody(card: _cardUuid), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.profile?.cardId, _cardUuid);
      expect(state.recentSearches, ['Alice#1111|$_cardUuid']);
      // 排行榜同款渲染: UUID -> displayicon.
      expect(
          state.recentSearches
              .map((e) => AppState.recentCardId(e))
              .first,
          _cardUuid);
    });

    test('searchPlayer: 无卡面时条目仍是纯 Riot ID', () async {
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          return http.Response(_completeBody(), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('Alice#1111', 'ap', prefs);
      expect(ok, true);
      expect(state.recentSearches, ['Alice#1111']);
      expect(AppState.recentCardId('Alice#1111'), isNull);
    });

    test('重复查询同一玩家: 只留一条, 新卡面覆盖旧条目', () async {
      var calls = 0;
      final (state, prefs) = await _backendState((req) async {
        if (req.url.path == '/api/v1/query/complete') {
          calls++;
          return http.Response(
              _completeBody(card: calls == 1 ? _cardUuid : _cardUuid2),
              200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      expect(await state.searchPlayer('Alice#1111', 'ap', prefs), true);
      expect(await state.searchPlayer('Alice#1111', 'ap', prefs), true);
      expect(state.recentSearches, ['Alice#1111|$_cardUuid2']);
    });

    test('旧条目 (无 |) 与异常条目解析不抛错', () {
      expect(AppState.recentRiotId('Alice#1111'), 'Alice#1111');
      expect(AppState.recentCardId('Alice#1111'), isNull);
      expect(AppState.recentRiotId('Alice#1111|'), 'Alice#1111');
      expect(AppState.recentCardId('Alice#1111|'), isNull);
      expect(AppState.recentRiotId('Bob#2222|$_cardUuid'), 'Bob#2222');
      expect(AppState.recentCardId('Bob#2222|$_cardUuid'), _cardUuid);
    });
  });

  group('设置页清理 (v1.4.12)', () {
    testWidgets('无后端地址输入框/代理开关; 语言默认收起, 点开才展开',
        (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: SettingsPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      // 后端 URL 输入框、代理主机/端口输入框都已去掉.
      expect(find.byType(TextField), findsNothing);
      // 代理启用开关已去掉, 只剩「最近查询保存」一个开关.
      expect(find.byType(SwitchListTile), findsOneWidget);
      // 语言栏默认收起: 非当前语言的选项不可见.
      expect(find.byType(ExpansionTile), findsOneWidget);
      expect(find.text('日本語'), findsNothing);
      await tester.tap(find.byType(ExpansionTile));
      await tester.pumpAndSettle();
      expect(find.text('日本語'), findsWidgets);
      // 启动时代理探测的 10 秒预算 Timer 还在跑, 测试结束前先放完,
      // 否则测试框架在 dispose 后报 "Timer is still pending".
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('搜索页最近列表头像 (v1.4.12)', () {
    testWidgets('带卡面的条目渲染 CardAvatar, 无灰色占位人头',
        (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      state.recentSearches = ['Alice#1111|$_cardUuid', 'Bob#2222'];
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Alice#1111'), findsOneWidget);
      expect(find.text('Bob#2222'), findsOneWidget);
      expect(find.byType(CardAvatar), findsWidgets);
      // 旧的灰色占位人头 (CircleAvatar + person 图标) 已去掉.
      expect(find.byIcon(Icons.person), findsNothing);
      // 启动时代理探测的 10 秒预算 Timer 还在跑, 测试结束前先放完,
      // 否则测试框架在 dispose 后报 "Timer is still pending".
      await tester.pump(const Duration(seconds: 11));
    });
  });
}
