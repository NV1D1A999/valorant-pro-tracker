// v1.4.5 测试:
// (a) PlayerPage 每页自持数据: 两页不同身份各显其人, 返回后不串位,
//     且不写共享 AppState;
// (b) 击杀时间线: 按回合/玩家/武器筛选、时间排序、回合内时间格式化
//     (只用比赛相对时间, 绝不出现真实时钟时间);
// (c) KillTimelineCard 点名筛选.
// 不发任何网络请求 (PlayerPage 用 initialData 快照).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/widgets/kill_timeline.dart';

KillEvent kill({
  required int round,
  required String killer,
  required String victim,
  int? timeMs,
  String? weapon,
}) =>
    KillEvent(
      roundNumber: round,
      killerName: killer,
      killerTag: 't',
      killerPuuid: 'p-$killer',
      victimName: victim,
      victimTag: 't',
      victimPuuid: 'p-$victim',
      weaponName: weapon,
      timeInRoundMs: timeMs,
    );

final _timelineKills = [
  kill(round: 1, killer: 'Alice', victim: 'Bob', timeMs: 23000, weapon: 'Vandal'),
  kill(round: 1, killer: 'Carol', victim: 'Dave', timeMs: 41000, weapon: 'Phantom'),
  kill(round: 2, killer: 'Alice', victim: 'Eve', timeMs: 12000, weapon: 'Vandal'),
  kill(round: 2, killer: 'Frank', victim: 'Alice', timeMs: 55000, weapon: 'Operator'),
  kill(round: 3, killer: 'Bob', victim: 'Carol', timeMs: null, weapon: null),
];

