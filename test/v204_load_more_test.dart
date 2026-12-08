// v2.0.4: 玩家页「載入更多」点了没反应 — 静默 early return 修复.
// 根因 (06:35 真机 + 06:41-06:48 服务器日志): 点击后后端零请求.
// loadMoreMatchesForPlayer 在未配后端/未登录时静默返回
// (merged: current, fetched: 0), 页面把 fetched:0 误读为"已到顶"
// 关掉按钮, 全程无任何提示; _loadMoreMatches 的 guard 也静默.
// 修复后: 未配后端/未登录抛 AuthException (调用方显示真实原因);
// 共享 loadMoreMatches 的 catch 把错误抛出来; 成功到顶明确提示
// 「没有更多了」; 加载中有「載入中」态且按钮禁用.
// 计费不变: 加载更多仍是附属调用, 不扣完整查询次数;
// start=10/size=10/max=100 分页约定不变.
// Deathmatch 爆頭率/ADR 不动: Henrik 给 Deathmatch 的 headshots/
// damage 全是 0, 暫無數據是诚实的 (DB 实查 06:57).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/auth_api.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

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

/// 有后端地址但无登录 Token (06:35 真机事故时的状态):
/// 之前 loadMoreMatchesForPlayer 在这里静默返回 fetched:0.
Future<(AppState, SharedPreferences)> _noTokenState(
    Future<http.Response> Function(http.Request) handler) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.backendLoggedIn, false);
  state.testHttpClient = MockClient(handler);
  return (state, prefs);
}

/// 未配后端地址.
Future<(AppState, SharedPreferences)> _noBackendState() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.useBackend, false);
  return (state, prefs);
}

/// v4 形状的单场对局 (与 v1411 同款).
Map<String, dynamic> _v4MatchJson({
  required String matchId,
  required int redWon,
  required int blueWon,
  required String team,
  int kills = 12,
  int deaths = 6,
  int assists = 7,
  int startEpochSec = 1700000000,
}) {
  return {
    'metadata': {
      'match_id': matchId,
      'map': {'name': 'Ascent'},
      'mode': 'Competitive',
      'game_start': startEpochSec,
      'game_length': 1800,
    },
    'players': [
      {
        'puuid': 'puuid-alice',
        'name': 'Alice',
        'tag': '1111',
        'team_id': team,
        'agent': {'name': 'Jett'},
        'stats': {
          'kills': kills,
          'deaths': deaths,
          'assists': assists,
          'score': 2400,
          'headshots': 6,
          'bodyshots': 10,
          'legshots': 2,
        },
        'damage': {'dealt': 1800},
      },
      {
        'puuid': 'puuid-bob',
        'name': 'Bob',
        'tag': '2222',
        'team_id': team == 'Red' ? 'Blue' : 'Red',
        'agent': {'name': 'Sova'},
        'stats': {'kills': 5, 'deaths': 12, 'assists': 1, 'score': 900},
        'damage': {'dealt': 700},
      },
    ],
    'teams': [
      {'team_id': 'Red', 'rounds_won': redWon},
      {'team_id': 'Blue', 'rounds_won': blueWon},
    ],
  };
}

List<Map<String, dynamic>> _v4Page(int start, int count) => List.generate(
      count,
      (i) => _v4MatchJson(
        matchId: 'm${start + i}',
        redWon: 13,
        blueWon: 5,
        team: 'Red',
        startEpochSec: 1700000000 - (start + i) * 3600,
      ),
    );

http.Response _matchesPageResponse(List<Map<String, dynamic>> items) =>
    http.Response(
      jsonEncode({
        'data': {'status': 200, 'data': items},
      }),
      200,
      headers: {'Content-Type': 'application/json'},
    );

/// 完整快照 (fromComplete: true, 不触发自动补全).
PlayerPageData _completeSnapshot(List<MatchSummary> matches) =>
    PlayerPageData(
      profile: const PlayerProfile(
          name: 'Alice', tag: '1111', puuid: 'puuid-alice'),
      matches: matches,
      stats: AppState().aggregateMatches(matches),
      fromComplete: true,
    );

