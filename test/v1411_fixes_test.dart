// v1.4.11 测试 (历史最高段位卡片映射 / v4 对局分页).
// MockClient 拦截全部请求, 不发真实请求.
//
// 注意 (与任务书一处出入, 已核对代码与官方段位表):
// 段位 id 15 = Platinum 1, 16 = Platinum 2 (0-2 未定级, 3-5 铁,
// 6-8 铜, 9-11 银, 12-14 金, 15-17 白金, 18-20 钻石, 21-23
//  Ascendant, 24-26 Immortal, 27 Radiant); 任务书写的
// "peakTier 15 渲染 Platinum 2" 与该表不符, 这里按正确映射断言.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

Future<(AppState, SharedPreferences)> _backendState(
    Future<http.Response> Function(http.Request) handler) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.backendLoggedIn, true);
  state.testHttpClient = MockClient(handler);
  return (state, prefs);
}

/// v4 形状的单场对局 (与 Henrik v4 MatchesV4Data 一致:
/// players 是列表、team_id、agent: {name}、damage: {dealt}、
/// stats 内平铺 headshots/bodyshots/legshots、map 是对象、
/// teams 是列表、game_length 是秒).
Map<String, dynamic> _v4MatchJson({
  required String matchId,
  required int redWon,
  required int blueWon,
  required String team,
  int kills = 12,
  int deaths = 6,
  int assists = 7,
  int startEpochSec = 1700000000,
}) {
  return {
    'metadata': {
      'match_id': matchId,
      'map': {'name': 'Ascent'},
      'mode': 'Competitive',
      'game_start': startEpochSec,
      'game_length': 1800,
    },
    'players': [
      {
        'puuid': 'puuid-alice',
        'name': 'Alice',
        'tag': '1111',
        'team_id': team,
        'agent': {'name': 'Jett'},
        'stats': {
          'kills': kills,
          'deaths': deaths,
          'assists': assists,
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
        'team_id': team == 'Red' ? 'Blue' : 'Red',
        'agent': {'name': 'Sova'},
        'stats': {'kills': 5, 'deaths': 12, 'assists': 1, 'score': 900},
        'damage': {'dealt': 700},
      },
    ],
    'teams': [
      {'team_id': 'Red', 'rounds_won': redWon},
      {'team_id': 'Blue', 'rounds_won': blueWon},
    ],
  };
}

/// 一页 v4 对局: id 为 m{start}..m{start+count-1}.
List<Map<String, dynamic>> _v4Page(int start, int count) => List.generate(
      count,
      (i) => _v4MatchJson(
        matchId: 'm${start + i}',
        redWon: 13,
        blueWon: 5,
        team: 'Red',
        startEpochSec: 1700000000 - (start + i) * 3600,
      ),
    );

http.Response _matchesPageResponse(List<Map<String, dynamic>> items) =>
    http.Response(
      jsonEncode({
        'data': {'status': 200, 'data': items},
      }),
      200,
      headers: {'Content-Type': 'application/json'},
    );

void main() {
  group('v1.4.11 v4 对局分页', () {
    test('parseMatches 认 v4 形状: 列表 players / team_id / agent 对象 / damage.dealt',
        () {
      final list = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      expect(list.length, 10);
      expect(
          list.map((m) => m.matchId).toList(), List.generate(10, (i) => 'm$i'));
      final first = list.first;
      expect(first.kills, 12);
      expect(first.deaths, 6);
      expect(first.assists, 7);
      expect(first.agentName, 'Jett');
      expect(first.mapName, 'Ascent');
      expect(first.mode, 'Competitive');
      expect(first.teamScore, 13);
      expect(first.enemyScore, 5);
      expect(first.won, true);
      expect(first.damageMade, 1800);
      // 爆头率: 6 / (6+10+2) = 33.33%.
      expect(first.headshotPct, closeTo(100 * 6 / 18, 0.01));
      // v3 形状的旧存储行仍能解析 (不丢历史数据).
      final legacy = HenrikApi.parseMatches(
        {
          'status': 200,
          'data': [
            {
              'metadata': {
                'matchid': 'old-1',
                'map': 'Bind',
                'mode': 'Competitive',
                'game_start': 1700000000,
                'game_length': 1800000,
              },
              'players': {
                'all_players': [
                  {
                    'name': 'Alice',
                    'tag': '1111',
                    'puuid': 'puuid-alice',
                    'team': 'Red',
                    'character': 'Reyna',
                    'stats': {
                      'kills': 20,
                      'deaths': 10,
                      'assists': 3,
                      'score': 3000,
                      'damage_made': 2500,
                      'shots': {'head': 8, 'body': 8, 'leg': 0},
                    },
                  },
                ],
              },
              'teams': {
                'red': {'rounds_won': 13},
                'blue': {'rounds_won': 7},
              },
            },
          ],
        },
        'Alice',
        '1111',
      );
      expect(legacy.length, 1);
      expect(legacy.first.matchId, 'old-1');
      expect(legacy.first.kills, 20);
      expect(legacy.first.agentName, 'Reyna');
    });

    test('getMatches 直连走 v4, 默认 size 10 start 0, start 透传', () async {
      final seen = <Uri>[];
      final api = HenrikApi(
        apiKey: 'k',
        directModeEnabled: true,
        client: MockClient((req) async {
          seen.add(req.url);
          return http.Response(
            jsonEncode({'status': 200, 'data': _v4Page(0, 1)}),
            200,
            headers: {'Content-Type': 'application/json'},
          );
        }),
      );
      final first = await api.getMatches('ap', 'Alice', '1111');
      expect(first.length, 1);
      expect(seen.single.path, '/valorant/v4/matches/ap/pc/Alice/1111');
      expect(seen.single.queryParameters['size'], '10');
      expect(seen.single.queryParameters['start'], '0');
      await api.getMatches('ap', 'Alice', '1111', start: 10);
      expect(seen.last.queryParameters['start'], '10');
      expect(seen.last.queryParameters['size'], '10');
    });

    test('getMatches 后端模式 body 带 size 10 + start', () async {
      final seenBodies = <Map<String, dynamic>>[];
      final api = HenrikApi(
        apiKey: null,
        backendBaseUrl: _base,
        backendToken: 'tok-1',
        client: MockClient((req) async {
          seenBodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return _matchesPageResponse(_v4Page(10, 10));
        }),
      );
      final list = await api.getMatches('ap', 'Alice', '1111', start: 10);
      expect(list.length, 10);
      expect(list.first.matchId, 'm10');
      expect(seenBodies.single['endpoint'], 'matches');
      expect(seenBodies.single['affinity'], 'ap');
      expect(seenBodies.single['riotName'], 'Alice');
      expect(seenBodies.single['riotTag'], '1111');
      expect(seenBodies.single['size'], 10);
      expect(seenBodies.single['start'], 10);
    });

    test('loadMoreMatchesForPlayer: 10+10+4 分页合并, 短页即到顶信号', () async {
      final seenStarts = <int>[];
      final (state, _) = await _backendState((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['endpoint'], 'matches');
        expect(body['size'], 10);
        final start = (body['start'] as num).toInt();
        seenStarts.add(start);
        final page = start == 0
            ? _v4Page(0, 10)
            : start == 10
                ? _v4Page(10, 10)
                : start == 20
                    ? _v4Page(20, 10)
                    : start == 30
                        ? _v4Page(30, 4)
                        : <Map<String, dynamic>>[];
        return _matchesPageResponse(page);
      });
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      expect(page0.length, 10);

      final r1 = await state.loadMoreMatchesForPlayer(
        name: 'Alice',
        tag: '1111',
        regionCode: 'ap',
        current: page0,
      );
      expect(r1.merged.length, 20);
      expect(r1.fetched, 10);
      expect(seenStarts, [10]);

      final r2 = await state.loadMoreMatchesForPlayer(
        name: 'Alice',
        tag: '1111',
        regionCode: 'ap',
        current: r1.merged,
      );
      expect(r2.merged.length, 30);
      expect(r2.fetched, 10);
      expect(seenStarts, [10, 20]);

      // 第三页只有 4 场: fetched < 10, 调用方据此判定到顶.
      final r3 = await state.loadMoreMatchesForPlayer(
        name: 'Alice',
        tag: '1111',
        regionCode: 'ap',
        current: r2.merged,
      );
      expect(r3.merged.length, 34);
      expect(r3.fetched, 4);
      expect(r3.fetched < AppState.matchesPageSize, true);
      expect(seenStarts, [10, 20, 30]);
      expect(AppState.matchesPageSize, 10);
      expect(AppState.matchesMaxSize, 100);
    });

    test('loadMoreMatchesForPlayer: 重叠页按 matchId 去重, 不重复计', () async {
      final (state, _) = await _backendState((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final start = (body['start'] as num).toInt();
        // 第二页 10 场里有 2 场与第一页重复 (m0, m1).
        final page = start == 10
            ? [..._v4Page(10, 8), ..._v4Page(0, 2)]
            : _v4Page(0, 10);
        return _matchesPageResponse(page);
      });
      final page0 = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      final r = await state.loadMoreMatchesForPlayer(
        name: 'Alice',
        tag: '1111',
        regionCode: 'ap',
        current: page0,
      );
      expect(r.merged.length, 18);
      expect(r.fetched, 10);
      final ids = r.merged.map((m) => m.matchId).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('loadMoreMatches (共享档案): 分页累加, 短页后 hasMore 关', () async {
      final seenStarts = <int>[];
      final (state, prefs) = await _backendState((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final start = (body['start'] as num).toInt();
        seenStarts.add(start);
        final page = start == 0
            ? _v4Page(0, 10)
            : start == 10
                ? _v4Page(10, 10)
                : start == 20
                    ? _v4Page(20, 4)
                    : <Map<String, dynamic>>[];
        return _matchesPageResponse(page);
      });
      state.profile = const PlayerProfile(
        name: 'Alice',
        tag: '1111',
        puuid: 'puuid-alice',
      );
      state.matches = HenrikApi.parseMatches(
        {'status': 200, 'data': _v4Page(0, 10)},
        'Alice',
        '1111',
      );
      state.matchesHasMore = true;

      expect(await state.loadMoreMatches('Alice#1111', 'ap', prefs), true);
      expect(state.matches.length, 20);
      expect(state.matchesHasMore, true);
      // 第二页只有 4 场: fetched < 10, 短页即到顶, hasMore 关.
      expect(await state.loadMoreMatches('Alice#1111', 'ap', prefs), true);
      expect(state.matches.length, 24);
      expect(state.matchesHasMore, false);
      // 到顶后再点不再发请求.
      expect(await state.loadMoreMatches('Alice#1111', 'ap', prefs), false);
      expect(state.matches.length, 24);
      expect(seenStarts, [10, 20]);
    });
  });

  group('v1.4.11 历史最高段位卡片映射', () {
    test('段位 id -> 名: 15 白金 1, 16 白金 2, 27 Radiant', () {
      expect(tierNameFromId(15), 'Platinum 1');
      expect(tierNameFromId(16), 'Platinum 2');
      expect(tierNameFromId(27), 'Radiant');
      expect(tierNameFromId(null), 'Unranked');
    });

    test('withMmr 解析最高段位: tier 16 + 赛季 e11a6 + 当前 RR 37', () {
      const base = PlayerProfile(
        name: 'Alice',
        tag: '1111',
        puuid: 'puuid-alice',
      );
      final prof = base.withMmr({
        'data': {
          'current_data': {'currenttier': 15, 'ranking_in_tier': 37},
          'highest_rank': {'tier': 16, 'season': 'e11a6'},
        },
      });
      expect(prof.currentTier, 15);
      expect(prof.currentTierName, 'Platinum 1');
      expect(prof.rankingInTier, 37);
      expect(prof.peakTier, 16);
      expect(prof.peakTierName, 'Platinum 2');
      expect(prof.peakSeasonId, 'e11a6');
    });

    test('无 highest_rank 时最高段位取当前段位 (2.1.7: 按段位不按 RR)', () {
      const base = PlayerProfile(
        name: 'Alice',
        tag: '1111',
        puuid: 'puuid-alice',
      );
      final prof = base.withMmr({
        'data': {
          'current_data': {'currenttier': 15, 'ranking_in_tier': 37},
        },
      });
      // 当前段位就是最高段位 (没有更高记录), 不是「无数据」;
      // 无赛季信息时不编造赛季; 最高就是当前时 RR 即当前 RR.
      expect(prof.peakTier, 15);
      expect(prof.peakTierName, 'Platinum 1');
      expect(prof.peakSeasonId, isNull);
      expect(prof.peakRankingInTier, 37);
      expect(prof.rankingInTier, 37);
    });
  });
}
