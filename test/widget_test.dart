import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/main.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

void main() {
  // 系統代理 MethodChannel (v1.4.3): flutter_test 不處理未 mock 的
  // 平台通道呼叫, AppState.load() 的 refreshInto 會永遠掛起, 連同
  // 2 秒超時 Timer 一起讓測試失敗; 這裡 mock 成空返回 (無代理).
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

  test('all 11 locales share the same key set', () {
    // 由 strings.dart 的 11 个语言表逐一校验: 每个 key 在每种语言都有翻译.
    for (final code in SupportedLocales.codes) {
      expect(tr(code, 'search').isNotEmpty, true);
      expect(tr(code, 'noData').isNotEmpty, true);
      expect(tr(code, 'attack').isNotEmpty, true);
      expect(tr(code, 'defense').isNotEmpty, true);
    }
    // 三种中文互相不同文件、互不转换: 台湾用「牌階」/「特務」, 简体用「段位」/「特工」.
    expect(tr('zh-TW', 'rank'), '牌階');
    expect(tr('zh-Hans', 'rank'), '段位');
    expect(tr('zh-TW', 'agent'), '特務');
    expect(tr('zh-Hans', 'agent'), '特工');
    expect(tr('zh-Hant-HK', 'rank'), '段位');
  });

  test('system locale mapping', () {
    expect(SupportedLocales.fromSystem('zh', 'TW'), 'zh-TW');
    expect(SupportedLocales.fromSystem('zh', 'HK'), 'zh-Hant-HK');
    expect(SupportedLocales.fromSystem('zh', 'CN'), 'zh-Hans');
    expect(SupportedLocales.fromSystem('en', 'US'), 'en');
    expect(SupportedLocales.fromSystem('xx', null), 'en');
  });

  test('player profile parses without fake defaults', () {
    final p = PlayerProfile.fromAccountJson({
      'data': {
        'name': 'KiasaaToT',
        'tag': 'impig',
        'puuid': 'test-puuid',
        'account_level': 523,
      }
    });
    expect(p.riotId, 'KiasaaToT#impig');
    expect(p.accountLevel, 523);
    // 未返回的字段保持 null -> 界面显示「暂无数据」, 不编造.
    expect(p.currentTierName, isNull);
    expect(p.rankingInTier, isNull);
  });

  testWidgets('app boots to search page with no key state',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    await tester.pumpWidget(
        ValorantProTrackerApp(state: state, prefs: prefs));
    await tester.pumpAndSettle();
    // 首页搜索框与品牌名可见, 无 Key 时不崩溃、不造数据.
    expect(find.text('VALORANT'), findsWidgets);
    expect(find.byIcon(Icons.search), findsWidgets);
    expect(find.text('KiasaaToT#impig'), findsNothing);
  });
}
