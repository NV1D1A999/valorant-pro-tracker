// v2.0.6: 游戏术语全量本地化 (港服名) + 玩家页对局行本地化.
// - 段位/特工/地图/模式/武器名按当前语言切换 (zh-Hans 简体港服名、
//   zh-Hant/zh-TW 繁体港服名、其它语言回落英文); 玩家名 (Riot ID)
//   永不经过 lookup, 原样显示.
// - 未知名字回落英文原串, 永不空白; Radiant (tier 27) 无数字;
//   tier 0 显示牌阶未定/牌階未定.
// - 队列名 (Unrated/Competitive/Premier/Custom) 经官方 TW 来源核实,
//   见 lib/l10n/game_terms.dart 顶部注释.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/game_terms.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

void main() {
  group('v2.0.6 GameTerms 单元测试', () {
    test('zh-Hans: 特工/地图/模式/武器按港服名转简体', () {
      expect(GameTerms.localizeAgent('Reyna', 'zh-Hans'), '蕾娜');
      expect(GameTerms.localizeAgent('Jett', 'zh-Hans'), '婕提');
      expect(GameTerms.localizeMap('Bind', 'zh-Hans'), '劫境之地');
      expect(GameTerms.localizeMap('Lotus', 'zh-Hans'), '莲华古城');
      expect(GameTerms.localizeMode('Deathmatch', 'zh-Hans'), '死斗模式');
      expect(GameTerms.localizeMode('Team Deathmatch', 'zh-Hans'), '团队死斗模式');
      expect(GameTerms.localizeMode('Swiftplay', 'zh-Hans'), '超速冲点');
      expect(GameTerms.localizeWeapon('Vandal', 'zh-Hans'), '暴徒');
      expect(GameTerms.localizeWeapon('Bucky', 'zh-Hans'), '重炮');
    });

    test('zh-Hans: 队列名 (官方 TW 来源核实)', () {
      expect(GameTerms.localizeMode('Unrated', 'zh-Hans'), '一般对战');
      expect(GameTerms.localizeMode('Competitive', 'zh-Hans'), '竞技对战');
      expect(GameTerms.localizeMode('Custom', 'zh-Hans'), '自订对战');
      // Premier 官方 TW 从不翻译, 保持原样.
      expect(GameTerms.localizeMode('Premier', 'zh-Hans'), 'Premier');
    });

    test('zh-Hans: 段位名 (阿拉伯数字, 港服名)', () {
      expect(GameTerms.localizeRank(tier: 24, locale: 'zh-Hans'), '神话1');
      expect(GameTerms.localizeRank(tier: 27, locale: 'zh-Hans'), '辐能战魂');
      expect(GameTerms.localizeRank(tier: 16, locale: 'zh-Hans'), '白金2');
      expect(GameTerms.localizeRank(tier: 0, locale: 'zh-Hans'), '牌阶未定');
      expect(GameTerms.localizeRank(tier: 3, locale: 'zh-Hans'), '铁牌1');
      // 英文名反查也走同一张表.
      expect(
          GameTerms.localizeRank(
              englishName: 'IMMORTAL 1', locale: 'zh-Hans'),
          '神话1');
    });

    test('zh-Hant-HK / zh-TW: 同名繁体', () {
      expect(GameTerms.localizeAgent('Reyna', 'zh-Hant-HK'), '蕾娜');
      expect(GameTerms.localizeMap('Bind', 'zh-Hant-HK'), '劫境之地');
      expect(GameTerms.localizeMode('Unrated', 'zh-Hant-HK'), '一般對戰');
      expect(GameTerms.localizeMode('Premier', 'zh-Hant-HK'), 'Premier');
      expect(GameTerms.localizeRank(tier: 24, locale: 'zh-Hant-HK'), '神話1');
      expect(GameTerms.localizeRank(tier: 27, locale: 'zh-TW'), '輻能戰魂');
      expect(GameTerms.localizeRank(tier: 16, locale: 'zh-TW'), '白金2');
      expect(GameTerms.localizeRank(tier: 0, locale: 'zh-TW'), '牌階未定');
    });

    test('en / 其它语言: 英文原样 (当前行为不变)', () {
      expect(GameTerms.localizeAgent('Reyna', 'en'), 'Reyna');
      expect(GameTerms.localizeMap('Bind', 'en'), 'Bind');
      expect(GameTerms.localizeMode('Unrated', 'en'), 'Unrated');
      expect(GameTerms.localizeRank(tier: 24, locale: 'en'), 'Immortal 1');
      expect(GameTerms.localizeRank(tier: 27, locale: 'en'), 'Radiant');
      expect(GameTerms.localizeRank(tier: 0, locale: 'en'), 'Unranked');
      // ja/ko 等暂无游戏术语表, 回落英文.
      expect(GameTerms.localizeAgent('Reyna', 'ja'), 'Reyna');
      expect(GameTerms.localizeRank(tier: 24, locale: 'ja'), 'Immortal 1');
    });

    test('未知名字回落英文原串, 永不空白', () {
      expect(GameTerms.localizeAgent('NotAnAgent', 'zh-Hans'), 'NotAnAgent');
      expect(GameTerms.localizeMap('NotAMap', 'zh-Hans'), 'NotAMap');
      expect(GameTerms.localizeMode('NotAMode', 'zh-Hans'), 'NotAMode');
      expect(GameTerms.localizeWeapon('NotAWeapon', 'zh-Hans'), 'NotAWeapon');
      expect(GameTerms.localizeRank(englishName: 'NotATier', locale: 'zh-Hans'),
          isNull);
      // 大小写不敏感.
      expect(GameTerms.localizeAgent('reyna', 'zh-Hans'), '蕾娜');
      expect(GameTerms.localizeMode('unrated', 'zh-Hans'), '一般对战');
    });

    test('Riot ID 永不被 lookup 改动', () {
      // 玩家名不走 lookup: 直接断言 lookup 本身不对含 # 的 ID 做任何事
      // (调用方也不应把 Riot ID 传进 lookup; 这里守住函数行为).
      const riotId = 'NV1D1Aww#0802';
      expect(GameTerms.localizeAgent(riotId, 'zh-Hans'), riotId);
      expect(GameTerms.localizeMap(riotId, 'zh-Hans'), riotId);
      expect(GameTerms.localizeMode(riotId, 'zh-Hans'), riotId);
    });

    test('isHans / isHant 判定', () {
      expect(GameTerms.isHans('zh-Hans'), isTrue);
      expect(GameTerms.isHans('zh-Hant-HK'), isFalse);
      expect(GameTerms.isHant('zh-Hant-HK'), isTrue);
      expect(GameTerms.isHant('zh-TW'), isTrue);
      expect(GameTerms.isHant('zh-Hans'), isFalse);
      expect(GameTerms.isHant('en'), isFalse);
    });
  });

  group('v2.0.6 玩家页对局行本地化 (Widget)', () {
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

    Future<void> pumpRow(WidgetTester tester, String locale) async {
      SharedPreferences.setMockInitialValues({'locale': locale});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      expect(state.locale, locale);
      state.testHttpClient = MockClient((_) async => http.Response('{}', 200,
          headers: {'content-type': 'application/json'}));
      final matches = HenrikApi.parseMatches(
        {
          'status': 200,
          'data': [_matchJson()],
        },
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
            matches: matches,
            stats: AppState().aggregateMatches(matches),
            fromComplete: true,
          ),
          region: 'ap',
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    testWidgets('zh-Hans: 对局行显示 蕾娜 · 一般对战 · 劫境之地',
        (tester) async {
      await pumpRow(tester, 'zh-Hans');
      expect(find.textContaining('蕾娜 · 一般对战'), findsOneWidget);
      expect(find.textContaining('劫境之地'), findsOneWidget);
      expect(find.textContaining('Reyna'), findsNothing);
      expect(find.textContaining('Unrated'), findsNothing);
      expect(find.textContaining('Bind'), findsNothing);
      // 玩家名原样显示, 不被翻译.
      expect(find.textContaining('Alice#1111'), findsWidgets);
    });

    testWidgets('zh-Hant-HK: 对局行显示繁体 蕾娜 · 一般對戰 · 劫境之地',
        (tester) async {
      await pumpRow(tester, 'zh-Hant-HK');
      expect(find.textContaining('蕾娜 · 一般對戰'), findsOneWidget);
      expect(find.textContaining('劫境之地'), findsOneWidget);
    });

    testWidgets('en: 对局行保持英文 Reyna · Unrated · Bind', (tester) async {
      await pumpRow(tester, 'en');
      expect(find.textContaining('Reyna · Unrated'), findsOneWidget);
      expect(find.textContaining('Bind'), findsOneWidget);
      expect(find.textContaining('蕾娜'), findsNothing);
    });
  });
}

/// 单场 v4 对局: 特工 Reyna、地图 Bind、模式 Unrated.
Map<String, dynamic> _matchJson() {
  return {
    'metadata': {
      'match_id': 'm1',
      'map': {'name': 'Bind'},
      'mode': 'Unrated',
      'game_start': 1700000000,
      'game_length': 1800,
    },
    'players': [
      {
        'puuid': 'puuid-alice',
        'name': 'Alice',
        'tag': '1111',
        'team_id': 'Red',
        'agent': {'name': 'Reyna'},
        'stats': {
          'kills': 12,
          'deaths': 6,
          'assists': 7,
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
        'team_id': 'Blue',
        'agent': {'name': 'Sova'},
        'stats': {'kills': 5, 'deaths': 12, 'assists': 1, 'score': 900},
        'damage': {'dealt': 700},
      },
    ],
    'teams': [
      {'team_id': 'Red', 'rounds_won': 13},
      {'team_id': 'Blue', 'rounds_won': 5},
    ],
  };
}
