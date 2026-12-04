// v1.4.13 测试 (改名 V-TACTICS + 换图标 + BetBoom 配色).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/l10n/strings.dart';
import 'package:valorant_pro_tracker/theme.dart';
import 'package:valorant_pro_tracker/widgets/common.dart';

void main() {
  group('BetBoom 配色 tokens (v1.4.13)', () {
    test('背景/卡片/主色/状态色是新色值, 不再是旧深蓝模板', () {
      expect(AppTheme.bg.value, 0xFF0A0A0A);
      expect(AppTheme.bgSecondary.value, 0xFF0D0D0D);
      expect(AppTheme.card.value, 0xFF1D1D1F);
      expect(AppTheme.border.value, 0xFF2B2C2D);
      expect(AppTheme.primaryYellow.value, 0xFFFBE406);
      expect(AppTheme.accentRed.value, 0xFF9B1824);
      expect(AppTheme.textPrimary.value, 0xFFFFFFFF);
      expect(AppTheme.textSecondary.value, 0xFFA1A1AA);
      expect(AppTheme.textMuted.value, 0xFF71717A);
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
      // v2.0.1 (用户 2026-12-05 01:11 决定, 覆盖 1.4.13 黄主按钮规则):
      // 可点主色改亮红 #E63329, 黄只留给非可点元素.
      expect(theme.colorScheme.primary, AppTheme.ctaRed);
      expect(AppTheme.ctaRed.value, 0xFFE63329);
      expect(theme.colorScheme.surface, AppTheme.card);
      expect(theme.bottomNavigationBarTheme.backgroundColor,
          AppTheme.bgSecondary);
      // 用户 2026-12-04 13:41 决定: 底导选中亮红 #E63329 (不是亮黄,
      // 不是深红 #9B1824); 亮黄只留给主按钮.
      expect(AppTheme.navSelectedRed.value, 0xFFE63329);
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
