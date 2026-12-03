// v1.4.9 改版 (2026-12-04, 1.4.8 真机反馈):
//  A. 玩家页场均 ADR 对他人尚无资料 — 真实 v3 响应里 damage_made
//     在玩家对象顶层, 不是 stats 里面 (Henrik issue #62 真实响应);
//     旧代码只读 stats.damage_made, 真机 damage 恒为 null.
//  B. 排行榜头像 — Henrik v3 card UUID -> valorant-api.com media.
//  D. 击杀时间轴含阵亡 — 选人后每行标 击杀/阵亡徽章 + 击杀数·阵亡数.
//  E. 对局详情四页签 — 攻防分表 / 每回合助攻 / 每回合击杀条 /
//     首杀与安包拆包计数 / 段位与游戏时间解析 / 队伍均值.
// 不发真实网络请求 (解析层用纯函数).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/match_stats.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/services/valorant_assets.dart';

/// 真实形状的 v3 对局条目: damage_made 在玩家对象顶层 (与 stats
/// 同级), stats 里只有 score/kills/deaths/assists/shots.
/// (旧测试夹具把 damage_made 写进 stats, 所以测试过了、真机挂了.)
Map<String, dynamic> matchV3RealShape({
  required String id,
  int damageMade = 3069,
  bool damageInStats = false,
}) =>
    {
      'metadata': {
        'matchid': id,
        'map': 'Ascent',
        'mode': 'Competitive',
        'game_start': 1700000000,
        'game_length': 2400,
      },
      'players': {
        'all_players': [
          {
            'name': 'Alice',
            'tag': '1111',
            'puuid': 'puuid-alice',
            'character': 'Jett',
            'team': 'Red',
            'damage_made': damageMade,
            'damage_received': 3221,
            'stats': {
              'kills': 20,
              'deaths': 10,
              'assists': 5,
              'score': 5000,
              if (damageInStats) 'damage_made': damageMade,
              'headshots': 8,
              'bodyshots': 12,
              'legshots': 4,
            },
          },
        ],
      },
      'teams': {
        'red': {'rounds_won': 13},
        'blue': {'rounds_won': 11},
      },
    };

/// /v2/match 详情: 玩家顶层 damage_made + currenttier + game_start.
/// rounds 无 damage_events, 走回退链 (顶层 damage_made).
Map<String, dynamic> detailRealShape({
  int? topDamageMade = 2500,
  int? statsDamageMade,
  int? currentTier,
  String? currentTierPatched,
  int? gameStart = 1700000000,
}) =>
    {
      'data': {
        'metadata': {
          'matchid': 'match-1',
          'map': 'Ascent',
          'mode': 'Competitive',
          if (gameStart != null) 'game_start': gameStart,
          'game_length': 2400,
        },
        'players': {
          'all_players': [
            {
              'puuid': 'p-a',
              'name': 'Alice',
              'tag': '1111',
              'character': 'Jett',
              'team': 'Red',
              if (currentTier != null) 'currenttier': currentTier,
              if (currentTierPatched != null)
                'currenttier_patched': currentTierPatched,
              if (topDamageMade != null) 'damage_made': topDamageMade,
              'stats': {
                'kills': 10,
                'deaths': 5,
                'assists': 3,
                'score': 3000,
                if (statsDamageMade != null)
                  'damage_made': statsDamageMade,
                'headshots': 10,
                'bodyshots': 20,
                'legshots': 5,
              },
              'assets': {
                'agent': {'small': 'https://x/agent.png'},
                'card': {'small': 'https://x/card.png'},
              },
              'economy': {},
            },
          ],
        },
        'teams': {
          'red': {'rounds_won': 13},
          'blue': {'rounds_won': 9},
        },
        'rounds': [
          {
            'winning_team': 'Red',
            'end_type': 'Eliminated',
            'bomb_planted': false,
            'bomb_defused': false,
            'player_stats': [
              {
                'player_puuid': 'p-a',
                'damage': 300,
                'damage_events': [],
                'kills': 2,
                'score': 500,
                'economy': {'loadout_value': 4000},
                'kill_events': [],
              },
            ],
            'plant_events': [],
            'defuse_events': [],
          },
        ],
        'kills': [],
      },
    };

