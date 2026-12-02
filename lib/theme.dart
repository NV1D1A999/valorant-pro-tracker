import 'package:flutter/material.dart';

/// VALORANT PRO TRACKER — 设计 Tokens (见 UI_DESIGN.md)
/// 主色 VALORANT 红 #FF4655, 背景 #0F1923, 卡片 #1A2733, 文字米白 #ECE8E1.
/// 队伍色: 红进攻 #FF4655 / 绿防守 #3ECF8E (用户确认: 红攻绿守, 不是红蓝).
class AppTheme {
  static const Color valorantRed = Color(0xFFFF4655);
  static const Color valorantRedDark = Color(0xFFC62F3D);
  static const Color bg = Color(0xFF0F1923);
  static const Color bgSecondary = Color(0xFF111C26);
  static const Color card = Color(0xFF1A2733);
  static const Color cardGlass = Color(0xB81A2733); // 半透明, 仅顶栏/弹窗
  static const Color textPrimary = Color(0xFFECE8E1);
  static const Color textSecondary = Color(0xFF8B9BA8);
  static const Color textMuted = Color(0xFF5A6B7A);
  static const Color border = Color(0xFF2A3B4A);
  static const Color attackRed = Color(0xFFFF4655);
  static const Color defenseGreen = Color(0xFF3ECF8E);
  static const Color winGreen = Color(0xFF3ECF8E);
  static const Color lossRed = Color(0xFFFF4655);

  static const double cardRadius = 12;
  static const double buttonRadius = 8;
  static const double pagePadding = 16;
  static const Duration animFast = Duration(milliseconds: 200);
  static const Duration animChart = Duration(milliseconds: 400);

  static ThemeData get dark {
    final base = ThemeData.dark();
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: const ColorScheme.dark(
        primary: valorantRed,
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
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
      ),
      textTheme: base.textTheme.apply(
        bodyColor: textPrimary,
        displayColor: textPrimary,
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
          borderSide: const BorderSide(color: valorantRed, width: 1.5),
        ),
        hintStyle: const TextStyle(color: textMuted),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: valorantRed,
          foregroundColor: textPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: bgSecondary,
        selectedItemColor: valorantRed,
        unselectedItemColor: textSecondary,
        type: BottomNavigationBarType.fixed,
      ),
      dividerColor: border,
    );
  }

  /// 等宽数字 (K/D、ACS、RR 一律等宽对齐)
  static const TextStyle tabular =
      TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

  static TextStyle num(double size, {FontWeight w = FontWeight.w700}) =>
      TextStyle(
        fontSize: size,
        fontWeight: w,
        color: textPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}
