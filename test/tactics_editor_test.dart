// 战术地图 MVP (2.0.0 D) widget 测试: 主页空状态 + 今日剩余次数显示.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/pages/tactics_page.dart';
import 'package:valorant_pro_tracker/models/tactics.dart' hide TacticsPage;
import 'package:valorant_pro_tracker/pages/tactics_editor_page.dart';
import 'package:valorant_pro_tracker/services/tactics_api.dart';
import 'package:valorant_pro_tracker/services/tactics_assets.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/theme.dart';

const _base = 'https://backend.example.com';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

MockClient _mockClient() {
  return MockClient((request) async {
    final path = request.url.path;
    if (request.url.host == 'valorant-api.com') {
      if (path == '/v1/maps') return _json({'status': 200, 'data': []});
      if (path == '/v1/agents') return _json({'status': 200, 'data': []});
      if (path == '/v1/version') return _json({'status': 200, 'data': {'riotClientVersion': 'release-01.00'}});
      return _json({'status': 404, 'data': []}, 404);
    }
    if (path == '/api/v1/tactics') {
      return _json({'total': 0, 'plans': []});
    }
    if (path == '/api/v1/tactics/limits') {
      return _json({
        'plan': 'free',
        'limit': 5,
        'used': 2,
        'remaining': 3,
        'day': '2026-12-04',
        'resetAt': '2026-12-04T16:00:00.000Z',
        'enabled': true,
      });
    }
    if (path == '/api/v1/tactics/folders') {
      return _json({'folders': []});
    }
    return _json({'error': 'NOT_FOUND', 'message': 'not found'}, 404);
  });
}