void main() {
  group('formatTimeInRound (回合内相对时间)', () {
    test('毫秒 -> m:ss', () {
      expect(formatTimeInRound(0), '0:00');
      expect(formatTimeInRound(23000), '0:23');
      expect(formatTimeInRound(59999), '0:59');
      expect(formatTimeInRound(65000), '1:05');
      expect(formatTimeInRound(125000), '2:05');
    });

    test('缺失/负数 -> null (暂无数据, 不编造)', () {
      expect(formatTimeInRound(null), isNull);
      expect(formatTimeInRound(-100), isNull);
    });

    test('结果里没有任何时钟/日期成分', () {
      // 回合内时间只能是 m:ss 形, 不含年月日时分秒以外的真实时间信息.
      final formatted = formatTimeInRound(3723000)!; // 62:03
      expect(formatted, '62:03');
      expect(formatted.contains(':'), true);
      expect(RegExp(r'^\d+:\d{2}$').hasMatch(formatted), true);
    });
  });

  group('sortKillsChronologically', () {
    test('按回合升序, 同回合按回合内时间升序, 无时间排最后', () {
      final shuffled = [
        _timelineKills[3],
        _timelineKills[0],
        _timelineKills[4],
        _timelineKills[2],
        _timelineKills[1],
      ];
      final sorted = sortKillsChronologically(shuffled);
      expect(
        sorted.map((k) => (k.roundNumber, k.killerName)).toList(),
        [
          (1, 'Alice'),
          (1, 'Carol'),
          (2, 'Alice'),
          (2, 'Frank'),
          (3, 'Bob'),
        ],
      );
      // 不丢弃任何事件, 也不改原列表.
      expect(sorted.length, 5);
      expect(shuffled[0].killerName, 'Frank');
    });
  });

  group('filterKills', () {
    test('按回合筛选', () {
      final r1 = filterKills(_timelineKills, round: 1);
      expect(r1.length, 2);
      expect(r1.every((k) => k.roundNumber == 1), true);
      expect(filterKills(_timelineKills, round: 99), isEmpty);
    });

    test('按玩家筛选: 击杀者或受害者任一侧都算该玩家的事件', () {
      final alice = filterKills(_timelineKills,
          playerKey: killPlayerKey(puuid: 'p-Alice'));
      // Alice 击杀 2 次 + 被 Frank 击杀 1 次.
      expect(alice.length, 3);
      expect(
        alice.map((k) => k.killerName).toList(),
        containsAll(['Alice', 'Alice', 'Frank']),
      );
      final bob = filterKills(_timelineKills,
          playerKey: killPlayerKey(puuid: 'p-Bob'));
      // Bob 被 Alice 击杀 1 次 + 击杀 Carol 1 次.
      expect(bob.length, 2);
      expect(
        filterKills(_timelineKills,
            playerKey: killPlayerKey(puuid: 'p-nobody')),
        isEmpty,
      );
    });

    test('按玩家筛选可用 name#tag 回退 (事件无 puuid 时)', () {
      // 事件本身无 puuid 时, 筛选键按 name#tag 生成, 两侧规则一致才能命中.
      final noPuuidKills = [
        const KillEvent(
          roundNumber: 1,
          killerName: 'Carol',
          killerTag: 't',
          victimName: 'Dave',
          victimTag: 't',
          weaponName: 'Phantom',
          timeInRoundMs: 41000,
        ),
        const KillEvent(
          roundNumber: 2,
          killerName: 'Bob',
          killerTag: 't',
          victimName: 'Carol',
          victimTag: 't',
          weaponName: 'Vandal',
          timeInRoundMs: 12000,
        ),
      ];
      final key = killPlayerKey(name: 'Carol', tag: 't');
      final carol = filterKills(noPuuidKills, playerKey: key);
      expect(carol.length, 2); // 击杀 Dave + 被 Bob 击杀
      // 有 puuid 的事件不会被 name#tag 键误命中 (键规则不同).
      final mismatched = filterKills(_timelineKills, playerKey: key);
      expect(mismatched, isEmpty);
    });

    test('按武器筛选', () {
      expect(filterKills(_timelineKills, weaponName: 'Vandal').length, 2);
      expect(filterKills(_timelineKills, weaponName: 'Phantom').length, 1);
      expect(filterKills(_timelineKills, weaponName: 'Sheriff'), isEmpty);
    });

    test('组合筛选为“与”', () {
      final r = filterKills(_timelineKills,
          round: 2,
          playerKey: killPlayerKey(puuid: 'p-Alice'),
          weaponName: 'Vandal');
      expect(r.length, 1);
      expect(r.first.victimName, 'Eve');
    });

    test('无条件返回全部, 不改原列表', () {
      expect(filterKills(_timelineKills).length, 5);
    });
  });

  group('kill timeline options', () {
    test('killRounds / killWeapons / killPlayerOptions', () {
      expect(killRounds(_timelineKills), [1, 2, 3]);
      expect(killWeapons(_timelineKills), ['Vandal', 'Phantom', 'Operator']);
      final players = killPlayerOptions(_timelineKills);
      expect(players.map((p) => p.label).toList(),
          containsAll(['Alice#t', 'Bob#t', 'Carol#t', 'Dave#t', 'Eve#t', 'Frank#t']));
      expect(players.length, 6);
      // 空列表不产生假选项.
      expect(killRounds([]), isEmpty);
      expect(killWeapons([]), isEmpty);
      expect(killPlayerOptions([]), isEmpty);
    });
  });

  group('PlayerIdentity', () {
    test('fromRiotId / hasPuuid / riotId', () {
      final withPuuid =
          PlayerIdentity.fromRiotId('Alice#1111', puuid: 'puuid-a');
      expect(withPuuid.riotId, 'Alice#1111');
      expect(withPuuid.hasPuuid, true);
      final without = PlayerIdentity.fromRiotId('Bob#2222');
      expect(without.hasPuuid, false);
      expect(PlayerIdentity.fromRiotId('NoTag').tag, '');
    });
  });

  group('KillTimelineCard widget', () {
    String t(String key, {Map<String, String>? params}) =>
        tr('zh-Hans', key, params: params);

    testWidgets('渲染击杀行, 点玩家名筛选, 清除恢复', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: KillTimelineCard(kills: _timelineKills, t: t),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 标题 + 计数.
      expect(find.text('击杀时间线 (5)'), findsOneWidget);
      // 时间为回合内 m:ss, 不是时钟时间.
      expect(find.text('R1 · 0:23'), findsOneWidget);
      expect(find.text('R1 · 0:41'), findsOneWidget);
      // 无时间/无武器的行显示暂无数据, 不编造.
      expect(find.text('R3 · 暂无数据'), findsOneWidget);
      expect(find.text('暂无数据'), findsWidgets);
      // 点 Alice (第一次出现为击杀者): 只剩 Alice 相关事件.
      await tester.tap(find.text('Alice#t').first);
      await tester.pumpAndSettle();
      expect(find.text('Carol#t'), findsNothing);
      expect(find.text('Dave#t'), findsNothing);
      expect(find.text('Bob#t'), findsOneWidget);
      expect(find.text('Eve#t'), findsOneWidget);
      // 清除筛选后全部回来.
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
      expect(find.text('Carol#t'), findsWidgets);
      expect(find.text('Dave#t'), findsOneWidget);
    });

    testWidgets('无击杀数据时显示暂无击杀记录', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KillTimelineCard(kills: const [], t: t),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('击杀时间线 (0)'), findsOneWidget);
      expect(find.text('暂无击杀记录'), findsOneWidget);
    });
  });

  group('PlayerPage per-page state', () {
    PlayerProfile profile(String name, String tag, String puuid,
            {SeasonStats? season}) =>
        PlayerProfile(
            name: name,
            tag: tag,
            puuid: puuid,
            accountLevel: 100,
            currentSeasonId: season?.seasonId,
            currentSeason: season);

    MatchSummary match(String map, String agent) => MatchSummary(
          matchId: 'match-$map',
          mapName: map,
          mode: 'Competitive',
          agentName: agent,
          won: true,
          kills: 20,
          deaths: 10,
          assists: 5,
          acs: 250,
        );

    testWidgets('两页不同身份各显其人, 返回后不串位, 不写共享档案',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      final aliceData = PlayerPageData(
        // v1.4.6 (Bug #2): Alice 的当前赛季胜率是 60.0% (6/10),
        // 与总胜率 80.0% 不同 — 赛季胜率卡必须显示 60.0%,
        // 不再重复总胜率.
        profile: profile('Alice', '1111', 'puuid-a',
            season: const SeasonStats(seasonId: 's1', wins: 6, games: 10)),
        matches: [match('Ascent', 'Jett')],
        stats: const PlayerStats(
            winRate: 0.8, totalMatches: 5, wins: 4, losses: 1, avgKd: 1.5),
      );
      final bobData = PlayerPageData(
        profile: profile('Bob', '2222', 'puuid-b'),
        matches: [match('Bind', 'Sage')],
        stats: const PlayerStats(
            winRate: 0.2, totalMatches: 5, wins: 1, losses: 4, avgKd: 0.8),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            state: state,
            prefs: prefs,
            identity:
                const PlayerIdentity(puuid: 'puuid-a', name: 'Alice', tag: '1111'),
            initialData: aliceData,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // A 页: Alice 的数据.
      expect(find.text('Alice'), findsOneWidget);
      // v1.4.6: 总胜率 80.0% 只出现一次 (胜率卡); 赛季胜率卡显示
      // 当前赛季的 60.0%, 不再重复总胜率.
      expect(find.text('80.0%'), findsOneWidget);
      expect(find.text('60.0%'), findsOneWidget);
      // 2.0.6: 默认语言 zh-Hans, 地图名显示港服简体名 (Ascent -> 义境空岛).
      expect(find.text('义境空岛'), findsOneWidget);
      expect(find.text('Bob'), findsNothing);

      // 再打开 B 页 (压在 A 之上).
      final ctx = tester.element(find.byType(PlayerPage).first);
      Navigator.of(ctx).push(
        MaterialPageRoute(
          builder: (_) => PlayerPage(
            state: state,
            prefs: prefs,
            identity:
                const PlayerIdentity(puuid: 'puuid-b', name: 'Bob', tag: '2222'),
            initialData: bobData,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // B 页: Bob 的数据, 看不到 Alice.
      // Bob 无当前赛季数据: 总胜率 20.0% 只出现一次, 赛季胜率卡为暂无数据.
      expect(find.text('Bob'), findsOneWidget);
      expect(find.text('20.0%'), findsOneWidget);
      expect(find.text('劫境之地'), findsOneWidget);
      expect(find.text('Alice'), findsNothing);
      expect(find.text('义境空岛'), findsNothing);

      // 返回 A 页: 仍是 Alice 的数据 (旧实现会被 Bob 覆盖).
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('80.0%'), findsOneWidget);
      expect(find.text('60.0%'), findsOneWidget);
      expect(find.text('义境空岛'), findsOneWidget);
      expect(find.text('Bob'), findsNothing);

      // 两页都只用快照, 共享 AppState 的档案始终未被写入.
      expect(state.profile, isNull);
      expect(state.matches, isEmpty);
    });
  });
}
