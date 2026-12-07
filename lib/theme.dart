import 'package:flutter/material.dart';

/// V-TACTICS — 设计 Tokens (BetBoom 风格配色, 见 UI_THEME_DECISION.md)
/// 主按钮红 #E63329 (v2.0.1 用户决定: 所有可点元素用亮红, 黄色退出
/// 可点元素), 背景 #0A0A0A, 底导 #0D0D0D,
/// 卡片 #1D1D1F, 次级灰 #2B2C2D / #303032, 文字白 #FFFFFF.
/// 底导选中态亮红 #E63329 (用户 2026-12-04 13:41 决定, 图标和文字都红,
/// 没选中灰色; 不要用深红 #9B1824).
/// 状态色只做点缀: 红 #9B1824 / 绿 #00C853.
/// 队伍色: 红进攻 / 绿防守 (用户确认: 红攻绿守, 不是红蓝).
class AppTheme {
  static const Color primaryYellow = Color(0xFFFBE406);
  static const Color accentRed = Color(0xFF9B1824);
  /// 主按钮 / 可点元素亮红 (v2.0.1, 用户 2026-12-05 决定:
  /// 所有可点控件原来用亮黄的地方一律改亮红; 与底导选中红同值,
  /// 语义不同, 故另立 token). 黄色只留给非可点点缀.
  static const Color ctaRed = Color(0xFFE63329);
  /// 底导选中态亮红 (用户 2026-12-04 13:41 决定); 亮黄只留给主按钮.
  static const Color navSelectedRed = Color(0xFFE63329);
  static const Color bg = Color(0xFF0A0A0A);
  static const Color bgSecondary = Color(0xFF0D0D0D);
  static const Color card = Color(0xFF1D1D1F);
  static const Color cardGlass = Color(0xB81D1D1F); // 半透明, 仅顶栏/弹窗
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFA1A1AA);
  static const Color textMuted = Color(0xFF71717A);
  static const Color border = Color(0xFF2B2C2D);
  static const Color attackRed = Color(0xFF9B1824);
  static const Color defenseGreen = Color(0xFF00C853);
  static const Color winGreen = Color(0xFF00C853);
  static const Color lossRed = Color(0xFF9B1824);

  static const double cardRadius = 8;
  static const double buttonRadius = 8;
  static const double pagePadding = 16;
  static const Duration animFast = Duration(milliseconds: 200);
  static const Duration animChart = Duration(milliseconds: 400);

  static ThemeData get dark {
    final base = ThemeData.dark();
    // 全部文字默认 w500 (用户 2026-12-07 细化: w600 再降一档; 修订 2026-12-04 全 w400 规则).
    final textTheme = base.textTheme.apply(
      bodyColor: textPrimary,
      displayColor: textPrimary,
    );
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(
        primary: ctaRed,
        secondary: defenseGreen,
        surface: card,
        onPrimary: textPrimary,
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: cardGlass,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.5,
        ),
      ),
      textTheme: textTheme.copyWith(
        bodyMedium:
            textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        bodyLarge:
            textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
        titleLarge:
            textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500),
        titleMedium:
            textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w500),
      ),
      cardTheme: CardTheme(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgSecondary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
          borderSide: const BorderSide(color: ctaRed, width: 1.5),
        ),
        hintStyle: const TextStyle(color: textMuted),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: ctaRed,
          foregroundColor: textPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      // v2.0.1: 黄色 "+" 悬浮按钮改红 (FloatingActionButton 默认跟
      // primaryContainer, 显式定死亮红 + 白字).
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: ctaRed,
        foregroundColor: textPrimary,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: bgSecondary,
        selectedItemColor: navSelectedRed,
        unselectedItemColor: textSecondary,
        type: BottomNavigationBarType.fixed,
      ),
      dividerColor: border,
    );
  }

  /// 等宽数字 (K/D、ACS、RR 一律等宽对齐)
  static const TextStyle tabular =
      TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

  static TextStyle num(double size, {FontWeight w = FontWeight.w500}) =>
      TextStyle(
        fontSize: size,
        fontWeight: w,
        color: textPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}
