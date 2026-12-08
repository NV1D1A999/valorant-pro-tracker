// v1.4.13 测试 (改名 V-TACTICS + 换图标 + BetBoom 配色).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/l10n/strings.dart';
import 'package:valorant_pro_tracker/theme.dart';
import 'package:valorant_pro_tracker/widgets/common.dart';

void main() {
  group('DailyVal 配色 tokens (v2.1.6, 覆盖 v1.4.13 BetBoom 色)', () {
    test('背景/卡片/主色/状态色是 DailyVal 色值, 不再是旧深蓝模板', () {
      expect(AppTheme.bg.value, 0xFF000000); // DailyVal 纯黑底.
      expect(AppTheme.bgSecondary.value, 0xFF0A0A0A);
      expect(AppTheme.card.value, 0xFF1C1C1E);
      expect(AppTheme.border.value, 0xFF2C2C2E);
      expect(AppTheme.primaryYellow.value, 0xFFFBE406);
      expect(AppTheme.accentRed.value, 0xFF9B1824);
      expect(AppTheme.textPrimary.value, 0xFFFFFFFF);
      expect(AppTheme.textSecondary.value, 0xFF8E8E93);
      expect(AppTheme.textMuted.value, 0xFF636366);
      // DailyVal 主红珊瑚红 #FF2D55.
      expect(AppTheme.ctaRed.value, 0xFFFF2D55);
      expect(AppTheme.navSelectedRed.value, 0xFFFF2D55);
      // 队伍色语义不变 (红攻绿守), 只换新色值.
      expect(AppTheme.attackRed.value, 0xFF9B1824);
      expect(AppTheme.lossRed.value, 0xFF9B1824);
      expect(AppTheme.defenseGreen.value, 0xFF00C853);
      expect(AppTheme.winGreen.value, 0xFF00C853);
      // 旧色值一个不留.
      const oldValues = <int>{
        0xFF0F1923, 0xFF111C26, 0xFF16222E, 0xFF1A2733, 0xFF22303D, 0xFF2A3B4A,
        0xFF2E4152, 0xFF5A6B7A, 0xFF8B9BA8, 0xFFECE8E1, 0xFFFF4655, 0xFFC62F3D,
        0xFF3ECF8E,
      };
      for (final c in <Color>[
        AppTheme.bg,
        AppTheme.bgSecondary,
        AppTheme.card,
        AppTheme.border,
        AppTheme.primaryYellow,
        AppTheme.accentRed,
        AppTheme.textPrimary,
        AppTheme.textSecondary,
        AppTheme.textMuted,
        AppTheme.attackRed,
        AppTheme.defenseGreen,
      ]) {
        expect(oldValues.contains(c.value), isFalse);
      }
    });

    test('ThemeData.dark: 底色/主色/底导选中/主按钮都是新配色', () {
      final theme = AppTheme.dark;
      expect(theme.scaffoldBackgroundColor, AppTheme.bg);
      // v2.1.6 (用户 2026-12-08 决定, 按 DailyVal 截图, 覆盖 #E63329):
      // 可点主色改珊瑚红 #FF2D55, 黄只留给非可点元素.
      expect(theme.colorScheme.primary, AppTheme.ctaRed);
      expect(AppTheme.ctaRed.value, 0xFFFF2D55);
      expect(theme.colorScheme.surface, AppTheme.card);
      expect(theme.bottomNavigationBarTheme.backgroundColor,
          AppTheme.bg); // DailyVal 底导纯黑, 与背景同色.
      // 用户 2026-12-08 决定 (DailyVal, 覆盖 2026-12-04 的 #E63329):
      // 底导选中珊瑚红 #FF2D55 (不是亮黄, 不是深红 #9B1824).
      expect(AppTheme.navSelectedRed.value, 0xFFFF2D55);
      expect(theme.bottomNavigationBarTheme.selectedItemColor,
          AppTheme.navSelectedRed);
      expect(theme.bottomNavigationBarTheme.unselectedItemColor,
          AppTheme.textSecondary);
      final btnBg = theme.elevatedButtonTheme.style?.backgroundColor
          ?.resolve(<WidgetState>{});
      final btnFg = theme.elevatedButtonTheme.style?.foregroundColor
          ?.resolve(<WidgetState>{});
      expect(btnBg, AppTheme.ctaRed);
      // 红底配白字 (黑字在红底上对比不够, 2.0.1 改白字).
      expect(btnFg, AppTheme.textPrimary);
      expect(theme.cardTheme.color, AppTheme.card);
    });
  });

  group('改名 V-TACTICS (v1.4.13)', () {
    test('全部 11 种语言的 appName 都是 V-TACTICS', () {
      expect(kStrings.length, 11);
      for (final entry in kStrings.entries) {
        expect(entry.value['appName'], 'V-TACTICS',
            reason: 'locale ${entry.key}');
      }
    });

    testWidgets('BrandLogo 只显示 V-TACTICS, 不再有 VALORANT / PRO TRACKER',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.dark, home: const BrandLogo()),
      );
      expect(find.text('V-TACTICS'), findsOneWidget);
      expect(find.text('VALORANT'), findsNothing);
      expect(find.text('PRO TRACKER'), findsNothing);
    });
  });
}
