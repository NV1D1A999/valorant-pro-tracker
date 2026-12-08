// 2.1.7: 赛季名本地化 — 赛季名跟随 App 语言.
// 简体/繁体中文: "EPISODE 1 ACT II" -> "第一章 第二幕";
// "V26 ACT VI" -> "V26 第六幕" (V 编号保留原样, 只译 Act 部分).
// 章/幕/第与中文数字在简繁体中写法相同, 故两岸输出一致.
// 英文及其他语言: 保持 "EPISODE 1 ACT II" / "V26 ACT VI" 原样.
// 未知赛季 id 仍返回 unknownLabel, 绝不显示原始 id.
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/pages/player_page.dart';
import 'package:valorant_pro_tracker/services/season_table.dart';

void main() {
  group('localizeSeasonLabel', () {
    test('EPISODE 1 ACT II -> 简体中文 第一章 第二幕', () {
      expect(localizeSeasonLabel('EPISODE 1', 'ACT II', 'zh-Hans'),
          '第一章 第二幕');
    });

    test('EPISODE 1 ACT II -> 繁体中文 第一章 第二幕', () {
      expect(localizeSeasonLabel('EPISODE 1', 'ACT II', 'zh-Hant-HK'),
          '第一章 第二幕');
      expect(localizeSeasonLabel('EPISODE 1', 'ACT II', 'zh-TW'),
          '第一章 第二幕');
    });

    test('EPISODE 1 ACT II -> 英文保持原样', () {
      expect(localizeSeasonLabel('EPISODE 1', 'ACT II', 'en'),
          'EPISODE 1 ACT II');
    });

    test('V26 ACT VI -> 简体中文 V26 第六幕', () {
      expect(
          localizeSeasonLabel('V26', 'ACT VI', 'zh-Hans'), 'V26 第六幕');
    });

    test('V26 ACT VI -> 繁体中文 V26 第六幕', () {
      expect(localizeSeasonLabel('V26', 'ACT VI', 'zh-Hant-HK'),
          'V26 第六幕');
    });

    test('V26 ACT VI -> 英文保持原样', () {
      expect(localizeSeasonLabel('V26', 'ACT VI', 'en'), 'V26 ACT VI');
    });

    test('V25 ACT IV -> 简体中文 V25 第四幕', () {
      expect(
          localizeSeasonLabel('V25', 'ACT IV', 'zh-Hans'), 'V25 第四幕');
    });

    test('EPISODE 9 ACT III -> 简体中文 第九章 第三幕', () {
      expect(localizeSeasonLabel('EPISODE 9', 'ACT III', 'zh-Hans'),
          '第九章 第三幕');
    });

    test('其他语言回退英文', () {
      expect(localizeSeasonLabel('EPISODE 1', 'ACT II', 'ja'),
          'EPISODE 1 ACT II');
      expect(localizeSeasonLabel('V26', 'ACT VI', 'ko'), 'V26 ACT VI');
    });

    test('解析失败的 episode/act 原样返回, 不编造', () {
      expect(localizeSeasonLabel('SOMETHING', 'ACT II', 'zh-Hans'),
          'SOMETHING 第二幕');
      expect(localizeSeasonLabel('EPISODE 1', 'PART 1', 'zh-Hans'),
          '第一章 PART 1');
    });
  });

  group('SeasonAct.labelForLocale', () {
    test('V26 ACT VI 赛季对象按语言切换', () {
      final act = kBundledSeasonActs.last;
      expect(act.episode, 'V26');
      expect(act.act, 'ACT VI');
      expect(act.label, 'V26 ACT VI');
      expect(act.labelForLocale('en'), 'V26 ACT VI');
      expect(act.labelForLocale('zh-Hans'), 'V26 第六幕');
      expect(act.labelForLocale('zh-Hant-HK'), 'V26 第六幕');
    });
  });

  group('seasonDisplayName with locale', () {
    test('e1a2 -> 简体中文 第一章 第二幕', () {
      expect(
          seasonDisplayName('e1a2', kBundledSeasonActs, locale: 'zh-Hans'),
          '第一章 第二幕');
    });

    test('e1a2 -> 繁体中文 第一章 第二幕', () {
      expect(
          seasonDisplayName('e1a2', kBundledSeasonActs,
              locale: 'zh-Hant-HK'),
          '第一章 第二幕');
    });

    test('e1a2 -> 英文保持原样', () {
      expect(seasonDisplayName('e1a2', kBundledSeasonActs, locale: 'en'),
          'EPISODE 1 ACT II');
    });

    test('e11a6 -> 简体中文 V26 第六幕', () {
      expect(
          seasonDisplayName('e11a6', kBundledSeasonActs, locale: 'zh-Hans'),
          'V26 第六幕');
    });

    test('e11a6 -> 英文保持原样', () {
      expect(seasonDisplayName('e11a6', kBundledSeasonActs, locale: 'en'),
          'V26 ACT VI');
    });

    test('e10a4 -> 简体中文 V25 第四幕', () {
      expect(
          seasonDisplayName('e10a4', kBundledSeasonActs, locale: 'zh-Hans'),
          'V25 第四幕');
    });

    test('UUID 查表也按语言本地化', () {
      // V26 ACT VI 的 uuid.
      const uuid = 'd816f426-48ea-f052-117f-9697a155b319';
      expect(seasonDisplayName(uuid, kBundledSeasonActs, locale: 'en'),
          'V26 ACT VI');
      expect(
          seasonDisplayName(uuid, kBundledSeasonActs, locale: 'zh-Hans'),
          'V26 第六幕');
    });

    test('未知 id 仍返回 unknownLabel, 不显示原始 id', () {
      expect(
          seasonDisplayName('xyz', kBundledSeasonActs, locale: 'zh-Hans'),
          '未知赛季');
      expect(
          seasonDisplayName('e12aV27', kBundledSeasonActs,
              locale: 'zh-Hans'),
          '未知赛季');
      expect(
          seasonDisplayName('xyz', kBundledSeasonActs,
              locale: 'zh-Hans', unknownLabel: '不明賽季'),
          '不明賽季');
    });

    test('默认 locale 缺省时保持英文 (旧调用兼容)', () {
      expect(seasonDisplayName('e11a6', kBundledSeasonActs), 'V26 ACT VI');
    });
  });
}
