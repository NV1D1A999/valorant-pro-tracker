// v2.0.2: 最近活跃时间 (startedAt) 传播 + 赛季空行/原始 id.
// 测: parseMatches 在 v4 形态 (meta 对象) 下读到 game_start;
// 数字字符串 / 顶层 / 别名键名的兜底; 缺失时仍为 null (不编造).
// 测: seasonDisplayName 未知 id -> 未知赛季; visibleSeasonRows
// 过滤全空赛季行 (如 e12aV27 占位条目).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/models.dart';
import 'package:valorant_pro_tracker/services/season_table.dart';

Map<String, dynamic> _v4Match({
  Map<String, dynamic>? meta,
  Map<String, dynamic>? top,
  String map = 'Bind',
}) =>
    {
      if (top != null) ...top,
      'meta': {
        'matchid': 'm-1',
        'map': {'name': map},
        'mode': 'Competitive',
        'game_length': 2400,
        if (meta != null) ...meta,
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
            'puuid': 'puuid-kiasaa',
            'team': 'Red',
            'character': 'Jett',
            'stats': {
              'kills': 25,
              'deaths': 18,
              'assists': 5,
              'score': 5000,
              'damage_made': 3200,
              'headshots': 10,
              'bodyshots': 20,
              'legshots': 5,
            },
          },
        ],
      },
    };

void main() {
  group('v2.0.2 parseMatches startedAt', () {
    test('v4 meta.game_start (秒) -> startedAt', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4Match(meta: {'game_start': 1764800000})]},
        'KiasaaToT',
        'impig',
      );
      expect(list.length, 1);
      expect(list.first.startedAt, isNotNull);
      expect(
        list.first.startedAt!.millisecondsSinceEpoch,
        1764800000 * 1000,
      );
      expect(list.first.mapName, 'Bind');
    });

    test('v4 meta.game_start (毫秒) -> startedAt', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4Match(meta: {'game_start': 1764800000000})]},
        'KiasaaToT',
        'impig',
      );
      expect(list.first.startedAt!.millisecondsSinceEpoch, 1764800000000);
    });

    test('数字字符串 game_start 也能解析', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4Match(meta: {'game_start': '1764800000'})]},
        'KiasaaToT',
        'impig',
      );
      expect(list.first.startedAt!.millisecondsSinceEpoch, 1764800000 * 1000);
    });

    test('时间只在顶层 game_start 时也能解析', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4Match(top: {'game_start': 1764800000})]},
        'KiasaaToT',
        'impig',
      );
      expect(list.first.startedAt, isNotNull);
    });

    test('时间只在 started_at 别名时也能解析', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4Match(meta: {'started_at': 1764800000})]},
        'KiasaaToT',
        'impig',
      );
      expect(list.first.startedAt, isNotNull);
    });

    test('没有任何时间字段时 startedAt 为 null, 不编造', () {
      final list = HenrikApi.parseMatches(
        {'data': [_v4Match()]},
        'KiasaaToT',
        'impig',
      );
      expect(list.first.startedAt, isNull);
    });

    test('game_start_patched 英文长日期仍能解析', () {
      final list = HenrikApi.parseMatches(
        {
          'data': [
            _v4Match(meta: {
              'game_start_patched': 'Saturday, November 19, 2022 11:04 PM'
            })
          ]
        },
        'KiasaaToT',
        'impig',
      );
      expect(list.first.startedAt, isNotNull);
      // game_start_patched 是 UTC 时间, 实现转本地显示; 断言用 UTC 分量,
      // 否则在非 UTC 时区 (如 Asia/Shanghai, 23:04 UTC = 次日 07:04)
      // 日期会整体偏移一天, 测试随机器时区波动.
      final utc = list.first.startedAt!.toUtc();
      expect(utc.year, 2022);
      expect(utc.month, 11);
      expect(utc.day, 19);
      expect(utc.hour, 23);
      expect(utc.minute, 4);
    });
  });

  group('v2.0.2 赛季空行与原始 id', () {
    test('e12aV27 (act 不是数字) -> 未知赛季, 不显示原始 id', () {
      expect(
        seasonDisplayName('e12aV27', kBundledSeasonActs),
        '未知赛季',
      );
      expect(
        seasonDisplayName('e12aV27', kBundledSeasonActs,
            unknownLabel: 'Unknown season'),
        'Unknown season',
      );
    });

    test('已知赛季映射不变', () {
      expect(seasonDisplayName('e11a6', kBundledSeasonActs), 'V26 ACT VI');
      expect(seasonDisplayName('e11a3', kBundledSeasonActs), 'V26 ACT III');
    });

    test('visibleSeasonRows 过滤全空行, 保留有数据的行', () {
      final rows = visibleSeasonRows([
        const SeasonStats(
            seasonId: 'e11a3', wins: 13, games: 13, finalRankName: 'Radiant'),
        // 用户截图里的 e12aV27: 场次 —、段位/胜率全是暂无数据.
        const SeasonStats(seasonId: 'e12aV27'),
        const SeasonStats(seasonId: 'e11a2', wins: 0, games: 0),
        // 场次为 0 但有最终段位: 保留.
        const SeasonStats(
            seasonId: 'e11a1', wins: null, games: 0, finalRankName: 'Immortal 3'),
        // 只有胜场数: 保留.
        const SeasonStats(seasonId: 'e10a6', wins: 5, games: null),
      ]);
      expect(rows.map((s) => s.seasonId),
          ['e11a3', 'e11a1', 'e10a6']);
    });

    test('全部行都空时返回空列表 (卡片整体隐藏)', () {
      expect(
        visibleSeasonRows([const SeasonStats(seasonId: 'e12aV27')]),
        isEmpty,
      );
    });
  });
}
