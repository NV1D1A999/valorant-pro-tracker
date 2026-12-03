// 赛季筛选测试 (Phase 3 遗留项, 2026-12-04):
// 赛季表来自 valorant-api.com /v1/seasons (免费、无需 Key, 2026-12-04
// 实测核对 status 200); 每场比赛按真实开赛时间对照赛季表归属.
// 边界: 交接前后 24 小时内的比赛标为赛季待定, 不硬塞; startedAt 缺失
// 或超出赛季表范围的归属未知, 赛季筛选启用时不计入.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/services/history_filters.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/services/season_table.dart';

MatchSummary _match(String id, DateTime? startedAt) =>
    MatchSummary(matchId: id, startedAt: startedAt, won: true);

/// 最小赛季表 JSON (含 1 个 Episode 父级 + 2 个 Act + 1 行缺字段的坏行).
String _seasonsPayload({String lastEnd = '2027-06-01T00:00:00Z'}) =>
    jsonEncode({
      'status': 200,
      'data': [
        {
          'uuid': 'ep-1',
          'displayName': 'EPISODE 1',
          'type': null,
          'startTime': '2020-06-01T07:00:00Z',
          'endTime': '2021-01-12T00:00:00Z',
          'parentUuid': null,
        },
        {
          'uuid': 'act-1',
          'displayName': 'ACT I',
          'type': 'EAresSeasonType::Act',
          'startTime': '2020-06-01T07:00:00Z',
          'endTime': '2020-08-04T00:00:00Z',
          'parentUuid': 'ep-1',
        },
        {
          'uuid': 'act-2',
          'displayName': 'ACT II',
          'type': 'EAresSeasonType::Act',
          'startTime': '2020-08-04T00:00:00Z',
          'endTime': lastEnd,
          'parentUuid': 'ep-1',
        },
        {
          // 坏行: 缺 endTime, 应被跳过不抛错.
          'uuid': 'act-bad',
          'displayName': 'ACT BAD',
          'type': 'EAresSeasonType::Act',
          'startTime': '2020-08-04T00:00:00Z',
          'parentUuid': 'ep-1',
        },
      ],
    });

