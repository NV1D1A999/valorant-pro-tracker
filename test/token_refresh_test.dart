// Token 自动刷新测试 (v1.4.1).
//
// 覆盖: 后端 access token 15 分钟过期后, 后端认证请求收到 401 时
// 自动调 POST /api/v1/auth/refresh 换新 Token 重试一次;
// 刷新失败 (refresh token 被撤销/过期) 时清本地登录态, 不循环重试.
// MockClient 拦截全部请求, 不发真实请求.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/auth_api.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

/// 完整查询 200 响应 (与 network_test 的后端聚合格式一致).
String _completeOk() => jsonEncode({
      'data': {
        'account': {
          'status': 200,
          'data': {
            'name': 'KiasaaToT',
            'tag': 'impig',
            'puuid': 'test-puuid',
            'account_level': 523,
          },
        },
        'mmr': null,
        'matches': {'status': 200, 'data': []},
        'mmrUnavailable': true,
      },
      'cached': false,
      'membership': {
        'plan': 'free',
        'queriesUsedToday': 1,
        'queriesRemainingToday': 4,
        'dailyLimit': 5,
      },
    });

/// 后端代理账号查询 200 响应 (Henrik 响应体包在 data 里).
String _accountOk() => jsonEncode({
      'data': {
        'status': 200,
        'data': {
          'name': 'KiasaaToT',
          'tag': 'impig',
          'puuid': 'test-puuid',
          'account_level': 523,
        },
      },
    });

http.Response _unauthorized() => http.Response(
    jsonEncode({'error': 'UNAUTHORIZED', 'message': 'Token expired'}),
    401,
    headers: {'content-type': 'application/json'});

