// H1 测试 (2.0.0): 登录态改密码、删除账号、查询记录页、收藏同步.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/change_password_page.dart';
import 'package:valorant_pro_tracker/pages/privacy_settings_page.dart';
import 'package:valorant_pro_tracker/pages/query_history_page.dart';
import 'package:valorant_pro_tracker/services/auth_api.dart';
import 'package:valorant_pro_tracker/services/auth_models.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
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

AuthApi _authApi(MockClient client) => AuthApi(
      backendBaseUrl: _base,
      client: client,
    );

HenrikApi _api(MockClient client, {String? token}) => HenrikApi(
      apiKey: null,
      backendBaseUrl: _base,
      backendToken: token ?? 'tok-1',
      client: client,
    );

Future<(AppState, SharedPreferences)> _stateWith(
    MockClient client, Map<String, Object> initial) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
    ...initial,
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  state.testHttpClient = client;
  return (state, prefs);
}

void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'),
            (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform, (_) async => null);
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('QueryHistoryItem.fromJson / Follow.fromJson (H1)', () {
    test('查询记录解析; Follow isFavorite 缺省 false', () {
      final item = QueryHistoryItem.fromJson({
        'id': 'q1',
        'riotName': 'TenZ',
        'riotTag': 'SEN',
        'affinity': 'na',
        'createdAt': '2026-12-04T05:00:00.000Z',
        'cached': false,
        'charged': true,
      });
      expect(item.riotId, 'TenZ#SEN');
      expect(item.cached, isFalse);
      expect(item.charged, isTrue);
      expect(item.createdAt, isNotNull);

      final f = Follow.fromJson({
        'id': 'f1',
        'riotName': 'TenZ',
        'riotTag': 'SEN',
        'affinity': 'na',
      });
      expect(f.isFavorite, isFalse);
      final g = Follow.fromJson({
        'id': 'f2',
        'riotName': 'A',
        'riotTag': 'B',
        'isFavorite': true,
      });
      expect(g.isFavorite, isTrue);
    });

    test('QueryHistoryResult.hasMore 按 total 计算', () {
      const r = QueryHistoryResult(items: [], total: 0, limit: 20, offset: 0);
      expect(r.hasMore, isFalse);
      final one = QueryHistoryResult(
          items: [QueryHistoryItem.fromJson({'id': 'q1', 'riotName': 'A', 'riotTag': 'B'})],
          total: 2,
          limit: 1,
          offset: 0);
      expect(one.hasMore, isTrue);
    });
  });

  group('AuthApi H1 方法 (MockClient)', () {
    test('changePassword 200 返回撤销数; 401 抛 UNAUTHORIZED', () async {
      final api = _authApi(MockClient((req) async {
        expect(req.url.path, '/api/v1/me/change-password');
        expect(req.method, 'POST');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['currentPassword'], 'PlayerPass123');
        expect(body['newPassword'], 'NewPass456');
        expect(body['newPasswordConfirm'], 'NewPass456');
        return _json({
          'ok': true,
          'otherSessionsRevoked': 1,
          'currentSessionRevoked': false,
        });
      }));
      final r = await api.changePassword('tok-1',
          currentPassword: 'PlayerPass123',
          newPassword: 'NewPass456',
          newPasswordConfirm: 'NewPass456');
      expect(r.otherSessionsRevoked, 1);
      expect(r.currentSessionRevoked, isFalse);

      final bad = _authApi(MockClient((_) async => _json(
          {'error': 'UNAUTHORIZED', 'message': '当前密码不正确。'}, 401)));
      try {
        await bad.changePassword('tok-1',
            currentPassword: 'WrongPass999',
            newPassword: 'NewPass456',
            newPasswordConfirm: 'NewPass456');
        fail('应抛错');
      } on AuthException catch (e) {
        expect(e.code, 'UNAUTHORIZED');
        expect(e.statusCode, 401);
      }
    });

    test('deleteAccount 200 成功; 401 不删', () async {
      var called = false;
      final api = _authApi(MockClient((req) async {
        expect(req.method, 'DELETE');
        expect(req.url.path, '/api/v1/me/account');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['password'], 'PlayerPass123');
        called = true;
        return _json({'ok': true});
      }));
      await api.deleteAccount('tok-1', 'PlayerPass123');
      expect(called, isTrue);

      final bad = _authApi(MockClient((_) async =>
          _json({'error': 'UNAUTHORIZED', 'message': '密码不正确。'}, 401)));
      try {
        await bad.deleteAccount('tok-1', 'WrongPass999');
        fail('应抛错');
      } on AuthException catch (e) {
        expect(e.code, 'UNAUTHORIZED');
      }
    });

    test('fetchQueryHistory 解析分页; 空记录 total=0', () async {
      final api = _authApi(MockClient((req) async {
        expect(req.url.queryParameters['limit'], '20');
        expect(req.url.queryParameters['offset'], '0');
        return _json({
          'items': [
            {
              'id': 'q1',
              'riotName': 'TenZ',
              'riotTag': 'SEN',
              'affinity': 'na',
              'createdAt': '2026-12-04T05:00:00.000Z',
              'cached': false,
              'charged': true,
            },
          ],
          'total': 2,
          'limit': 20,
          'offset': 0,
        });
      }));
      final r = await api.fetchQueryHistory('tok-1');
      expect(r.total, 2);
      expect(r.items.length, 1);
      expect(r.items.first.riotId, 'TenZ#SEN');
      expect(r.hasMore, isTrue);

      final empty = _authApi(MockClient(
          (_) async => _json({'items': [], 'total': 0, 'limit': 20, 'offset': 0})));
      final e = await empty.fetchQueryHistory('tok-1');
      expect(e.total, 0);
      expect(e.items, isEmpty);
      expect(e.hasMore, isFalse);
    });
  });

  group('HenrikApi.setFavorite (MockClient)', () {
    test('PATCH 200 返回更新行; 404 返回 null 不抛错', () async {
      final api = _api(MockClient((req) async {
        expect(req.method, 'PATCH');
        expect(req.url.path,
            '/api/v1/users/me/follows/f1/favorite');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['isFavorite'], isTrue);
        return _json({
          'follow': {
            'id': 'f1',
            'riotName': 'TenZ',
            'riotTag': 'SEN',
            'affinity': 'na',
            'puuid': null,
            'isFavorite': true,
            'createdAt': '2026-12-04T05:00:00.000Z',
            'updatedAt': '2026-12-04T05:00:00.000Z',
          },
        });
      }));
      final row = await api.setFavorite('f1', true);
      expect(row?.isFavorite, isTrue);

      final missing = _api(MockClient(
          (_) async => _json({'error': 'NOT_FOUND'}, 404)));
      expect(await missing.setFavorite('nope', true), isNull);
    });
  });

  group('AppState 收藏同步 + 改密码 + 删账号 (MockClient)', () {
    test('syncFollows 带回 isFavorite; toggle 走 PATCH 并更新本机态', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        if (req.method == 'GET' &&
            req.url.path == '/api/v1/users/me/follows') {
          return _json({
            'follows': [
              {
                'id': 'f1',
                'riotName': 'TenZ',
                'riotTag': 'SEN',
                'affinity': 'na',
                'puuid': null,
                'isFavorite': true,
                'createdAt': '2026-12-04T05:00:00.000Z',
                'updatedAt': '2026-12-04T05:00:00.000Z',
              },
            ],
          });
        }
        if (req.method == 'PATCH') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          calls.add('PATCH:${body['isFavorite']}');
          return _json({
            'follow': {
              'id': 'f1',
              'riotName': 'TenZ',
              'riotTag': 'SEN',
              'affinity': 'na',
              'puuid': null,
              'isFavorite': body['isFavorite'],
              'createdAt': '2026-12-04T05:00:00.000Z',
              'updatedAt': '2026-12-04T05:00:00.000Z',
            },
          });
        }
        return _json({'error': 'x'}, 500);
      });
      final (state, prefs) = await _stateWith(client, {});
      expect(await state.syncFollows(), isTrue);
      expect(state.favoriteRiotIds.contains('tenz#sen'), isTrue);
      expect(prefs.getStringList('favorite_riot_ids'), ['TenZ#SEN']);

      expect(await state.toggleFavorite('TenZ#SEN', prefs), isFalse);
      expect(calls, ['PATCH:false']);
      expect(state.favoriteRiotIds.contains('tenz#sen'), isFalse);
      expect(await state.toggleFavorite('TenZ#SEN', prefs), isTrue);
      expect(calls, ['PATCH:false', 'PATCH:true']);
    });

    test('changePassword 成功; deleteAccount 成功后清本地登录态', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/api/v1/me/change-password') {
          return _json({
            'ok': true,
            'otherSessionsRevoked': 1,
            'currentSessionRevoked': false,
          });
        }
        if (req.url.path == '/api/v1/me/account') {
          return _json({'ok': true});
        }
        return _json({'error': 'x'}, 500);
      });
      final (state, prefs) = await _stateWith(client, {
        'friends_riot_ids': ['TenZ#SEN'],
        'favorite_riot_ids': ['TenZ#SEN'],
      });
      state.friends = ['TenZ#SEN'];
      state.favoriteRiotIds.add('tenz#sen');

      final r = await state.changePassword(
          currentPassword: 'PlayerPass123',
          newPassword: 'NewPass456',
          newPasswordConfirm: 'NewPass456');
      expect(r.otherSessionsRevoked, 1);
      expect(state.backendLoggedIn, isTrue);

      await state.deleteAccount('NewPass456', prefs);
      expect(state.backendLoggedIn, isFalse);
      expect(state.currentEmail, isNull);
      expect(state.friends, isEmpty);
      expect(state.favoriteRiotIds, isEmpty);
      expect(prefs.getString('backend_user_token'), isNull);
    });
  });

  group('H1 页面 (widget)', () {
    testWidgets('改密码页: 弱密码本地拦住不发请求; 成功后回退',
        (tester) async {
      var posted = 0;
      final client = MockClient((req) async {
        posted += 1;
        return _json({
          'ok': true,
          'otherSessionsRevoked': 1,
          'currentSessionRevoked': false,
        });
      });
      final (state, prefs) = await _stateWith(client, {});
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) =>
                          ChangePasswordPage(state: state, prefs: prefs)),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // 三个密码框都在.
      expect(find.byType(TextField), findsNWidgets(3));
      // 弱密码: 本地校验拦住, 不发请求.
      await tester.enterText(find.byType(TextField).at(0), 'PlayerPass123');
      await tester.enterText(find.byType(TextField).at(1), 'short1');
      await tester.enterText(find.byType(TextField).at(2), 'short1');
      await tester.tap(find.widgetWithText(ElevatedButton, '修改密码'));
      await tester.pumpAndSettle();
      expect(posted, 0);
      expect(find.text(state.t('authPasswordWeak')), findsOneWidget);

      // 正确填写: 发请求, 成功后页面回退.
      await tester.enterText(find.byType(TextField).at(1), 'NewPass456');
      await tester.enterText(find.byType(TextField).at(2), 'NewPass456');
      await tester.tap(find.widgetWithText(ElevatedButton, '修改密码'));
      await tester.pumpAndSettle();
      expect(posted, 1);
      expect(find.byType(ChangePasswordPage), findsNothing);
    });

    testWidgets('查询记录页: 有记录显示行', (tester) async {
      final client = MockClient((_) async => _json({
            'items': [
              {
                'id': 'q1',
                'riotName': 'TenZ',
                'riotTag': 'SEN',
                'affinity': 'na',
                'createdAt': '2026-12-04T05:00:00.000Z',
                'cached': false,
                'charged': true,
              },
            ],
            'total': 1,
            'limit': 20,
            'offset': 0,
          }));
      final (state, _) = await _stateWith(client, {});
      await tester.pumpWidget(MaterialApp(
        home: QueryHistoryPage(state: state),
      ));
      await tester.pumpAndSettle();
      expect(find.text('TenZ#SEN · NA'), findsOneWidget);
      expect(find.text(state.t('queryHistoryLive')), findsOneWidget);
    });

    testWidgets('查询记录页: 空记录显示空状态', (tester) async {
      final emptyClient = MockClient((_) async =>
          _json({'items': [], 'total': 0, 'limit': 20, 'offset': 0}));
      final (state2, _) = await _stateWith(emptyClient, {});
      await tester.pumpWidget(MaterialApp(
        home: QueryHistoryPage(state: state2),
      ));
      await tester.pumpAndSettle();
      expect(find.text(state2.t('queryHistoryEmpty')), findsOneWidget);
    });

    testWidgets('删除账号: 弹窗写清不可恢复; 密码错提示; 密码对删除成功',
        (tester) async {
      var deleteAttempts = 0;
      final client = MockClient((req) async {
        // 401 后 AuthApi 会自动调刷新重试一次: 刷新成功给新 Token,
        // 重试的删除请求仍按密码错返回 401, 错误最终透传给界面.
        // 第 2 次点确认删除 (密码正确) 时才返回 200.
        if (req.url.path == '/api/v1/auth/refresh') {
          return _json({'accessToken': 'tok-2'});
        }
        deleteAttempts += 1;
        if (deleteAttempts <= 2) {
          return _json({'error': 'UNAUTHORIZED', 'message': '密码不正确。'}, 401);
        }
        return _json({'ok': true});
      });
      final (state, prefs) = await _stateWith(client, {});
      await tester.pumpWidget(MaterialApp(
        home: PrivacySettingsPage(
          state: state,
          prefs: prefs,
          binding: null,
          onBindingChanged: () {},
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除账号'));
      await tester.pumpAndSettle();
      // 弹窗有不可恢复说明 + 密码框 + 确认删除按钮.
      expect(find.text(state.t('deleteAccountWarning')), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('确认删除'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'WrongPass999');
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(find.text(state.t('currentPasswordWrong')), findsOneWidget);
      expect(state.backendLoggedIn, isTrue);

      await tester.enterText(find.byType(TextField), 'PlayerPass123');
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(state.backendLoggedIn, isFalse);
    });
  });
}