void main() {
  group('kBundledSeasonActs (2026-12-04 实测核对的快照)', () {
    test('39 个 Act, 按时间升序, 全表连续无断档', () {
      expect(kBundledSeasonActs.length, 39);
      for (var i = 0; i < kBundledSeasonActs.length; i++) {
        final a = kBundledSeasonActs[i];
        expect(a.end.isAfter(a.start), true, reason: a.label);
        expect(a.label, isNotEmpty);
        expect(a.uuid, isNotEmpty);
        if (i > 0) {
          // 上一个 Act 的结束 = 下一个 Act 的开始.
          expect(a.start, kBundledSeasonActs[i - 1].end, reason: a.label);
        }
      }
      expect(kBundledSeasonActs.first.start,
          DateTime.utc(2020, 6, 1, 7));
      expect(kBundledSeasonActs.last.end, DateTime.utc(2027, 1, 6));
    });

    test('2026-12-04 当前赛季是 V26 ACT VI', () {
      final attr = attributeSeason(
          DateTime.utc(2026, 12, 4, 4, 0), kBundledSeasonActs);
      expect(attr.kind, SeasonAttributionKind.certain);
      expect(attr.act?.label, 'V26 ACT VI');
    });
  });

  group('attributeSeason 归属规则', () {
    test('区间中部 -> certain, 归属正确的 Act', () {
      final attr = attributeSeason(
          DateTime.utc(2026, 11, 15, 12), kBundledSeasonActs);
      expect(attr.kind, SeasonAttributionKind.certain);
      expect(attr.act?.label, 'V26 ACT VI');
      final old = attributeSeason(
          DateTime.utc(2021, 2, 1, 12), kBundledSeasonActs);
      expect(old.kind, SeasonAttributionKind.certain);
      expect(old.act?.label, 'EPISODE 2 ACT I');
    });

    test('交接前后 24 小时内 -> boundary, 不硬塞', () {
      // 2026-10-14T00:00Z 是 V26 ACT V -> ACT VI 的交接点.
      final before = attributeSeason(
          DateTime.utc(2026, 10, 13, 23), kBundledSeasonActs);
      expect(before.kind, SeasonAttributionKind.boundary);
      expect(before.act?.label, 'V26 ACT V');
      final at = attributeSeason(
          DateTime.utc(2026, 10, 14, 0, 0), kBundledSeasonActs);
      expect(at.kind, SeasonAttributionKind.boundary);
      final after = attributeSeason(
          DateTime.utc(2026, 10, 14, 12), kBundledSeasonActs);
      expect(after.kind, SeasonAttributionKind.boundary);
      expect(after.act?.label, 'V26 ACT VI');
    });

    test('离交接点 24 小时以上 -> certain', () {
      final attr = attributeSeason(
          DateTime.utc(2026, 10, 15, 1), kBundledSeasonActs);
      expect(attr.kind, SeasonAttributionKind.certain);
      expect(attr.act?.label, 'V26 ACT VI');
    });

    test('startedAt 缺失 / 超出赛季表范围 -> unknown', () {
      expect(attributeSeason(null, kBundledSeasonActs).kind,
          SeasonAttributionKind.unknown);
      expect(
          attributeSeason(DateTime.utc(2020, 1, 1), kBundledSeasonActs)
              .kind,
          SeasonAttributionKind.unknown);
      expect(
          attributeSeason(DateTime.utc(2027, 2, 1), kBundledSeasonActs)
              .kind,
          SeasonAttributionKind.unknown);
    });

    test('未排序的表也能归属 (内部排序, 不改原列表)', () {
      final shuffled = kBundledSeasonActs.reversed.toList();
      final attr = attributeSeason(DateTime.utc(2026, 11, 15), shuffled);
      expect(attr.kind, SeasonAttributionKind.certain);
      expect(attr.act?.label, 'V26 ACT VI');
      expect(shuffled.first.label, 'V26 ACT VI'); // 原列表未被改动
    });
  });

  group('parseSeasonActs 解析', () {
    test('只取 Act, 父级对照出 episode 名, 坏行跳过', () {
      final acts = parseSeasonActs(jsonDecode(_seasonsPayload()));
      expect(acts.length, 2);
      expect(acts[0].label, 'EPISODE 1 ACT I');
      expect(acts[1].label, 'EPISODE 1 ACT II');
      expect(acts[0].start, DateTime.utc(2020, 6, 1, 7));
    });

    test('非 Map / 无 data 时返回空列表不抛错', () {
      expect(parseSeasonActs(null), isEmpty);
      expect(parseSeasonActs({'status': 200}), isEmpty);
      expect(parseSeasonActs('nope'), isEmpty);
    });
  });

  group('HistoryFilters 赛季筛选', () {
    final acts = kBundledSeasonActs;
    final v26vi =
        acts.firstWhere((a) => a.label == 'V26 ACT VI');
    final v26v = acts.firstWhere((a) => a.label == 'V26 ACT V');
    late List<MatchSummary> list;

    setUp(() {
      list = [
        _match('m-certain-vi', DateTime.utc(2026, 11, 15, 12)),
        _match('m-certain-v', DateTime.utc(2026, 9, 15, 12)),
        _match('m-boundary', DateTime.utc(2026, 10, 13, 23)),
        _match('m-unknown', null),
        _match('m-outside', DateTime.utc(2027, 3, 1, 12)),
      ];
    });

    test('不选赛季时全部保留 (含待定与未知)', () {
      expect(HistoryFilters.apply(list, seasonActs: acts).length, 5);
    });

    test('选 V26 ACT VI 时只留归属明确的该赛季场次', () {
      final out = HistoryFilters.apply(list,
          season: v26vi, seasonActs: acts);
      expect(out.map((m) => m.matchId), ['m-certain-vi']);
    });

    test('选 V26 ACT V 时只留该赛季场次, 交接当天的比赛不计入', () {
      final out = HistoryFilters.apply(list,
          season: v26v, seasonActs: acts);
      expect(out.map((m) => m.matchId), ['m-certain-v']);
    });

    test('seasonsPresent 只列实际出现过的赛季, 倒序', () {
      final present = HistoryFilters.seasonsPresent(list, acts);
      expect(present.map((a) => a.label), ['V26 ACT VI', 'V26 ACT V']);
    });

    test('与胜负筛选可组合', () {
      final mixed = [
        MatchSummary(
            matchId: 'win-vi',
            startedAt: DateTime.utc(2026, 11, 15, 12),
            won: true),
        MatchSummary(
            matchId: 'loss-vi',
            startedAt: DateTime.utc(2026, 11, 16, 12),
            won: false),
      ];
      final out = HistoryFilters.apply(mixed,
          season: v26vi,
          seasonActs: acts,
          winLoss: WinLossFilter.win);
      expect(out.map((m) => m.matchId), ['win-vi']);
    });
  });

  group('SeasonTable 刷新与回退', () {
    test('联网拉到更新的表时采用新表', () async {
      final table = SeasonTable(
        client: MockClient((_) async =>
            http.Response(_seasonsPayload(), 200)),
      );
      await table.warmUp();
      // 新表末尾 2027-06-01 晚于内置表 2027-01-06, 应被采用.
      expect(table.acts.length, 2);
      expect(table.acts[1].label, 'EPISODE 1 ACT II');
    });

    test('联网失败时保留内置快照, 不抛错', () async {
      final table = SeasonTable(
        client: MockClient((_) async => http.Response('err', 500)),
      );
      await table.warmUp();
      expect(table.acts.length, 39);
      expect(table.acts, kBundledSeasonActs);
    });

    test('拉到旧表 (末尾早于内置表) 时不覆盖', () async {
      final table = SeasonTable(
        client: MockClient((_) async => http.Response(
            _seasonsPayload(lastEnd: '2026-01-01T00:00:00Z'), 200)),
      );
      await table.warmUp();
      expect(table.acts.length, 39);
    });

    test('injectForTest 直接注入, 不发请求', () {
      final table = SeasonTable(
        client: MockClient((_) async => throw StateError('no network')),
      );
      table.injectForTest(kBundledSeasonActs.sublist(0, 3));
      expect(table.acts.length, 3);
      expect(table.seasonOf(DateTime.utc(2020, 7, 1)).act?.label,
          'EPISODE 1 ACT I');
    });
  });
}
