import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/l10n/game_terms.dart';
import 'package:valorant_pro_tracker/services/ai_review.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';

MatchSummary m({
  required String id,
  String? map,
  String? agent,
  bool? won,
  int kills = 0,
  int deaths = 0,
  int assists = 0,
  int? acs,
  double? hs,
  int? damage,
  int? rounds,
}) =>
    MatchSummary(
      matchId: id,
      mapName: map,
      agentName: agent,
      won: won,
      kills: kills,
      deaths: deaths,
      assists: assists,
      acs: acs,
      headshotPct: hs,
      damageMade: damage,
      roundsPlayed: rounds,
    );

KillEvent kill(String weapon, {String? weaponId, String? icon}) => KillEvent(
      roundNumber: 1,
      killerName: 'A',
      killerTag: '1',
      killerPuuid: 'puuid-a',
      victimName: 'B',
      victimTag: '2',
      victimPuuid: 'puuid-b',
      weaponName: weapon,
      weaponId: weaponId,
      weaponIconUrl: icon,
    );

void main() {
  group('2.1.2 地图/武器名新规则 (简体=国服名, 繁体=港服名)', () {
    test('地图: 简体国服名, 繁体港服名', () {
      expect(GameTerms.localizeMap('Bind', 'zh-Hans'), '源工重镇');
      expect(GameTerms.localizeMap('Bind', 'zh-Hant-HK'), '劫境之地');
      expect(GameTerms.localizeMap('Bind', 'zh-TW'), '劫境之地');
      expect(GameTerms.localizeMap('Ascent', 'zh-Hans'), '亚海悬城');
      expect(GameTerms.localizeMap('Ascent', 'zh-Hant-HK'), '義境空島');
      expect(GameTerms.localizeMap('Split', 'zh-Hans'), '霓虹町');
      expect(GameTerms.localizeMap('Abyss', 'zh-Hans'), '幽邃地窟');
      expect(GameTerms.localizeMap('Haven', 'zh-Hans'), '隐世修所');
      expect(GameTerms.localizeMap('Icebox', 'zh-Hans'), '森寒冬港');
      expect(GameTerms.localizeMap('Lotus', 'zh-Hans'), '莲华古城');
      expect(GameTerms.localizeMap('Lotus', 'zh-Hant-HK'), '蓮華古城');
      expect(GameTerms.localizeMap('Sunset', 'zh-Hans'), '日落之城');
      expect(GameTerms.localizeMap('Bind', 'en'), 'Bind');
    });

    test('武器: 简体国服名, 繁体港服名', () {
      expect(GameTerms.localizeWeapon('Vandal', 'zh-Hans'), '狂徒');
      expect(GameTerms.localizeWeapon('Vandal', 'zh-Hant-HK'), '暴徒');
      expect(GameTerms.localizeWeapon('Vandal', 'zh-TW'), '暴徒');
      expect(GameTerms.localizeWeapon('Phantom', 'zh-Hans'), '幻影');
      expect(GameTerms.localizeWeapon('Phantom', 'zh-Hant-HK'), '幻象');
      expect(GameTerms.localizeWeapon('Operator', 'zh-Hans'), '冥驹');
      expect(GameTerms.localizeWeapon('Operator', 'zh-Hant-HK'), '間諜');
      expect(GameTerms.localizeWeapon('Sheriff', 'zh-Hans'), '正义');
      expect(GameTerms.localizeWeapon('Classic', 'zh-Hans'), '标配');
      expect(GameTerms.localizeWeapon('Bucky', 'zh-Hans'), '雄鹿');
      expect(GameTerms.localizeWeapon('Vandal', 'en'), 'Vandal');
    });

    test('特工/段位不受新规则影响, 仍用港服名', () {
      expect(GameTerms.localizeAgent('Reyna', 'zh-Hans'), '蕾娜');
      expect(GameTerms.localizeRank(tier: 15, locale: 'zh-Hans'), '白金1');
    });
  });

  group('2.1.2 武器规范 id: 暴徒/狂徒/Vandal/UUID 同一把武器', () {
    test('canonicalWeaponId 归一', () {
      expect(GameTerms.canonicalWeaponId('Vandal'), 'Vandal');
      expect(GameTerms.canonicalWeaponId('vandal'), 'Vandal');
      expect(GameTerms.canonicalWeaponId('暴徒'), 'Vandal');
      expect(GameTerms.canonicalWeaponId('狂徒'), 'Vandal');
      expect(GameTerms.canonicalWeaponId(
              '9c82e19d-4575-0200-1a81-3eacf00cf872'),
          'Vandal');
      expect(GameTerms.canonicalWeaponId('幻影'), 'Phantom');
      expect(GameTerms.canonicalWeaponId('幻象'), 'Phantom');
      expect(GameTerms.canonicalWeaponId(null), '');
      expect(GameTerms.canonicalWeaponId(''), '');
    });

    test('aggregateWeaponKills 合并不同写法的同一武器', () {
      final stats = aggregateWeaponKills([
        kill('Vandal'),
        kill('暴徒'),
        kill('狂徒'),
        kill('Vandal',
            weaponId: '9c82e19d-4575-0200-1a81-3eacf00cf872'),
        kill('Phantom'),
      ]);
      expect(stats.length, 2);
      expect(stats.first.weaponName, 'Vandal');
      expect(stats.first.kills, 4);
      expect(stats.last.weaponName, 'Phantom');
      expect(stats.last.kills, 1);
    });

    test('weaponCategoryOf 分类', () {
      expect(weaponCategoryOf('Vandal'), WeaponCategory.rifle);
      expect(weaponCategoryOf('Operator'), WeaponCategory.sniper);
      expect(weaponCategoryOf('Spectre'), WeaponCategory.smg);
      expect(weaponCategoryOf('Judge'), WeaponCategory.shotgun);
      expect(weaponCategoryOf('Odin'), WeaponCategory.heavy);
      expect(weaponCategoryOf('Sheriff'), WeaponCategory.sidearm);
      expect(weaponCategoryOf('Melee'), WeaponCategory.melee);
      expect(weaponCategoryOf('NoSuchWeapon'), isNull);
    });

    test('weaponIconUrl 静态图按规范 id 查', () {
      final url = GameTerms.weaponIconUrl('Vandal');
      expect(url, isNotNull);
      expect(url, contains('9c82e19d-4575-0200-1a81-3eacf00cf872'));
      expect(GameTerms.weaponIconUrl('NoSuchWeapon'), isNull);
    });
  });

  group('2.1.2 跨场武器聚合', () {
    test('使用场次/击杀/频率/占比/排名', () {
      final perMatch = [
        [const WeaponKillStat(weaponName: 'Vandal', kills: 5)],
        [
          const WeaponKillStat(weaponName: 'Vandal', kills: 3),
          const WeaponKillStat(weaponName: 'Phantom', kills: 2),
        ],
        [const WeaponKillStat(weaponName: 'Phantom', kills: 4)],
      ];
      final out = aggregateCrossMatchWeapons(perMatch);
      expect(out.length, 2);
      final vandal = out.first;
      expect(vandal.canonicalId, 'Vandal');
      expect(vandal.kills, 8);
      expect(vandal.matchesUsed, 2);
      expect(vandal.matchesAggregated, 3);
      expect(vandal.usageFrequency, closeTo(2 / 3, 0.001));
      expect(vandal.killShare, closeTo(8 / 14, 0.001));
      expect(vandal.category, WeaponCategory.rifle);
      final phantom = out.last;
      expect(phantom.kills, 6);
      expect(phantom.matchesUsed, 2);
    });

    test('空输入返回空列表', () {
      expect(aggregateCrossMatchWeapons([]), isEmpty);
      expect(aggregateCrossMatchWeapons([[], []]), isEmpty);
    });
  });

  group('2.1.2 AI 教练报告 (规则引擎)', () {
    List<MatchSummary> tenWins() => List.generate(
          10,
          (i) => m(
            id: 'w$i',
            map: 'Bind',
            agent: 'Jett',
            won: true,
            kills: 20,
            deaths: 10,
            assists: 5,
            acs: 250,
            hs: 30,
            damage: 2000,
            rounds: 20,
          ),
        );

    test('数据不足时只返回 aiCoachNoData', () {
      final r = buildCoachReport(const PlayerStats(), []);
      expect(r.hasData, isFalse);
      expect(r.facts.first.key, 'aiCoachNoData');
    });

    test('窗口指标加权计算 + 历史平均对比', () {
      final recent = tenWins();
      final older = List.generate(
        10,
        (i) => m(
          id: 'o$i',
          map: 'Ascent',
          agent: 'Sage',
          won: i < 5,
          kills: 10,
          deaths: 10,
          assists: 2,
          acs: 180,
          hs: 20,
          damage: 1500,
          rounds: 20,
        ),
      );
      final matches = [...recent, ...older];
      const stats = PlayerStats(
        totalMatches: 20,
        wins: 15,
        winRate: 0.75,
        mapWinRate: {'Bind': 1.0, 'Ascent': 0.5},
        mapMatches: {'Bind': 10, 'Ascent': 10},
      );
      final r = buildCoachReport(stats, matches, window: 10, locale: 'en');
      expect(r.hasData, isTrue);
      expect(r.metrics.matches, 10);
      expect(r.metrics.kd, closeTo(2.0, 0.001));
      expect(r.metrics.kda, closeTo(2.5, 0.001));
      expect(r.metrics.winRate, closeTo(1.0, 0.001));
      expect(r.metrics.avgAcs, closeTo(250, 0.001));
      expect(r.metrics.headshotPct, closeTo(30, 0.001));
      expect(r.historyAvg, isNotNull);
      expect(r.historyAvg!.kd, closeTo(1.0, 0.001));
      expect(r.historyAvg!.winRate, closeTo(0.5, 0.001));
      // Bind 10 场全胜 -> 优势; 爆头率 30% -> 优势.
      expect(
          r.strengths.any((f) => f.key == 'aiCoachStrongMap'), isTrue);
      expect(r.strengths.any((f) => f.key == 'aiCoachStrongHs'), isTrue);
    });

    test('短板: 低 K/D 与低胜率地图进短板与训练建议', () {
      final matches = List.generate(
        10,
        (i) => m(
          id: 'm$i',
          map: 'Bind',
          agent: 'Jett',
          won: i < 2,
          kills: 8,
          deaths: 12,
          assists: 2,
          acs: 150,
          hs: 15,
          damage: 1200,
          rounds: 20,
        ),
      );
      const stats = PlayerStats(
        totalMatches: 10,
        wins: 2,
        winRate: 0.2,
        mapWinRate: {'Bind': 0.2},
        mapMatches: {'Bind': 10},
      );
      final r = buildCoachReport(stats, matches, window: 10, locale: 'en');
      expect(r.hasData, isTrue);
      expect(r.weaknesses.any((f) => f.key == 'aiCoachWeakKd'), isTrue);
      expect(r.weaknesses.any((f) => f.key == 'aiCoachWeakMap'), isTrue);
      expect(r.training.isNotEmpty, isTrue);
    });

    test('报告 JSON 往返', () {
      final matches = List.generate(
        6,
        (i) => m(
            id: 'm$i',
            map: 'Bind',
            agent: 'Jett',
            won: true,
            kills: 15,
            deaths: 10,
            assists: 3,
            acs: 220,
            hs: 25,
            damage: 1800,
            rounds: 20),
      );
      const stats = PlayerStats(
        totalMatches: 6,
        wins: 6,
        winRate: 1.0,
        mapWinRate: {'Bind': 1.0},
        mapMatches: {'Bind': 6},
      );
      final r = buildCoachReport(stats, matches,
          window: 10, locale: 'zh-Hans', riotId: 'A#1');
      final back = CoachReport.fromJson(r.toJson());
      expect(back.window, r.window);
      expect(back.riotId, 'A#1');
      expect(back.metrics.kd, r.metrics.kd);
      expect(back.facts.length, r.facts.length);
      expect(back.hasData, isTrue);
    });
  });
}
