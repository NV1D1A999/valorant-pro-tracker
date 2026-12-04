// 战术地图 MVP (2.0.0 D) widget 测试: 主页空状态 + 今日剩余次数显示.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/pages/tactics_page.dart';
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
}
