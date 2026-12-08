// v2.0.0 B + F: 游戏 ID 绑定客户端、会员数据保留、收藏标记、
// 我的页与关注页 Tab、底导选中红.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/pages/binding_dialogs.dart';
import 'package:valorant_pro_tracker/pages/friends_page.dart';
import 'package:valorant_pro_tracker/pages/help_feedback_page.dart';
import 'package:valorant_pro_tracker/pages/profile_page.dart';
import 'package:valorant_pro_tracker/services/friends_store.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/theme.dart';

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

const _bindingJson = {
  'id': 'b1',
  'riotName': 'KiasaaToT',
  'riotTag': 'impig',
  'affinity': 'ap',
  'puuid': 'puuid-1',
  'isPrimary': true,
  'verifiedAt': '2026-12-04T05:00:00.000Z',
  'createdAt': '2026-12-04T05:00:00.000Z',
  'updatedAt': '2026-12-04T05:00:00.000Z',
};

void main() {
  // 系統代理 MethodChannel (同 widget_test): flutter_test 不處理未 mock 的
  // 平台通道呼叫, AppState.load() 的代理探测会挂起并留一个 Timer,
  // 导致 pumpAndSettle 后报 Timer 仍在等待; 这里 mock 成空返回.
  // flutter/platform 也 mock 成空返回: Clipboard.setData (复制 UID /
  // 联系方式) 在测试里没有真实剪贴板, 不 mock 会抛 MissingPlugin.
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

  group('GameBinding.fromJson', () {
    test('全部字段解析; puuid 缺失为 null; affinity 缺省 ap', () {
      final b = GameBinding.fromJson(_bindingJson);
      expect(b.id, 'b1');
      expect(b.riotId, 'KiasaaToT#impig');
      expect(b.affinity, 'ap');
      expect(b.puuid, 'puuid-1');
      expect(b.isPrimary, isTrue);
      expect(b.verifiedAt, isNotNull);

      final c = GameBinding.fromJson({
        'id': 'b2',
        'riotName': 'A',
        'riotTag': 'B',
      });
      expect(c.puuid, isNull);
      expect(c.affinity, 'ap');
      expect(c.isPrimary, isTrue);
    });
  });

  group('绑定接口客户端 (MockClient)', () {
    test('GET 有绑定返回对象; binding null 返回 null', () async {
      final api = _api(MockClient((req) async {
        expect(req.url.path, '/api/v1/me/binding');
        expect(req.headers['Authorization'], 'Bearer tok-1');
        return _json({'binding': _bindingJson});
      }));
      final b = await api.fetchGameBinding();
      expect(b?.riotId, 'KiasaaToT#impig');

      final api2 = _api(MockClient((_) async => _json({'binding': null})));
      expect(await api2.fetchGameBinding(), isNull);
    });

    test('POST 201 首次绑定 rebound=false; 200 重新绑定 rebound=true',
        () async {
      final api = _api(MockClient((req) async {
        expect(req.method, 'POST');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        // password 是软件账号密码, 绝不出现游戏密码字段.
        expect(body['password'], 'app-password');
        expect(body.containsKey('gamePassword'), isFalse);
        expect(body.containsKey('riotPassword'), isFalse);
        return _json({'binding': _bindingJson, 'rebound': false}, 201);
      }));
      final r = await api.bindGameAccount(
        riotName: 'KiasaaToT',
        riotTag: 'impig',
        affinity: 'ap',
        password: 'app-password',
      );
      expect(r.binding.riotId, 'KiasaaToT#impig');
      expect(r.rebound, isFalse);

      final api2 = _api(MockClient(
          (_) async => _json({'binding': _bindingJson, 'rebound': true})));
      final r2 = await api2.bindGameAccount(
        riotName: 'KiasaaToT',
        riotTag: 'impig',
        password: 'app-password',
      );
      expect(r2.rebound, isTrue);
    });

    test('POST 失败按后端 error 码抛 GameBindingException', () async {
      Future<String> codeFor(int status, String error) async {
        final api = _api(MockClient(
            (_) async => _json({'error': error}, status)));
        try {
          await api.bindGameAccount(
            riotName: 'Nope',
            riotTag: 'x',
            password: 'app-password',
          );
        } on GameBindingException catch (e) {
          return e.code;
        }
        return 'NO_THROW';
      }

      expect(await codeFor(404, 'PLAYER_NOT_FOUND'), 'PLAYER_NOT_FOUND');
      expect(await codeFor(404, 'REGION_MISMATCH'), 'REGION_MISMATCH');
      expect(await codeFor(401, 'UNAUTHORIZED'), 'UNAUTHORIZED');
      expect(await codeFor(409, 'PUUID_ALREADY_BOUND'),
          'PUUID_ALREADY_BOUND');
      expect(await codeFor(400, 'VALIDATION_ERROR'), 'VALIDATION_ERROR');
    });

    test('POST 429 透传 retryAfterSeconds', () async {
      final api = _api(MockClient((_) async =>
          _json({'error': 'RATE_LIMITED', 'retryAfterSeconds': 30}, 429)));
      try {
        await api.bindGameAccount(
          riotName: 'KiasaaToT',
          riotTag: 'impig',
          password: 'app-password',
        );
        fail('应抛 429');
      } on GameBindingException catch (e) {
        expect(e.code, 'RATE_LIMITED');
        expect(e.retryAfterSeconds, 30);
      }
    });

    test('DELETE 200 解绑成功; 401 密码错抛 UNAUTHORIZED', () async {
      final api = _api(MockClient((req) async {
        expect(req.method, 'DELETE');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['password'], 'app-password');
        return _json({'ok': true});
      }));
      await api.unbindGameAccount(password: 'app-password');

      final api2 = _api(MockClient(
          (_) async => _json({'error': 'UNAUTHORIZED'}, 401)));
      try {
        await api2.unbindGameAccount(password: 'wrong');
        fail('应抛 401');
      } on GameBindingException catch (e) {
        expect(e.code, 'UNAUTHORIZED');
      }
    });

    test('未登录时绑定/解绑直接抛 UNAUTHORIZED, 不发请求', () async {
      var called = false;
      final api = _api(MockClient((_) async {
        called = true;
        return _json({});
      }), token: '');
      try {
        await api.bindGameAccount(
            riotName: 'A', riotTag: 'B', password: 'x');
        fail('应抛');
      } on GameBindingException catch (e) {
        expect(e.code, 'UNAUTHORIZED');
      }
      expect(called, isFalse);
    });
  });

  group('绑定错误码文案', () {
    test('按码显示明确原因, 不只显示失败', () {
      final st = AppState();
      String msg(String code) => bindingErrorMessage(
          st, GameBindingException(code, 400),
          fallbackKey: 'bindFailed');
      expect(msg('UNAUTHORIZED'), '密码不正确');
      expect(msg('PLAYER_NOT_FOUND'), '找不到该玩家，请检查 Riot ID 拼写');
      expect(msg('REGION_MISMATCH'), '该账号属于其他区服，请选择正确区服');
      expect(msg('PUUID_ALREADY_BOUND'), '该游戏账号已被绑定');
      expect(msg('SOMETHING_ELSE'), '绑定失败，请稍后再试');
    });
  });

  group('会员数据保留 (AppState.membershipQuota)', () {
    test('fetchQuota 存下完整会员信息: plan/到期日/剩余天数', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      state.backendBaseUrl = _base;
      state.backendToken = 'tok-1';
      state.testHttpClient = MockClient((req) async {
        expect(req.url.path, '/api/v1/users/me/membership');
        return _json({
          'plan': 'pro',
          'queriesUsedToday': 1,
          'queriesRemainingToday': null,
          'dailyLimit': 5,
          'expiresAt': '2026-12-20T00:00:00.000Z',
          'daysRemaining': 16,
          'suspended': false,
        });
      });
      await state.fetchQuota();
      final m = state.membershipQuota;
      expect(m, isNotNull);
      expect(m!.isProActive, isTrue);
      expect(m.daysRemaining, 16);
      expect(m.expiresAt, isNotNull);
      expect(state.quotaPlan, 'pro');
    });
  });

  group('收藏标记 (FriendsStore, 本机)', () {
    test('切换收藏/取消收藏; 大小写不敏感', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var favs = FriendsStore.loadFavorites(prefs);
      expect(favs, isEmpty);
      favs = FriendsStore.toggleFavorite(favs, 'TenZ#SEN');
      expect(FriendsStore.isFavorite(favs, 'tenz#sen'), isTrue);
      await FriendsStore.saveFavorites(prefs, favs);
      expect(FriendsStore.loadFavorites(prefs), ['TenZ#SEN']);
      favs = FriendsStore.toggleFavorite(favs, 'TenZ#SEN');
      expect(favs, isEmpty);
    });
  });

  group('新文案 11 种语言齐全', () {
    test('B + F 新增 key 每种语言都有翻译', () {
      const keys = [
        'favorites',
        'favoritesEmpty',
        'myGameId',
        'bound',
        'notBound',
        'bindGameAccount',
        'unbindAccount',
        'bindHint',
        'unbindConfirm',
        'bindSuccess',
        'unbindSuccess',
        'errPasswordWrong',
        'errPlayerNotFound',
        'errRegionMismatch',
        'errAlreadyBound',
        'mySlogan',
        'membershipCenter',
        'accountSecurity',
        'privacySettings',
        'generalSettings',
        'aboutUs',
        'helpFeedback',
        'openNow',
        'vipActiveLabel',
        'vipValidUntil',
        'vipDaysLeft',
        'notLoggedIn',
        'loginNow',
        'changePassword',
        'privacyVisibility',
        'hideRiotId',
        'hideStats',
        'deleteAccount',
        'helpIntro',
        'contactAdmin',
        'gameStats',
        'uidLabel',
        'bindRequiresLogin',
      ];
      for (final code in SupportedLocales.codes) {
        for (final k in keys) {
          expect(tr(code, k).isNotEmpty, isTrue, reason: '$code/$k');
        }
      }
    });
  });

  group('底导选中色', () {
    test('选中珊瑚红 #FF2D55, 未选中灰色, 不再是亮黄', () {
      final theme = AppTheme.dark.bottomNavigationBarTheme;
      expect(theme.selectedItemColor, const Color(0xFFFF2D55));
      expect(theme.unselectedItemColor, AppTheme.textSecondary);
      expect(theme.selectedItemColor, isNot(AppTheme.primaryYellow));
    });
  });

  testWidgets('我的页未登录: 绑定卡片 + 底部 6 项 + 立即开通',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ProfilePage(state: state, prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('我的游戏 ID'), findsOneWidget);
    expect(find.text('未绑定'), findsOneWidget);
    expect(find.text('绑定游戏账号'), findsOneWidget);
    expect(find.text('热爱瓦罗兰特，永不放弃！'), findsOneWidget);
    expect(find.text('会员中心'), findsOneWidget);
    expect(find.text('账号与安全'), findsOneWidget);
    expect(find.text('隐私设置'), findsOneWidget);
    expect(find.text('通用设置'), findsOneWidget);
    expect(find.text('关于我们'), findsOneWidget);
    expect(find.text('帮助与反馈'), findsOneWidget);
    // 未开通显示立即开通 (不显示 VIP 已开通).
    expect(find.text('立即开通'), findsOneWidget);
    expect(find.text('VIP 已开通'), findsNothing);
  });

  testWidgets('关注页: 关注/收藏两个 Tab; 收藏为空显示空状态',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: FriendsPage(state: state, prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('关注'), findsWidgets);
    expect(find.text('收藏'), findsWidgets);
    // 收藏 Tab 是懒构建: 切过去后才出现空状态.
    await tester.tap(find.text('收藏').first);
    await tester.pumpAndSettle();
    expect(find.text('暂无收藏，在关注列表点星标即可收藏'), findsWidgets);
  });

  testWidgets('关注页: 已星标的关注出现在收藏 Tab', (tester) async {
    SharedPreferences.setMockInitialValues({
      'favorite_riot_ids': ['TenZ#SEN'],
    });
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    state.friends = ['TenZ#SEN'];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: FriendsPage(state: state, prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏').first);
    await tester.pumpAndSettle();
    expect(find.text('TenZ#SEN'), findsWidgets);
    expect(find.byIcon(Icons.star), findsWidgets);
  });

  testWidgets('帮助与反馈页: 三个联系方式齐全, 点复制提示已复制',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: HelpFeedbackPage(state: state),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Discord'), findsOneWidget);
    expect(find.text('微信'), findsOneWidget);
    expect(find.text('QQ'), findsOneWidget);
    expect(find.text('NV1D1A999'), findsOneWidget);
    expect(find.text('343322736'), findsWidgets);
    // H2: 反馈表单在上, 联系方式在下方 (可滚动页), 点之前先滚到可见.
    await tester.ensureVisible(find.text('NV1D1A999'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NV1D1A999'));
    await tester.pumpAndSettle();
    expect(find.text('已复制'), findsOneWidget);
  });
}
