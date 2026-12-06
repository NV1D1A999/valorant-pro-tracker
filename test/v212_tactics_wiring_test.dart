// 2.1.2 战术页接线测试: 地图详情页按图预选 + 准星库收藏拿到 SharedPreferences.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/tactics_page.dart';
import 'package:valorant_pro_tracker/services/tactics_api.dart';
import 'package:valorant_pro_tracker/services/tactics_assets.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/theme.dart';

const _base = 'https://backend.example.com';
const _mapUuid = '2c9d57ec-4b7a-1e9e-9c9a-123456789abc';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

MockClient _mockClient(List<Uri> seen) {
  return MockClient((request) async {
    seen.add(request.url);
    final path = request.url.path;
    if (request.url.host == 'valorant-api.com') {
      if (path == '/v1/maps') return _json({'status': 200, 'data': []});
      if (path == '/v1/agents') return _json({'status': 200, 'data': []});
      if (path == '/v1/version') {
        return _json({
          'status': 200,
          'data': {'riotClientVersion': 'release-01.00'},
        });
      }
      return _json({'status': 404, 'data': []}, 404);
    }
    if (path == '/api/v1/tactics') return _json({'total': 0, 'plans': []});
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
    if (path == '/api/v1/tactics/folders') return _json({'folders': []});
    return _json({'error': 'NOT_FOUND', 'message': 'not found'}, 404);
  });
}

Future<void> _pump(
  WidgetTester tester,
  AppState state,
  MockClient client, {
  String? initialMapUuid,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: TacticsPage(
        state: state,
        tacticsApi: TacticsApi(
          backendBaseUrl: _base,
          tokenProvider: () => 'tok-1',
          client: client,
        ),
        tacticsAssets: TacticsAssets(client: client),
        initialMapUuid: initialMapUuid,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('initialMapUuid 会作为 mapUuid 发给战术列表接口', (tester) async {
    final seen = <Uri>[];
    final state = AppState();
    state.backendToken = 'tok-1';
    await _pump(tester, state, _mockClient(seen), initialMapUuid: _mapUuid);
    final plans = seen.where((u) => u.path == '/api/v1/tactics');
    expect(plans, isNotEmpty);
    expect(plans.first.queryParameters['mapUuid'], _mapUuid);
  });

  testWidgets('不传 initialMapUuid 时不带 mapUuid 过滤', (tester) async {
    final seen = <Uri>[];
    final state = AppState();
    state.backendToken = 'tok-1';
    await _pump(tester, state, _mockClient(seen));
    final plans = seen.where((u) => u.path == '/api/v1/tactics');
    expect(plans, isNotEmpty);
    expect(plans.first.queryParameters.containsKey('mapUuid'), isFalse);
  });

  test('AppState.prefs: load 之前为 null, load 之后返回同一份', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    expect(state.prefs, isNull);
    await state.load(prefs);
    expect(state.prefs, same(prefs));
  });
}
