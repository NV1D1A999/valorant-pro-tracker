// 近 10 场 ACS 趋势图 (v1.4, fl_chart 最小接入).
//
// 数据只用已有比赛的 ACS (MatchSummary.acs, 来自真实 API);
// 没有 ACS 数据时显示「暂无数据」, 绝不编造曲线.
// 输入为时间顺序 (旧 -> 新), 客户端只取最近 10 场.

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../theme.dart';

/// 含 ACS 的场次转 fl_chart 坐标点 (x=序号, y=ACS), 过滤无 ACS 的场次.
/// 纯函数, 便于单元测试.
List<FlSpot> acsSpots(List<int?> acsValues) {
  final spots = <FlSpot>[];
  var x = 0.0;
  for (final v in acsValues) {
    if (v != null) {
      spots.add(FlSpot(x, v.toDouble()));
      x += 1;
    }
  }
  return spots;
}

/// Y 轴范围: 按数据上下各留 10% 边距, 数据全相等时上下各留 10.
({double minY, double maxY}) acsYRange(List<FlSpot> spots) {
  if (spots.isEmpty) return (minY: 0, maxY: 100);
  var minY = spots.first.y;
  var maxY = spots.first.y;
  for (final s in spots) {
    if (s.y < minY) minY = s.y;
    if (s.y > maxY) maxY = s.y;
  }
  final pad = (maxY - minY).abs() < 1 ? 10.0 : (maxY - minY) * 0.1;
  return (minY: minY - pad, maxY: maxY + pad);
}

class AcsChart extends StatelessWidget {
  final List<int?> acsValues; // 时间顺序 (旧 -> 新), 最多 10 场
  final String title;
  final String noDataLabel;
  const AcsChart({
    super.key,
    required this.acsValues,
    required this.title,
    required this.noDataLabel,
  });

  @override
  Widget build(BuildContext context) {
    final spots = acsSpots(acsValues);
    if (spots.isEmpty) {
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
            const Icon(Icons.show_chart,
                size: 28, color: AppTheme.textMuted),
            const SizedBox(height: 8),
            Text(
              noDataLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }
    final range = acsYRange(spots);
    final maxX = spots.length == 1 ? 1.0 : spots.last.x;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary)),
            Text('ACS ${spots.last.y.toStringAsFixed(0)}',
                style: AppTheme.num(13, w: FontWeight.w500)),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 140,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: maxX,
              minY: range.minY,
              maxY: range.maxY,
              gridData: FlGridData(
                show: true,
                drawVerticalLine: false,
                getDrawingHorizontalLine: (_) => FlLine(
                  color: AppTheme.border.withOpacity(0.6),
                  strokeWidth: 1,
                ),
              ),
              titlesData: FlTitlesData(
                show: true,
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 36,
                    getTitlesWidget: (v, meta) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Text(
                        v.toStringAsFixed(0),
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                    ),
                  ),
                ),
                bottomTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
                rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false),
                ),
              ),
              borderData: FlBorderData(show: false),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => AppTheme.card,
                  getTooltipItems: (touched) => touched
                      .map((s) => LineTooltipItem(
                            'ACS ${s.y.toStringAsFixed(0)}',
                            const TextStyle(
                                color: AppTheme.textPrimary,
                                fontWeight: FontWeight.w500),
                          ))
                      .toList(),
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: spots,
                  isCurved: true,
                  color: AppTheme.primaryYellow,
                  barWidth: 2.5,
                  isStrokeCapRound: true,
                  dotData: const FlDotData(show: true),
                  belowBarData: BarAreaData(
                    show: true,
                    color: AppTheme.primaryYellow.withOpacity(0.15),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
