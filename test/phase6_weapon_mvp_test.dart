// v1.4.9 补漏 (2026-12-04): 补回两样 1.4.8 里有、用户夸过好用的东西.
//  1. 武器表 (选手页下半部分): playerWeaponKills 只计该选手为杀者的
//     击杀, 复用 aggregateWeaponKills 聚合逻辑 (旧武器击杀卡同一数据源).
//  2. MVP 徽章 (记分板): 解析层按 ACS 取最高、平分取第一个, isMvp 标记.
// 不发真实网络请求 (解析层用纯函数).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';

KillEvent kill({
  required int round,
  String? killerPuuid,
  String? killerName,
  String? killerTag,
  String? weapon,
  String? icon,
}) =>
    KillEvent(
      roundNumber: round,
      killerPuuid: killerPuuid,
      killerName: killerName,
      killerTag: killerTag,
      weaponName: weapon,
      weaponIconUrl: icon,
    );

MatchPlayer player({
  required String name,
  required String tag,
  required String puuid,
}) =>
    MatchPlayer(name: name, tag: tag, puuid: puuid, teamId: 'Red');

/// 两名玩家的对局详情夹具 (score 不同 -> ACS 不同; roundsPlayed 24).
Map<String, dynamic> detailTwoPlayers({
  int? aliceScore = 5000,
  int? bobScore = 3000,
}) =>
    {
      'data': {
        'metadata': {
          'matchid': 'match-mvp',
          'map': 'Ascent',
          'mode': 'Competitive',
          'game_start': 1700000000,
          'game_length': 2400,
        },
        'players': {
          'all_players': [
            {
              'puuid': 'puuid-a',
              'name': 'Alice',
              'tag': '1111',
              'character': 'Jett',
              'team': 'Red',
              'stats': {
                'kills': 20,
                'deaths': 10,
                'assists': 5,
                if (aliceScore != null) 'score': aliceScore,
                'headshots': 8,
                'bodyshots': 12,
                'legshots': 4,
              },
            },
            {
              'puuid': 'puuid-b',
              'name': 'Bob',
              'tag': '2222',
              'character': 'Sova',
              'team': 'Blue',
              'stats': {
                'kills': 15,
                'deaths': 12,
                'assists': 3,
                if (bobScore != null) 'score': bobScore,
                'headshots': 5,
                'bodyshots': 10,
                'legshots': 2,
              },
            },
          ],
        },
        'teams': {
          'red': {'rounds_won': 13},
          'blue': {'rounds_won': 11},
        },
        'rounds': [],
      },
    };

void main() {
  group('playerWeaponKills (选手页武器表)', () {
    test('只计该选手的击杀, 按武器聚合、按击杀数降序', () {
      final kills = [
        kill(round: 1, killerPuuid: 'puuid-a', weapon: 'Vandal'),
        kill(round: 2, killerPuuid: 'puuid-a', weapon: 'Vandal'),
        kill(round: 3, killerPuuid: 'puuid-a', weapon: 'Vandal'),
        kill(round: 4, killerPuuid: 'puuid-a', weapon: 'Phantom'),
        kill(round: 1, killerPuuid: 'puuid-b', weapon: 'Vandal'),
        kill(round: 2, killerPuuid: 'puuid-b', weapon: 'Sheriff'),
        kill(round: 3, killerPuuid: 'puuid-b', weapon: 'Sheriff'),
      ];
      final alice = playerWeaponKills(
          kills, player(name: 'Alice', tag: '1111', puuid: 'puuid-a'));
      expect(alice.map((w) => w.weaponName).toList(), ['Vandal', 'Phantom']);
      expect(alice.map((w) => w.kills).toList(), [3, 1]);
      final bob = playerWeaponKills(
          kills, player(name: 'Bob', tag: '2222', puuid: 'puuid-b'));
      expect(bob.map((w) => w.weaponName).toList(), ['Sheriff', 'Vandal']);
      expect(bob.map((w) => w.kills).toList(), [2, 1]);
    });

    test('无武器名的击杀不计入, 图标取第一张', () {
      final kills = [
        kill(
            round: 1,
            killerPuuid: 'puuid-a',
            weapon: 'Vandal',
            icon: 'https://x/vandal.png'),
        kill(round: 2, killerPuuid: 'puuid-a'),
        kill(
            round: 3,
            killerPuuid: 'puuid-a',
            weapon: 'Vandal',
            icon: 'https://x/vandal2.png'),
      ];
      final table = playerWeaponKills(
          kills, player(name: 'Alice', tag: '1111', puuid: 'puuid-a'));
      expect(table.length, 1);
      expect(table.first.weaponName, 'Vandal');
      expect(table.first.kills, 2);
      expect(table.first.iconUrl, 'https://x/vandal.png');
    });

    test('该选手没有击杀时返回空表 (不编 0 行)', () {
      final kills = [
        kill(round: 1, killerPuuid: 'puuid-b', weapon: 'Vandal'),
      ];
      expect(
          playerWeaponKills(
              kills, player(name: 'Alice', tag: '1111', puuid: 'puuid-a')),
          isEmpty);
      expect(
          playerWeaponKills(
              [], player(name: 'Alice', tag: '1111', puuid: 'puuid-a')),
          isEmpty);
    });

    test('puuid 为空时回退名字#标签匹配', () {
      final kills = [
        kill(
            round: 1,
            killerName: 'Alice',
            killerTag: '1111',
            weapon: 'Operator'),
        kill(round: 2, killerName: 'Bob', killerTag: '2222', weapon: 'Vandal'),
      ];
      final table = playerWeaponKills(
          kills, player(name: 'Alice', tag: '1111', puuid: ''));
      expect(table.map((w) => w.weaponName).toList(), ['Operator']);
      expect(table.first.kills, 1);
    });
  });

  group('MVP (记分板徽章, 解析层)', () {
    test('ACS 最高者为 MVP, 其余人不标', () {
      final d = HenrikApi.parseMatchDetail(detailTwoPlayers(), 'match-mvp');
      expect(d.mvp?.name, 'Alice');
      expect(d.mvp?.acs, 208); // 5000 / 24
      final alice = d.allPlayers.firstWhere((p) => p.name == 'Alice');
      final bob = d.allPlayers.firstWhere((p) => p.name == 'Bob');
      expect(alice.isMvp, isTrue);
      expect(bob.isMvp, isFalse);
      expect(bob.acs, 125); // 3000 / 24
    });

    test('ACS 平分时取第一个 (不猜第二个)', () {
      final d = HenrikApi.parseMatchDetail(
          detailTwoPlayers(aliceScore: 4800, bobScore: 4800), 'match-mvp');
      expect(d.mvp?.name, 'Alice');
      expect(d.allPlayers.firstWhere((p) => p.name == 'Alice').isMvp, isTrue);
      expect(d.allPlayers.firstWhere((p) => p.name == 'Bob').isMvp, isFalse);
    });

    test('两人都没有 ACS 时无 MVP (不硬指一个)', () {
      final d = HenrikApi.parseMatchDetail(
          detailTwoPlayers(aliceScore: null, bobScore: null), 'match-mvp');
      expect(d.mvp, isNull);
      expect(d.allPlayers.every((p) => !p.isMvp), isTrue);
    });
  });
}