void main() {
  testWidgets('未登录显示登录提示, 不编假方案', (tester) async {
    final state = AppState();
    final client = _mockClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TacticsPage(
          state: state,
          tacticsApi: TacticsApi(backendBaseUrl: _base, tokenProvider: () => null, client: client),
          tacticsAssets: TacticsAssets(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('请先登录后端账号'), findsOneWidget);
    expect(find.text('暂无战术方案'), findsNothing);
  });

  testWidgets('已登录空列表显示空状态与今日剩余次数', (tester) async {
    final state = AppState();
    state.backendToken = 'tok-1';
    final client = _mockClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TacticsPage(
          state: state,
          tacticsApi: TacticsApi(backendBaseUrl: _base, tokenProvider: () => 'tok-1', client: client),
          tacticsAssets: TacticsAssets(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无战术方案'), findsOneWidget);
    expect(find.text('今日还可创建 3 次'), findsOneWidget);
    expect(find.text('新建战术方案'), findsOneWidget);
  });

  testWidgets('限额用完显示 0 次', (tester) async {
    final state = AppState();
    state.backendToken = 'tok-1';
    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.url.host == 'valorant-api.com') return _json({'status': 200, 'data': []});
      if (path == '/api/v1/tactics') return _json({'total': 0, 'plans': []});
      if (path == '/api/v1/tactics/limits') {
        return _json({
          'plan': 'free',
          'limit': 5,
          'used': 5,
          'remaining': 0,
          'day': '2026-12-04',
          'resetAt': '2026-12-04T16:00:00.000Z',
          'enabled': true,
        });
      }
      if (path == '/api/v1/tactics/folders') return _json({'folders': []});
      return _json({'error': 'NOT_FOUND', 'message': 'not found'}, 404);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TacticsPage(
          state: state,
          tacticsApi: TacticsApi(backendBaseUrl: _base, tokenProvider: () => 'tok-1', client: client),
          tacticsAssets: TacticsAssets(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('今日还可创建 0 次'), findsOneWidget);
  });

  testWidgets('2.0.8 英文语言下战术页全英文, 无中文残留', (tester) async {
    final state = AppState();
    state.locale = 'en';
    state.backendToken = 'tok-1';
    final client = _mockClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TacticsPage(
          state: state,
          tacticsApi: TacticsApi(backendBaseUrl: _base, tokenProvider: () => 'tok-1', client: client),
          tacticsAssets: TacticsAssets(client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No tactics plans yet'), findsOneWidget);
    expect(find.text('3 creations left today'), findsOneWidget);
    expect(find.text('New tactics plan'), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.text('Shared with me'), findsOneWidget);
    expect(find.text('暂无战术方案'), findsNothing);
    expect(find.text('今日还可创建 3 次'), findsNothing);
    // 整个页面不应出现任何中文字符.
    final cjk = RegExp(r'[\u4e00-\u9fff]');
    for (final e in tester.widgetList<Text>(find.byType(Text))) {
      final data = e.data ?? '';
      expect(cjk.hasMatch(data), isFalse, reason: 'Chinese text found: $data');
    }
  });

  Future<void> pumpEditor(WidgetTester tester) async {
    final state = AppState();
    state.backendToken = 'tok-1';
    final client = _mockClient();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: TacticsEditorPage(
          state: state,
          assets: TacticsAssets(client: client),
          api: TacticsApi(backendBaseUrl: _base, tokenProvider: () => 'tok-1', client: client),
          limits: TacticsLimits.empty(),
          newMap: const TacticsMapInfo(uuid: 'm1', displayName: 'Ascent', minimapUrl: '', splashUrl: ''),
          newSide: 'attack',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // 模拟真机逐字输入: 按当前光标位置插入一个字符 (真机上引擎就是这么做的).
  // 旧 bug 下每次按键后控制器重建, 光标变成无效, 下一个字插到 0 号位, 字打出来是反的.
  testWidgets('2.0.8 说明框连续打字顺序正确, 删除后焦点不丢', (tester) async {
    await pumpEditor(tester);
    final notesFinder = find.byKey(const ValueKey('notes-0'));
    expect(notesFinder, findsOneWidget);
    await tester.tap(notesFinder);
    await tester.pump();
    TextEditingController ctrl() => tester.widget<TextField>(notesFinder).controller!;
    // 逐字打 a b c, 每次插在当前光标处; 光标无效时真机插到 0 号位 (用户看到的字是反的).
    Future<void> type(String ch) async {
      final v = ctrl().value;
      final pos = v.selection.isValid ? v.selection.extentOffset : 0;
      final nt = v.text.replaceRange(pos, pos, ch);
      tester.testTextInput.updateEditingValue(
        TextEditingValue(text: nt, selection: TextSelection.collapsed(offset: pos + ch.length)),
      );
      await tester.pump();
    }

    await type('a');
    await type('b');
    await type('c');
    expect(ctrl().text, 'abc');
    // 旧 bug: 每次按键后控制器重建, 光标变无效; 修复后光标应跟在末尾.
    expect(ctrl().value.selection, const TextSelection.collapsed(offset: 3));
    // 删一个字: 旧 bug 是删完键盘收起、焦点丢失, 后续按键进不去.
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(ctrl().text, 'ab');
    expect(ctrl().value.selection, const TextSelection.collapsed(offset: 2));
    await type('d');
    expect(ctrl().text, 'abd');
  });

  testWidgets('2.0.8 切换步骤时说明框同步对应步骤的说明', (tester) async {
    await pumpEditor(tester);
    final notes0 = find.byKey(const ValueKey('notes-0'));
    await tester.tap(notes0);
    await tester.pump();
    tester.testTextInput.enterText('ab');
    await tester.pump();
    expect(tester.widget<TextField>(notes0).controller!.text, 'ab');
    // 新建第 2 步: 说明框切到新步骤, 应为空.
    await tester.tap(find.text('+ 添加步骤'));
    await tester.pumpAndSettle();
    final notes1 = find.byKey(const ValueKey('notes-1'));
    expect(notes1, findsOneWidget);
    expect(tester.widget<TextField>(notes1).controller!.text, '');
    // 切回第 1 步: 第 1 步的说明 ab 应恢复.
    await tester.tap(find.text('第 1 步 开局站位'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notes-0')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('notes-0'))).controller!.text, 'ab');
  });
}
