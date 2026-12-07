import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme.dart';

/// 胜率环形图 (400ms 平滑生长动画).
class WinRateRing extends StatefulWidget {
  final double? winRate; // 0..1, null -> 暂无数据
  final String noDataLabel;
  const WinRateRing({super.key, required this.winRate, required this.noDataLabel});

  @override
  State<WinRateRing> createState() => _WinRateRingState();
}

class _WinRateRingState extends State<WinRateRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: AppTheme.animChart)
      ..forward();
  }

  @override
  void didUpdateWidget(covariant WinRateRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.winRate != widget.winRate) {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rate = widget.winRate;
    return SizedBox(
      width: 120,
      height: 120,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size(120, 120),
              painter: _RingPainter(
                progress: rate == null ? 0 : rate * _c.value,
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  rate == null
                      ? '—'
                      : '${(rate * 100 * _c.value).toStringAsFixed(0)}%',
                  style: AppTheme.num(18, w: FontWeight.w500),
                ),
                Text(
                  rate == null ? widget.noDataLabel : 'WIN RATE',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecondary,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress; // 0..1
  _RingPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 8;
    final bg = Paint()
      ..color = AppTheme.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, bg);
    if (progress > 0) {
      final fg = Paint()
        ..color = AppTheme.primaryYellow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        progress * 2 * math.pi,
        false,
        fg,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress;
}

/// 趋势折线图 (K/D / ACS / 胜率): 面积渐变 + 触摸悬停数据提示 + 清晰坐标.
class TrendChart extends StatefulWidget {
  final List<double> values; // 时间顺序 (旧 -> 新)
  final String title;
  final String unit;
  final String noDataLabel;
  final Color lineColor;
  const TrendChart({
    super.key,
    required this.values,
    required this.title,
    required this.unit,
    required this.noDataLabel,
    this.lineColor = AppTheme.primaryYellow,
  });

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  int? _hoverIndex;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: AppTheme.animChart)
      ..forward();
  }

  @override
  void didUpdateWidget(covariant TrendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.values != widget.values) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _onTouch(Offset local, Size size) {
    if (widget.values.isEmpty) return;
    final plotW = size.width - 44;
    final x = (local.dx - 36).clamp(0.0, plotW);
    final idx = widget.values.length == 1
        ? 0
        : ((x / plotW) * (widget.values.length - 1)).round();
    setState(() => _hoverIndex = idx);
  }

  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    if (values.isEmpty) {
      return _ChartEmpty(title: widget.title, label: widget.noDataLabel);
    }
    final maxV = values.reduce(math.max);
    final minV = values.reduce(math.min);
    final range = (maxV - minV).abs() < 0.001 ? 1.0 : (maxV - minV);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(widget.title,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary)),
            Text(
              _hoverIndex != null
                  ? '${values[_hoverIndex!].toStringAsFixed(2)} ${widget.unit}'
                  : '${values.last.toStringAsFixed(2)} ${widget.unit}',
              style: AppTheme.num(13, w: FontWeight.w500),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, 140);
            return GestureDetector(
              onPanDown: (d) => _onTouch(d.localPosition, size),
              onPanUpdate: (d) => _onTouch(d.localPosition, size),
              onPanEnd: (_) => setState(() => _hoverIndex = null),
              child: AnimatedBuilder(
                animation: _c,
                builder: (context, _) => CustomPaint(
                  size: size,
                  painter: _TrendPainter(
                    values: values,
                    progress: _c.value,
                    hoverIndex: _hoverIndex,
                    lineColor: widget.lineColor,
                    minV: minV,
                    range: range,
                  ),
                ),
              ),
            );
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(maxV.toStringAsFixed(1),
                style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
            Text(minV.toStringAsFixed(1),
                style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
          ],
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<double> values;
  final double progress;
  final int? hoverIndex;
  final Color lineColor;
  final double minV;
  final double range;
  _TrendPainter({
    required this.values,
    required this.progress,
    required this.hoverIndex,
    required this.lineColor,
    required this.minV,
    required this.range,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const left = 36.0;
    const top = 8.0;
    final plotW = size.width - left - 8;
    final plotH = size.height - top - 16;
    final gridPaint = Paint()
      ..color = AppTheme.border.withOpacity(0.6)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = top + plotH * i / 3;
      canvas.drawLine(Offset(left, y), Offset(size.width - 8, y), gridPaint);
    }
    Offset point(int i) {
      final x = left + plotW * (values.length == 1 ? 0.5 : i / (values.length - 1));
      final y = top + plotH * (1 - (values[i] - minV) / range);
      return Offset(x, y);
    }

    final path = Path();
    path.moveTo(point(0).dx, top + plotH);
    for (var i = 0; i < values.length; i++) {
      path.lineTo(point(i).dx, point(i).dy);
    }
    path.lineTo(point(values.length - 1).dx, top + plotH);
    path.close();
    // 面积渐变 (按 progress 裁剪).
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * progress, size.height));
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [lineColor.withOpacity(0.35), lineColor.withOpacity(0.02)],
      ).createShader(Rect.fromLTWH(0, top, size.width, plotH));
    canvas.drawPath(path, fillPaint);
    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final linePath = Path()..moveTo(point(0).dx, point(0).dy);
    for (var i = 1; i < values.length; i++) {
      linePath.lineTo(point(i).dx, point(i).dy);
    }
    canvas.drawPath(linePath, linePaint);
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(
          point(i), 3, Paint()..color = AppTheme.bg);
      canvas.drawCircle(
          point(i), 2, Paint()..color = lineColor);
    }
    if (hoverIndex != null && hoverIndex! < values.length) {
      final p = point(hoverIndex!);
      canvas.drawLine(
          Offset(p.dx, top), Offset(p.dx, top + plotH),
          Paint()..color = AppTheme.textSecondary.withOpacity(0.5));
      canvas.drawCircle(p, 5, Paint()..color = lineColor);
      canvas.drawCircle(p, 5, Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.progress != progress ||
      old.hoverIndex != hoverIndex ||
      old.values != values;
}

/// 近期表现柱状 (胜绿 / 负红, 柔和).
class FormBars extends StatelessWidget {
  final List<bool> form; // true=胜
  final String noDataLabel;
  const FormBars({super.key, required this.form, required this.noDataLabel});

  @override
  Widget build(BuildContext context) {
    if (form.isEmpty) {
      return _ChartEmpty(title: '', label: noDataLabel);
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: form
          .map((w) => Container(
                width: 18,
                height: 34,
                decoration: BoxDecoration(
                  color: (w ? AppTheme.winGreen : AppTheme.lossRed)
                      .withOpacity(0.85),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Icon(
                  w ? Icons.check : Icons.close,
                  size: 12,
                  color: Colors.white,
                ),
              ))
          .toList(),
    );
  }
}

/// 横向条形图 (地图胜率 / 特工使用率): 名称 + 占比条 + 数值, 动画生长.
class HorizontalBars extends StatelessWidget {
  final Map<String, double> values; // 0..1
  final Map<String, int> counts;
  final String noDataLabel;
  final bool showPercent;
  /// v2.0.2: values 里缺失 (胜率未知) 的条目显示的文案; 不传时用 noDataLabel.
  final String? unknownLabel;
  /// 2.0.6: 条目标签本地化 (如地图/特工名按当前语言显示);
  /// 不传时显示原名. 内部排序与 counts 查找仍用英文原 key.
  final String Function(String)? labelBuilder;
  const HorizontalBars({
    super.key,
    required this.values,
    required this.counts,
    required this.noDataLabel,
    this.showPercent = true,
    this.unknownLabel,
    this.labelBuilder,
  });

  @override
  Widget build(BuildContext context) {
    // v2.0.2: 按 counts 与 values 的并集画条 — 胜率未知的条目
    // (如全是暂无数据的地图) 也要出现, 显示暂无数据而不是直接消失;
    // 只有 counts 与 values 都为空时才显示空状态.
    final keys = {...counts.keys, ...values.keys}.toList();
    if (keys.isEmpty) {
      return _ChartEmpty(title: '', label: noDataLabel);
    }
    final entries = keys.map((k) => (key: k, value: values[k])).toList()
      ..sort((a, b) {
        final av = a.value;
        final bv = b.value;
        if (av != null && bv != null) return bv.compareTo(av);
        if (av != null) return -1;
        if (bv != null) return 1;
        return (counts[b.key] ?? 0).compareTo(counts[a.key] ?? 0);
      });
    return Column(
      children: entries.take(6).map((e) {
        final unknown = e.value == null;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              SizedBox(
                width: 86,
                child: Text(
                  labelBuilder?.call(e.key) ?? e.key,
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Expanded(
                child: unknown
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: const LinearProgressIndicator(
                          value: 0,
                          minHeight: 10,
                          backgroundColor: AppTheme.border,
                        ),
                      )
                    : TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: e.value!),
                        duration: AppTheme.animChart,
                        builder: (context, v, _) => ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: v.clamp(0.0, 1.0),
                            minHeight: 10,
                            backgroundColor: AppTheme.border,
                            valueColor: const AlwaysStoppedAnimation<Color>(
                                AppTheme.primaryYellow),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 64,
                child: Text(
                  unknown
                      ? (unknownLabel ?? noDataLabel)
                      : showPercent
                          ? '${(e.value! * 100).toStringAsFixed(0)}% · ${counts[e.key] ?? 0}'
                          : '${counts[e.key] ?? 0}',
                  textAlign: TextAlign.right,
                  style: AppTheme.num(12),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

/// 命中分布可视化 (头 / 身体 / 腿部).
/// 数据来自 API 的 shots 字段; 若 API 未返回则显示空状态, 不编造分布.
class HitDistribution extends StatelessWidget {
  final double? headPct;
  final double? bodyPct;
  final double? legPct;
  final String headLabel;
  final String bodyLabel;
  final String legsLabel;
  final String noDataLabel;
  /// 各部位命中次数 (v1.4.9, 记分板展开: 参考 App 显示 "11.36% 10次
  /// 命中"); 提供时右侧显示 "百分比 · 次数", 缺失时只显示百分比.
  final int? headCount;
  final int? bodyCount;
  final int? legCount;
  const HitDistribution({
    super.key,
    required this.headPct,
    required this.bodyPct,
    required this.legPct,
    required this.headLabel,
    required this.bodyLabel,
    required this.legsLabel,
    required this.noDataLabel,
    this.headCount,
    this.bodyCount,
    this.legCount,
  });

  @override
  Widget build(BuildContext context) {
    if (headPct == null && bodyPct == null && legPct == null) {
      return _ChartEmpty(title: '', label: noDataLabel);
    }
    final rows = [
      (headLabel, headPct ?? 0, AppTheme.primaryYellow, headCount),
      (bodyLabel, bodyPct ?? 0, AppTheme.defenseGreen, bodyCount),
      (legsLabel, legPct ?? 0, AppTheme.textSecondary, legCount),
    ];
    return Column(
      children: rows
          .map((r) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text(r.$1,
                          style: const TextStyle(
                              fontSize: 12, color: AppTheme.textSecondary)),
                    ),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: (r.$2 / 100).clamp(0.0, 1.0),
                          minHeight: 10,
                          backgroundColor: AppTheme.border,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(r.$3),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: r.$4 != null ? 72 : 44,
                      child: Text(
                          r.$4 != null
                              ? '${r.$2.toStringAsFixed(0)}% · ${r.$4}'
                              : '${r.$2.toStringAsFixed(0)}%',
                          textAlign: TextAlign.right, style: AppTheme.num(12)),
                    ),
                  ],
                ),
              ))
          .toList(),
    );
  }
}

class _ChartEmpty extends StatelessWidget {
  final String title;
  final String label;
  const _ChartEmpty({required this.title, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28),
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        children: [
          const Icon(Icons.bar_chart, size: 28, color: AppTheme.textMuted),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
        ],
      ),
    );
  }
}
