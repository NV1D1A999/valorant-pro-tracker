// v2.0.3: 真实 v4 对局形状的胜负解析.
// 根因 (2026-12-05 生产库实测, 抖音Ruthlessness#1012 已存完整查询):
// v4 matches 的 teams 是列表 [{team_id, rounds:{won,lost}, won}],
// metadata 是 match_id / game_length_in_ms / started_at,
// players 是裸数组 (team_id, 无 team 字段). 旧代码只读 v3 键名
// (teams[].rounds_won / matchid / game_length / game_start), 于是
// won 全 null、ACS/ADR 全空, 个人页胜率与历史胜负全是暂无数据.
// 这里的夹具逐字按诊断里第一场的真实结构建 (Red 13-11 胜, Blue
// 11-13 负, Ruthlessness 在 Blue 队输了 11-13).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _ruthPuuid = '6199bbeb-1111-2222-3333-444455556666';

Map<String, dynamic> _ruthPlayer({String teamId = 'Blue'}) => {
      'puuid': _ruthPuuid,
      'name': '抖音 Ruthlessness',
      'tag': '1012',
      'team_id': teamId,
      'agent': {'name': 'Reyna'},
      'stats': {
        'kills': 30,
        'deaths': 18,
        'assists': 5,
        'score': 5000,
        'damage': {'dealt': 3200},
        'headshots': 10,
        'bodyshots': 30,
        'legshots': 5,
      },
    };

Map<String, dynamic> _redPlayer() => {
      'puuid': 'aaaaaaaa-1111-2222-3333-444455556666',
      'name': 'Teammate',
      'tag': '0001',
      'team_id': 'Red',
      'agent': {'name': 'Jett'},
      'stats': {
        'kills': 25,
        'deaths': 20,
        'assists': 3,
        'score': 4800,
        'damage': {'dealt': 2900},
        'headshots': 8,
        'bodyshots': 25,
        'legshots': 4,
      },
    };

/// 真实 v4 第一场: Blue 11-13 输, Ruthlessness 在 Blue 队.
Map<String, dynamic> _v4MatchLoss() => {
      'metadata': {
        'match_id': 'v4-match-loss-001',
        'map': {'name': 'Bind'},
        'game_length_in_ms': 2400000,
        'started_at': '2026-12-04T12:43:32.000Z',
        'queue': {'name': 'Competitive'},
        'season': 'e12aV27',
        'region': 'ap',
      },
      'teams': [
        {
          'team_id': 'Red',
          'rounds': {'won': 13, 'lost': 11},
          'won': true,
        },
        {
          'team_id': 'Blue',
          'rounds': {'won': 11, 'lost': 13},
          'won': false,
        },
      ],
      'players': [_ruthPlayer(teamId: 'Blue'), _redPlayer()],
    };

/// 真实 v4 第二场: Ruthlessness 换到 Red 队 13-11 赢.
Map<String, dynamic> _v4MatchWin() => {
      'metadata': {
        'match_id': 'v4-match-win-002',
        'map': {'name': 'Ascent'},
        'game_length_in_ms': 2100000,
        'started_at': '2026-12-04T14:20:00.000Z',
        'queue': {'name': 'Competitive'},
        'season': 'e12aV27',
        'region': 'ap',
      },
      'teams': [
        {
          'team_id': 'Red',
          'rounds': {'won': 13, 'lost': 11},
          'won': true,
        },
        {
          'team_id': 'Blue',
          'rounds': {'won': 11, 'lost': 13},
          'won': false,
        },
      ],
      'players': [_ruthPlayer(teamId: 'Red'), _redPlayer()],
    };

