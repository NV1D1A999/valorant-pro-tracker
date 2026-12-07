// 2.1.3 正在对局中 (Live Match): 模型 + API + 状态 + 页面测试.
// MockClient 拦截全部 HTTP 请求, WS 用 FakeLiveWsChannel, 不发真实请求.
// 真实 Windows 游戏客户端的端到端 (Companion 上报真实对局、
// WS 真实推送) 在本环境无法验证, 见报告未验证清单.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/pages/live_match_page.dart';
import 'package:valorant_pro_tracker/pages/live_match_player_page.dart';
import 'package:valorant_pro_tracker/pages/profile_page.dart';
import 'package:valorant_pro_tracker/pages/search_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/live_match_api.dart';
import 'package:valorant_pro_tracker/services/live_match_models.dart';
import 'package:valorant_pro_tracker/services/live_ws_channel.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/state/live_match_state.dart';

const _base = 'https://backend.example.com';

Map<String, dynamic> _playerJson({
  required String team,
  required String riotId,
  String agent = 'Jett',
  String? rank,
  int? rr,
  double? kd,
  double? winRate,
  bool isSelf = false,
}) =>
    {
      'team': team,
      'riotId': riotId,
      'agent': agent,
      if (rank != null) 'rank': rank,
      if (rr != null) 'rr': rr,
      if (kd != null) 'kd': kd,
      if (winRate != null) 'winRate': winRate,
      if (isSelf) 'isSelf': true,
    };

Map<String, dynamic> _snapshotJson({
  String status = 'agent_select',
  String map = 'Ascent',
  String mode = 'competitive',
  List<Map<String, dynamic>>? players,
}) =>
    {
      'region': 'ap',
      'status': status,
      'map': map,
      'mode': mode,
      'players': players ??
          [
            _playerJson(
                team: 'ally',
                riotId: 'KiasaaToT#impig',
                agent: 'Jett',
                rank: 'Immortal 3',
                rr: 72,
                kd: 1.24,
                winRate: 56.5),
            _playerJson(team: 'ally', riotId: 'Alice#1111', agent: 'Sage'),
            _playerJson(team: 'ally', riotId: 'Bob#2222', agent: 'Sova'),
            _playerJson(team: 'ally', riotId: 'Carol#3333', agent: 'Omen'),
            _playerJson(team: 'ally', riotId: 'Dave#4444', agent: 'Killjoy'),
            _playerJson(
                team: 'enemy',
                riotId: 'Eve#5555',
                agent: 'Raze',
                rank: 'Ascendant 2',
                kd: 0.98),
            _playerJson(team: 'enemy', riotId: 'Frank#6666', agent: 'Cypher'),
            _playerJson(team: 'enemy', riotId: 'Grace#7777', agent: 'Viper'),
            _playerJson(team: 'enemy', riotId: 'Heidi#8888', agent: 'Breach'),
            _playerJson(team: 'enemy', riotId: 'Ivan#9999', agent: 'Skye'),
          ],
      'updatedAt': '2026-12-07T04:30:00.000Z',
    };

String _matchJson({
  required String matchId,
  int redWon = 13,
  int blueWon = 11,
  String team = 'Red',
  int kills = 20,
  int deaths = 15,
  int assists = 5,
  int head = 8,
  int body = 20,
  int leg = 2,
  String agent = 'Jett',
  String map = 'Ascent',
}) =>
    jsonEncode({
      'metadata': {
        'matchid': matchId,
        'map': map,
        'mode': 'Competitive',
        'game_start': 1764800000,
        'game_length': 2400000,
      },
      'teams': {
        'red': {'rounds_won': redWon},
        'blue': {'rounds_won': blueWon},
      },
      'players': {
        'all_players': [
          {
            'name': 'KiasaaToT',
            'tag': 'impig',
            'puuid': 'puuid-kiasaa',
            'team': team,
            'character': agent,
            'stats': {
              'kills': kills,
              'deaths': deaths,
              'assists': assists,
              'score': 5000,
              'damage_made': 3200,
              'shots': {'head': head, 'body': body, 'leg': leg},
            },
          },
        ],
      },
    });

