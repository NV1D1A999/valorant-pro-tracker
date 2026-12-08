// 2.1.7: 历史赛季表现 — 按大版本折叠分组.
// 分组 (纯函数) + 本地化 + 展开/收起独立性 + RR 缺失诚实边界.
// 数据口径: Henrik by_season 只给 wins / number_of_games / final_rank,
// 不提供单 ACT 的 RR — 分组只搬运已有字段, ACT 行不显示 RR.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/services/season_table.dart';
import 'package:valorant_pro_tracker/widgets/season_history_groups.dart';

final _acts = kBundledSeasonActs;

SeasonStats _s(String id,
        {int? wins, int? games, int? rank, String? rankName}) =>
    SeasonStats(
        seasonId: id,
        wins: wins,
        games: games,
        finalRank: rank,
        finalRankName: rankName);

/// 测试用 t(): 只覆盖本组件用到的 key, 其余回退 key 本身.
String _t(String key, {Map<String, String>? params}) {
  const table = {
    'seasonActCount': '{n} 幕',
    'seasonHistoryHint': '点击对应大版本查看详细赛季数据',
    'unknownSeason': '未知赛季',
    'seasonRank': '本赛季段位',
    'seasonGames': '场次',
    'winRate': '胜率',
    'noData': '暂无数据',
  };
  var v = table[key] ?? key;
  params?.forEach((k, val) => v = v.replaceAll('{$k}', val));
  return v;
}

