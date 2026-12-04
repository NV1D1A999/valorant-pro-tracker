// 2.0.0 E + G 测试: 消息通知客户端、AI 复盘规则、
// 新增聚合字段 (ADR 趋势 / 每图 K-D / 每特工胜率与 K-D)、
// 分享卡片 (真实数据 / 缺失显示暂无数据)、新 l10n key 集.
// 全部用本地构造数据 + MockClient, 不发真实请求.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/services/ai_review.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/widgets/share_card.dart';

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
apiKey: 'k',
      backendBaseUrl: _base,
      backendToken: token ?? 'tok-1',
      client: client,
    );

/// 构造一场对局 (列表顺序: 最新在前, 与 AppState.matches 一致).
MatchSummary _match(
  String id, {
  double? adr,
  bool? won,
  double? hs,
  String? map,
  String? agent,
  int? kills,
  int? deaths,
}) {
  const rounds = 20;
  return MatchSummary(
    matchId: id,
    mapName: map,
    agentName: agent,
    won: won,
    kills: kills,
    deaths: deaths,
    damageMade: adr == null ? null : (adr * rounds).round(),
    roundsPlayed: rounds,
    headshotPct: hs,
  );
}

void main() {
  group('E 通知客户端 (MockClient)', () {
    test('fetchNotifications 解析个人通知 + 系统公告 + 未读数', () async {
      final client = MockClient((req) async {
        expect(req.url.path, '/api/v1/me/notifications');
        expect(req.url.queryParameters['limit'], '20');
        return _json({
          'notifications': [
            {
              'id': 'n1',
              'userId': 'u1',
              'type': 'binding',
              'title': '游戏账号绑定成功',
              'body': '已绑定 KiasaaToT#impig',
              'data': {'riotId': 'KiasaaToT#impig'},
              'isRead': false,
              'createdAt': '2026-12-04T06:00:00.000Z',
            },
            {
              'id': 'n2',
              'userId': 'u1',
              'type': 'tactics_shared',
              'title': '战术方案分享给你',
              'body': '「协作方案」已分享给你',
              'data': {'planId': 'p1'},
              'isRead': true,
              'createdAt': '2026-12-04T05:00:00.000Z',
            },
          ],
          'announcements': [
            {
              'id': 'a1',
              'title': '维护公告',
              'body': '今晚维护',
              'level': 'info',
              'publishedAt': '2026-12-04T04:00:00.000Z',
            },
          ],
          'unreadCount': 1,
          'total': 2,
        });
      });
      final r = await _api(client).fetchNotifications();
      expect(r.notifications.length, 2);
      expect(r.notifications[0].type, 'binding');
      expect(r.notifications[0].isRead, isFalse);
      expect(r.notifications[1].isRead, isTrue);
      expect(r.announcements.length, 1);
      expect(r.announcements[0].title, '维护公告');
      expect(r.unreadCount, 1);
      expect(r.total, 2);
    });

    test('fetchNotifications 空收件箱: 两数组都空, 未读 0 (不造假)', () async {
      final client = MockClient(
          (_) async => _json({'notifications': [], 'announcements': [], 'unreadCount': 0, 'total': 0}));
      final r = await _api(client).fetchNotifications();
      expect(r.notifications, isEmpty);
      expect(r.announcements, isEmpty);
      expect(r.unreadCount, 0);
    });

    test('未登录时 fetchNotifications 返回空结果, 不抛错', () async {
      final client = MockClient((_) async => _json({}));
      final api = HenrikApi(
apiKey: 'k',
        backendBaseUrl: _base,
        backendToken: null,
        client: client,
      );
      final r = await api.fetchNotifications();
      expect(r.notifications, isEmpty);
      expect(r.total, 0);
    });

    test('markNotificationRead 成功返回已读行; 404 抛 notFound', () async {
      final okClient = MockClient((req) async {
        expect(req.url.path, '/api/v1/me/notifications/n1/read');
        return _json({
          'notification': {
            'id': 'n1',
            'type': 'binding',
            'title': '绑定成功',
            'body': '已绑定',
            'isRead': true,
            'createdAt': '2026-12-04T06:00:00.000Z',
          }
        });
      });
      final n = await _api(okClient).markNotificationRead('n1');
      expect(n.isRead, isTrue);

      final nfClient = MockClient((_) async => _json(
          {'error': 'NOT_FOUND', 'message': 'Notification not found'}, 404));
      expect(
        () => _api(nfClient).markNotificationRead('nope'),
        throwsA(isA<HenrikException>().having(
            (e) => e.kind, 'kind', HenrikErrorKind.notFound)),
      );
    });

    test('deleteNotification 成功 true, 404 false', () async {
      final okClient = MockClient((_) async => _json({'ok': true}));
      expect(await _api(okClient).deleteNotification('n1'), isTrue);
      final nfClient = MockClient((_) async => _json(
          {'error': 'NOT_FOUND', 'message': 'Notification not found'}, 404));
      expect(await _api(nfClient).deleteNotification('nope'), isFalse);
    });
  });

  group('G AI 复盘 (纯规则, 只用真实数据)', () {
    test('ADR 下滑 + 胜率下滑 + 爆头下滑 + 弱图: 事实与建议分开', () {
      // 最新在前: 最近 10 场 ADR 120 / 全败 / 爆头 10%, 全在 Ascent;
      // 之前 10 场 ADR 180 / 全胜 / 爆头 30%, 全在 Bind.
      final matches = <MatchSummary>[
        for (var i = 0; i < 10; i++)
          _match('r$i', adr: 120, won: false, hs: 10, map: 'Ascent'),
        for (var i = 0; i < 10; i++)
          _match('p$i', adr: 180, won: true, hs: 30, map: 'Bind'),
      ];
      final stats = AppState().aggregateMatches(matches);
      final review = buildAiReview(stats, matches);
      expect(review.hasData, isTrue);
      final factKeys = review.facts.map((f) => f.key).toList();
      expect(factKeys, contains('aiReviewAdrDown'));
      expect(factKeys, contains('aiReviewWinRateDown'));
      expect(factKeys, contains('aiReviewHsDown'));
      expect(factKeys, contains('aiReviewMapLow'));
      expect(factKeys, contains('aiReviewMapHigh'));
      // 事实里绝不出现回合/失误描述.
      for (final f in review.facts) {
        expect(f.key, isNot(contains('失误')));
      }
      final adviceKeys = review.suggestions.map((s) => s.key).toList();
      expect(adviceKeys, contains('aiReviewAdviceAdr'));
      expect(adviceKeys, contains('aiReviewAdviceMap'));
      // 建议里也没有 "你这里失误了" 这类话.
      for (final s in review.suggestions) {
        expect(s.key, isNot(contains('失误')));
      }
    });

    test('数据不足 (3 场): 只返回一条暂无复盘事实', () {
      final matches = [
        _match('m1', adr: 120, won: true, map: 'Ascent'),
        _match('m2', adr: 130, won: false, map: 'Ascent'),
        _match('m3', adr: 125, won: true, map: 'Ascent'),
      ];
      final stats = AppState().aggregateMatches(matches);
      final review = buildAiReview(stats, matches);
      expect(review.hasData, isFalse);
      expect(review.facts.map((f) => f.key), ['aiReviewNoData']);
      expect(review.suggestions, isEmpty);
    });

    test('空对局: 只返回暂无复盘', () {
      final review = buildAiReview(const PlayerStats(), []);
      expect(review.hasData, isFalse);
      expect(review.facts.map((f) => f.key), ['aiReviewNoData']);
    });

    test('ADR 稳定: 报稳定事实, 建议为通用建议', () {
      final matches = <MatchSummary>[
        for (var i = 0; i < 10; i++) _match('r$i', adr: 150, won: true),
        for (var i = 0; i < 10; i++) _match('p$i', adr: 152, won: true),
      ];
      final stats = AppState().aggregateMatches(matches);
      final review = buildAiReview(stats, matches);
      expect(review.facts.map((f) => f.key), contains('aiReviewAdrStable'));
      expect(review.suggestions.map((s) => s.key),
          ['aiReviewAdviceGeneral']);
    });
  });

  group('G 新增聚合字段', () {
    test('adrTrend / 每图 K-D / 每特工胜率与 K-D', () {
      final list = [
        _match('m1',
            adr: 120, won: true, map: 'Ascent', agent: 'Jett',
            kills: 10, deaths: 10),
        _match('m2',
            adr: 180, won: false, map: 'Ascent', agent: 'Jett',
            kills: 10, deaths: 10),
      ];
      final stats = AppState().aggregateMatches(list);
      // adrTrend 时间顺序旧 -> 新: [180, 120].
      expect(stats.adrTrend, [180, 120]);
      expect(stats.mapMatches['Ascent'], 2);
      expect(stats.mapWinRate['Ascent'], 0.5);
      expect(stats.mapKd['Ascent'], 1.0);
      expect(stats.mapWins['Ascent'], 1);
      expect(stats.agentMatches['Jett'], 2);
      expect(stats.agentWinRate['Jett'], 0.5);
      expect(stats.agentKd['Jett'], 1.0);
    });

    test('死亡为 0 时 K-D 缺失 (不编数字)', () {
      final list = [
        _match('m1',
            won: true, map: 'Bind', agent: 'Sage', kills: 5, deaths: 0),
      ];
      final stats = AppState().aggregateMatches(list);
      expect(stats.mapKd.containsKey('Bind'), isFalse);
      expect(stats.agentKd.containsKey('Sage'), isFalse);
    });
  });

  group('G 分享卡片 widget', () {
    testWidgets('玩家卡片: 有数显示数, 缺失显示暂无数据', (tester) async {
      const stats = PlayerStats(
        totalMatches: 20,
        wins: 12,
        winRate: 0.6,
        avgKd: 1.25,
        avgAcs: 210.5,
        avgAdr: null,
        headshotPct: null,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlayerShareCard(
              riotId: 'KiasaaToT#impig',
              tierName: 'Immortal 3',
              stats: stats,
              noDataLabel: '暂无数据',
              updatedAtLabel: '数据更新于 2026-12-04',
              winRateLabel: '胜率',
              matchesLabel: '总场次',
              kdLabel: 'K/D',
              acsLabel: 'ACS',
              adrLabel: 'ADR',
              headshotLabel: '爆头率',
            ),
          ),
        ),
      );
      expect(find.text('KiasaaToT#impig'), findsOneWidget);
      expect(find.text('Immortal 3'), findsOneWidget);
      expect(find.text('60.0%'), findsOneWidget);
      expect(find.text('1.25'), findsOneWidget);
      // ADR / 爆头率缺失 -> 暂无数据 (两处).
      expect(find.text('暂无数据'), findsNWidgets(2));
    });

    testWidgets('单局卡片: 比分缺失时不编比分', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MatchShareCard(
              mapName: 'Ascent',
              mode: '竞技',
              teamScore: null,
              enemyScore: null,
              playerName: 'KiasaaToT#impig',
              agentName: 'Jett',
              kills: 20,
              deaths: 10,
              assists: 5,
              acs: 250,
              adr: 150.0,
              damage: 3000,
              headshotPct: 30.0,
              isMvp: true,
              noDataLabel: '暂无数据',
              mvpLabel: 'MVP',
              kdLabel: 'K/D',
              acsLabel: 'ACS',
              adrLabel: 'ADR',
              damageLabel: '伤害',
              headshotLabel: '爆头率',
            ),
          ),
        ),
      );
      expect(find.text('Ascent'), findsOneWidget);
      expect(find.text('20/10/5'), findsOneWidget);
      expect(find.text('MVP'), findsOneWidget);
      expect(find.text('暂无数据'), findsOneWidget);
    });
  });

  group('E+G 新 l10n key: 11 种语言同 key 且非空', () {
    test('all locales have the new keys', () {
      const keys = [
        'notifications',
        'notificationsMine',
        'notificationsEmpty',
        'notificationsEmptyDesc',
        'notificationAnnouncement',
        'notificationDeleteTitle',
        'notificationDeleteConfirm',
        'notificationDeleteFailed',
        'notificationLoadFailed',
        'delete',
        'leaderboardUpdating',
        'statsWindow20',
        'statsWindow50',
        'adrTrend',
        'statsMapDetail',
        'statsAgentDetail',
        'aiReview',
        'aiReviewFacts',
        'aiReviewAdvice',
        'aiReviewNoData',
        'shareCard',
        'shareCardText',
        'shareCardShared',
        'shareCardShare',
        'shareFailed',
        'aiReviewAdrDown',
        'aiReviewAdrUp',
        'aiReviewAdrStable',
        'aiReviewWinRateDown',
        'aiReviewWinRateUp',
        'aiReviewWinRateStable',
        'aiReviewHsDown',
        'aiReviewHsUp',
        'aiReviewHsStable',
        'aiReviewMapLow',
        'aiReviewMapHigh',
        'aiReviewAdviceAdr',
        'aiReviewAdviceWinRate',
        'aiReviewAdviceHs',
        'aiReviewAdviceMap',
        'aiReviewAdviceGeneral',
      ];
      for (final code in SupportedLocales.codes) {
        for (final k in keys) {
          expect(tr(code, k), isNotEmpty, reason: '$code/$k');
          expect(tr(code, k), isNot(k), reason: '$code/$k missing');
        }
      }
    });
  });
}
