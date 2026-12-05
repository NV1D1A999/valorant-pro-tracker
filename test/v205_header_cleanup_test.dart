// v2.0.5: 查询页顶栏清理 — 用户 2026-12-05 09:07 截图反馈.
// 1. 查询页左上角: 亮黄 tile + 手绘 V 改成与启动器图标同一张图
//    (assets/icons/app_icon.png, 黑底圆角红 V).
// 2. 查询页右上角: 已登录时不再显示「已登录后端代理」提示.
// 3. 关注页: 实时在线状态说明卡去掉 ("未知"徽章保留).
// 4. 玩家页: 生涯累积卡片去掉 (后端仍累积, 快照仍带 lifetime,
//    只是页面不再显示).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/friends_page.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/pages/search_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/theme.dart';
import 'package:valorant_pro_tracker/widgets/common.dart';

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

/// v4 形状的单场对局 (与 v204 同款).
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

void main() {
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

  group('v2.0.5 顶栏清理 (BrandLogo)', () {
    testWidgets('BrandLogo 渲染 App 图标图片, 不再有黄 tile 与手绘 V',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          home: const BrandLogo()));
      await tester.pumpAndSettle();
      // 图标就是启动器图标那张图, 默认 size 36.
      final image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<AssetImage>());
      expect((image.image as AssetImage).assetName,
          'assets/icons/app_icon.png');
      expect(image.width, 36);
      expect(image.height, 36);
      // 手绘 V 的 CustomPaint 已删, 图片包在圆角裁剪里.
      expect(find.byType(CustomPaint), findsNothing);
      expect(find.byType(ClipRRect), findsOneWidget);
      expect(find.text('V-TACTICS'), findsOneWidget);
      // 资源真的加载出来了 (加载失败会在这里抛).
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.0.5 顶栏清理 (搜索页)', () {
    testWidgets('已登录时右上角没有「已登录后端代理」提示, Logo 是 App 图标',
        (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      // 顶栏 Logo 是 App 图标 (搜索页 size 34), 不是黄 tile.
      final logo = tester
          .widgetList<Image>(find.byType(Image))
          .firstWhere((w) =>
              w.image is AssetImage &&
              (w.image as AssetImage).assetName ==
                  'assets/icons/app_icon.png');
      expect(logo.width, 34);
      expect(logo.height, 34);
      // 已登录提示彻底没了: 文案与绿云图标都不见.
      expect(find.text(state.t('backendLoggedIn')), findsNothing);
      expect(find.byIcon(Icons.cloud_done), findsNothing);
      // 页面其余部分照常: 搜索标题与查询按钮还在.
      expect(find.text(state.t('searchPlayer')), findsOneWidget);
      // 启动时代理探测的 10 秒预算 Timer 还在跑, 测试结束前先放完,
      // 否则测试框架在 dispose 后报 "Timer is still pending".
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('未配后端时「请设定后端」提示仍在 (只去掉了已登录分支)',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      expect(state.useBackend, false);
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      expect(find.text(state.t('backendSetupRequired')), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('v2.0.5 顶栏清理 (关注页)', () {
    testWidgets('没有实时在线状态说明卡, 关注页其余部分照常', (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: FriendsPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      expect(find.text(state.t('friendsNote')), findsNothing);
      // 关注页本身还在: 标题 + 添加行.
      expect(find.text(state.t('friends')), findsWidgets);
      expect(find.byType(TextField), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
    });
  });

  group('v2.0.5 顶栏清理 (玩家页)', () {
    testWidgets('快照无 lifetime 时不出现生涯空态卡片', (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          state: state,
          prefs: prefs,
          identity: const PlayerIdentity(name: 'Alice', tag: '1111'),
          initialData: PlayerPageData(
            profile: const PlayerProfile(
                name: 'Alice', tag: '1111', puuid: 'puuid-alice'),
            matches: page0,
            stats: AppState().aggregateMatches(page0),
            fromComplete: true,
          ),
          region: 'ap',
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      // 页面照常渲染了档案 (不是错误态).
      expect(find.text('Alice'), findsWidgets);
      // 生涯卡片的标题/空态/任何「生涯」字样都不见了.
      expect(find.text(state.t('lifetimeTitle')), findsNothing);
      expect(find.text(state.t('lifetimeEmpty')), findsNothing);
      expect(find.textContaining('生涯'), findsNothing);
    });

    testWidgets('快照里 lifetime 有数据时卡片也不出现', (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      await tester.pumpWidget(MaterialApp(
        home: PlayerPage(
          state: state,
          prefs: prefs,
          identity: const PlayerIdentity(name: 'Alice', tag: '1111'),
          initialData: PlayerPageData(
            profile: const PlayerProfile(
                name: 'Alice', tag: '1111', puuid: 'puuid-alice'),
            matches: page0,
            stats: AppState().aggregateMatches(page0),
            fromComplete: true,
            lifetime: LifetimeSummary(
              puuid: 'puuid-alice',
              firstMatchAt: DateTime.utc(2026, 11, 1, 12),
              lastMatchAt: DateTime.utc(2026, 12, 3, 12),
              matchCount: 42,
              wins: 25,
              losses: 17,
              lastSyncedAt: DateTime.utc(2026, 12, 5, 9),
            ),
          ),
          region: 'ap',
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      // 有 42 场累积数据也不显示卡片 (之前这里会显示「生涯累积」).
      expect(find.text(state.t('lifetimeTitle')), findsNothing);
      expect(find.textContaining('生涯'), findsNothing);
    });
  });
}
