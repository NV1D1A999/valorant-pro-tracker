// H2 测试 (2.0.0): 反馈提交表单 / 缓存过期标记 / 生涯累积口径显示.
// v2.0.5: 玩家页的生涯累积卡片已去掉 (用户要求), 下面两个 PlayerPage
// 测试只保留缓存过期标记的断言, 生涯卡片改断言为"不出现". 模型层
// (LifetimeSummary.fromJson) 与接口层 (getLifetime) 不受影响,
// 后端仍照常累积.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/help_feedback_page.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

HenrikApi _api(MockClient client) => HenrikApi(
      apiKey: 'test-key',
      backendBaseUrl: _base,
      backendToken: 'tok-1',
      client: client,
    );

Future<(AppState, SharedPreferences)> _stateWith(
    MockClient client) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
    'locale': 'zh-Hans',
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

  group('LifetimeSummary.fromJson', () {
    test('完整字段解析; 空对局 firstMatchAt 为 null', () {
      final full = LifetimeSummary.fromJson({
        'puuid': 'p-1',
        'firstMatchAt': '2025-11-24T16:00:00.000Z',
        'lastMatchAt': '2026-12-01T10:00:00.000Z',
        'matchCount': 42,
        'wins': 25,
        'losses': 17,
        'lastSyncedAt': '2026-12-01T10:05:00.000Z',
      });
      expect(full.puuid, 'p-1');
      expect(full.firstMatchAt, DateTime.utc(2025, 11, 24, 16));
      expect(full.matchCount, 42);
      expect(full.wins, 25);
      expect(full.losses, 17);

      final empty = LifetimeSummary.fromJson({
        'puuid': 'p-2',
        'firstMatchAt': null,
        'lastMatchAt': null,
        'matchCount': 0,
        'wins': 0,
        'losses': 0,
        'lastSyncedAt': null,
      });
      expect(empty.firstMatchAt, isNull);
      expect(empty.matchCount, 0);
    });
  });

  group('HenrikApi feedback / lifetime (H2)', () {
    test('submitFeedback 走 POST /me/feedback, 截图走 raw image POST',
        () async {
      final seen = <http.Request>[];
      final client = MockClient((request) async {
        seen.add(request);
        if (request.url.path.endsWith('/me/feedback')) {
          return _json({'feedback': {'id': 'fb-9', 'status': 'pending'}});
        }
        if (request.url.path.endsWith('/screenshot')) {
          expect(request.headers['content-type'], 'image/png');
          return _json({'feedback': {'id': 'fb-9'}});
        }
        return _json({'error': 'not found'}, 404);
      });
      final api = _api(client);
      final id = await api.submitFeedback(
          title: '数据不对', body: '段位显示错了', contact: '343322736');
      expect(id, 'fb-9');
      await api.uploadFeedbackScreenshot(
          'fb-9', [0x89, 0x50, 0x4E, 0x47], 'image/png');
      expect(
          seen.map((r) => '${r.method} ${r.url.path}'),
          containsAll([
            'POST /api/v1/users/me/feedback',
            'POST /api/v1/users/me/feedback/fb-9/screenshot',
          ]));
      final body = jsonDecode(seen.first.body) as Map<String, dynamic>;
      expect(body['title'], '数据不对');
      expect(body['contact'], '343322736');
    });

    test('getLifetime 走 GET /me/lifetime/{puuid}', () async {
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/api/v1/users/me/lifetime/puuid-x');
        return _json({
          'lifetime': {
            'puuid': 'puuid-x',
            'firstMatchAt': '2025-11-24T16:00:00.000Z',
            'lastMatchAt': '2026-12-01T10:00:00.000Z',
            'matchCount': 7,
            'wins': 4,
            'losses': 3,
            'lastSyncedAt': '2026-12-01T10:05:00.000Z',
          }
        });
      });
      final summary = await _api(client).getLifetime('puuid-x');
      expect(summary.matchCount, 7);
      expect(summary.firstMatchAt, DateTime.utc(2025, 11, 24, 16));
    });
  });

  group('HelpFeedbackPage 表单 (H2)', () {
    testWidgets('空标题不提交; 填好后提交成功并提示', (tester) async {
      var posts = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/me/feedback')) {
          posts++;
          return _json({'feedback': {'id': 'fb-1', 'status': 'pending'}});
        }
        return _json({'error': 'not found'}, 404);
      });
      final (state, prefs) = await _stateWith(client);
      await tester.pumpWidget(
        MaterialApp(home: HelpFeedbackPage(state: state)),
      );
      await tester.pumpAndSettle();

      // 标题/内容字段在场, 联系方式仍在下方.
      expect(find.text('标题'), findsOneWidget);
      expect(find.text('内容'), findsOneWidget);
      expect(find.text('提交反馈'), findsOneWidget);

      // 空表单提交 -> 校验失败, 不发请求.
      await tester.tap(find.text('提交反馈'));
      await tester.pumpAndSettle();
      expect(posts, 0);
      expect(find.text('请填写标题'), findsOneWidget);

      // 填好标题 + 内容 -> 提交成功, 提示已提交, 表单清空.
      await tester.enterText(find.byType(TextFormField).at(0), '数据不对');
      await tester.enterText(find.byType(TextFormField).at(1), '段位显示错了');
      await tester.tap(find.text('提交反馈'));
      await tester.pumpAndSettle();
      expect(posts, 1);
      expect(find.text('反馈已提交，谢谢！'), findsOneWidget);
      expect(find.text('数据不对'), findsNothing);
    });
  });

  group('PlayerPage 缓存过期标记 (H2; v2.0.5 生涯卡片已去掉)', () {
    PlayerProfile profile(String name, String tag, String puuid) =>
        PlayerProfile(
            name: name, tag: tag, puuid: puuid, accountLevel: 100);

    testWidgets('过期时显示"数据可能过期"; 生涯卡片已去掉, 不写累积口径',
        (tester) async {
      SharedPreferences.setMockInitialValues({'locale': 'zh-Hans'});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      final data = PlayerPageData(
        profile: profile('Alice', '1111', 'puuid-a'),
        matches: const [],
        stats: const PlayerStats(),
        dataUpdatedAt: DateTime(2026, 12, 1, 10),
        cacheStale: true,
        lifetime: LifetimeSummary(
          puuid: 'puuid-a',
          firstMatchAt: DateTime(2025, 11, 24, 16),
          lastMatchAt: DateTime(2026, 12, 1, 10),
          matchCount: 42,
          wins: 25,
          losses: 17,
          lastSyncedAt: DateTime(2026, 12, 1, 10, 5),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            state: state,
            prefs: prefs,
            identity:
                const PlayerIdentity(puuid: 'puuid-a', name: 'Alice', tag: '1111'),
            initialData: data,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('数据可能过期'), findsOneWidget);
      // v2.0.5: 生涯卡片已去掉 — 即使快照里有 42 场累积数据,
      // 标题/日期/场次/最近同步都不再显示.
      expect(find.text('生涯累积'), findsNothing);
      expect(find.textContaining('2025-11-24'), findsNothing);
      expect(find.textContaining('共 42 场'), findsNothing);
      expect(find.textContaining('最近同步'), findsNothing);
      expect(find.textContaining('最近 50 场'), findsNothing);
    });

    testWidgets('新鲜数据不显示过期标记; 生涯卡片已去掉', (tester) async {
      SharedPreferences.setMockInitialValues({'locale': 'zh-Hans'});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      final data = PlayerPageData(
        profile: profile('Bob', '2222', 'puuid-b'),
        matches: const [],
        stats: const PlayerStats(),
        dataUpdatedAt: DateTime(2026, 12, 4, 10),
        cacheStale: false,
        lifetime: null,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            state: state,
            prefs: prefs,
            identity:
                const PlayerIdentity(puuid: 'puuid-b', name: 'Bob', tag: '2222'),
            initialData: data,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('数据可能过期'), findsNothing);
      // v2.0.5: 生涯卡片已去掉 — 无累积时也不再显示空态卡片.
      expect(find.text('生涯累积'), findsNothing);
      expect(find.text('暂无累积数据，完整查询后会从这里开始累积'), findsNothing);
    });
  });
}
