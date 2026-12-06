// 2.1.2 新页面 l10n 测试: 玩家数据对比 / 职业准星与设置 / 我的电竞名片.
// 断言本轮新增的 65 个 key 在 11 种语言里都有且非空 (含 {参数} 占位符的
// key 只断言原始值非空, 不做参数替换).
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';

void main() {
  group('2.1.2 新 l10n key: 11 种语言同 key 且非空', () {
    test('all locales have the new keys', () {
      const keys = [
        // 玩家数据对比 (compare_page.dart / search_page.dart).
        'cmpSamePlayerError',
        'cmpQueryingA',
        'cmpQueryingB',
        'cmpTitle',
        'cmpPlayerA',
        'cmpPlayerB',
        'cmpQuotaCost',
        'cmpQuotaPro',
        'cmpFailed',
        'cmpOverall',
        'cmpRecentForm',
        'cmpGrowthCurve',
        'cmpShareImage',
        'cmpHistoryNotSynced',
        'cmpDataScopeNote',
        'cmpLeading',
        // 职业准星与设置 (crosshair_library_page.dart / tactics_page.dart).
        'xhFavoriteLocalOnly',
        'xhTitle',
        'xhTabCrosshairs',
        'xhTabSensitivity',
        'xhTabPlayers',
        'xhCustomCrosshair',
        'xhDataNote',
        'xhSearchHint',
        'xhMyFavorites',
        'xhPreviewNote',
        'xhSourceVerified',
        'xhCopyCode',
        'xhSensCalc',
        'xhMouseDpi',
        'xhGameSens',
        'xhEdpiFormula',
        'xhSensRow',
        'xhMainAgents',
        'xhCrosshairCode',
        'xhSource',
        'xhLastUpdated',
        'xhUnverifiedNote',
        'xhFavorited',
        'xhInnerLength',
        'xhInnerThickness',
        'xhInnerOffset',
        'xhInnerOpacity',
        'xhCenterDot',
        'xhDotThickness',
        'xhOutline',
        'xhOutlineThickness',
        'xhOutlineOpacity',
        'xhOuterLines',
        'xhColor',
        // 我的电竞名片 (player_card_page.dart / profile_page.dart).
        'cardTitle',
        'cardShareImage',
        'cardAvatarNote',
        'cardMainAgents',
        'cardRiotHidden',
        'cardAcsTrend',
        'cardTemplate',
        'cardCustomBackground',
        'cardPublic',
        'cardPublicDesc',
        'cardPublicRiot',
        'cardPublicRiotDesc',
        'cardSettingsLocalOnly',
        'cardProfileLink',
        'cardProfileLinkPending',
      ];
      expect(keys.length, 65);
      for (final code in SupportedLocales.codes) {
        for (final k in keys) {
          expect(tr(code, k), isNotEmpty, reason: '$code/$k');
          expect(tr(code, k), isNot(k), reason: '$code/$k missing');
        }
      }
    });

    test('带参数的 key 替换后不留占位符', () {
      expect(
        tr('zh-Hans', 'xhSourceVerified',
            params: {'source': 'ProSettings.net', 'date': '2026-10-28'}),
        '来源：ProSettings.net · 核实于 2026-10-28',
      );
      expect(
        tr('zh-Hans', 'xhSensRow',
            params: {'dpi': '800', 'sens': '0.3', 'date': '2026-10-28'}),
        'DPI 800 · 灵敏度 0.3 · 核实于 2026-10-28',
      );
      expect(
        tr('en', 'xhMainAgents', params: {'agents': 'Jett / Sage'}),
        'Main agents: Jett / Sage',
      );
      expect(
        tr('zh-Hans', 'cardMainAgents', params: {'agents': '捷风 / 贤者'}),
        '主玩特工：捷风 / 贤者',
      );
    });
  });
}
