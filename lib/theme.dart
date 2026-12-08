import 'package:flutter/material.dart';

/// V-TACTICS — 设计 Tokens (DailyVal 风格, 用户 2026-12-08 决定:
/// 按 DailyVal 四张截图「一模一样」改 — 纯黑底、深灰大圆角卡片、
/// 珊瑚红主按钮/标题/底导选中、粗体字).
/// 覆盖 2026-12-04/05 的 #E63329 亮红决定与 2026-12-07 的全 w500
/// 字体决定 (新规则见 test/v201_theme_red_test.dart 与
/// test/v200_font_weight_test.dart).
/// 颜色取自截图实测: 背景纯黑、卡片 #1C1C1E、主红 #FF2D55、
/// 次级灰 #8E8E93、分隔线 #2C2C2E.
class AppTheme {
  static const Color primaryYellow = Color(0xFFFBE406);
  static const Color accentRed = Color(0xFF9B1824);

  /// 主按钮 / 可点元素珊瑚红 (DailyVal, 原 #E63329 2026-12-08 废止).
  static const Color ctaRed = Color(0xFFFF2D55);

  /// 底导选中态珊瑚红, 与主按钮同值 (DailyVal 底导选中红).
  static const Color navSelectedRed = Color(0xFFFF2D55);

  /// 纯黑背景 (DailyVal).
  static const Color bg = Color(0xFF000000);

  /// 次级背景 (输入框/骨架屏底).
  static const Color bgSecondary = Color(0xFF0A0A0A);

  /// 卡片面 (DailyVal 深灰卡片, 无边框).
  static const Color card = Color(0xFF1C1C1E);
  static const Color cardGlass = Color(0xB81C1C1E); // 半透明, 仅顶栏/弹窗
  static const Color textPrimary = Color(0xFFFFFFFF);

  /// 次级文字 (DailyVal 灰, 原 #A1A1AA).
  static const Color textSecondary = Color(0xFF8E8E93);
  static const Color textMuted = Color(0xFF636366);

  /// 分隔线 / 细边框 (DailyVal, 仅分隔与装饰用, 卡片本身无边框).
  static const Color border = Color(0xFF2C2C2E);
  static const Color attackRed = Color(0xFF9B1824);
  static const Color defenseGreen = Color(0xFF00C853);
  static const Color winGreen = Color(0xFF00C853);
  static const Color lossRed = Color(0xFF9B1824);

  /// DailyVal 分段控件选中 pill 灰 (个人页 造型/统计/收藏).
  static const Color segmentSelected = Color(0xFF3A3A3C);

  /// DailyVal 紫色点缀 (Premium 链接等).
  static const Color accentPurple = Color(0xFFAF52DE);

  /// DailyVal 卡片大圆角 (原 8).
  static const double cardRadius = 20;

  /// DailyVal 主按钮圆角 (原 8).
  static const double buttonRadius = 16;

  /// 小元素圆角 (头像/图标 tile/小图, DailyVal 约 12).
  static const double tileRadius = 12;
  static const double pagePadding = 16;
  static const Duration animFast = Duration(milliseconds: 200);
  static const Duration animChart = Duration(milliseconds: 400);

  static ThemeData get dark {
    final base = ThemeData.dark();
    // DailyVal 字重: 标题/数字/按钮 w700, 正文 w600, 次级文字 w500;
    // 不用 w400 (太细), 也不用 w800/w900 (过重).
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
      // DailyVal 顶栏: 纯黑底、标题珊瑚红粗体居中 (原白字 w500 左对齐).
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: textPrimary),
        actionsIconTheme: IconThemeData(color: textPrimary),
        titleTextStyle: TextStyle(
          color: ctaRed,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
      textTheme: textTheme.copyWith(
        bodyMedium:
            textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        bodyLarge:
            textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        bodySmall:
            textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500),
        titleLarge:
            textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        titleMedium:
            textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        titleSmall:
            textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        headlineMedium:
            textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        headlineLarge:
            textTheme.headlineLarge?.copyWith(fontWeight: FontWeight.w700),
        labelLarge:
            textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
      // DailyVal 卡片: 深灰面、大圆角、无边框、无阴影 (原 8px + 细边框).
      // 注意: 这里仍写 CardTheme( (Colab 打包时按惯例在解压副本里把
      // CardTheme( 换成 CardThemeData(), 仓库源码保持原样).
      cardTheme: CardTheme(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
        ),
      ),
      iconTheme: const IconThemeData(color: textSecondary),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
          borderSide: const BorderSide(color: ctaRed, width: 1.5),
        ),
        hintStyle: const TextStyle(color: textMuted),
      ),
      // DailyVal 主按钮: 珊瑚红、56 高、16 圆角、白字粗体.
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: ctaRed,
          foregroundColor: textPrimary,
          minimumSize: const Size(0, 56),
          textStyle: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ctaRed,
          foregroundColor: textPrimary,
          minimumSize: const Size(0, 56),
          textStyle: const TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: ctaRed,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          minimumSize: const Size(0, 52),
          textStyle: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
          side: const BorderSide(color: border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(buttonRadius),
          ),
        ),
      ),
      // DailyVal 悬浮按钮: 珊瑚红方角 (原圆形).
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: ctaRed,
        foregroundColor: textPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      // DailyVal 底导: 纯黑底、选中珊瑚红、未选中灰, 标签粗体.
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: bg,
        elevation: 0,
        selectedItemColor: navSelectedRed,
        unselectedItemColor: textSecondary,
        selectedLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        type: BottomNavigationBarType.fixed,
      ),
      dividerColor: border,
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 0.5,
        space: 1,
      ),
      // DailyVal 分段控件: 深灰底、选中 pill 浅灰、白字粗体.
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: card,
          selectedBackgroundColor: segmentSelected,
          selectedForegroundColor: textPrimary,
          foregroundColor: textSecondary,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(textPrimary),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? ctaRed : segmentSelected,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: bgSecondary,
        selectedColor: ctaRed,
        labelStyle: const TextStyle(
          color: textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        secondaryLabelStyle: const TextStyle(
          color: textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        side: BorderSide.none,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: ctaRed,
      ),
      dialogTheme: DialogTheme(
        backgroundColor: card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        titleTextStyle: const TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: const TextStyle(
          color: textPrimary,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(cardRadius),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: card,
        contentTextStyle: const TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: textSecondary,
        textColor: textPrimary,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
        subtitleTextStyle: TextStyle(
          color: textSecondary,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  /// 等宽数字 (K/D、ACS、RR 一律等宽对齐; DailyVal 数字粗体).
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
