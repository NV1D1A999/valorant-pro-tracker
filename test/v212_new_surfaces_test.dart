// 2.1.2 新表面功能测试: 准星代码解析/生成、eDPI/cm360、种子数据、
// 准星库/名片接口回退、准星预览渲染、对比页/准星库/名片页入口渲染.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/compare_page.dart';
import 'package:valorant_pro_tracker/pages/crosshair_library_page.dart';
import 'package:valorant_pro_tracker/pages/player_card_page.dart';
import 'package:valorant_pro_tracker/services/crosshair_api.dart';
import 'package:valorant_pro_tracker/services/player_card_api.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/widgets/crosshair_preview.dart';

/// Mock JSON 响应 (必须用 Response.bytes + utf-8 头: http.Response(String)
/// 会把非 ASCII 体按 latin1 解码, 中文会乱码导致 jsonDecode 失败.
http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  group('CrosshairSettings.tryParse', () {
    test('TenZ 代码: 青色、无描边、内线 2/间距 1、外线关', () {
      final s = CrosshairSettings.tryParse(
        '0;s;1;P;c;5;o;0;f;0;0l;2;0v;2;0g;1;0o;1;0a;1;0f;0;1b;0',
      );
      expect(s, isNotNull);
      expect(s!.colorId, 5);
      expect(s.color.value, 0xFF00FFFF);
      expect(s.outlinesVisible, isFalse); // o;0 描边不透明度 0
      expect(s.innerLength, 2);
      expect(s.innerVerticalLength, 2);
      expect(s.innerSeparateVertical, isTrue);
      expect(s.innerOffset, 1);
      expect(s.innerOpacity, 1);
      expect(s.outerShow, isFalse);
      expect(s.centerDot, isFalse);
    });

    test('aspas 代码: 默认白色、描边关、内线 4/间距 0', () {
      final s = CrosshairSettings.tryParse(
        '0;P;h;0;0l;4;0o;0;0a;1;0f;0;1b;0',
      );
      expect(s, isNotNull);
      expect(s!.colorId, 0);
      expect(s.outlines, isFalse);
      expect(s.innerLength, 4);
      expect(s.innerOffset, 0);
    });

    test('Boaster 代码: 绿准星点、内线长度 0 (纯点)', () {
      final s = CrosshairSettings.tryParse(
        '0;s;1;P;c;1;o;1;d;1;0l;0;0o;2;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;S;c;1;o;1',
      );
      expect(s, isNotNull);
      expect(s!.centerDot, isTrue);
      expect(s.colorId, 1);
      expect(s.innerLength, 0);
    });

    test('代码 0 = 游戏默认准星', () {
      expect(
        CrosshairSettings.tryParse('0'),
        CrosshairSettings.defaults,
      );
    });

    test('自定义颜色 c;8 + u 解析为 hex', () {
      final s = CrosshairSettings.tryParse('0;P;c;8;u;00DD00FF;0l;4');
      expect(s, isNotNull);
      expect(s!.colorId, 8);
      expect(s.color.value, 0xFF00DD00);
    });

    test('非法代码返回 null, 不抛错', () {
      expect(CrosshairSettings.tryParse(''), isNull);
      expect(CrosshairSettings.tryParse('hello'), isNull);
      expect(CrosshairSettings.tryParse('1;P;c;5'), isNull);
    });

    test('round-trip: 种子代码解析 -> 生成 -> 再解析, 设置相同', () {
      for (final entry in seedProSettings) {
        final first = CrosshairSettings.tryParse(entry.crosshairCode);
        expect(first, isNotNull, reason: entry.playerName);
        final second =
            CrosshairSettings.tryParse(first!.toCode());
        expect(second, first, reason: entry.playerName);
      }
    });
  });

  group('eDPI / cm360', () {
    test('800 DPI x 0.3 = 240 eDPI, 54.43 cm/360', () {
      expect(edpiOf(800, 0.3), 240);
      expect(cm360Of(240), closeTo(54.43, 0.05));
    });

    test('1600 DPI x 0.14 = 224 eDPI', () {
      expect(edpiOf(1600, 0.14), closeTo(224, 0.01));
      expect(cm360Of(224), closeTo(58.31, 0.05));
    });

    test('eDPI 为 0 时 cm360 为 NaN, 不崩溃', () {
      expect(cm360Of(0).isNaN, isTrue);
    });
  });

  group('seedProSettings', () {
    test('每条都有来源 + 核实日期 + 赛区, 代码/DPI/灵敏度非空且可解析', () {
      expect(seedProSettings.length, 128);
      for (final e in seedProSettings) {
        expect(e.playerName, isNotEmpty);
        expect(e.team, isNotEmpty);
        expect(e.region,
            isIn(['Americas', 'EMEA', 'Pacific', 'CN', 'Streamer']),
            reason: e.playerName);
        expect(e.crosshairCode, isNotEmpty);
        expect(CrosshairSettings.tryParse(e.crosshairCode), isNotNull,
            reason: e.playerName);
        expect(e.dpi, greaterThan(0));
        expect(e.sensitivity, greaterThan(0));
        expect(e.source, isNotEmpty);
        expect(e.verifiedDate, isNotEmpty);
        expect(e.edpi, greaterThan(0));
        expect(e.cm360, greaterThan(0));
      }
    });

    test('2.1.5: 共 128 条, 无重名/重 id, Derke 转会 Vitality, '
        'd4v41 属 CN, 含 ZmjjKK, 各赛区数量正确', () {
      expect(seedProSettings.length, 128);
      final names =
          seedProSettings.map((e) => e.playerName.toLowerCase()).toList();
      expect(names.toSet().length, names.length);
      final ids = seedProSettings.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
      final derke =
          seedProSettings.singleWhere((e) => e.playerName == 'Derke');
      expect(derke.team, 'Team Vitality');
      expect(derke.region, 'EMEA');
      final d4v41 =
          seedProSettings.singleWhere((e) => e.playerName == 'd4v41');
      expect(d4v41.team, 'XLG Esports');
      expect(d4v41.region, 'CN');
      final zmjjkk =
          seedProSettings.singleWhere((e) => e.playerName == 'ZmjjKK');
      expect(zmjjkk.team, 'EDward Gaming');
      expect(zmjjkk.region, 'CN');
      expect(zmjjkk.dpi, 800);
      expect(zmjjkk.sensitivity, 0.395);
      expect(zmjjkk.mainAgents, ['Jett', 'Neon']);
      expect(zmjjkk.verifiedDate, '2026-12-02');
      final byRegion = <String, int>{};
      for (final e in seedProSettings) {
        byRegion[e.region] = (byRegion[e.region] ?? 0) + 1;
      }
      expect(byRegion['Americas'], 26);
      expect(byRegion['EMEA'], 49);
      expect(byRegion['Pacific'], 25);
      expect(byRegion['CN'], 13);
      expect(byRegion['Streamer'], 15);
    });
  });

  group('CrosshairApi', () {
    test('后端 404 时回退内置种子, lastUsedBackend=false', () async {
      final api = CrosshairApi(
        backendBaseUrl: 'https://backend.example.com',
        tokenProvider: () => 'tok',
        client: MockClient((_) async => http.Response('not found', 404)),
      );
      final items = await api.list(limit: 500);
      expect(api.lastUsedBackend, isFalse);
      expect(items.length, seedProSettings.length);
      expect(items.first.playerName, seedProSettings.first.playerName);
    });

    test('后端 200 但空列表时回退内置种子, 不展示空页', () async {
      final api = CrosshairApi(
        backendBaseUrl: 'https://backend.example.com',
        tokenProvider: () => 'tok',
        client: MockClient((_) async => _json({'items': []})),
      );
      final items = await api.list(limit: 500);
      expect(api.lastUsedBackend, isFalse);
      expect(items.length, seedProSettings.length);
      expect(items.first.playerName, seedProSettings.first.playerName);
    });

    test('后端返回数据时用后端数据, lastUsedBackend=true', () async {
      final api = CrosshairApi(
        backendBaseUrl: 'https://backend.example.com',
        tokenProvider: () => 'tok',
        client: MockClient((req) async {
          expect(req.url.path, '/api/v1/crosshairs');
          return _json({
            'items': [
              {
                'id': 'api-1',
                'playerName': 'ApiPro',
                'team': 'ApiTeam',
                'mainAgents': ['Jett'],
                'crosshairCode': '0;P;c;5;0l;4;0o;2;0a;1;1b;0',
                'dpi': 800,
                'sensitivity': 0.3,
                'source': 'ProSettings.net',
                'verifiedDate': '2026-12-01',
              },
            ],
          });
        }),
      );
      // 后端条目 + 种子合并: ApiPro 在前, 其余为种子.
      final items = await api.list(limit: 500);
      expect(api.lastUsedBackend, isTrue);
      expect(items.length, seedProSettings.length + 1);
      expect(items.first.playerName, 'ApiPro');
      expect(items.first.edpi, 240);
    });

    test('后端 + 种子合并去重: 同名 (大小写不同) 以后端为准', () async {
      final api = CrosshairApi(
        backendBaseUrl: 'https://backend.example.com',
        tokenProvider: () => 'tok',
        client: MockClient((_) async => _json({
              'items': [
                {
                  'id': 'api-tenz',
                  'playerName': 'TENZ',
                  'team': 'Sentinels',
                  'region': 'Americas',
                  'mainAgents': ['Jett'],
                  'crosshairCode': '0;P;c;1;0l;4',
                  'dpi': 800,
                  'sensitivity': 0.5,
                  'source': 'ProSettings.net',
                  'verifiedDate': '2026-12-07',
                },
                {
                  'id': 'api-new',
                  'playerName': 'NewPro',
                  'team': 'NewTeam',
                  'region': 'EMEA',
                  'mainAgents': ['Sova'],
                  'crosshairCode': '0;P;c;5;0l;4;0o;2;0a;1;1b;0',
                  'dpi': 800,
                  'sensitivity': 0.3,
                  'source': 'ProSettings.net',
                  'verifiedDate': '2026-12-07',
                },
              ],
            })),
      );
      final items = await api.list(limit: 500);
      expect(api.lastUsedBackend, isTrue);
      // 种子 128 + 后端新选手 1; TENZ 与种子 TenZ 去重, 后端版胜出.
      expect(items.length, seedProSettings.length + 1);
      final tenz =
          items.where((e) => e.playerName.toLowerCase() == 'tenz').toList();
      expect(tenz.length, 1);
      expect(tenz.first.id, 'api-tenz');
      expect(tenz.first.crosshairCode, '0;P;c;1;0l;4');
      expect(tenz.first.region, 'Americas');
      expect(items.any((e) => e.playerName == 'NewPro'), isTrue);
    });

    test('无后端地址时直接用种子, 不发请求', () async {
      var called = false;
      final api = CrosshairApi(
        backendBaseUrl: '',
        tokenProvider: () => null,
        client: MockClient((_) async {
          called = true;
          return http.Response('', 500);
        }),
      );
      final items = await api.list(limit: 3);
      expect(called, isFalse);
      expect(items.length, 3);
    });
  });

  group('PlayerCardApi', () {
    test('后端未上线时设置只存本机, load 读回一致', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final api = PlayerCardApi(
        backendBaseUrl: 'https://backend.example.com',
        tokenProvider: () => 'tok',
        client: MockClient((_) async => http.Response('nope', 404)),
        prefs: prefs,
      );
      const settings = PlayerCardSettings(
        isPublic: true,
        riotDataPublic: true,
        templateId: 'crimson',
      );
      final synced = await api.save(settings);
      expect(synced, isFalse);
      expect(api.lastUsedBackend, isFalse);
      final loaded = await api.load();
      expect(loaded, settings);
    });

    test('后端返回设置时用后端数据并缓存到本机', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final api = PlayerCardApi(
        backendBaseUrl: 'https://backend.example.com',
        tokenProvider: () => 'tok',
        client: MockClient((_) async => _json({
              'isPublic': true,
              'riotDataPublic': false,
              'templateId': 'frost',
              'shareUrl': 'https://example.com/card/abc',
            })),
        prefs: prefs,
      );
      final loaded = await api.load();
      expect(api.lastUsedBackend, isTrue);
      expect(loaded.isPublic, isTrue);
      expect(loaded.templateId, 'frost');
      expect(loaded.shareUrl, 'https://example.com/card/abc');
    });
  });

  group('CrosshairPreview widget', () {
    testWidgets('合法代码渲染 CustomPaint; 非法代码显示占位图标',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CrosshairPreview(
              code: '0;P;c;5;h;0;0l;4;0o;2;0a;1;1b;0',
              size: 72,
            ),
          ),
        ),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is CrosshairPainter,
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CrosshairPreview(code: 'not-a-code', size: 72),
          ),
        ),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is CrosshairPainter,
        ),
        findsNothing,
      );
      expect(find.byIcon(Icons.question_mark), findsOneWidget);
    });
  });

  group('新页面入口渲染', () {
    testWidgets('对比页: 两个输入框 + 额度明示', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: ComparePage(state: state, prefs: prefs),
        ),
      );
      await tester.pump();
      expect(find.text('玩家数据对比'), findsWidgets);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text('本次对比计 2 次查询（免费账号每天 5 次）'),
          findsOneWidget);
    });

    testWidgets('准星库页: 三个 Tab + 种子选手出现', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: CrosshairLibraryPage(state: state, prefs: prefs),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('准星库'), findsWidgets);
      expect(find.text('灵敏度库'), findsWidgets);
      expect(find.text('选手资料'), findsWidgets);
      expect(find.text('TenZ · Sentinels'), findsOneWidget);
      expect(find.byType(CrosshairPreview), findsWidgets);
    });

    testWidgets('名片页未登录时显示登录提示, 不崩溃', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerCardPage(state: state, prefs: prefs),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('我的电竞名片'), findsWidgets);
      expect(find.text(state.t('backendNotLoggedIn')), findsOneWidget);
    });
  });
}