void main() {
  group('findSeasonAct', () {
    test('短 id e10a4 -> V25 ACT IV', () {
      final a = findSeasonAct('e10a4', _acts);
      expect(a?.episode, 'V25');
      expect(a?.act, 'ACT IV');
    });

    test('短 id e11a6 -> V26 ACT VI', () {
      final a = findSeasonAct('e11a6', _acts);
      expect(a?.episode, 'V26');
      expect(a?.act, 'ACT VI');
    });

    test('uuid 匹配', () {
      final a = findSeasonAct(
          'ac12e9b3-47e6-9599-8fa1-0bb473e5efc7', _acts);
      expect(a?.episode, 'V25');
      expect(a?.act, 'ACT IV');
    });

    test('占位条目 e12aV27 -> null (不编造)', () {
      expect(findSeasonAct('e12aV27', _acts), isNull);
    });

    test('越界短 id -> null', () {
      expect(findSeasonAct('e99a1', _acts), isNull);
    });
  });

  group('localizeEpisodeName / localizeActName', () {
    test('EPISODE 9 -> 简体 第九章, 英文原样', () {
      expect(localizeEpisodeName('EPISODE 9', 'zh-Hans'), '第九章');
      expect(localizeEpisodeName('EPISODE 9', 'en'), 'EPISODE 9');
    });

    test('V25 保留原样 (中英文一致)', () {
      expect(localizeEpisodeName('V25', 'zh-Hans'), 'V25');
      expect(localizeEpisodeName('V25', 'en'), 'V25');
    });

    test('ACT VI -> 简体 第六幕, 英文原样', () {
      expect(localizeActName('ACT VI', 'zh-Hans'), '第六幕');
      expect(localizeActName('ACT VI', 'en'), 'ACT VI');
    });
  });

  group('groupSeasonsByEpisode', () {
    test('多赛季按大版本分组, 最新组在前, 组内 ACT 最新在前', () {
      final groups = groupSeasonsByEpisode([
        _s('e10a4', wins: 163, games: 324, rank: 25, rankName: 'Immortal 2'),
        _s('e10a5', wins: 66, games: 116, rank: 26, rankName: 'Immortal 3'),
        _s('e10a6', wins: 57, games: 128, rank: 24, rankName: 'Immortal 1'),
        _s('e9a1', wins: 80, games: 150, rank: 27, rankName: 'Radiant'),
        _s('e9a2', wins: 70, games: 140, rank: 21, rankName: 'Ascendant 1'),
        _s('e11a6', wins: 10, games: 20, rank: 24, rankName: 'Immortal 1'),
      ], _acts);
      expect(groups.map((g) => g.episode).toList(),
          ['V26', 'V25', 'EPISODE 9']);
      final v25 = groups[1];
      expect(v25.acts.map((r) => r.act?.act).toList(),
          ['ACT VI', 'ACT V', 'ACT IV']);
      final ep9 = groups[2];
      expect(ep9.acts.map((r) => r.act?.act).toList(),
          ['ACT II', 'ACT I']);
    });

    test('每 ACT 保留自己的段位/场次/胜率, 不互相串', () {
      final groups = groupSeasonsByEpisode([
        _s('e10a6', wins: 57, games: 128, rank: 24, rankName: 'Immortal 1'),
        _s('e10a5', wins: 66, games: 116, rank: 26, rankName: 'Immortal 3'),
        _s('e10a4', wins: 163, games: 324, rank: 25, rankName: 'Immortal 2'),
      ], _acts);
      final v25 = groups.single;
      expect(v25.acts[0].stats.finalRank, 24);
      expect(v25.acts[0].stats.games, 128);
      expect(v25.acts[0].stats.winRate, closeTo(57 / 128, 0.001));
      expect(v25.acts[1].stats.finalRank, 26);
      expect(v25.acts[1].stats.games, 116);
      expect(v25.acts[2].stats.finalRank, 25);
      expect(v25.acts[2].stats.games, 324);
    });

    test('无法对应赛季表的行进未知组 (最后), 数据不丢失', () {
      final groups = groupSeasonsByEpisode([
        _s('e10a4', wins: 163, games: 324, rank: 25, rankName: 'Immortal 2'),
        _s('e12aV27', wins: 2, games: 5, rank: 21, rankName: 'Ascendant 1'),
      ], _acts);
      expect(groups.length, 2);
      expect(groups.last.episode, isEmpty);
      expect(groups.last.key, '__unknown__');
      expect(groups.last.acts.single.stats.games, 5);
      expect(groups.last.acts.single.act, isNull);
    });

    test('空输入 -> 空分组', () {
      expect(groupSeasonsByEpisode([], _acts), isEmpty);
    });
  });

  group('seasonDisplayName 复用 findSeasonAct (回归)', () {
    test('e10a4 简体中文 V25 第四幕', () {
      expect(
          seasonDisplayName('e10a4', _acts, locale: 'zh-Hans'), 'V25 第四幕');
    });

    test('未知 id 返回 unknownLabel', () {
      expect(seasonDisplayName('e12aV27', _acts, locale: 'zh-Hans'),
          '未知赛季');
    });
  });

  group('SeasonHistoryGroups widget', () {
    final groups = groupSeasonsByEpisode([
      _s('e10a6', wins: 57, games: 128, rank: 24, rankName: 'Immortal 1'),
      _s('e10a5', wins: 66, games: 116, rank: 26, rankName: 'Immortal 3'),
      _s('e10a4', wins: 163, games: 324, rank: 25, rankName: 'Immortal 2'),
      _s('e9a2', wins: 70, games: 140, rank: 21, rankName: 'Ascendant 1'),
      _s('e9a1', wins: 80, games: 150, rank: 27, rankName: 'Radiant'),
    ], _acts);

    Future<void> pumpGroups(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SeasonHistoryGroups(
            groups: groups,
            currentSeasonId: 'e10a4',
            locale: 'zh-Hans',
            t: _t,
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('默认全部收起: 只见分组头, 不见 ACT 行', (tester) async {
      await pumpGroups(tester);
      expect(find.text('V25'), findsOneWidget);
      expect(find.text('第九章'), findsOneWidget);
      expect(find.text('3 幕'), findsOneWidget);
      expect(find.text('2 幕'), findsOneWidget);
      expect(find.text('第六幕'), findsNothing);
      expect(find.text('神话1'), findsNothing);
      expect(find.text('辐能战魂'), findsNothing);
    });

    testWidgets('点击展开只影响本组, 各组独立', (tester) async {
      await pumpGroups(tester);
      await tester.tap(find.text('V25'));
      await tester.pumpAndSettle();
      // V25 的 ACT 出现, EPISODE 9 的仍收起.
      expect(find.text('第六幕'), findsOneWidget);
      expect(find.text('神话1'), findsOneWidget);
      expect(find.text('神话3'), findsOneWidget);
      expect(find.text('神话2'), findsOneWidget);
      expect(find.text('辐能战魂'), findsNothing);
      expect(find.text('第三幕'), findsNothing);
      // 再展开 EPISODE 9: 两组同时开着.
      await tester.tap(find.text('第九章'));
      await tester.pumpAndSettle();
      expect(find.text('辐能战魂'), findsOneWidget);
      expect(find.text('超凡入圣1'), findsOneWidget);
      expect(find.text('神话1'), findsOneWidget);
      // 再点 V25 收起: V25 关, EPISODE 9 仍开.
      await tester.tap(find.text('V25'));
      await tester.pumpAndSettle();
      expect(find.text('神话1'), findsNothing);
      expect(find.text('辐能战魂'), findsOneWidget);
    });

    testWidgets('ACT 行显示自己的场次/胜率, 不显示 RR (无此数据)', (tester) async {
      await pumpGroups(tester);
      await tester.tap(find.text('V25'));
      await tester.pumpAndSettle();
      // ACT VI: 128 场, 44.5% 胜率; ACT V: 116 场, 56.9% 胜率.
      expect(find.text('场次 128'), findsOneWidget);
      expect(find.text('44.5% 胜率'), findsOneWidget);
      expect(find.text('场次 116'), findsOneWidget);
      expect(find.text('56.9% 胜率'), findsOneWidget);
      // 全页无任何 RR 字样: 历史 ACT 没有 RR 数据, 绝不拿当前 RR 冒充.
      expect(find.textContaining('RR'), findsNothing);
    });
  });
}