/// Henrik 附属查询 Mock handler: account / mmr / matches 三件套, 附带计数.
Future<http.Response> Function(http.Request) henrikMock({
  int Function()? onAccount,
  int Function()? onMmr,
  int Function()? onMatches,
  int matchesStatus = 200,
  String matchesError = '',
  int accountStatus = 200,
  String accountError = '',
}) {
  return (req) async {
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    final endpoint = body['endpoint'] as String?;
    if (endpoint == 'account') {
      onAccount?.call();
      if (accountStatus != 200) {
        return http.Response(
            jsonEncode({'error': accountError}), accountStatus,
            headers: {'content-type': 'application/json'});
      }
      return http.Response(
          jsonEncode({
            'data': {
              'status': 200,
              'data': {
                'name': 'KiasaaToT',
                'tag': 'impig',
                'puuid': 'puuid-kiasaa',
                'account_level': 523,
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'});
    }
    if (endpoint == 'mmr') {
      onMmr?.call();
      return http.Response(
          jsonEncode({
            'data': {
              'status': 200,
              'data': {
                'current_data': {
                  'currenttier': 24,
                  'ranking_in_tier': 50,
                  'elo': 1000,
                },
                'highest_rank': {'tier': 24, 'season': 's1'},
                'by_season': {},
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json'});
    }
    if (endpoint == 'matches') {
      onMatches?.call();
      if (matchesStatus != 200) {
        return http.Response(
            jsonEncode({'error': matchesError}), matchesStatus,
            headers: {'content-type': 'application/json'});
      }
      final start = (body['start'] as num?)?.toInt() ?? 0;
      final one = jsonDecode(_matchJson(matchId: 'm-${start + 1}'))
          as Map<String, dynamic>;
      return http.Response(
          jsonEncode({
            'data': {
              'status': 200,
              'data': [one],
            },
          }),
          200,
          headers: {'content-type': 'application/json'});
    }
    if (endpoint == 'by-puuid-account' ||
        endpoint == 'by-puuid-mmr' ||
        endpoint == 'by-puuid-matches') {
      return http.Response(
          jsonEncode({'error': 'NOT_USED_IN_THIS_TEST'}), 500,
          headers: {'content-type': 'application/json'});
    }
    return http.Response('{}', 404);
  };
}

Future<(AppState, SharedPreferences)> _loggedInState(
    MockClientHandler handler) async {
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

LiveMatchApi _api(MockClient client, {String? token}) => LiveMatchApi(
      baseUrl: _base,
      token: token ?? 'tok-1',
      client: client,
    );

/// 可手动推消息的 Fake WS 通道 (不建真实连接, 无定时器).
class FakeLiveWsChannel implements LiveWsChannel {
  final _controller = StreamController<String>();
  final _done = Completer<void>();
  var closed = false;

  void push(String message) => _controller.add(message);
  void pushSnapshot(Map<String, dynamic> snap) =>
      push(jsonEncode(snap));

  @override
  Stream<String> get messages => _controller.stream;

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await _controller.close();
    if (!_done.isCompleted) _done.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiveMatchSnapshot parsing', () {
    test('契约示例完整解析', () {
      final snap = LiveMatchSnapshot.tryParse(_snapshotJson());
      expect(snap, isNotNull);
      expect(snap!.region, 'ap');
      expect(snap.status, LiveMatchStatus.agentSelect);
      expect(snap.isLive, true);
      expect(snap.isPostGame, false);
      expect(snap.map, 'Ascent');
      expect(snap.mode, 'competitive');
      expect(snap.players.length, 10);
      expect(snap.allies.length, 5);
      expect(snap.enemies.length, 5);
      final me = snap.allies.first;
      expect(me.displayName, 'KiasaaToT#impig');
      expect(me.rank, 'Immortal 3');
      expect(me.rr, 72);
      expect(me.kd, 1.24);
      expect(me.winRate, 56.5);
      expect(snap.updatedAt, isNotNull);
    });

    test('包在 data 里也能解析; 无对局形状返回 null', () {
      expect(
          LiveMatchSnapshot.tryParse({'data': _snapshotJson()}), isNotNull);
      expect(LiveMatchSnapshot.tryParse({'match': _snapshotJson()}),
          isNotNull);
      expect(LiveMatchSnapshot.tryParse({'match': null}), isNull);
      expect(LiveMatchSnapshot.tryParse({'data': null}), isNull);
      expect(LiveMatchSnapshot.tryParse({}), isNull);
      expect(LiveMatchSnapshot.tryParse('not json'), isNull);
      expect(LiveMatchSnapshot.tryParseString('{"bad":'), isNull);
    });

    test('隐藏名字: riotId 为空即 nameHidden, 不能查 Henrik', () {
      final p = LiveMatchPlayer.fromJson(
          {'team': 'ally', 'agent': 'Jett'});
      expect(p.nameHidden, true);
      expect(p.canLookupHenrik, false);
      expect(p.displayName, '');
      final p2 = LiveMatchPlayer.fromJson(
          {'team': 'ally', 'riotId': '  ', 'agent': 'Jett'});
      expect(p2.nameHidden, true);
    });

    test('未知状态不断言, status 为 null 但 statusRaw 保留', () {
      final snap = LiveMatchSnapshot.tryParse(
          _snapshotJson(status: 'something_new'));
      expect(snap!.status, isNull);
      expect(snap.statusRaw, 'something_new');
      expect(snap.isLive, false);
    });

    test('8 种状态都能解析', () {
      const statuses = [
        'not_started',
        'lobby',
        'agent_select',
        'select_complete',
        'map_loading',
        'in_game',
        'post_game',
        'abnormal_exit',
      ];
      for (final s in statuses) {
        expect(LiveMatchSnapshot.tryParse(_snapshotJson(status: s))!.status,
            isNotNull,
            reason: s);
      }
      expect(
          LiveMatchSnapshot.tryParse(_snapshotJson(status: 'post_game'))!
              .isPostGame,
          true);
      expect(
          LiveMatchSnapshot.tryParse(_snapshotJson(status: 'in_game'))!
              .isLive,
          true);
    });

    test('matchKey: 玩家集合变化即新一局, 顺序变化不是新局', () {
      final a = LiveMatchSnapshot.tryParse(_snapshotJson())!;
      final reordered = LiveMatchSnapshot.tryParse(_snapshotJson(
          players: List<Map<String, dynamic>>.from(
              ([..._snapshotJson()['players'] as List].reversed))))!;
      expect(reordered.matchKey, a.matchKey);
      final different = LiveMatchSnapshot.tryParse(_snapshotJson(
          players: [
            _playerJson(team: 'ally', riotId: 'SomeoneElse#0001'),
          ]))!;
      expect(different.matchKey, isNot(a.matchKey));
      final withId = LiveMatchSnapshot.tryParse({
        ..._snapshotJson(),
        'matchId': 'match-123',
      })!;
      expect(withId.matchKey, 'id:match-123');
    });

    test('历史记录 JSON 往返', () {
      final snap = LiveMatchSnapshot.tryParse(_snapshotJson())!;
      final entry =
          LiveMatchHistoryEntry(snapshot: snap, savedAt: DateTime.now());
      final restored = LiveMatchHistoryEntry.tryParse(
          jsonDecode(entry.toJsonString()));
      expect(restored, isNotNull);
      expect(restored!.snapshot.matchKey, snap.matchKey);
      expect(restored.snapshot.players.length, 10);
      expect(LiveMatchHistoryEntry.tryParse({'nope': 1}), isNull);
    });
  });

  group('LiveMatchApi', () {
    test('pairCompanion 返回配对码与二维码载荷', () async {
      final api = _api(MockClient((req) async {
        expect(req.url.path, '/api/v1/companion/pair');
        expect(req.method, 'POST');
        return http.Response(
            jsonEncode({
              'pairing_code': 'ABC123',
              'expires_at':
                  DateTime.now().add(const Duration(minutes: 10)).toIso8601String(),
              'qr_payload': 'vtactics://pair?code=ABC123',
            }),
            201,
            headers: {'content-type': 'application/json'});
      }));
      final info = await api.pairCompanion();
      expect(info.pairingCode, 'ABC123');
      expect(info.qrPayload, 'vtactics://pair?code=ABC123');
      expect(info.expiresAt, isNotNull);
    });

    test('pairCompanion 401 无刷新回调时抛 unauthorized', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({'error': 'UNAUTHORIZED'}), 401,
          headers: {'content-type': 'application/json'})));
      try {
        await api.pairCompanion();
        fail('should throw');
      } on LiveMatchException catch (e) {
        expect(e.unauthorized, true);
        expect(e.statusCode, 401);
      }
    });

    test('未登录不发请求', () async {
      var calls = 0;
      final api = LiveMatchApi(
        baseUrl: _base,
        token: null,
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      try {
        await api.fetchCurrent();
        fail('should throw');
      } on LiveMatchException catch (e) {
        expect(e.unauthorized, true);
      }
      expect(calls, 0);
    });

    test('listDevices 解析在线状态与 lastSeen', () async {
      final api = _api(MockClient((req) async {
        expect(req.url.path, '/api/v1/companion/devices');
        return http.Response(
            jsonEncode({
              'devices': [
                {
                  'id': 'd1',
                  'name': 'DESKTOP-ABC',
                  'platform': 'windows',
                  'online': true,
                  'lastSeenAt': '2026-12-07T04:30:00.000Z',
                },
                {
                  'id': 'd2',
                  'name': 'LAPTOP-XYZ',
                  'lastSeenAt': '2026-12-06T04:30:00.000Z',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      }));
      final devices = await api.listDevices();
      expect(devices.length, 2);
      expect(devices[0].isOnline, true);
      expect(devices[1].isOnline, false);
      expect(devices[1].lastSeenAt, isNotNull);
    });

    test('revokeDevice 发 DELETE 到正确路径', () async {
      var path = '';
      final api = _api(MockClient((req) async {
        path = req.url.path;
        expect(req.method, 'DELETE');
        return http.Response('', 204);
      }));
      await api.revokeDevice('d1');
      expect(path, '/api/v1/companion/devices/d1');
    });

    test('fetchCurrent: 有对局 / 无对局 / 404 都正确处理', () async {
      final withMatch = _api(MockClient((_) async => http.Response(
          jsonEncode(_snapshotJson()), 200,
          headers: {'content-type': 'application/json'})));
      final snap = await withMatch.fetchCurrent();
      expect(snap, isNotNull);
      expect(snap!.status, LiveMatchStatus.agentSelect);

      final none = _api(MockClient((_) async => http.Response(
          jsonEncode({'match': null}), 200,
          headers: {'content-type': 'application/json'})));
      expect(await none.fetchCurrent(), isNull);

      final notFound = _api(MockClient(
          (_) async => http.Response('{}', 404)));
      expect(await notFound.fetchCurrent(), isNull);
    });
  });

  group('LiveMatchState', () {
    Future<(LiveMatchState, SharedPreferences, FakeLiveWsChannel)>
        makeState({
      required MockClientHandler liveHandler,
      MockClientHandler? henrikHandler,
      bool enableWs = true,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fakeWs = FakeLiveWsChannel();
      final api = LiveMatchApi(
        baseUrl: _base,
        token: 'tok-1',
        client: MockClient(liveHandler),
      );
      final henrikClient = henrikHandler == null
          ? MockClient(henrikMock())
          : MockClient(henrikHandler);
      final st = LiveMatchState(
        api: api,
        henrikFactory: () => HenrikApi(
          apiKey: null,
          backendBaseUrl: _base,
          backendToken: 'tok-1',
          client: henrikClient,
        ),
        prefs: prefs,
        wsConnect: (_, {String? token}) async => fakeWs,
        enableWs: enableWs,
      );
      return (st, prefs, fakeWs);
    }

    Future<http.Response> devicesResponse(List<Map<String, dynamic>> ds) async =>
        http.Response(jsonEncode({'devices': ds}), 200,
            headers: {'content-type': 'application/json'});

    test('无设备 → unbound, 不拉当前对局', () async {
      var currentCalls = 0;
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            currentCalls++;
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
      );
      await st.initialize();
      expect(st.viewState, LiveMatchViewState.unbound);
      expect(st.snapshot, isNull);
      expect(currentCalls, 0);
      st.dispose();
    });

    test('设备在线 + 无对局 → noMatch; 设备离线 + 无对局 → pcOffline',
        () async {
      Future<LiveMatchState> initWithDevices(
          List<Map<String, dynamic>> ds) async {
        final (st, _, _) = await makeState(
          liveHandler: (req) async {
            if (req.url.path == '/api/v1/companion/devices') {
              return devicesResponse(ds);
            }
            if (req.url.path == '/api/v1/live-match/current') {
              return http.Response(jsonEncode({'match': null}), 200,
                  headers: {'content-type': 'application/json'});
            }
            return http.Response('{}', 404);
          },
        );
        await st.initialize();
        return st;
      }

      final online = await initWithDevices([
        {'id': 'd1', 'name': 'PC-1', 'online': true}
      ]);
      expect(online.viewState, LiveMatchViewState.noMatch);
      online.dispose();

      final offline = await initWithDevices([
        {'id': 'd1', 'name': 'PC-1', 'online': false}
      ]);
      expect(offline.viewState, LiveMatchViewState.pcOffline);
      offline.dispose();
    });

    test('有对局 → live; WS 推送更新快照', () async {
      final (st, _, fakeWs) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode({'match': null}), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
      );
      await st.initialize();
      expect(st.viewState, LiveMatchViewState.noMatch);
      await Future.delayed(const Duration(milliseconds: 50));
      fakeWs.pushSnapshot(_snapshotJson());
      await Future.delayed(const Duration(milliseconds: 50));
      expect(st.viewState, LiveMatchViewState.live);
      expect(st.snapshot, isNotNull);
      expect(st.snapshot!.status, LiveMatchStatus.agentSelect);
      expect(st.snapshot!.players.length, 10);
      st.dispose();
    });

    test('WS 推 post_game → 自动保存历史, 重复推送不重复保存', () async {
      final (st, prefs, fakeWs) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
      );
      await st.initialize();
      expect(st.history, isEmpty);
      await Future.delayed(const Duration(milliseconds: 50));
      fakeWs.pushSnapshot(_snapshotJson(status: 'in_game'));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(st.history, isEmpty);
      fakeWs.pushSnapshot(_snapshotJson(status: 'post_game'));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(st.history.length, 1);
      expect(st.history.first.snapshot.isPostGame, true);
      fakeWs.pushSnapshot(_snapshotJson(status: 'post_game'));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(st.history.length, 1, reason: '同一局不重复保存');
      // 历史已落盘, 新实例能读回.
      expect(
          LiveMatchState.loadHistory(prefs).length, 1);
      st.dispose();
    });

    test('本人标记: 绑定游戏 ID 匹配到的玩家标 isSelf', () async {
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          if (req.url.path == '/api/v1/me/binding') {
            return http.Response(
                jsonEncode({
                  'binding': {
                    'id': 'b1',
                    'riotName': 'KiasaaToT',
                    'riotTag': 'impig',
                    'affinity': 'ap',
                    'puuid': 'puuid-kiasaa',
                  },
                }),
                200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
      );
      await st.initialize();
      expect(st.binding, isNotNull);
      expect(st.binding!.riotId, 'KiasaaToT#impig');
      final me = st.snapshot!.allies
          .where((p) => p.displayName == 'KiasaaToT#impig');
      expect(me.length, 1);
      expect(me.first.isSelf, true);
      expect(st.snapshot!.allies.where((p) => p.isSelf).length, 1);
      st.dispose();
    });

    test('玩家详情缓存: 5 分钟内同一玩家只请求一次', () async {
      var accountCalls = 0;
      var mmrCalls = 0;
      var matchesCalls = 0;
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          return henrikMock(
            onAccount: () => accountCalls++,
            onMmr: () => mmrCalls++,
            onMatches: () => matchesCalls++,
          )(req);
        },
      );
      await st.initialize();
      final player = st.snapshot!.allies.first;
      await st.loadPlayerDetail(player);
      await st.loadPlayerDetail(player);
      expect(accountCalls, 1);
      expect(mmrCalls, 1);
      expect(matchesCalls, 1);
      final detail = st.detailFor(player);
      expect(detail, isNotNull);
      expect(detail!.basic.state, PlayerSectionState.loaded);
      expect(detail.basic.value!.accountLevel, 523);
      expect(detail.rank.state, PlayerSectionState.loaded);
      expect(detail.rank.value!.currentTier, 24);
      expect(detail.recent.state, PlayerSectionState.loaded);
      expect(detail.recent.value!.fetchedCount, 1);
      st.dispose();
    });

    test('新一局到达 → 旧局玩家详情缓存丢弃', () async {
      var accountCalls = 0;
      final (st, _, fakeWs) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          return henrikMock(onAccount: () => accountCalls++)(req);
        },
      );
      await st.initialize();
      final player = st.snapshot!.allies.first;
      await st.loadPlayerDetail(player);
      expect(accountCalls, 1);
      expect(st.detailFor(player), isNotNull);
      await Future.delayed(const Duration(milliseconds: 50));
      // 新一局: 不同地图 + 不同玩家集合.
      fakeWs.pushSnapshot(_snapshotJson(
        map: 'Bind',
        players: [
          _playerJson(team: 'ally', riotId: 'KiasaaToT#impig'),
          _playerJson(team: 'ally', riotId: 'Zed#0000'),
        ],
      ));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(st.details, isEmpty);
      final newPlayer = st.snapshot!.allies.first;
      await st.loadPlayerDetail(newPlayer);
      expect(accountCalls, 2, reason: '新局不复用旧局缓存');
      st.dispose();
    });

    test('隐藏名字玩家: 不发任何 Henrik 请求, 各分区标不可用', () async {
      var calls = 0;
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          // 只计玩家详情用的查询 POST; 绑定游戏 ID 的 best-effort 获取不计.
          if (req.method == 'POST' && req.url.path == '/api/v1/query') {
            calls++;
          }
          return http.Response('{}', 404);
        },
      );
      await st.initialize();
      final hidden = LiveMatchPlayer(team: 'ally', agent: 'Jett');
      await st.loadPlayerDetail(hidden);
      expect(calls, 0);
      final detail = st.detailFor(hidden);
      expect(detail!.basic.state, PlayerSectionState.unavailable);
      expect(detail.basic.reasonKey, 'lmHiddenName');
      expect(detail.rank.state, PlayerSectionState.unavailable);
      expect(detail.recent.state, PlayerSectionState.unavailable);
      st.dispose();
    });

    test('玩家无法解析: account 404 → 各分区标 lmUnresolvable', () async {
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          return henrikMock(
              accountStatus: 404, accountError: 'NOT_FOUND')(req);
        },
      );
      await st.initialize();
      final player = st.snapshot!.allies.first;
      await st.loadPlayerDetail(player);
      final detail = st.detailFor(player)!;
      expect(detail.basic.state, PlayerSectionState.unavailable);
      expect(detail.basic.reasonKey, 'lmUnresolvable');
      st.dispose();
    });

    test('守卫拒绝: account 403 COMPLETED_LOOKUP_REQUIRED → 标需先完整查询',
        () async {
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          return henrikMock(
              accountStatus: 403,
              accountError: 'COMPLETED_LOOKUP_REQUIRED')(req);
        },
      );
      await st.initialize();
      final player = st.snapshot!.allies.first;
      await st.loadPlayerDetail(player);
      final detail = st.detailFor(player)!;
      expect(detail.basic.state, PlayerSectionState.unavailable);
      expect(detail.basic.reasonKey, 'lmNeedCompleteLookup');
      st.dispose();
    });

    test('20 场窗口: 拉第 2 页 (start=10) 追加', () async {
      final starts = <int>[];
      final (st, _, _) = await makeState(
        liveHandler: (req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return devicesResponse([
              {'id': 'd1', 'name': 'PC-1', 'online': true}
            ]);
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        },
        henrikHandler: (req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['endpoint'] == 'matches') {
            starts.add((body['start'] as num?)?.toInt() ?? 0);
          }
          return henrikMock()(req);
        },
      );
      await st.initialize();
      final player = st.snapshot!.allies.first;
      await st.loadPlayerDetail(player);
      expect(starts, [0]);
      st.setDetailWindow(player, 20);
      await Future.delayed(const Duration(milliseconds: 100));
      expect(starts, [0, 10]);
      expect(st.detailFor(player)!.recent.value!.matches.length, 2);
      st.dispose();
    });

    test('历史上限 20 条: 第 21 局挤掉最旧', () async {
      SharedPreferences.setMockInitialValues({
        'live_match_history': jsonEncode(List.generate(
            20,
            (i) => LiveMatchHistoryEntry(
                  snapshot: LiveMatchSnapshot.tryParse(_snapshotJson(
                      map: 'Map$i',
                      players: [
                        _playerJson(
                            team: 'ally', riotId: 'P$i#000$i'),
                      ]))!,
                  savedAt: DateTime.now(),
                ).toJson())),
      });
      final prefs = await SharedPreferences.getInstance();
      final fakeWs = FakeLiveWsChannel();
      final api = LiveMatchApi(
        baseUrl: _base,
        token: 'tok-1',
        client: MockClient((req) async {
          if (req.url.path == '/api/v1/companion/devices') {
            return http.Response(
                jsonEncode({
                  'devices': [
                    {'id': 'd1', 'name': 'PC-1', 'online': true}
                  ]
                }),
                200,
                headers: {'content-type': 'application/json'});
          }
          if (req.url.path == '/api/v1/live-match/current') {
            return http.Response(jsonEncode(_snapshotJson()), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{}', 404);
        }),
      );
      final st2 = LiveMatchState(
        api: api,
        henrikFactory: () => HenrikApi(
          apiKey: null,
          backendBaseUrl: _base,
          backendToken: 'tok-1',
          client: MockClient(henrikMock()),
        ),
        prefs: prefs,
        wsConnect: (_, {String? token}) async => fakeWs,
      );
      await st2.initialize();
      expect(st2.history.length, 20);
      await Future.delayed(const Duration(milliseconds: 50));
      fakeWs.pushSnapshot(
          _snapshotJson(status: 'post_game', map: 'NewMap'));
      await Future.delayed(const Duration(milliseconds: 50));
      expect(st2.history.length, 20);
      expect(st2.history.first.snapshot.map, 'NewMap');
      // 种子列表尾部最旧 (Map19) 被挤掉, Map0 仍在.
      expect(st2.history.map((e) => e.snapshot.map).contains('Map19'),
          false);
      st2.dispose();
    });
  });

  group('LiveMatchPage widgets', () {
    Future<(AppState, SharedPreferences)> livePageState({
      List<Map<String, dynamic>>? devices,
      Map<String, dynamic>? current,
      int devicesStatus = 200,
    }) async {
      return _loggedInState((req) async {
        if (req.url.path == '/api/v1/companion/devices') {
          if (devicesStatus != 200) {
            return http.Response(
                jsonEncode({'error': 'SERVER_ERROR'}), devicesStatus,
                headers: {'content-type': 'application/json'});
          }
          return http.Response(jsonEncode({'devices': devices ?? []}), 200,
              headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/v1/live-match/current') {
          return http.Response(
              jsonEncode(current ?? {'match': null}), 200,
              headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/v1/companion/pair') {
          return http.Response(
              jsonEncode({
                'pairing_code': 'ABC123',
                'expires_at': DateTime.now()
                    .add(const Duration(minutes: 10))
                    .toIso8601String(),
                'qr_payload': 'vtactics://pair?code=ABC123',
              }),
              201,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
    }

    testWidgets('未绑定: 显示绑定说明与绑定按钮', (tester) async {
      final (state, prefs) = await livePageState();
      await tester.pumpWidget(MaterialApp(
        home: LiveMatchPage(state: state, prefs: prefs, enableWs: false),
      ));
      await tester.pumpAndSettle();
      expect(find.text('还没有绑定电脑'), findsOneWidget);
      expect(find.text('绑定电脑'), findsOneWidget);
      expect(find.text('下载电脑 Companion'), findsOneWidget);
      expect(find.text('绑定步骤'), findsOneWidget);
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });

    testWidgets('点绑定电脑 → 配对弹窗显示二维码与 6 位配对码', (tester) async {
      final (state, prefs) = await livePageState();
      await tester.pumpWidget(MaterialApp(
        home: LiveMatchPage(state: state, prefs: prefs, enableWs: false),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('绑定电脑'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('ABC123'), findsOneWidget);
      expect(find.text('扫码或输入配对码绑定'), findsOneWidget);
      // 关弹窗 (点遮罩), 再 settle (弹窗的 1 秒倒计时定时器随之取消).
      await tester.tapAt(const Offset(400, 60));
      await tester.pumpAndSettle();
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });

    testWidgets('有对局: 显示选角阶段与双方队员', (tester) async {
      final (state, prefs) = await livePageState(
        devices: [
          {'id': 'd1', 'name': 'PC-1', 'online': true}
        ],
        current: _snapshotJson(),
      );
      await tester.pumpWidget(MaterialApp(
        home: LiveMatchPage(state: state, prefs: prefs, enableWs: false),
      ));
      await tester.pumpAndSettle();
      expect(find.text('选角阶段'), findsOneWidget);
      expect(find.text('我方'), findsOneWidget);
      expect(find.text('对方'), findsOneWidget);
      expect(find.text('KiasaaToT#impig'), findsOneWidget);
      expect(find.text('Eve#5555'), findsOneWidget);
      expect(find.text('已绑定设备'), findsOneWidget);
      expect(find.text('PC-1'), findsOneWidget);
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });

    testWidgets('电脑离线: 显示离线提示', (tester) async {
      final (state, prefs) = await livePageState(
        devices: [
          {'id': 'd1', 'name': 'PC-1', 'online': false}
        ],
      );
      await tester.pumpWidget(MaterialApp(
        home: LiveMatchPage(state: state, prefs: prefs, enableWs: false),
      ));
      await tester.pumpAndSettle();
      expect(find.text('电脑未连接'), findsOneWidget);
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });

    testWidgets('查询页顶部有正在对局中入口卡片', (tester) async {
      final (state, prefs) = await _loggedInState((_) async {
        return http.Response('{}', 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      expect(find.text('正在对局中'), findsOneWidget);
      expect(find.text('实时查看选角与对局双方数据'), findsOneWidget);
      // 地区芯片与搜索按钮照常.
      expect(find.text('AP'), findsOneWidget);
      expect(find.text(state.t('searchButton')), findsOneWidget);
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });

    testWidgets('玩家详情页: 分区加载, 基础信息/段位/近期战绩齐全',
        (tester) async {
      final (state, prefs) = await _loggedInState((req) async {
        if (req.url.path == '/api/v1/companion/devices') {
          return http.Response(
              jsonEncode({
                'devices': [
                  {'id': 'd1', 'name': 'PC-1', 'online': true}
                ]
              }),
              200,
              headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/v1/live-match/current') {
          return http.Response(jsonEncode(_snapshotJson()), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 404);
      });
      // Henrik 附属查询走同一 testHttpClient: 按 body endpoint 分发.
      state.testHttpClient = MockClient((req) async {
        if (req.url.path == '/api/v1/companion/devices') {
          return http.Response(
              jsonEncode({
                'devices': [
                  {'id': 'd1', 'name': 'PC-1', 'online': true}
                ]
              }),
              200,
              headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/v1/live-match/current') {
          return http.Response(jsonEncode(_snapshotJson()), 200,
              headers: {'content-type': 'application/json'});
        }
        if (req.url.path == '/api/v1/query') {
          return henrikMock()(req);
        }
        return http.Response('{}', 404);
      });
      final lm = LiveMatchState(
        api: state.liveMatchApi,
        henrikFactory: () => state.api,
        prefs: prefs,
        enableWs: false,
      );
      await lm.initialize();
      expect(lm.viewState, LiveMatchViewState.live);
      final player = lm.snapshot!.allies.first;
      await tester.pumpWidget(MaterialApp(
        home: LiveMatchPlayerPage(
          appState: state,
          liveState: lm,
          player: player,
          prefs: prefs,
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('基础信息'), findsOneWidget);
      expect(find.text('段位'), findsOneWidget);
      expect(find.text('最近 10 场'), findsOneWidget);
      expect(find.text('523'), findsOneWidget);
      expect(find.text('近 5 场'), findsOneWidget);
      expect(find.text('近 10 场'), findsOneWidget);
      expect(find.text('近 20 场'), findsOneWidget);
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
      lm.dispose();
    });

    testWidgets('我的页: 有保存的对局记录时显示历史卡片', (tester) async {
      SharedPreferences.setMockInitialValues({
        'live_match_history': jsonEncode([
          LiveMatchHistoryEntry(
            snapshot: LiveMatchSnapshot.tryParse(
                _snapshotJson(status: 'post_game'))!,
            savedAt: DateTime.now(),
          ).toJson(),
        ]),
      });
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      await tester.pumpWidget(MaterialApp(
        home: ProfilePage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      expect(find.text('最近对局记录'), findsOneWidget);
      expect(find.textContaining('Ascent'), findsWidgets);
      // load() 启动的后台代理探测带延时定时器, 需先放完再结束测试.
      await tester.pump(const Duration(seconds: 60));
      expect(tester.takeException(), isNull);
    });
  });

  group('live-match l10n', () {
    test('69 个新 key 在 11 种语言里齐全且非空', () {
      const keys = [
        'lmTitle',
        'lmEntrySubtitle',
        'lmEntryNoMatch',
        'lmUnboundTitle',
        'lmUnboundDesc',
        'lmDownloadCompanion',
        'lmDownloadNote',
        'lmBindSteps',
        'lmBindStep1',
        'lmBindStep2',
        'lmBindStep3',
        'lmBindPc',
        'lmPairTitle',
        'lmPairCode',
        'lmPairExpires',
        'lmPairExpired',
        'lmPairRefresh',
        'lmCopyCode',
        'lmCodeCopied',
        'lmDevices',
        'lmDeviceRevoke',
        'lmDeviceRevoked',
        'lmRevokeConfirm',
        'lmNoDevices',
        'lmDeviceOnline',
        'lmDeviceOffline',
        'lmLastSeen',
        'lmSwitchAccount',
        'lmCurrentAccount',
        'lmPcOfflineTitle',
        'lmPcOfflineDesc',
        'lmNoMatchTitle',
        'lmNoMatchDesc',
        'lmAgentSelect',
        'lmInMatch',
        'lmPostGame',
        'lmPostGameSaved',
        'lmTeamAlly',
        'lmTeamEnemy',
        'lmSelf',
        'lmHiddenName',
        'lmUnresolvable',
        'lmNeedCompleteLookup',
        'lmErrDevices',
        'lmErrCurrent',
        'lmErrHenrik',
        'lmErrPair',
        'lmNotLoggedIn',
        'lmWsReconnecting',
        'lmWsOffline',
        'lmUpdatedAt',
        'lmSrcRealtime',
        'lmSrcHenrik',
        'lmSrcCache',
        'lmHistory',
        'lmHistoryEmpty',
        'lmViewingHistory',
        'lmBackToLive',
        'lmBasicInfo',
        'lmPeakRank',
        'lmAccountLevel',
        'lmMostPlayedAgents',
        'lmMapPerformance',
        'lmLast5',
        'lmLast10',
        'lmLast20',
        'lmMatchesCount',
        'lmLoading',
        'lmKda',
      ];
      expect(keys.length, 69);
      for (final code in SupportedLocales.codes) {
        for (final k in keys) {
          expect(tr(code, k), isNotEmpty, reason: '$code/$k');
          expect(tr(code, k), isNot(k), reason: '$code/$k missing');
        }
      }
    });
  });
}