void main() {
  group('AuthApi: 401 自动刷新 (fetchSessions)', () {
    test('401 -> 刷新成功 -> 重试成功, 第二次请求带新 Token', () async {
      var hookCalls = 0;
      final seenTokens = <String>[];
      final api = AuthApi(
        backendBaseUrl: _base,
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/users/me/sessions') {
            seenTokens.add(
                req.headers['Authorization'] ?? '');
            if (seenTokens.length == 1) return _unauthorized();
            return http.Response(
                jsonEncode({
                  'sessions': [
                    {
                      'id': 's1',
                      'deviceName': 'OPPO Reno9 Pro',
                      'deviceType': 'android',
                      'deviceId': 'dev-1',
                      'lastSeenAt': '2026-12-03T10:00:00Z',
                      'current': true
                    }
                  ]
                }),
                200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        }),
        onRefreshToken: () async {
          hookCalls++;
          return 'fresh-token';
        },
      );
      final list = await api.fetchSessions('old-token');
      expect(list.length, 1);
      expect(list[0].id, 's1');
      expect(hookCalls, 1);
      expect(seenTokens, ['Bearer old-token', 'Bearer fresh-token']);
      api.dispose();
    });

    test('401 -> 刷新失败 (返回 null) -> 原样抛 401, 只发一次请求', () async {
      var hookCalls = 0;
      var sessionCalls = 0;
      final api = AuthApi(
        backendBaseUrl: _base,
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/users/me/sessions') {
            sessionCalls++;
            return _unauthorized();
          }
          return http.Response('{}', 404);
        }),
        onRefreshToken: () async {
          hookCalls++;
          return null;
        },
      );
      AuthException? err;
      try {
        await api.fetchSessions('old-token');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.statusCode, 401);
      expect(hookCalls, 1);
      expect(sessionCalls, 1); // 不重试, 不循环
      api.dispose();
    });

    test('401 -> 刷新成功但重试仍 401 -> 抛 401, 刷新只调一次', () async {
      var hookCalls = 0;
      var sessionCalls = 0;
      final api = AuthApi(
        backendBaseUrl: _base,
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/users/me/sessions') {
            sessionCalls++;
            return _unauthorized();
          }
          return http.Response('{}', 404);
        }),
        onRefreshToken: () async {
          hookCalls++;
          return 'fresh-token';
        },
      );
      AuthException? err;
      try {
        await api.fetchSessions('old-token');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.statusCode, 401);
      expect(hookCalls, 1);
      expect(sessionCalls, 2); // 原请求 + 一次重试, 不再继续
      api.dispose();
    });

    test('非 401 (403) 不触发刷新, 直接抛原错', () async {
      var hookCalls = 0;
      final api = AuthApi(
        backendBaseUrl: _base,
        client: MockClient((_) async => http.Response(
            jsonEncode({'error': 'FORBIDDEN', 'message': 'No access'}),
            403,
            headers: {'content-type': 'application/json'})),
        onRefreshToken: () async {
          hookCalls++;
          return 'fresh-token';
        },
      );
      AuthException? err;
      try {
        await api.fetchSessions('old-token');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.statusCode, 403);
      expect(hookCalls, 0);
      api.dispose();
    });

    test('未注入 onRefreshToken 时 401 直接抛, 不刷新', () async {
      final api = AuthApi(
        backendBaseUrl: _base,
        client: MockClient((_) async => _unauthorized()),
      );
      AuthException? err;
      try {
        await api.fetchSessions('old-token');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.statusCode, 401);
      api.dispose();
    });
  });

  group('HenrikApi: 401 自动刷新 (后端代理)', () {
    test('完整查询 401 -> 刷新成功 -> 重试成功', () async {
      var hookCalls = 0;
      final seenTokens = <String>[];
      final api = HenrikApi(
        apiKey: null,
        backendBaseUrl: _base,
        backendToken: 'old-token',
        client: MockClient((req) async {
          expect(req.url.path, '/api/v1/query/complete');
          seenTokens.add(req.headers['Authorization'] ?? '');
          if (seenTokens.length == 1) return _unauthorized();
          return http.Response(_completeOk(), 200,
              headers: {'content-type': 'application/json'});
        }),
        onRefreshToken: () async {
          hookCalls++;
          return 'fresh-token';
        },
      );
      final result = await api.lookupComplete('KiasaaToT', 'impig', 'ap');
      expect(result.profile.riotId, 'KiasaaToT#impig');
      expect(result.quota?.remaining, 4);
      expect(hookCalls, 1);
      expect(seenTokens, ['Bearer old-token', 'Bearer fresh-token']);
      api.dispose();
    });

    test('完整查询 401 -> 刷新失败 -> 抛 unauthorized, 只发一次查询',
        () async {
      var hookCalls = 0;
      var queryCalls = 0;
      final api = HenrikApi(
        apiKey: null,
        backendBaseUrl: _base,
        backendToken: 'old-token',
        client: MockClient((req) async {
          queryCalls++;
          return _unauthorized();
        }),
        onRefreshToken: () async {
          hookCalls++;
          return null;
        },
      );
      await expectLater(
        api.lookupComplete('KiasaaToT', 'impig', 'ap'),
        throwsA(isA<HenrikException>().having(
            (e) => e.kind, 'kind', HenrikErrorKind.unauthorized)),
      );
      expect(hookCalls, 1);
      expect(queryCalls, 1); // 不重试, 不循环
      api.dispose();
    });

    test('代理账号查询 401 -> 刷新成功 -> 重试成功', () async {
      var hookCalls = 0;
      final seenTokens = <String>[];
      final api = HenrikApi(
        apiKey: null,
        backendBaseUrl: _base,
        backendToken: 'old-token',
        client: MockClient((req) async {
          expect(req.url.path, '/api/v1/query');
          seenTokens.add(req.headers['Authorization'] ?? '');
          if (seenTokens.length == 1) return _unauthorized();
          return http.Response(_accountOk(), 200,
              headers: {'content-type': 'application/json'});
        }),
        onRefreshToken: () async {
          hookCalls++;
          return 'fresh-token';
        },
      );
      final prof = await api.getAccount('KiasaaToT', 'impig');
      expect(prof.name, 'KiasaaToT');
      expect(prof.accountLevel, 523);
      expect(hookCalls, 1);
      expect(seenTokens, ['Bearer old-token', 'Bearer fresh-token']);
      api.dispose();
    });
  });

  group('AppState: 刷新后新 Token 立即持久化, 刷新失败清登录态', () {
    Future<(AppState, SharedPreferences)> stateWithTokens() async {
      SharedPreferences.setMockInitialValues({
        'backend_base_url': _base,
        'backend_user_token': 'old-token',
        'backend_refresh_token': 'ref-1',
        'backend_user_email': 'a@qq.com',
      });
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      expect(state.backendLoggedIn, true);
      return (state, prefs);
    }

    test('查询 401 -> 刷新成功 -> 查询成功, 新 Token 已保存到本地', () async {
      final (state, prefs) = await stateWithTokens();
      var queryCalls = 0;
      var refreshCalls = 0;
      state.testHttpClient = MockClient((req) async {
        if (req.url.path == '/api/v1/auth/refresh') {
          refreshCalls++;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['refreshToken'], 'ref-1');
          return http.Response(
              jsonEncode({'accessToken': 'fresh-token'}), 200,
              headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/v1/query/complete') {
          queryCalls++;
          final auth = req.headers['Authorization'] ?? '';
          if (auth == 'Bearer old-token') return _unauthorized();
          expect(auth, 'Bearer fresh-token');
          return http.Response(_completeOk(), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
      expect(ok, true);
      expect(state.profile?.riotId, 'KiasaaToT#impig');
      expect(state.backendToken, 'fresh-token');
      expect(prefs.getString('backend_user_token'), 'fresh-token');
      expect(state.refreshToken, 'ref-1'); // refresh token 本身不变
      expect(refreshCalls, 1);
      expect(queryCalls, 2);
    });

    test('查询 401 -> 刷新也 401 -> 登录态清空, 不循环重试', () async {
      final (state, prefs) = await stateWithTokens();
      var queryCalls = 0;
      var refreshCalls = 0;
      state.testHttpClient = MockClient((req) async {
        if (req.url.path == '/api/v1/auth/refresh') {
          refreshCalls++;
          return _unauthorized();
        }
        if (req.url.path == '/api/v1/query/complete') {
          queryCalls++;
          return _unauthorized();
        }
        return http.Response('{}', 404);
      });
      final ok = await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
      expect(ok, false);
      expect(state.lastError?.kind, HenrikErrorKind.unauthorized);
      // 登录态已清空: 界面按原有 401 逻辑显示「后段登入已过期」.
      expect(state.backendToken, isNull);
      expect(state.refreshToken, isNull);
      expect(state.currentEmail, isNull);
      expect(state.backendLoggedIn, false);
      expect(prefs.getString('backend_user_token'), isNull);
      expect(prefs.getString('backend_refresh_token'), isNull);
      expect(queryCalls, 1); // 只发一次查询, 不循环
      expect(refreshCalls, 1); // 只刷新一次
    });
  });
}
