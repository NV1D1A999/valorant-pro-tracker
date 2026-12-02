import 'package:flutter/material.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';

/// 数据页: 5 张图表 — 胜率趋势、K/D 趋势、ACS 趋势、地图胜率、特工使用率.
/// 全部带动画、悬停数据提示、清晰坐标, 文字全部本地化.
/// 无数据时显示精美空状态, 不编造图表.
class StatsPage extends StatelessWidget {
  final AppState state;
  const StatsPage({super.key, required this.state});

  List<double> _rollingWinRate(List<bool> form) {
    final out = <double>[];
    var wins = 0;
    for (var i = 0; i < form.length; i++) {
      if (form[i]) wins++;
      out.add(wins / (i + 1));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final st = state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        final stats = st.stats;
        final width = MediaQuery.of(context).size.width;
        final isDesktop = width > 1024;
        final rolling = _rollingWinRate(stats.recentForm);
        return Scaffold(
          appBar: AppBar(title: Text(st.t('stats'))),
          body: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isDesktop ? 48 : AppTheme.pagePadding,
              vertical: 16,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (st.profile != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          st.profile!.riotId,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    // 1. 胜率趋势 (滚动胜率)
                    VCard(
                      child: TrendChart(
                        values: rolling,
                        title: st.t('winRateTrend'),
                        unit: '%',
                        noDataLabel: st.t('noChartData'),
                        lineColor: AppTheme.defenseGreen,
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 2. K/D 趋势
                    VCard(
                      child: TrendChart(
                        values: stats.kdTrend,
                        title: st.t('kdTrend'),
                        unit: st.t('kd'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 3. ACS 趋势
                    VCard(
                      child: TrendChart(
                        values: stats.acsTrend,
                        title: st.t('acsTrend'),
                        unit: st.t('acs'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 4. 地图胜率
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('mapWinRate'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          HorizontalBars(
                            values: stats.mapWinRate,
                            counts: stats.mapMatches,
                            noDataLabel: st.t('noChartData'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 5. 特工使用率
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('agentUsage'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          HorizontalBars(
                            values: stats.agentUsage,
                            counts: stats.agentMatches,
                            noDataLabel: st.t('noChartData'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 胜率环 + 近期表现
                    VCard(
                      child: Row(
                        children: [
                          WinRateRing(
                            winRate: stats.winRate,
                            noDataLabel: st.t('noData'),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  st.t('recentForm'),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                FormBars(
                                  form: stats.recentForm,
                                  noDataLabel: st.t('noData'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Text(
                        st.t('dataFromHenrik'),
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
