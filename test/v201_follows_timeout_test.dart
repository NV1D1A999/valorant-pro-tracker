// v2.0.1: 关注行拉取失败不再永远停在「载入中」.
// 拉取失败 -> 行级错误 (lightProfileError) + 重试; 单次拉取封顶 45 秒.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

String _accountBody(String name, String tag) => jsonEncode({
      'data': {
        'status': 200,
        'data': {
          'name': name,
          'tag': tag,
          'puuid': 'puuid-$name',
          'account_level': 100,
        },
      },
    });

String _mmrBody() => jsonEncode({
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
    });

class _FailingMock {
  var failAccount = true;

  Future<http.Response> handler(http.Request req) async {
    if (req.url.path != '/api/v1/query') {
      return http.Response('{}', 404);
    }
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    switch (body['endpoint'] as String? ?? '') {
      case 'account':
        if (failAccount) {
          return http.Response(
              jsonEncode({'error': 'UPSTREAM_ERROR'}), 500,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(
            _accountBody(body['riotName'] as String? ?? '',
                body['riotTag'] as String? ?? ''),
            200,
            headers: {'content-type': 'application/json'});
      case 'mmr':
        return http.Response(_mmrBody(), 200,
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
}

void main() {
  test('单次轻量拉取封顶 45 秒 (不会无限挂起)', () {
    expect(AppState.lightProfileTimeout, const Duration(seconds: 45));
  });

  test('拉取失败: 刷新完成不卡住, 行记失败, 重试成功后清除失败', () async {
    SharedPreferences.setMockInitialValues({
      'backend_base_url': _base,
      'backend_user_token': 'tok-1',
      'backend_refresh_token': 'ref-1',
      'backend_user_email': 'a@qq.com',
      'friends_riot_ids': ['Alice#1111'],
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    expect(state.backendLoggedIn, true);
    final mock = _FailingMock();
    state.testHttpClient = MockClient(mock.handler);

    await state.refreshFriendsSequentially(['Alice#1111']);
    // 刷新结束, 不再是刷新中 / 加载中 (之前会一直停在载入中).
    expect(state.friendsRefreshing, false);
    expect(state.isLightProfileLoading('Alice#1111'), false);
    expect(state.cachedLightProfile('Alice#1111'), isNull);
    expect(state.lightProfileError('Alice#1111'), 'followLoadFailed');

    // 后端恢复后点重试: 成功拉取, 失败清除.
    mock.failAccount = false;
    await state.retryLightProfile('Alice#1111');
    expect(state.lightProfileError('Alice#1111'), isNull);
    expect(state.cachedLightProfile('Alice#1111'), isNotNull);
    expect(state.cachedLightProfile('Alice#1111')!.profile.name, 'Alice');
  });
}
