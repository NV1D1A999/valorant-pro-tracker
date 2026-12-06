import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/widgets/rank_icon.dart';

// 2.1.2: 排行榜 / 关注页段位图标.
// 图标 URL 与 GameTerms.localizeRank 共用 0-27 段位编号
// (27 = 輻能戰魂, 24-26 = 神话 1-3, 15-17 = 白金 1-3);
// tier 未知时绝不编造图标.
void main() {
  group('RankTierIcon.iconUrl', () {
    test('tier 27 (Radiant) 用自己的图标', () {
      expect(
        RankTierIcon.iconUrl(27),
        'https://media.valorant-api.com/competitivetiers/03621f52-342b-cf4e-4f86-9350a49c6d04/27/largeicon.png',
      );
    });

    test('神话 1 (24) 与白金 2 (16) 各用各的 id, 不串位', () {
      expect(RankTierIcon.iconUrl(24), contains('/24/largeicon.png'));
      expect(RankTierIcon.iconUrl(25), contains('/25/largeicon.png'));
      expect(RankTierIcon.iconUrl(16), contains('/16/largeicon.png'));
    });

    test('tier 为 null 或 0 (牌階未定) 时返回 null, 不编造图标', () {
      expect(RankTierIcon.iconUrl(null), isNull);
      expect(RankTierIcon.iconUrl(0), isNull);
    });
  });

  testWidgets('tier 27 渲染 Image; tier 为 null 时不渲染任何图标',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: RankTierIcon(tier: 27, size: 22)),
      ),
    );
    expect(find.byType(Image), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: RankTierIcon(tier: null, size: 22)),
      ),
    );
    expect(find.byType(Image), findsNothing);
    expect(find.byType(Icon), findsNothing);
  });
}