MatchPlayer player({
  required String name,
  String tag = '1111',
  String puuid = 'p-a',
  String teamId = 'Red',
  int? kills,
  int? deaths,
  int? assists,
  int? damageMade,
  int? acs,
}) =>
    MatchPlayer(
      name: name,
      tag: tag,
      puuid: puuid,
      teamId: teamId,
      kills: kills,
      deaths: deaths,
      assists: assists,
      damageMade: damageMade,
      acs: acs,
    );

KillEvent kill({
  required int round,
  String? killerPuuid,
  String? killerName,
  String? victimPuuid,
  String? victimName,
  List<String> assistants = const [],
  int? timeMs,
  String? weapon,
}) =>
    KillEvent(
      roundNumber: round,
      killerPuuid: killerPuuid,
      killerName: killerName,
      killerTag: 't',
      victimPuuid: victimPuuid,
      victimName: victimName,
      victimTag: 't',
      weaponName: weapon,
      timeInRoundMs: timeMs,
      assistants: assistants,
    );

void main() {
  group('A: 场均 ADR — 顶层 damage_made (真实 v3 形状)', () {
    test('parseMatches: damage_made 在玩家顶层时读到 (stats 里没有)', () {
      final list = HenrikApi.parseMatches(
          {'data': [matchV3RealShape(id: 'm1')]}, 'Alice', '1111');
      expect(list, hasLength(1));
      expect(list.first.damageMade, 3069);
    });

    test('parseMatches: damage_made 只在 stats 里时仍兼容 (旧夹具形状)', () {
      final list = HenrikApi.parseMatches({
        'data': [
          matchV3RealShape(id: 'm1', damageMade: 3000, damageInStats: true)
        ]
      }, 'Alice', '1111');
      expect(list.first.damageMade, 3000);
    });

    test('parseMatches: 两处都没有时为 null (尚无资料, 不编 0)', () {
      final json = matchV3RealShape(id: 'm1');
      final players =
          ((json['players'] as Map)['all_players'] as List).first as Map;
      players.remove('damage_made');
      final list =
          HenrikApi.parseMatches({'data': [json]}, 'Alice', '1111');
      expect(list.first.damageMade, isNull);
    });

    test('parseMatches: v4 damage.dealt 在玩家顶层时读到', () {
      final json = {
        'metadata': {
          'matchid': 'm1',
          'map': {'name': 'Haven'},
          'mode': 'Competitive',
          'game_start': 1700000000,
          'game_length': 1800,
        },
        'players': [
          {
            'name': 'Bob',
            'tag': '2222',
            'puuid': 'puuid-bob',
            'character': 'Sova',
            'team_id': 'Blue',
            'damage': {'dealt': 2800},
            'stats': {
              'kills': 5,
              'deaths': 15,
              'assists': 2,
              'score': 1000,
              'headshots': 2,
              'bodyshots': 8,
              'legshots': 0,
            },
          },
        ],
        'teams': [
          {'team_id': 'Red', 'rounds_won': 13},
          {'team_id': 'Blue', 'rounds_won': 4},
        ],
      };
      final list = HenrikApi.parseMatches({'data': [json]}, 'Bob', '2222');
      expect(list.first.damageMade, 2800);
    });

    test('parseMatchDetail: 无逐回合伤害时回退到玩家顶层 damage_made', () {
      final d = HenrikApi.parseMatchDetail(
          detailRealShape(), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.allPlayers, hasLength(1));
      expect(d.allPlayers.first.damageMade, 2500);
    });

    test('parseMatchDetail: 顶层也没有时回退 stats.damage_made', () {
      final d = HenrikApi.parseMatchDetail(
          detailRealShape(topDamageMade: null, statsDamageMade: 1800),
          'match-1',
          currentName: 'Alice',
          currentTag: '1111');
      expect(d.allPlayers.first.damageMade, 1800);
    });

    test('parseMatchDetail: 三处都没有时为 null (不编 0)', () {
      final d = HenrikApi.parseMatchDetail(
          detailRealShape(topDamageMade: null), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.allPlayers.first.damageMade, isNull);
    });
  });

  group('E 解析: 该局段位 + 游戏时间', () {
    test('parseMatchDetail: currenttier + currenttier_patched', () {
      final d = HenrikApi.parseMatchDetail(
          detailRealShape(currentTier: 24, currentTierPatched: 'Immortal 1'),
          'match-1',
          currentName: 'Alice',
          currentTag: '1111');
      final p = d.allPlayers.first;
      expect(p.currentTier, 24);
      expect(p.currentTierName, 'Immortal 1');
    });

    test('parseMatchDetail: 只有 currenttier 数字时按段位表回退', () {
      final d = HenrikApi.parseMatchDetail(
          detailRealShape(currentTier: 15), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.allPlayers.first.currentTierName, 'Platinum 1');
    });

    test('parseMatchDetail: 无段位字段时为 null (不显示, 不猜)', () {
      final d = HenrikApi.parseMatchDetail(detailRealShape(), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.allPlayers.first.currentTier, isNull);
      expect(d.allPlayers.first.currentTierName, isNull);
    });

    test('tierNameFromId: Radiant / Unranked / 越界', () {
      expect(tierNameFromId(27), 'Radiant');
      expect(tierNameFromId(24), 'Immortal 1');
      expect(tierNameFromId(3), 'Iron 1');
      expect(tierNameFromId(0), 'Unranked');
      expect(tierNameFromId(null), 'Unranked');
      expect(tierNameFromId(99), 'Unranked');
    });

    test('parseMatchDetail: game_start 解析为 startedAt', () {
      final d = HenrikApi.parseMatchDetail(detailRealShape(), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.startedAt, isNotNull);
      expect(d.startedAt!.year, 2023);
      expect(d.startedAt!.month, 11);
    });

    test('parseMatchDetail: 无 game_start 时 startedAt 为 null', () {
      final d = HenrikApi.parseMatchDetail(
          detailRealShape(gameStart: null), 'match-1',
          currentName: 'Alice', currentTag: '1111');
      expect(d.startedAt, isNull);
    });
  });

  group('B: 排行榜头像 (card UUID -> valorant-api.com media)', () {
    test('playerCardIcon: 拼出 displayicon 地址', () {
      expect(
        ValorantAssets.playerCardIcon(
            '68b0c8c2-4158-7b21-658d-b4ae86f137ce'),
        'https://media.valorant-api.com/playercards/'
        '68b0c8c2-4158-7b21-658d-b4ae86f137ce/displayicon.png',
      );
    });

    test('playerCardIcon: null/空串/空白 -> null (不拼假地址)', () {
      expect(ValorantAssets.playerCardIcon(null), isNull);
      expect(ValorantAssets.playerCardIcon(''), isNull);
      expect(ValorantAssets.playerCardIcon('   '), isNull);
    });

    test('LeaderboardEntry.fromJson: 保留 playerCardId', () {
      final e = LeaderboardEntry.fromJson({
        'rank': 1,
        'puuid': 'p-1',
        'gameName': 'Ruth',
        'tagLine': '1012',
        'rr': 1225,
        'wins': 30,
        'tier': 27,
        'playerCardId': '68b0c8c2-4158-7b21-658d-b4ae86f137ce',
        'isAnonymous': false,
        'rankChange': 2,
        'isNew': false,
      });
      expect(e.playerCardId, '68b0c8c2-4158-7b21-658d-b4ae86f137ce');
      expect(e.riotId, 'Ruth#1012');
      expect(e.isAnonymous, isFalse);
    });

    test('LeaderboardEntry.fromJson: 匿名玩家无 card/puuid', () {
      final e = LeaderboardEntry.fromJson({
        'rank': 5,
        'puuid': null,
        'gameName': null,
        'tagLine': null,
        'rr': 1000,
        'wins': 20,
        'tier': 27,
        'playerCardId': null,
        'isAnonymous': true,
        'rankChange': null,
        'isNew': false,
      });
      expect(e.isAnonymous, isTrue);
      expect(e.playerCardId, isNull);
      expect(ValorantAssets.playerCardIcon(e.playerCardId), isNull);
    });
  });

  group('D: 击杀时间轴 — 击杀/阵亡区分', () {
    final kills = [
      kill(
          round: 1,
          killerPuuid: 'p-alice',
          killerName: 'Alice',
          victimPuuid: 'p-bob',
          victimName: 'Bob',
          timeMs: 23000,
          weapon: 'Vandal'),
      kill(
          round: 2,
          killerPuuid: 'p-alice',
          killerName: 'Alice',
          victimPuuid: 'p-eve',
          victimName: 'Eve',
          timeMs: 12000,
          weapon: 'Vandal'),
      kill(
          round: 2,
          killerPuuid: 'p-frank',
          killerName: 'Frank',
          victimPuuid: 'p-alice',
          victimName: 'Alice',
          timeMs: 55000,
          weapon: 'Operator'),
      // 自杀 (同人击杀同人): 既是击杀又是阵亡.
      kill(
          round: 3,
          killerPuuid: 'p-alice',
          killerName: 'Alice',
          victimPuuid: 'p-alice',
          victimName: 'Alice',
          timeMs: 30000,
          weapon: 'Vandal'),
    ];

    test('timelineRowRelation: 击杀 / 阵亡 / 双侧 / 无关', () {
      expect(timelineRowRelation(kills[0], 'puuid:p-alice'),
          (isKill: true, isDeath: false));
      expect(timelineRowRelation(kills[2], 'puuid:p-alice'),
          (isKill: false, isDeath: true));
      expect(timelineRowRelation(kills[3], 'puuid:p-alice'),
          (isKill: true, isDeath: true));
      expect(timelineRowRelation(kills[0], 'puuid:p-frank'),
          (isKill: false, isDeath: false));
    });

    test('filterKills: 选人后击杀与阵亡都在 (双侧匹配, 不是只列击杀)', () {
      final filtered = filterKills(kills, playerKey: 'puuid:p-alice');
      expect(filtered, hasLength(4));
    });

    test('timelineKillDeathCounts: 击杀数与阵亡数 (自杀两边各计 1)', () {
      final filtered = filterKills(kills, playerKey: 'puuid:p-alice');
      expect(timelineKillDeathCounts(filtered, 'puuid:p-alice'),
          (kills: 3, deaths: 2));
    });

    test('timelineKillDeathCounts: 只看击杀者时阵亡为 0', () {
      final onlyKills = kills
          .where((k) => k.killerPuuid == 'p-bob' || k.victimPuuid == 'p-bob')
          .toList();
      expect(timelineKillDeathCounts(onlyKills, 'puuid:p-bob'),
          (kills: 0, deaths: 1));
    });
  });

  group('E: 攻防分表 / 每回合助攻 / 每回合击杀条', () {
    test('attackDefensePlayerStats: 攻守拆分 K/D/A/回合伤害', () {
      final rounds = [
        const MatchRound(
          roundNumber: 1,
          winningTeam: 'Red',
          playerStats: [
            RoundPlayerStat(
                puuid: 'p-a', kills: 2, damageEventsSum: 300, score: 500),
          ],
        ),
        const MatchRound(
          roundNumber: 2,
          winningTeam: 'Blue',
          playerStats: [
            RoundPlayerStat(
                puuid: 'p-a', kills: 1, damageEventsSum: 200, score: 300),
          ],
        ),
        const MatchRound(
          roundNumber: 13,
          winningTeam: 'Red',
          playerStats: [
            RoundPlayerStat(
                puuid: 'p-a', kills: 1, damageEventsSum: 150, score: 200),
          ],
        ),
        const MatchRound(
          roundNumber: 14,
          winningTeam: 'Blue',
          playerStats: [
            RoundPlayerStat(
                puuid: 'p-a', kills: 0, damageEventsSum: 100, score: 100),
          ],
        ),
        // 25+ 回合不推导攻守, 不计入.
        const MatchRound(
          roundNumber: 25,
          winningTeam: 'Red',
          playerStats: [
            RoundPlayerStat(
                puuid: 'p-a', kills: 5, damageEventsSum: 900, score: 900),
          ],
        ),
      ];
      final kills = [
        kill(
            round: 1,
            killerPuuid: 'p-b',
            killerName: 'Bob',
            victimPuuid: 'p-a',
            victimName: 'Alice'),
        kill(
            round: 2,
            killerPuuid: 'p-c',
            killerName: 'Carol',
            victimPuuid: 'p-x',
            victimName: 'X',
            assistants: ['p-a']),
        kill(
            round: 13,
            killerPuuid: 'p-b',
            killerName: 'Bob',
            victimPuuid: 'p-a',
            victimName: 'Alice'),
        kill(
            round: 14,
            killerPuuid: 'p-c',
            killerName: 'Carol',
            victimPuuid: 'p-x',
            victimName: 'X',
            assistants: ['p-a']),
        kill(
            round: 25,
            killerPuuid: 'p-b',
            killerName: 'Bob',
            victimPuuid: 'p-a',
            victimName: 'Alice'),
      ];
      final split =
          attackDefensePlayerStats(rounds, kills, 'p-a', 'Red');
      // 进攻 (1-12 回合 Red 攻): 2 回合, 击杀 3, 阵亡 1, 助攻 1, 伤害 500.
      expect(split.attack.rounds, 2);
      expect(split.attack.kills, 3);
      expect(split.attack.deaths, 1);
      expect(split.attack.assists, 1);
      expect(split.attack.damage, 500);
      expect(split.attack.adr, 250.0);
      // 防守 (13-24 回合 Red 守): 2 回合, 击杀 1, 阵亡 1, 助攻 1, 伤害 250.
      expect(split.defense.rounds, 2);
      expect(split.defense.kills, 1);
      expect(split.defense.deaths, 1);
      expect(split.defense.assists, 1);
      expect(split.defense.damage, 250);
      expect(split.defense.adr, 125.0);
    });

    test('attackDefensePlayerStats: 无 puuid/无队伍时全 0 (不编造)', () {
      final split = attackDefensePlayerStats(
          [const MatchRound(roundNumber: 1, winningTeam: 'Red')],
          [],
          '',
          'Red');
      expect(split.attack.rounds, 0);
      expect(split.attack.adr, isNull);
    });

    test('assistsByRoundAndPlayer: 按回合+玩家汇总助攻', () {
      final kills = [
        kill(
            round: 1,
            killerPuuid: 'p-c',
            killerName: 'Carol',
            victimPuuid: 'p-x',
            victimName: 'X',
            assistants: ['p-a', 'p-b']),
        kill(
            round: 1,
            killerPuuid: 'p-c',
            killerName: 'Carol',
            victimPuuid: 'p-y',
            victimName: 'Y',
            assistants: ['p-a']),
        kill(
            round: 2,
            killerPuuid: 'p-c',
            killerName: 'Carol',
            victimPuuid: 'p-z',
            victimName: 'Z',
            assistants: ['p-b']),
      ];
      final m = assistsByRoundAndPlayer(kills);
      expect(m[1]?['p-a'], 2);
      expect(m[1]?['p-b'], 1);
      expect(m[2]?['p-b'], 1);
      expect(m[2]?['p-a'], isNull);
    });

    test('perRoundKills: 每回合击杀数, 无该玩家行时为 null', () {
      final rounds = [
        const MatchRound(
          roundNumber: 2,
          winningTeam: 'Blue',
          playerStats: [
            RoundPlayerStat(puuid: 'p-a', kills: 1, score: 100),
          ],
        ),
        const MatchRound(
          roundNumber: 1,
          winningTeam: 'Red',
          playerStats: [
            RoundPlayerStat(puuid: 'p-a', kills: 2, score: 200),
          ],
        ),
        const MatchRound(
          roundNumber: 3,
          winningTeam: 'Red',
          playerStats: [
            RoundPlayerStat(puuid: 'p-b', kills: 3, score: 300),
          ],
        ),
      ];
      final cells = perRoundKills(rounds, 'p-a');
      expect(cells.map((c) => c.roundNumber).toList(), [1, 2, 3]);
      expect(cells[0].kills, 2);
      expect(cells[0].winningTeam, 'Red');
      expect(cells[1].kills, 1);
      expect(cells[2].kills, isNull);
    });

    test('countPlayerFirstBloods: 按 name#tag 计首杀', () {
      final fbs = [
        const FirstBloodEvent(
            roundNumber: 1,
            killerName: 'Alice',
            killerTag: '1111',
            victimName: 'Bob',
            victimTag: '2222',
            timeInRoundMs: 5000),
        const FirstBloodEvent(
            roundNumber: 2,
            killerName: 'Carol',
            killerTag: '3333',
            victimName: 'Alice',
            victimTag: '1111',
            timeInRoundMs: 8000),
        const FirstBloodEvent(
            roundNumber: 3,
            killerName: 'Alice',
            killerTag: '1111',
            victimName: 'Dave',
            victimTag: '4444',
            timeInRoundMs: 3000),
      ];
      expect(countPlayerFirstBloods(fbs, 'Alice', '1111'), 2);
      expect(countPlayerFirstBloods(fbs, 'Carol', '3333'), 1);
      expect(countPlayerFirstBloods(fbs, 'Nobody', '0000'), 0);
    });

    test('countPlayerSpikeEvents: 下包/拆包按 puuid 计', () {
      final rounds = [
        const MatchRound(
          roundNumber: 1,
          plantEvents: [
            SpikeEvent(isPlant: true, puuid: 'p-a'),
            SpikeEvent(isPlant: true, puuid: 'p-b'),
          ],
          defuseEvents: [
            SpikeEvent(isPlant: false, puuid: 'p-a'),
          ],
        ),
        const MatchRound(
          roundNumber: 2,
          plantEvents: [
            SpikeEvent(isPlant: true, puuid: 'p-a'),
          ],
        ),
      ];
      expect(countPlayerSpikeEvents(rounds, 'p-a'),
          (plants: 2, defuses: 1));
      expect(countPlayerSpikeEvents(rounds, 'p-b'),
          (plants: 1, defuses: 0));
      expect(countPlayerSpikeEvents(rounds, ''),
          (plants: 0, defuses: 0));
    });

    test('teamMean: 有值求平均, 全缺失为 null', () {
      final team = [
        player(name: 'A', damageMade: 3000, kills: 20, assists: 5),
        player(name: 'B', damageMade: 2000, kills: 10, assists: null),
        player(name: 'C', damageMade: null, kills: null, assists: 3),
      ];
      expect(teamMean(team, (p) => p.damageMade), 2500.0);
      expect(teamMean(team, (p) => p.kills), 15.0);
      expect(teamMean(team, (p) => p.assists), 4.0);
      expect(teamMean(team, (p) => p.acs), isNull);
    });
  });
}
