// 准星预览 (2.1.2): 把准星代码本身画出来, 不是通用图标.
//
// 渲染方式: 解析代码得到 CrosshairSettings (颜色 / 描边 / 准星点 /
// 内外线长度·粗细·间距·不透明度), 再用 CustomPaint 按游戏像素
// 比例画出. 画布逻辑尺寸 96×96 游戏像素 (内线最大外延约
// offset 20 + length 20 = 40, 外线约 40 + 10 = 50, 取 48 半径),
// 再缩放到 widget 尺寸. 画法与游戏一致: 每条线先画黑色描边
// (线宽 + 两侧描边粗细, 描边不透明度), 再画彩色线; 准星点是
// 正方形. 移动/开火误差只在动态时扩散, 静态预览不画.
// 代码非法时显示占位 (不崩溃, 不画一个假准星).
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/crosshair_api.dart';
import '../theme.dart';

/// 准星预览: 从 [code] 解析并绘制. [size] 为 widget 边长.
class CrosshairPreview extends StatelessWidget {
  final String code;
  final double size;
  final Color? backgroundColor;

  const CrosshairPreview({
    super.key,
    required this.code,
    this.size = 72,
    this.backgroundColor,
  }) : _settingsOverride = null;

  const CrosshairPreview.fromSettings({
    super.key,
    required CrosshairSettings settings,
    this.size = 72,
    this.backgroundColor,
  })  : code = '',
        _settingsOverride = settings;

  final CrosshairSettings? _settingsOverride;

  @override
  Widget build(BuildContext context) {
    final settings =
        _settingsOverride ?? CrosshairSettings.tryParse(code);
    if (settings == null) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: backgroundColor ?? AppTheme.bgSecondary,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        alignment: Alignment.center,
        child: const Icon(
          Icons.question_mark,
          size: 20,
          color: AppTheme.textMuted,
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: backgroundColor ?? Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: CustomPaint(
        size: Size(size, size),
        painter: CrosshairPainter(settings: settings),
      ),
    );
  }
}

/// 把 CrosshairSettings 画成准星. 逻辑画布 96×96 游戏像素,
/// 中心 (48, 48); 每条线为矩形, 描边 = 线外扩 outlineThickness.
class CrosshairPainter extends CustomPainter {
  final CrosshairSettings settings;
  static const double _canvas = 96;
  static const double _center = _canvas / 2;

  const CrosshairPainter({required this.settings});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width, size.height) / _canvas;
    canvas.save();
    canvas.translate(
      (size.width - _canvas * scale) / 2,
      (size.height - _canvas * scale) / 2,
    );
    canvas.scale(scale, scale);
    _drawLineSet(
      canvas,
      show: settings.outerShow,
      opacity: settings.outerOpacity,
      length: settings.outerLength,
      verticalLength: settings.outerSeparateVertical
          ? settings.outerVerticalLength
          : settings.outerLength,
      thickness: settings.outerThickness,
      offset: settings.outerOffset,
    );
    _drawLineSet(
      canvas,
      show: settings.innerShow,
      opacity: settings.innerOpacity,
      length: settings.innerLength,
      verticalLength: settings.innerSeparateVertical
          ? settings.innerVerticalLength
          : settings.innerLength,
      thickness: settings.innerThickness,
      offset: settings.innerOffset,
    );
    if (settings.centerDot && settings.dotThickness > 0) {
      _drawDot(canvas);
    }
    canvas.restore();
  }

  /// 一组四条线 (上/下/左/右). 描边先画 (黑色外扩), 再画彩色线.
  void _drawLineSet(
    Canvas canvas, {
    required bool show,
    required double opacity,
    required int length,
    required int verticalLength,
    required int thickness,
    required int offset,
  }) {
    if (!show || opacity <= 0 || thickness <= 0) return;
    if (length <= 0 && verticalLength <= 0) return;
    final color =
        settings.color.withOpacity(opacity.clamp(0.0, 1.0).toDouble());
    final rects = <Rect>[];
    // 左右两条 (水平长度 length).
    if (length > 0) {
      rects.add(Rect.fromLTWH(
        _center + offset,
        _center - thickness / 2,
        length.toDouble(),
        thickness.toDouble(),
      ));
      rects.add(Rect.fromLTWH(
        _center - offset - length,
        _center - thickness / 2,
        length.toDouble(),
        thickness.toDouble(),
      ));
    }
    // 上下两条 (垂直长度 verticalLength).
    if (verticalLength > 0) {
      rects.add(Rect.fromLTWH(
        _center - thickness / 2,
        _center + offset,
        thickness.toDouble(),
        verticalLength.toDouble(),
      ));
      rects.add(Rect.fromLTWH(
        _center - thickness / 2,
        _center - offset - verticalLength,
        thickness.toDouble(),
        verticalLength.toDouble(),
      ));
    }
    if (settings.outlinesVisible) {
      final ot = settings.outlineThickness.toDouble();
      final outlinePaint = Paint()
        ..color = const Color(0xFF000000)
            .withOpacity(settings.outlineOpacity.clamp(0.0, 1.0).toDouble())
        ..style = PaintingStyle.fill;
      for (final r in rects) {
        canvas.drawRect(r.inflate(ot), outlinePaint);
      }
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (final r in rects) {
      canvas.drawRect(r, paint);
    }
  }

  void _drawDot(Canvas canvas) {
    final t = settings.dotThickness.toDouble();
    final rect = Rect.fromCenter(
      center: const Offset(_center, _center),
      width: t,
      height: t,
    );
    if (settings.outlinesVisible) {
      final ot = settings.outlineThickness.toDouble();
      canvas.drawRect(
        rect.inflate(ot),
        Paint()
          ..color = const Color(0xFF000000)
              .withOpacity(settings.outlineOpacity.clamp(0.0, 1.0).toDouble()),
      );
    }
    canvas.drawRect(
      rect,
      Paint()
        ..color = settings.color
            .withOpacity(settings.dotOpacity.clamp(0.0, 1.0).toDouble()),
    );
  }

  @override
  bool shouldRepaint(covariant CrosshairPainter oldDelegate) =>
      oldDelegate.settings != settings;
}
