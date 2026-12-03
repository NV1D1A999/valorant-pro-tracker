// v1.4.5 测试:
// (a) fetchPlayerPage: by-puuid 优先, 守卫 403/404 时回退 name+tag,
//     且不写共享 AppState;
// (b) 好友刷新缓存 + 错峰: TTL 窗口内重复刷新不发请求,
//     逐个刷新顺序进行不并行突发, TTL 过期后重新拉取.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

/// puuid -> Riot ID (测试用映射).
const _byPuuid = {
  'puuid-alice': ('Alice', '1111'),
  'puuid-bob': ('Bob', '2222'),
  'puuid-carol': ('Carol', '3333'),
};

String _accountBody(String name, String tag, String puuid) =>
    jsonEncode({
      'data': {
        'status': 200,
        'data': {
          'name': name,
          'tag': tag,
          'puuid': puuid,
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

String _matchesBody() => jsonEncode({
      'data': {'status': 200, 'data': []},
    });

/// 后端 /api/v1/query 的 Mock: 按 endpoint 分发, 记录调用顺序与并发数.
/// [byPuuidForbidden] 为 true 时 by-puuid-account 返回 403
/// (模拟 COMPLETED_LOOKUP_REQUIRED 守卫拒绝).
class _BackendMock {
  final bool byPuuidForbidden;
  final Duration delay;
  final List<String> log = [];
  var inFlight = 0;
  var maxInFlight = 0;

  _BackendMock({this.byPuuidForbidden = false, this.delay = Duration.zero});

  Future<http.Response> handler(http.Request req) async {
    if (req.url.path != '/api/v1/query') {
      return http.Response('{}', 404);
    }
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    try {
      if (delay > Duration.zero) await Future.delayed(delay);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final endpoint = body['endpoint'] as String? ?? '';
      switch (endpoint) {
        case 'by-puuid-account':
          final puuid = body['puuid'] as String? ?? '';
          if (byPuuidForbidden) {
            log.add('by-puuid-account:403');
            return http.Response(
                jsonEncode({'error': 'COMPLETED_LOOKUP_REQUIRED'}), 403,
                headers: {'content-type': 'application/json'});
          }
          final id = _byPuuid[puuid];
          if (id == null) return http.Response('{}', 404);
          log.add('by-puuid-account:$puuid');
          return http.Response(
              _accountBody(id.$1, id.$2, puuid), 200,
              headers: {'content-type': 'application/json'});
        case 'by-puuid-mmr':
          log.add('by-puuid-mmr:${body['puuid']}');
          return http.Response(_mmrBody(), 200,
              headers: {'content-type': 'application/json'});
        case 'by-puuid-matches':
          log.add('by-puuid-matches:${body['puuid']}');
          return http.Response(_matchesBody(), 200,
              headers: {'content-type': 'application/json'});
        case 'account':
          final name = body['riotName'] as String? ?? '';
          final tag = body['riotTag'] as String? ?? '';
          log.add('account:$name#$tag');
          final puuid = _byPuuid.entries
              .firstWhere((e) => e.value.$1 == name && e.value.$2 == tag,
                  orElse: () => const MapEntry('puuid-unknown', ('?', '?')))
              .key;
          return http.Response(_accountBody(name, tag, puuid), 200,
              headers: {'content-type': 'application/json'});
        case 'mmr':
          log.add('mmr:${body['riotName']}#${body['riotTag']}');
          return http.Response(_mmrBody(), 200,
              headers: {'content-type': 'application/json'});
        case 'matches':
          log.add('matches:${body['riotName']}#${body['riotTag']}');
          return http.Response(_matchesBody(), 200,
              headers: {'content-type': 'application/json'});
        default:
          return http.Response('{}', 404);
      }
    } finally {
      inFlight--;
    }
  }
}

Future<(AppState, SharedPreferences, _BackendMock)> _stateWithFriends(
  List<String> friends, {
  bool byPuuidForbidden = false,
  Duration delay = Duration.zero,
}) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
    'friends_riot_ids': friends,
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.backendLoggedIn, true);
  expect(state.friends, friends);
  final mock = _BackendMock(
      byPuuidForbidden: byPuuidForbidden, delay: delay);
  state.testHttpClient = MockClient(mock.handler);
  return (state, prefs, mock);
}

void main() {
  group('AppState.fetchPlayerPage (by-puuid 优先 + 回退)', () {
    test('by-puuid 成功: 只走 by-puuid 端点, 不走 name+tag, 不写共享档案',
        () async {
      final (state, prefs, mock) =
          await _stateWithFriends(['Alice#1111']);
      final data = await state.fetchPlayerPage(
        const PlayerIdentity(puuid: 'puuid-alice', name: 'Alice', tag: '1111'),
        'ap',
        prefs,
      );
      expect(data.profile.riotId, 'Alice#1111');
      expect(data.profile.puuid, 'puuid-alice');
      expect(mock.log, [
        'by-puuid-account:puuid-alice',
        'by-puuid-mmr:puuid-alice',
        'by-puuid-matches:puuid-alice',
      ]);
      // 每页数据自持: 共享档案未被写入.
      expect(state.profile, isNull);
      expect(state.matches, isEmpty);
    });

    test('by-puuid 403 -> 回退 name+tag 轻量路径, 仍成功', () async {
      final (state, prefs, mock) = await _stateWithFriends(
        ['Alice#1111'],
        byPuuidForbidden: true,
      );
      final data = await state.fetchPlayerPage(
        const PlayerIdentity(puuid: 'puuid-alice', name: 'Alice', tag: '1111'),
        'ap',
        prefs,
      );
      expect(data.profile.riotId, 'Alice#1111');
      expect(data.profile.puuid, 'puuid-alice');
      expect(mock.log, [
        'by-puuid-account:403',
        'account:Alice#1111',
        'mmr:Alice#1111',
        'matches:Alice#1111',
      ]);
      expect(state.profile, isNull);
    });

    test('无 puuid 时直接走 name+tag 轻量路径', () async {
      final (state, prefs, mock) =
          await _stateWithFriends(['Bob#2222']);
      final data = await state.fetchPlayerPage(
        const PlayerIdentity(name: 'Bob', tag: '2222'),
        'ap',
        prefs,
      );
      expect(data.profile.riotId, 'Bob#2222');
      expect(mock.log, [
        'account:Bob#2222',
        'mmr:Bob#2222',
        'matches:Bob#2222',
      ]);
    });
  });

  group('好友刷新缓存 + 错峰', () {
    test('TTL 窗口内第二次刷新复用缓存, 不发请求', () async {
      final (state, _, mock) = await _stateWithFriends(
        ['Alice#1111', 'Bob#2222'],
      );
      await state.refreshFriendsSequentially(
        state.friends,
        gap: const Duration(milliseconds: 1),
      );
      expect(mock.log.length, 6); // 2 人 × 3 次附属调用
      expect(state.cachedLightProfile('Alice#1111')?.profile.riotId,
          'Alice#1111');
      expect(state.cachedLightProfile('Bob#2222')?.profile.riotId,
          'Bob#2222');
      // 窗口内再刷新: 0 次新请求.
      await state.refreshFriendsSequentially(
        state.friends,
        gap: const Duration(milliseconds: 1),
      );
      expect(mock.log.length, 6);
      // 同一 Riot ID 并发调用共用在途 Future, 也不重复发请求.
      mock.log.clear();
      await Future.wait([
        state.fetchLightProfile('Alice#1111'),
        state.fetchLightProfile('Alice#1111'),
      ]);
      expect(mock.log, isEmpty);
    });

    test('逐个刷新顺序进行, 不并行突发 (最大并发为 1)', () async {
      final (state, _, mock) = await _stateWithFriends(
        ['Alice#1111', 'Bob#2222', 'Carol#3333'],
        delay: const Duration(milliseconds: 30),
      );
      await state.refreshFriendsSequentially(
        state.friends,
        gap: const Duration(milliseconds: 1),
      );
      expect(mock.log.length, 9); // 3 人 × 3 次
      expect(mock.maxInFlight, 1);
      // 顺序: 先拉完 Alice 的 3 次, 再 Bob, 再 Carol (不交叉).
      expect(mock.log, [
        'account:Alice#1111',
        'mmr:Alice#1111',
        'matches:Alice#1111',
        'account:Bob#2222',
        'mmr:Bob#2222',
        'matches:Bob#2222',
        'account:Carol#3333',
        'mmr:Carol#3333',
        'matches:Carol#3333',
      ]);
      expect(state.friendsRefreshing, false);
    });

    test('TTL 过期后重新拉取, 未过期的仍用缓存', () async {
      final (state, _, mock) = await _stateWithFriends(
        ['Alice#1111', 'Bob#2222'],
      );
      await state.refreshFriendsSequentially(
        state.friends,
        gap: const Duration(milliseconds: 1),
      );
      expect(mock.log.length, 6);
      // 只让 Alice 的缓存过期.
      state.expireLightProfileCacheForTest('Alice#1111');
      expect(state.cachedLightProfile('Alice#1111'), isNull);
      expect(state.cachedLightProfile('Bob#2222'), isNotNull);
      mock.log.clear();
      await state.refreshFriendsSequentially(
        state.friends,
        gap: const Duration(milliseconds: 1),
      );
      // 只有 Alice 重新拉了 3 次, Bob 仍用缓存.
      expect(mock.log, [
        'account:Alice#1111',
        'mmr:Alice#1111',
        'matches:Alice#1111',
      ]);
    });
  });
}
