// v2.0.1: 无卡面的旧最近条目后台补卡面, 原位更新, 不改顺序, 不阻塞列表.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';
const _cardUuid = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';

Future<http.Response> _handler(http.Request req) async {
  if (req.url.path != '/api/v1/query') {
    return http.Response('{}', 404);
  }
  final body = jsonDecode(req.body) as Map<String, dynamic>;
  switch (body['endpoint'] as String? ?? '') {
    case 'account':
      return http.Response(
          jsonEncode({
            'data': {
              'status': 200,
              'data': {
                'name': body['riotName'],
                'tag': body['riotTag'],
                'puuid': 'puuid-alice',
                'account_level': 100,
                'card': _cardUuid,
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
                'current_data': {
                  'currenttier': 24,
                  'ranking_in_tier': 50,
                  'elo': 1000,
                },
                'highest_rank': {'tier': 24, 'season': 's1'},
                'by_season': {},
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'});
    case 'matches':
      return http.Response(
          jsonEncode({
            'data': {'status': 200, 'data': []},
          }),
          200,
          headers: {'content-type': 'application/json'});
    default:
      return http.Response('{}', 404);
  }
}

void main() {
  test('原位更新卡面: 只换卡面, 不改顺序, 持久化', () async {
    SharedPreferences.setMockInitialValues({
      'recent_searches': ['Alice#1111', 'Bob#2222|card-old'],
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    expect(state.recentSearches, ['Alice#1111', 'Bob#2222|card-old']);

    state.updateRecentCardForTest('Alice#1111', _cardUuid, prefs);
    expect(state.recentSearches,
        ['Alice#1111|$_cardUuid', 'Bob#2222|card-old']);
    expect(prefs.getStringList('recent_searches'),
        ['Alice#1111|$_cardUuid', 'Bob#2222|card-old']);
    // 不存在的条目不改动.
    state.updateRecentCardForTest('Nobody#0000', _cardUuid, prefs);
    expect(state.recentSearches,
        ['Alice#1111|$_cardUuid', 'Bob#2222|card-old']);
  });

  test('fetchRecentCard: 无卡面旧条目后台补卡面, 已有卡面的不动', () async {
    SharedPreferences.setMockInitialValues({
      'backend_base_url': _base,
      'backend_user_token': 'tok-1',
      'backend_refresh_token': 'ref-1',
      'backend_user_email': 'a@qq.com',
      'recent_searches': ['Alice#1111', 'Bob#2222|card-old'],
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    expect(state.backendLoggedIn, true);
    state.testHttpClient = MockClient(_handler);

    await state.fetchRecentCard('Alice#1111', prefs);
    expect(state.recentSearches,
        ['Alice#1111|$_cardUuid', 'Bob#2222|card-old']);

    // 已有卡面的条目不发请求 (第二次调用直接返回).
    await state.fetchRecentCard('Bob#2222', prefs);
    expect(state.recentSearches,
        ['Alice#1111|$_cardUuid', 'Bob#2222|card-old']);
  });

  test('fetchRecentCard: 未登录时不发请求, 不报错', () async {
    SharedPreferences.setMockInitialValues({
      'recent_searches': ['Alice#1111'],
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    expect(state.backendLoggedIn, false);
    state.testHttpClient = MockClient(_handler);
    await state.fetchRecentCard('Alice#1111', prefs);
    expect(state.recentSearches, ['Alice#1111']);
  });
}
