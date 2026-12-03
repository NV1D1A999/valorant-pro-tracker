// v1.4.8 排行榜模块测试.
// (a) LeaderboardEntry / LeaderboardSnapshot 解析 (含匿名行、缺字段、
//     排名变化字段); (b) filterLeaderboardEntries 本地过滤;
// (c) HenrikApi.fetchLeaderboard / searchLeaderboard (MockClient,
//     不发真实请求): 200 解析、失败返回 null、未登录返回 null.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';

const _base = 'https://backend.example.com';

/// Mock JSON 响应 (必须用 Response.bytes + utf-8 头: http.Response(String)
/// 会把非 ASCII 体按 latin1 解码, 中文会乱码导致 jsonDecode 失败.
http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

HenrikApi _api(MockClient client, {String? token}) => HenrikApi(
      apiKey: 'test-key',
      backendBaseUrl: _base,
      backendToken: token ?? 'tok-1',
      client: client,
    );

Map<String, dynamic> _boardJson({String status = 'ok'}) => {
      'region': 'ap',
      'actId': 'current',
      'actName': null,
      'totalPlayers': null,
      'status': status,
      'fetchedAt': '2026-12-04T05:00:00.000Z',
      'nextSyncAt': '2026-12-04T05:30:00.000Z',
      'cacheAgeSeconds': 120,
      'stale': false,
      'players': [
        {
          'rank': 1,
          'puuid': 'puuid-1',
          'gameName': 'TenZ',
          'tagLine': 'SEN',
          'rr': 999,
          'wins': 60,
          'tier': 27,
          'playerCardId': null,
          'isAnonymous': false,
          'rankChange': 2,
          'isNew': false,
        },
        {
          'rank': 2,
          'puuid': null,
          'gameName': null,
          'tagLine': null,
          'rr': 950,
          'wins': 55,
          'tier': 27,
          'playerCardId': null,
          'isAnonymous': true,
          'rankChange': null,
          'isNew': false,
        },
        {
          'rank': 3,
          'puuid': 'puuid-3',
          'gameName': 'NewGuy',
          'tagLine': 'APAC',
          'rr': 900,
          'wins': 40,
          'tier': 27,
          'playerCardId': null,
          'isAnonymous': false,
          'rankChange': null,
          'isNew': true,
        },
      ],
    };

void main() {
  group('LeaderboardEntry.fromJson', () {
    test('全部字段解析; Riot ID 拼接; 排名变化与新上榜', () {
      final e = LeaderboardEntry.fromJson(
          (_boardJson()['players'] as List)[0] as Map<String, dynamic>);
      expect(e.rank, 1);
      expect(e.riotId, 'TenZ#SEN');
      expect(e.rr, 999);
      expect(e.wins, 60);
      expect(e.tier, 27);
      expect(e.isAnonymous, false);
      expect(e.rankChange, 2);
      expect(e.isNew, false);
    });

    test('匿名行: puuid 与名字均为 null, isAnonymous 为 true, riotId 为空', () {
      final e = LeaderboardEntry.fromJson(
          (_boardJson()['players'] as List)[1] as Map<String, dynamic>);
      expect(e.isAnonymous, true);
      expect(e.puuid, isNull);
      expect(e.gameName, isNull);
      expect(e.riotId, '');
      expect(e.rankChange, isNull);
    });

    test('缺字段不崩: rank/rr 缺省 0, wins/tier 为 null, isNew 缺省 false', () {
      final e = LeaderboardEntry.fromJson({'gameName': 'Solo', 'tagLine': 'X'});
      expect(e.rank, 0);
      expect(e.rr, 0);
      expect(e.wins, isNull);
      expect(e.tier, isNull);
      expect(e.isAnonymous, false);
      expect(e.isNew, false);
    });
  });

  group('LeaderboardSnapshot.fromJson', () {
    test('ok 快照: hasBoard 为 true; totalPlayers 为 null (Henrik 不给, 不编造)', () {
      final s = LeaderboardSnapshot.fromJson(_boardJson());
      expect(s.region, 'ap');
      expect(s.status, 'ok');
      expect(s.hasBoard, true);
      expect(s.totalPlayers, isNull);
      expect(s.players.length, 3);
      expect(s.fetchedAt, isNotNull);
    });

    test('syncing 空榜: hasBoard 为 false', () {
      final s = LeaderboardSnapshot.fromJson(_boardJson(status: 'syncing')
        ..['players'] = []);
      expect(s.status, 'syncing');
      expect(s.hasBoard, false);
    });
  });

  group('filterLeaderboardEntries', () {
    final entries =
        LeaderboardSnapshot.fromJson(_boardJson()).players;

    test('按 Riot ID 子字串过滤, 大小写不敏感', () {
      expect(filterLeaderboardEntries(entries, 'tenz').length, 1);
      expect(filterLeaderboardEntries(entries, 'SEN').length, 1);
      expect(filterLeaderboardEntries(entries, 'newguy#apac').length, 1);
      expect(filterLeaderboardEntries(entries, 'zzz').length, 0);
    });

    test('匿名行永远不匹配; 空查询返回原列表', () {
      // '匿名' 相关查询也不应命中匿名行 (它没有名字).
      expect(filterLeaderboardEntries(entries, '匿名').length, 0);
      expect(filterLeaderboardEntries(entries, '').length, 3);
      expect(filterLeaderboardEntries(entries, '  ').length, 3);
    });
  });

  group('HenrikApi 排行榜方法', () {
    test('fetchLeaderboard: 200 解析快照; 500 返回 null; 未登录返回 null', () async {
      final okClient = MockClient((req) async {
        expect(req.url.path, '/api/v1/leaderboard/ap');
        expect(req.method, 'GET');
        return _json(_boardJson());
      });
      final snap = await _api(okClient).fetchLeaderboard('ap');
      expect(snap, isNotNull);
      expect(snap!.players.length, 3);
      expect(snap.players[0].riotId, 'TenZ#SEN');
      expect(snap.players[2].isNew, true);

      final errClient = MockClient((_) async => _json({'error': 'x'}, 500));
      expect(await _api(errClient).fetchLeaderboard('ap'), isNull);

      final noToken = HenrikApi(
        apiKey: 'test-key',
        backendBaseUrl: _base,
        backendToken: null,
        client: MockClient((_) async => _json({})),
      );
      expect(await noToken.fetchLeaderboard('ap'), isNull);
    });

    test('searchLeaderboard: 200 解析列表; 失败返回 null', () async {
      final okClient = MockClient((req) async {
        expect(req.url.path, '/api/v1/leaderboard/ap/search');
        expect(req.url.queryParameters['q'], 'tenz');
        return _json({
          'region': 'ap',
          'q': 'tenz',
          'count': 1,
          'players': [
            (_boardJson()['players'] as List)[0],
          ],
        });
      });
      final rows = await _api(okClient).searchLeaderboard('ap', 'tenz');
      expect(rows, isNotNull);
      expect(rows!.length, 1);
      expect(rows.first.riotId, 'TenZ#SEN');

      final errClient = MockClient((_) async => _json({'error': 'x'}, 500));
      expect(await _api(errClient).searchLeaderboard('ap', 'tenz'), isNull);
    });
  });
}