void main() {
  group('v2.0.4 loadMore 不再静默 (AppState)', () {
    test('loadMoreMatchesForPlayer: 未登录时抛 NOT_LOGGED_IN, 不返回 fetched:0, 不发请求',
        () async {
      var requests = 0;
      final (state, _) = await _noTokenState((req) async {
        requests++;
        return _matchesPageResponse(_v4Page(10, 10));
      });
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      expect(page0.length, 10);
      await expectLater(
        state.loadMoreMatchesForPlayer(
          name: 'Alice',
          tag: '1111',
          regionCode: 'ap',
          current: page0,
        ),
        throwsA(isA<AuthException>()
            .having((e) => e.code, 'code', 'NOT_LOGGED_IN')),
      );
      // 抛错发生在发请求之前 — 06:35 事故里后端零请求, 现在也一样,
      // 但用户能看到「未登录」而不是毫无反馈.
      expect(requests, 0);
    });

    test('loadMoreMatchesForPlayer: 未配后端时抛 NO_BACKEND', () async {
      final (state, _) = await _noBackendState();
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      await expectLater(
        state.loadMoreMatchesForPlayer(
          name: 'Alice',
          tag: '1111',
          regionCode: 'ap',
          current: page0,
        ),
        throwsA(isA<AuthException>()
            .having((e) => e.code, 'code', 'NO_BACKEND')),
      );
    });

    test('loadMoreMatchesForPlayer: start=10 返回新场次时合并增长 10->20',
        () async {
      final seenStarts = <int>[];
      final (state, _) = await _backendState((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['endpoint'], 'matches');
        expect(body['size'], 10);
        seenStarts.add((body['start'] as num).toInt());
        return _matchesPageResponse(_v4Page(10, 10));
      });
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      final r = await state.loadMoreMatchesForPlayer(
        name: 'Alice',
        tag: '1111',
        regionCode: 'ap',
        current: page0,
      );
      expect(r.merged.length, 20);
      expect(r.fetched, 10);
      expect(seenStarts, [10]);
      expect(AppState.matchesPageSize, 10);
      expect(AppState.matchesMaxSize, 100);
    });

    test('loadMoreMatches (共享档案): 后端 500 时把错误抛出来, 不返回 false, hasMore 保持可重试',
        () async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response(jsonEncode({'error': 'UPSTREAM_ERROR'}), 500,
            headers: {'content-type': 'application/json'});
      });
      state.profile = const PlayerProfile(
        name: 'Alice',
        tag: '1111',
        puuid: 'puuid-alice',
      );
      state.matches = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      state.matchesHasMore = true;
      await expectLater(
        state.loadMoreMatches('Alice#1111', 'ap', prefs),
        throwsA(isA<HenrikException>()),
      );
      // 失败不关 hasMore (用户可重试), 不丢旧数据, 加载态复位.
      expect(state.matchesHasMore, true);
      expect(state.matches.length, 10);
      expect(state.matchesLoadingMore, false);
    });

    test('loadMoreMatches (共享档案): 未登录时抛 NOT_LOGGED_IN', () async {
      final (state, prefs) = await _noTokenState((req) async {
        return _matchesPageResponse(_v4Page(10, 10));
      });
      state.profile = const PlayerProfile(
        name: 'Alice',
        tag: '1111',
        puuid: 'puuid-alice',
      );
      state.matches = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      state.matchesHasMore = true;
      await expectLater(
        state.loadMoreMatches('Alice#1111', 'ap', prefs),
        throwsA(isA<AuthException>()
            .having((e) => e.code, 'code', 'NOT_LOGGED_IN')),
      );
    });
  });

  group('v2.0.4 loadMore 不再静默 (玩家页 Widget)', () {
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

    Future<(AppState, SharedPreferences)> pumpPage(
      WidgetTester tester, {
      required Future<http.Response> Function(http.Request) handler,
      required Map<String, String> mockPrefs,
      int matchCount = 10,
    }) async {
      SharedPreferences.setMockInitialValues(mockPrefs);
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      state.testHttpClient = MockClient(handler);
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, matchCount)},
        'Alice',
        '1111',
      );
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          state: state,
          prefs: prefs,
          identity: const PlayerIdentity(name: 'Alice', tag: '1111'),
          initialData: _completeSnapshot(page0),
          region: 'ap',
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      // 玩家页只贴前 5 场; 完整历史 + 「載入更多」页脚在 HistoryPage
      // 里 (点「历史」按钮进入, 与真机一致). 「历史」按钮在页面
      // 下方 (y≈2300, 默认 800x600 视口外) — 先滚到屏内再点,
      // 否则 tap 会落空 (hitTest 警告) 且路由根本不会打开.
      // 不用 scrollUntilVisible: 树里有多个 Scrollable, 它要求
      // scrollable 参数精确命中一个, 脆弱; 这里直接拖 SingleChildScrollView.
      final historyBtn = find.widgetWithText(TextButton, '历史');
      for (var i = 0; i < 10; i++) {
        final center = tester.getCenter(historyBtn);
        if (center.dy > 0 && center.dy < 600) break;
        await tester.drag(
            find.byType(SingleChildScrollView), const Offset(0, -500));
        await tester.pump();
      }
      await tester.tap(historyBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      // 页脚在列表末尾 (ListView 懒加载, 未滚到不进树) — 向下拖
      // 直到按钮出现. HistoryPage 的 ListView 是树里唯一的 ListView.
      for (var i = 0;
          i < 20 && find.text('加载更多').evaluate().isEmpty;
          i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump();
      }
      expect(find.text('加载更多'), findsOneWidget);
      // 2.1.6: 卡片内边距加大后页脚可能只露一半 — 滚到完全可见再点,
      // 否则 tap 会打偏 (真机上用户也是滑到底再点).
      await tester.ensureVisible(find.text('加载更多'));
      await tester.pump();
      return (state, prefs);
    }

    testWidgets('无新增时明确提示「没有更多了」, 按钮消失', (tester) async {
      await pumpPage(
        tester,
        mockPrefs: {
          'backend_base_url': _base,
          'backend_user_token': 'tok-1',
          'backend_refresh_token': 'ref-1',
          'backend_user_email': 'a@qq.com',
        },
        handler: (req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['endpoint'], 'matches');
          expect(body['start'], 10);
          return _matchesPageResponse([]);
        },
      );
      expect(find.text('已加载 10 场'), findsOneWidget);
      await tester.tap(find.text('加载更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('已全部加载，没有更多对局了'), findsOneWidget);
      // 到顶后按钮消失, 不再假装能翻页 (页脚整行随之收起是既有设计:
      // itemCount 只在 hasMore 时才多算一行).
      expect(find.text('加载更多'), findsNothing);
    });

    testWidgets('未登录时点加载更多: 显示「未登录」, 不发请求, 按钮还在可重试',
        (tester) async {
      var requests = 0;
      await pumpPage(
        tester,
        mockPrefs: {'backend_base_url': _base},
        handler: (req) async {
          requests++;
          return _matchesPageResponse(_v4Page(10, 10));
        },
      );
      await tester.tap(find.text('加载更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(requests, 0);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('未登录'), findsOneWidget);
      // 按钮保持可重试, 不像之前那样点了就消失.
      expect(find.text('加载更多'), findsOneWidget);
    });

    testWidgets('正在加载时按钮显示「載入中」且禁用; 拿到新场次后列表增长',
        (tester) async {
      final held = Completer<http.Response>();
      await pumpPage(
        tester,
        mockPrefs: {
          'backend_base_url': _base,
          'backend_user_token': 'tok-1',
          'backend_refresh_token': 'ref-1',
          'backend_user_email': 'a@qq.com',
        },
        handler: (req) async => held.future,
      );
      await tester.tap(find.text('加载更多'));
      await tester.pump();
      // 加载态: 按钮文案变「加载中…」, 且禁用 (onPressed 为 null).
      expect(find.text('加载中…'), findsOneWidget);
      final button = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, '加载中…'));
      expect(button.onPressed, isNull);
      // 后端回 10 场新对局.
      held.complete(_matchesPageResponse(_v4Page(10, 10)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      // 列表长到 20 场, 新页脚在更下方 — 再往下滚到可见.
      for (var i = 0;
          i < 20 && find.text('已加载 20 场').evaluate().isEmpty;
          i++) {
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump();
      }
      expect(find.text('已加载 20 场'), findsOneWidget);
      expect(find.text('加载更多'), findsOneWidget);
      // 有新增且未到顶: 不弹「没有更多了」.
      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