void main() {
  group('v2.0.3 真实 v4 对局胜负解析', () {
    test('第一场: Blue 11-13 负, won=false, 比分/ACS/时间/时长都读到', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4MatchLoss()]},
        '抖音 Ruthlessness',
        '1012',
      );
      expect(list.length, 1);
      final m = list.first;
      // 胜负是本轮的核心断言: 旧代码这里是 null (暂无数据).
      expect(m.won, false);
      expect(m.isDraw, false);
      expect(m.teamScore, 11);
      expect(m.enemyScore, 13);
      expect(m.matchId, 'v4-match-loss-001');
      expect(m.mapName, 'Bind');
      expect(m.mode, 'Competitive');
      expect(m.agentName, 'Reyna');
      expect(m.kills, 30);
      expect(m.deaths, 18);
      expect(m.assists, 5);
      // ACS = 5000 / (11+13) = 208.33 -> 208.
      expect(m.acs, 208);
      expect(m.combatScore, 5000);
      expect(m.roundsPlayed, 24);
      expect(m.damageMade, 3200);
      // started_at 是 ISO 字符串, 应解析为同一时刻 (UTC 断言, 不随本机时区漂).
      expect(m.startedAt, isNotNull);
      expect(m.startedAt!.toUtc(), DateTime.utc(2026, 12, 4, 12, 43, 32));
      // 时长是 game_length_in_ms (毫秒), 不是 game_length (秒).
      expect(m.durationMs, 2400000);
    });

    test('一胜一负聚合: 胜率 0.5, 胜 1 负 1, 场均 ACS/ADR 非空', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4MatchLoss(), _v4MatchWin()]},
        '抖音 Ruthlessness',
        '1012',
      );
      expect(list.map((m) => m.won).toList(), [false, true]);
      final stats = AppState().aggregateMatches(list);
      expect(stats.totalMatches, 2);
      expect(stats.wins, 1);
      expect(stats.losses, 1);
      expect(stats.draws, 0);
      expect(stats.winRate, 0.5);
      // 两场 score 都是 5000, 回合 24 + 24 -> 场均 ACS 208.
      expect(stats.avgAcs, 208);
      // 两场 damage 都是 3200, 回合 24 + 24 -> 场均 ADR 133.
      expect(stats.avgAdr, closeTo(133.33, 0.01));
      // 地图胜率也不再是 0%: Bind 0 胜 1 负 -> 0.0, Ascent 1 胜 -> 1.0.
      expect(stats.mapWinRate['Bind'], 0.0);
      expect(stats.mapWinRate['Ascent'], 1.0);
      // 特工胜率: Reyna 两场 1 胜 1 负 -> 0.5.
      expect(stats.agentWinRate['Reyna'], 0.5);
    });

    test('回合数缺失时退到本队 won 布尔, 不编造比分', () {
      final match = _v4MatchLoss();
      for (final t in match['teams'] as List) {
        (t as Map<String, dynamic>).remove('rounds');
      }
      final list = HenrikApi.parseMatches(
        {'data': [match]},
        '抖音 Ruthlessness',
        '1012',
      );
      expect(list.first.won, false);
      // 回合数未知 -> 比分与 ACS 仍为空, 不硬算.
      expect(list.first.teamScore, isNull);
      expect(list.first.acs, isNull);
    });

    test('v3 形状仍工作: teams map + rounds_won + matchid', () {
      final list = HenrikApi.parseMatches({
        'data': [
          {
            'metadata': {
              'matchid': 'v3-match-1',
              'map': 'Ascent',
              'mode': 'Competitive',
              'game_start': 1764800000,
              'game_length': 2400,
            },
            'teams': {
              'red': {'rounds_won': 13},
              'blue': {'rounds_won': 11},
            },
            'players': {
              'all_players': [
                {
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'team': 'Red',
                  'character': 'Jett',
                  'stats': {
                    'kills': 25,
                    'deaths': 18,
                    'assists': 5,
                    'score': 5000,
                    'damage_made': 3200,
                    'shots': {'head': 10, 'body': 30, 'leg': 5},
                  },
                },
              ],
            },
          },
        ],
      }, 'KiasaaToT', 'impig');
      expect(list.length, 1);
      expect(list.first.won, true);
      expect(list.first.matchId, 'v3-match-1');
      expect(list.first.acs, 208);
      expect(list.first.durationMs, 2400000);
    });
  });

  group('v2.0.3 已存完整查询直接出胜负 (不需新查询)', () {
    test('后端 refresh:true 返回的已存 v4 JSON 解析后胜负/ACS 齐全, 不再触发补全', () {
      // 与 _lookupCompleteViaBackend 同款: data['matches'] 是已存的
      // v4 体 {status, data}, account/matches 原样取自 result_json.
      final storedData = {
        'account': {
          'data': {
            'name': '抖音 Ruthlessness',
            'tag': '1012',
            'puuid': _ruthPuuid,
            'account_level': 100,
          },
        },
        'mmr': null,
        'matches': {
          'status': 200,
          'data': [_v4MatchLoss(), _v4MatchWin()],
        },
      };
      final matchesJson = storedData['matches'] as Map<String, dynamic>;
      final list = HenrikApi.parseMatches(
        matchesJson,
        '抖音 Ruthlessness',
        '1012',
      );
      expect(list.length, 2);
      expect(list.map((m) => m.won).toList(), [false, true]);
      final stats = AppState().aggregateMatches(list);
      expect(stats.winRate, 0.5);
      expect(stats.avgAcs, 208);
      // 关键: 这份数据来自已存完整查询 (fromComplete=true), 即使仍有
      // 字段缺失也不应再触发一次完整查询扣次.
      final page = PlayerPageData(
        profile: const PlayerProfile(
            name: '抖音 Ruthlessness', tag: '1012', puuid: _ruthPuuid),
        matches: list,
        stats: stats,
        fromComplete: true,
      );
      expect(page.needsCompletion, false);
    });
  });
}
