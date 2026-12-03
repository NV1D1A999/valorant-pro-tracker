// v1.4.8 阶段 4 测试: 关注以后端 /me/follows 为准.
// (a) Follow.fromJson 解析; (b) HenrikApi 三个关注方法 (MockClient);
// (c) AppState.syncFollows: 以后端列表为准 + 本机独有行推上去 +
//     增删走后端 + 数据更新时间取自轻量档案缓存时间;
// (d) 跳转再验: 从关注行 (后端 puuid) 进个人页, 拿到的是该关注的
//     档案, 不是当前登录用户的.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

/// Mock JSON 响应 (必须用 Response.bytes + utf-8 头: http.Response(String)
/// 会把非 ASCII 体按 latin1 解码, 中文会乱码导致 jsonDecode 失败.
http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

HenrikApi _api(MockClient client, {String? token}) => HenrikApi(
      apiKey: null,
      backendBaseUrl: _base,
      backendToken: token ?? 'tok-1',
      client: client,
    );

void main() {
  group('Follow.fromJson', () {
    test('全部字段解析; puuid 缺失为 null; affinity 缺省 ap', () {
      final f = Follow.fromJson({
        'id': 'f1',
        'riotName': 'TenZ',
        'riotTag': 'SEN',
        'affinity': 'na',
        'puuid': 'puuid-tenz',
        'createdAt': '2026-12-04T05:00:00.000Z',
        'updatedAt': '2026-12-04T05:00:00.000Z',
      });
      expect(f.id, 'f1');
      expect(f.riotId, 'TenZ#SEN');
      expect(f.affinity, 'na');
      expect(f.puuid, 'puuid-tenz');
      expect(f.createdAt, isNotNull);

      final g = Follow.fromJson({'id': 'f2', 'riotName': 'A', 'riotTag': 'B'});
      expect(g.puuid, isNull);
      expect(g.affinity, 'ap');
      expect(g.createdAt, isNull);
    });
  });

  group('HenrikApi follows 方法', () {
    test('fetchFollows: 200 解析列表; 未登录返回 null; 500 返回 null', () async {
      final okClient = MockClient((req) async {
        expect(req.url.path, '/api/v1/users/me/follows');
        expect(req.method, 'GET');
        return _json({
          'follows': [
            {
              'id': 'f1',
              'riotName': 'TenZ',
              'riotTag': 'SEN',
              'affinity': 'na',
              'puuid': null,
              'createdAt': '2026-12-04T05:00:00.000Z',
              'updatedAt': '2026-12-04T05:00:00.000Z',
            },
          ],
        });
      });
      final rows = await _api(okClient).fetchFollows();
      expect(rows, isNotNull);
      expect(rows!.length, 1);
      expect(rows.first.riotId, 'TenZ#SEN');

      // 未登录 (无 token): 不发请求, 直接 null.
      final noToken = HenrikApi(
          apiKey: null, backendBaseUrl: _base, client: okClient);
      expect(await noToken.fetchFollows(), isNull);

      final errClient = MockClient((_) async => _json({'error': 'x'}, 500));
      expect(await _api(errClient).fetchFollows(), isNull);
    });

    test('addFollow: 201 返回行; 重复 200 同样返回行; 400 抛错', () async {
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        if (body['riotTag'] == '') {
          return _json({'error': 'VALIDATION_ERROR'}, 400);
        }
        final dup = body['riotName'] == 'TenZ';
        return _json({
          'follow': {
            'id': 'f1',
            'riotName': body['riotName'],
            'riotTag': body['riotTag'],
            'affinity': body['affinity'],
            'puuid': null,
            'createdAt': '2026-12-04T05:00:00.000Z',
            'updatedAt': '2026-12-04T05:00:00.000Z',
          },
          'duplicate': dup,
        }, dup ? 200 : 201);
      });
      final api = _api(client);
      final added = await api.addFollow(
          riotName: 'TenZ', riotTag: 'SEN', affinity: 'na');
      expect(added.id, 'f1');
      final added2 = await api.addFollow(
          riotName: 'TenZ', riotTag: 'SEN', affinity: 'na');
      expect(added2.id, 'f1');
      expect(
        () async => api.addFollow(riotName: 'X', riotTag: ''),
        throwsA(isA<HenrikException>()),
      );
    });

    test('removeFollow: 200 返回 true; 404 返回 false 不抛错', () async {
      final client = MockClient((req) async {
        if (req.url.pathSegments.last == 'f-gone') {
          return _json({'error': 'NOT_FOUND'}, 404);
        }
        return _json({'ok': true});
      });
      final api = _api(client);
      expect(await api.removeFollow('f1'), true);
      expect(await api.removeFollow('f-gone'), false);
    });
  });

  group('AppState.syncFollows (后端为准)', () {
    late List<Map<String, dynamic>> serverRows;
    late List<String> calls;
    int seq = 0;

    MockClient mockClient() {
      return MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/v1/users/me/follows' && req.method == 'GET') {
          calls.add('GET');
          return _json({'follows': serverRows});
        }
        if (path == '/api/v1/users/me/follows' && req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final name = body['riotName'] as String;
          final tag = body['riotTag'] as String;
          final aff = body['affinity'] as String? ?? 'ap';
          final dup = serverRows.any((r) =>
              (r['riotName'] as String).toLowerCase() == name.toLowerCase() &&
              (r['riotTag'] as String).toLowerCase() == tag.toLowerCase() &&
              r['affinity'] == aff);
          if (dup) {
            final row = serverRows.firstWhere((r) =>
                (r['riotName'] as String).toLowerCase() ==
                    name.toLowerCase() &&
                (r['riotTag'] as String).toLowerCase() ==
                    tag.toLowerCase() &&
                r['affinity'] == aff);
            calls.add('POST-dup');
            return _json({'follow': row, 'duplicate': true}, 200);
          }
          final row = {
            'id': 'f-${++seq}',
            'riotName': name,
            'riotTag': tag,
            'affinity': aff,
            'puuid': body['puuid'],
            'createdAt': '2026-12-04T05:00:00.000Z',
            'updatedAt': '2026-12-04T05:00:00.000Z',
          };
          serverRows.add(row);
          calls.add('POST');
          return _json({'follow': row, 'duplicate': false}, 201);
        }
        if (path.startsWith('/api/v1/users/me/follows/') &&
            req.method == 'DELETE') {
          final id = path.split('/').last;
          final before = serverRows.length;
          serverRows.removeWhere((r) => r['id'] == id);
          calls.add('DELETE:$id');
          if (serverRows.length == before) {
            return _json({'error': 'NOT_FOUND'}, 404);
          }
          return _json({'ok': true});
        }
        if (path == '/api/v1/query') {
          // 跳转再验: by-puuid 轻量档案 (Bob).
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['endpoint'] == 'by-puuid-account') {
            return _json({
              'data': {
                'status': 200,
                'data': {
                  'name': 'Bob',
                  'tag': '2222',
                  'puuid': 'puuid-bob',
                  'account_level': 88,
                },
              },
            });
          }
          if (body['endpoint'] == 'by-puuid-mmr') {
            return _json({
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
          }
          if (body['endpoint'] == 'by-puuid-matches') {
            return _json({
              'data': {'status': 200, 'data': []},
            });
          }
        }
        return http.Response('not found', 404);
      });
    }

    Future<(AppState, SharedPreferences)> stateWith(
        List<String> localFriends) async {
      serverRows = [
        {
          'id': 'f-bob',
          'riotName': 'Bob',
          'riotTag': '2222',
          'affinity': 'na',
          'puuid': 'puuid-bob',
          'createdAt': '2026-12-04T05:00:00.000Z',
          'updatedAt': '2026-12-04T05:00:00.000Z',
        },
      ];
      calls = [];
      seq = 100;
      SharedPreferences.setMockInitialValues({
        'backend_base_url': _base,
        'backend_user_token': 'tok-1',
        'backend_refresh_token': 'ref-1',
        'backend_user_email': 'a@qq.com',
        'friends_riot_ids': localFriends,
      });
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      expect(state.backendLoggedIn, true);
      state.testHttpClient = mockClient();
      return (state, prefs);
    }

    test('同步以后端为准, 本机独有行推上去, 顺序为后端在前', () async {
      final (state, prefs) = await stateWith(['Alice#1111']);
      expect(state.friends, ['Alice#1111']);
      final ok = await state.syncFollows();
      expect(ok, true);
      // 后端 Bob 在前, 本机独有的 Alice 被推上去后追加在后.
      expect(state.friends, ['Bob#2222', 'Alice#1111']);
      expect(state.followRowFor('Bob#2222')?.puuid, 'puuid-bob');
      expect(state.followRowFor('Bob#2222')?.affinity, 'na');
      expect(state.followRowFor('alice#1111'), isNotNull);
      // 本机缓存同步更新 (离线时照常用).
      expect(prefs.getStringList('friends_riot_ids'),
          ['Bob#2222', 'Alice#1111']);
      expect(calls, contains('GET'));
      expect(calls, contains('POST'));
    });

    test('增删走后端; 重复添加不重复; 数据更新时间取自缓存时间', () async {
      final (state, prefs) = await stateWith(['Bob#2222']);
      expect(await state.syncFollows(), true);
      expect(state.friends, ['Bob#2222']);

      // 从未拉取轻量档案: 数据更新时间为空 (不编造).
      expect(state.lightProfileCachedAt('Bob#2222'), isNull);

      expect(await state.addFriend('Carol#3333', prefs), true);
      expect(state.friends, ['Bob#2222', 'Carol#3333']);
      // 大小写不同的重复添加: 后端幂等, 列表不重复.
      expect(await state.addFriend('carol#3333', prefs), true);
      expect(state.friends, ['Bob#2222', 'Carol#3333']);

      await state.removeFriend('Bob#2222', prefs);
      expect(state.friends, ['Carol#3333']);
      expect(state.followRowFor('Bob#2222'), isNull);
      // 本机缓存同步更新.
      expect(prefs.getStringList('friends_riot_ids'), ['Carol#3333']);
      expect(calls, contains('DELETE:f-bob'));
    });

    test('未登录时同步返回 false, 本机列表不动', () async {
      final (state, _) = await stateWith(['Alice#1111']);
      state.backendToken = null;
      expect(state.backendLoggedIn, false);
      expect(await state.syncFollows(), false);
      expect(state.friends, ['Alice#1111']);
    });

    test('跳转再验: 从关注行 puuid 进个人页, 拿到的是该关注的档案',
        () async {
      final (state, prefs) = await stateWith(['Bob#2222']);
      expect(await state.syncFollows(), true);
      final row = state.followRowFor('Bob#2222');
      expect(row?.puuid, 'puuid-bob');
      final page = await state.fetchPlayerPage(
        PlayerIdentity(
            puuid: row!.puuid, name: row.riotName, tag: row.riotTag),
        'na',
        prefs,
      );
      expect(page.profile.riotId, 'Bob#2222');
      expect(page.profile.puuid, 'puuid-bob');
      // 每页数据自持: 共享档案未被写入 (不串人).
      expect(state.profile, isNull);
    });
  });
}
