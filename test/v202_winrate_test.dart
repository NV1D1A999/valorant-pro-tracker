// v2.0.2: 分析页胜率口径 — 未知结果绝不读成 0%.
// 测: _aggregate 地图胜率 + match_stats agentWinRates.
// 规则 (与玩家页总胜率同一口径): 胜率 = 胜场 / 有胜负场次;
// 无有胜负场次时为 null (界面显示暂无数据); 混合时按有胜负场次算.
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

MatchSummary _m(String id,
        {String? map, String? agent, bool? won, bool teamMode = true}) =>
    MatchSummary(
      matchId: id,
      mapName: map,
      agentName: agent,
      won: won,
      isTeamMode: teamMode,
      kills: 10,
      deaths: 10,
    );

void main() {
  group('v2.0.2 _aggregate 地图胜率', () {
    test('全是未知结果的地图: 胜率缺失, 不是 0% (用户截图场景)', () {
      final stats = AppState().aggregateMatches([
        _m('m1', map: 'Bind', won: null),
        _m('m2', map: 'Bind', won: null),
        _m('m3', map: 'Corrode', won: null),
        _m('m4', map: 'Corrode', won: null),
      ]);
      expect(stats.mapMatches['Bind'], 2);
      expect(stats.mapMatches['Corrode'], 2);
      // 2.0.1 旧口径会算出 0.0; 2.0.2 必须缺失 (界面显示暂无数据).
      expect(stats.mapWinRate['Bind'], isNull);
      expect(stats.mapWinRate['Corrode'], isNull);
      expect(stats.mapWinRate.containsKey('Bind'), false);
      expect(stats.winRate, isNull);
    });

    test('混合已知与未知: 胜率 = 胜 / 有胜负场次', () {
      final stats = AppState().aggregateMatches([
        _m('m1', map: 'Bind', won: true),
        _m('m2', map: 'Bind', won: false),
        _m('m3', map: 'Bind', won: null),
        _m('m4', map: 'Bind', won: null),
      ]);
      // 1 胜 1 负 2 未知 -> 1/2, 不是 1/4.
      expect(stats.mapWinRate['Bind'], closeTo(0.5, 0.001));
      expect(stats.mapMatches['Bind'], 4);
    });

    test('全部已知时口径不变', () {
      final stats = AppState().aggregateMatches([
        _m('m1', map: 'Ascent', won: true),
        _m('m2', map: 'Ascent', won: true),
        _m('m3', map: 'Ascent', won: false),
      ]);
      expect(stats.mapWinRate['Ascent'], closeTo(2 / 3, 0.001));
    });

    test('非队伍模式的负不计入有胜负场次 (与总胜率同一口径)', () {
      final stats = AppState().aggregateMatches([
        _m('m1', map: 'Bind', won: false, teamMode: false),
        _m('m2', map: 'Bind', won: true),
      ]);
      // 负在死斗里不算有胜负 -> 只有 1 场有胜负 (胜) -> 100%.
      expect(stats.mapWinRate['Bind'], 1.0);
    });
  });

  group('v2.0.2 agentWinRates 特工胜率', () {
    test('全是未知结果的特工: 胜率 null, 不是 0%', () {
      final rates = agentWinRates([
        _m('m1', agent: 'Neon', won: null),
        _m('m2', agent: 'Jett', won: null),
        _m('m3', agent: 'Fade', won: null),
      ]);
      expect(rates.length, 3);
      for (final r in rates) {
        expect(r.winRate, isNull, reason: r.agent);
        expect(r.decided, 0);
        expect(r.matches, 1);
      }
    });

    test('混合已知与未知: 胜率 = 胜 / 有胜负场次', () {
      final rates = agentWinRates([
        _m('m1', agent: 'Jett', won: true),
        _m('m2', agent: 'Jett', won: true),
        _m('m3', agent: 'Jett', won: false),
        _m('m4', agent: 'Jett', won: null),
      ]);
      expect(rates.length, 1);
      expect(rates[0].matches, 4);
      expect(rates[0].wins, 2);
      expect(rates[0].losses, 1);
      expect(rates[0].decided, 3);
      expect(rates[0].winRate, closeTo(2 / 3, 0.001));
    });

    test('全部已知时口径不变', () {
      final rates = agentWinRates([
        _m('m1', agent: 'Sage', won: true),
        _m('m2', agent: 'Sage', won: true),
      ]);
      expect(rates[0].winRate, 1.0);
      expect(rates[0].decided, 2);
    });
  });
}
