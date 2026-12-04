// v2.0.1: 未知结果绝不是平局 (用户 2026-12-05 真机截图:
// 轻量查询后胜场 0 · 败场 0 · 平局 10, 其实 10 场结果都未知).
//
// 规则: 只有队伍模式且双方回合数已知且相等时才是平局 (isDraw=true);
// 回合数未知时 won 为 null 但 isDraw 为 false, 胜/负/平三项都不计,
// 胜率为 null (界面显示暂无数据).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/history_filters.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

Map<String, dynamic> _matchJson({
  required String id,
  int? redWon,
  int? blueWon,
  String mode = 'Competitive',
  String team = 'Red',
}) {
  return {
    'metadata': {
      'matchid': id,
      'map': 'Ascent',
      'mode': mode,
      'game_start': 1764800000,
      'game_length': 2400000,
    },
    if (redWon != null || blueWon != null)
      'teams': {
        'red': {'rounds_won': redWon},
        'blue': {'rounds_won': blueWon},
      },
    'players': {
      'all_players': [
        {
          'name': 'KiasaaToT',
          'tag': 'impig',
          'team': team,
          'character': 'Jett',
          'stats': {'kills': 10, 'deaths': 10, 'assists': 2, 'score': 2000},
        },
      ],
    },
  };
}

void main() {
  group('parseMatches: isDraw 只在回合数已知且相等时为 true', () {
    test('13-11 是胜, 不是平局', () {
      final list = HenrikApi.parseMatches(
          {'data': [_matchJson(id: 'm1', redWon: 13, blueWon: 11)]},
          'KiasaaToT', 'impig');
      expect(list.length, 1);
      expect(list.first.won, true);
      expect(list.first.isDraw, false);
    });

    test('12-12 是真平局', () {
      final list = HenrikApi.parseMatches(
          {'data': [_matchJson(id: 'm1', redWon: 12, blueWon: 12)]},
          'KiasaaToT', 'impig');
      expect(list.first.won, isNull);
      expect(list.first.isDraw, true);
    });

    test('回合数未知 (无 teams) 不是平局', () {
      final list = HenrikApi.parseMatches(
          {'data': [_matchJson(id: 'm1')]}, 'KiasaaToT', 'impig');
      expect(list.first.won, isNull);
      expect(list.first.teamScore, isNull);
      expect(list.first.enemyScore, isNull);
      expect(list.first.isDraw, false);
    });

    test('死斗回合数相等也不是平局 (非队伍模式)', () {
      final list = HenrikApi.parseMatches({
        'data': [
          _matchJson(id: 'm1', redWon: 12, blueWon: 12, mode: 'Deathmatch')
        ]
      }, 'KiasaaToT', 'impig');
      expect(list.first.won, isNull);
      expect(list.first.isTeamMode, false);
      expect(list.first.isDraw, false);
    });
  });

  group('aggregateMatches: 未知结果不计入胜/负/平', () {
    test('10 场结果全未知: 胜 0 负 0 平 0, 胜率暂无数据 (用户截图场景)', () {
      final list = HenrikApi.parseMatches({
        'data': List.generate(10, (i) => _matchJson(id: 'm$i')),
      }, 'KiasaaToT', 'impig');
      expect(list.length, 10);
      expect(list.every((m) => m.won == null && !m.isDraw), true);
      final stats = AppState().aggregateMatches(list);
      expect(stats.totalMatches, 10);
      expect(stats.wins, 0);
      expect(stats.losses, 0);
      expect(stats.draws, 0);
      expect(stats.winRate, isNull);
    });

    test('混合: 1 胜 1 负 1 平 2 未知, 胜率 1/2', () {
      final list = [
        const MatchSummary(matchId: 'w', won: true),
        const MatchSummary(matchId: 'l', won: false),
        const MatchSummary(matchId: 'd', won: null, isDraw: true),
        const MatchSummary(matchId: 'u1', won: null),
        const MatchSummary(matchId: 'u2', won: null),
      ];
      final stats = AppState().aggregateMatches(list);
      expect(stats.wins, 1);
      expect(stats.losses, 1);
      expect(stats.draws, 1);
      expect(stats.winRate, closeTo(0.5, 0.001));
    });
  });

  group('HistoryFilters: 平局筛选只认 isDraw', () {
    test('未知结果不进平局筛选, 真平局才进', () {
      final list = [
        const MatchSummary(matchId: 'd', won: null, isDraw: true),
        const MatchSummary(matchId: 'u', won: null),
        const MatchSummary(matchId: 'w', won: true),
      ];
      final drawn =
          HistoryFilters.apply(list, winLoss: WinLossFilter.draw);
      expect(drawn.map((m) => m.matchId).toList(), ['d']);
    });
  });
}
