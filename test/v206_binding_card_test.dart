// v2.0.6: 我的页已绑定卡片收紧 — Riot ID + 赛区放左边一列,
// 「解绑账号」按钮放同一行右侧垂直居中, 不再独占一行留大片空白.
// 未绑定 / 加载中状态保持原样.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'),
            (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('已绑定: 「解绑账号」与 Riot ID 同一行, 不再独占一行',
      (tester) async {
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
    state.testHttpClient = MockClient((req) async {
      if (req.url.path == '/api/v1/me/binding') {
        return _json({'binding': _bindingJson});
      }
      // 配额/头像/游戏资料等其它调用: 失败不阻塞绑定卡片.
      return _json({'error': 'NOT_FOUND'}, 404);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: ProfilePage(state: state, prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();

    // 已绑定状态渲染出来.
    expect(find.text('KiasaaToT#impig'), findsOneWidget);
    expect(find.text('AP'), findsOneWidget);
    expect(find.text('解绑账号'), findsOneWidget);
    expect(find.text('已绑定'), findsOneWidget);

    // 核心断言: 按钮与 Riot ID 文本共用至少一个 Row 祖先
    // (旧布局里按钮在 Align 里独占一行, 与 Riot ID 没有共同 Row).
    final buttonRows = find
        .ancestor(
            of: find.text('解绑账号'), matching: find.byType(Row))
        .evaluate()
        .map((e) => e.widget)
        .toSet();
    final riotIdRows = find
        .ancestor(
            of: find.text('KiasaaToT#impig'), matching: find.byType(Row))
        .evaluate()
        .map((e) => e.widget)
        .toSet();
    expect(buttonRows.intersection(riotIdRows).isNotEmpty, isTrue,
        reason: '解绑账号按钮应与 Riot ID 在同一行 (共用 Row 祖先)');

    // 按钮不再被 Align(centerRight) 包着独占一行.
    // 注意: OutlinedButton 内部自带一个 Align(center) 居中 label,
    // 所以不能断言「没有任何 Align 祖先」; 只排除右对齐的那个.
    final buttonAligns = find
        .ancestor(of: find.text('解绑账号'), matching: find.byType(Align))
        .evaluate()
        .map((e) => e.widget as Align);
    expect(
        buttonAligns.any((a) => a.alignment == Alignment.centerRight),
        isFalse,
        reason: '按钮不应再用 Align(centerRight) 右对齐独占一行');
  });

  testWidgets('未绑定状态不变: 仍显示绑定提示 + 「绑定游戏账号」',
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
    expect(find.text('解绑账号'), findsNothing);
  });
}
