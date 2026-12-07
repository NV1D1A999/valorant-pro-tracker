// 2.1.3: 我的页游戏资料按错误种类显示文案 (诊断报告 §6 根因 b),
// 无近期对局时显示资料 + 空状态, 不是失败.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/pages/profile_page.dart';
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

/// 完整查询成功、但对局列表为空 (新后端: matches 404 改为返回空列表).
String _emptyMatchesBody() => jsonEncode({
      'data': {
        'account': {
          'data': {
            'name': 'KiasaaToT',
            'tag': 'impig',
            'puuid': 'puuid-kiasaa',
            'account_level': 523,
          },
        },
        'mmr': {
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
        'matches': {'data': []},
      },
      'membership': {
        'plan': 'pro',
        'queriesUsedToday': 0,
        'queriesRemainingToday': null,
        'dailyLimit': 5,
      },
      'cached': false,
      'updatedAt': '2026-12-05T00:00:00.000Z',
    });

enum _CompleteMode {
  quota, // 403 FREE_DAILY_LIMIT_REACHED
  rate429, // 429
  down, // 502 HENRIK_DOWN
  notFound, // 404 (无已存结果 -> 守卫拒绝 -> 完整查询 404)
  timeout, // 请求抛 TimeoutException
  network, // 请求抛 ClientException
  emptyMatches, // 完整查询成功, matches 为空
}

MockClient _clientFor(_CompleteMode mode) {
  return MockClient((req) async {
    if (req.url.path == '/api/v1/me/binding') {
      return _json({'binding': _bindingJson});
    }
    if (req.url.path == '/api/v1/query/complete') {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final refresh = body['refresh'] == true;
      switch (mode) {
        case _CompleteMode.quota:
          return _json({'error': 'FREE_DAILY_LIMIT_REACHED'}, 403);
        case _CompleteMode.rate429:
          return _json({'error': 'RATE_LIMITED'}, 429);
        case _CompleteMode.down:
          return _json({'error': 'HENRIK_DOWN'}, 502);
        case _CompleteMode.notFound:
          return _json({
            'error':
                refresh ? 'NO_COMPLETED_LOOKUP' : 'PLAYER_NOT_FOUND_IN_REGION'
          }, 404);
        case _CompleteMode.timeout:
          throw TimeoutException('request timed out');
        case _CompleteMode.network:
          throw http.ClientException('Connection closed');
        case _CompleteMode.emptyMatches:
          if (refresh) return _json({'error': 'NO_COMPLETED_LOOKUP'}, 404);
          return http.Response(_emptyMatchesBody(), 200,
              headers: {'content-type': 'application/json'});
      }
    }
    if (req.url.path == '/api/v1/query') {
      // 轻量路径: 守卫拒绝 (无已存完整查询) -> 回退完整查询.
      if (mode == _CompleteMode.notFound ||
          mode == _CompleteMode.emptyMatches) {
        return _json({'error': 'COMPLETED_LOOKUP_REQUIRED'}, 403);
      }
      return _json({'error': 'NOT_FOUND'}, 404);
    }
    // 配额/头像/通知等其它调用: 失败不阻塞绑定卡片与游戏资料.
    return _json({'error': 'NOT_FOUND'}, 404);
  });
}

Future<void> _pumpProfile(WidgetTester tester, _CompleteMode mode) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.backendLoggedIn, isTrue);
  state.testHttpClient = _clientFor(mode);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: ProfilePage(state: state, prefs: prefs),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // 系統代理 MethodChannel (同 widget_test): flutter_test 不處理未 mock 的
  // 平台通道呼叫, AppState.load() 的代理探测会挂起并留一个 Timer,
  // 导致 pumpAndSettle 后报 Timer 仍在等待; 这里 mock 成空返回.
  // flutter/platform 也 mock 成空返回: Clipboard.setData 在测试里没有
  // 真实剪贴板, 不 mock 会抛 MissingPlugin.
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

  // 旧通用文案: 只有真正的网络错误才允许出现, 其它种类一律不许.
  const genericFailed = '加载失败，请检查网络后重试';

  group('我的页游戏资料: 按错误种类显示文案 (不全是「檢查網路」)', () {
    testWidgets('次数用完 403 FREE_DAILY: 显示配额文案, 不是通用失败',
        (tester) async {
      await _pumpProfile(tester, _CompleteMode.quota);
      expect(
          find.text('今日免费查询次数已用完（每天 5 次完整查询，北京时间 00:00 重置），升级 PRO 会员可不限次查询。'),
          findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    });

    testWidgets('普通 429: 显示请求太频繁, 不是通用失败', (tester) async {
      await _pumpProfile(tester, _CompleteMode.rate429);
      expect(find.text('请求过于频繁，已触发限流'), findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    });

    testWidgets('数据服务故障 502 HENRIK_DOWN: 显示服务故障, 不是通用失败',
        (tester) async {
      await _pumpProfile(tester, _CompleteMode.down);
      expect(find.text('数据服务暂时故障，请稍后再试'), findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    });

    testWidgets('404 无近期对局: 显示暂无近期对局记录, 不是通用失败',
        (tester) async {
      await _pumpProfile(tester, _CompleteMode.notFound);
      expect(find.text('该玩家暂无近期对局记录'), findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    });

    testWidgets('超时: 显示请求超时, 不是通用失败', (tester) async {
      await _pumpProfile(tester, _CompleteMode.timeout);
      expect(find.text('请求超时'), findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    });

    testWidgets('真正网络错误: 才显示检查网络的文案', (tester) async {
      await _pumpProfile(tester, _CompleteMode.network);
      expect(find.text('网络连接失败，请检查网络后重试'), findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('重试'), findsOneWidget);
    });
  });

  group('我的页游戏资料: 无近期对局是成功结果, 不是失败', () {
    testWidgets('完整查询成功但对局为空: 显示段位 + 暂无近期对局, 无错误无重试',
        (tester) async {
      await _pumpProfile(tester, _CompleteMode.emptyMatches);
      // 绑定卡片与游戏资料区正常显示.
      expect(find.text('KiasaaToT#impig'), findsOneWidget);
      expect(find.text('游戏资料'), findsOneWidget);
      // 诚实的空状态, 不是错误、不是假数据、不是通用「暂无数据」.
      expect(find.text('该玩家暂无近期对局记录'), findsOneWidget);
      expect(find.text(genericFailed), findsNothing);
      expect(find.text('网络连接失败，请检查网络后重试'), findsNothing);
      expect(find.text('重试'), findsNothing);
      expect(find.text('暂无数据'), findsNothing);
    });
  });

  test('l10n: profileNoRecentMatches 在 11 种语言里都有文案', () {
    for (final code in SupportedLocales.codes) {
      final value = tr(code, 'profileNoRecentMatches');
      expect(value.isNotEmpty, isTrue, reason: code);
      expect(value, isNot('profileNoRecentMatches'), reason: code);
    }
  });
}
