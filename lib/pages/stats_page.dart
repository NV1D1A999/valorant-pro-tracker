import 'package:flutter/material.dart';
import '../l10n/game_terms.dart';
import '../services/ai_review.dart';
import '../services/models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/share_card.dart';
import 'ai_coach_page.dart';
import 'map_detail_page.dart';
import 'weapon_analysis_page.dart';

/// 数据页 (2.0.0 G, 任务书 §五):
/// 胜率 / K/D / ACS / ADR 趋势 (最近 20 / 50 场窗口切换)、地图胜率、
/// 特工使用率、每地图明细 (场次/胜率/K-D)、每特工明细 (场次/胜率/
/// K-D/使用率)、AI 复盘 (事实与建议分开, 只用真实数据)、玩家分享卡片.
/// 全部带动画、悬停数据提示、清晰坐标, 文字全部本地化.
/// 无数据时显示精美空状态, 不编造图表. 顶部标数据更新时间
/// (FINAL_SUPPLEMENTS §4: 不把旧数据当 live).
class StatsPage extends StatefulWidget {
  final AppState state;
  const StatsPage({super.key, required this.state});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  // 趋势窗口: 最近 20 场 (默认) / 最近 50 场.
  int _window = 20;
  final _shareBoundaryKey = GlobalKey();

  List<double> _rollingWinRate(List<bool> form) {
    final out = <double>[];
    var wins = 0;
    for (var i = 0; i < form.length; i++) {
      if (form[i]) wins++;
      out.add(wins / (i + 1));
    }
    return out;
  }

  /// 趋势值取窗口内最后 n 场 (时间顺序旧 -> 新, 不改顺序).
  List<double> _windowed(List<double> values) {
    if (values.length <= _window) return values;
    return values.sublist(values.length - _window);
  }

  String _fmtTime(DateTime? d) {
    if (d == null) return '';
    final s = toShanghai(d);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)} '
        '${two(s.hour)}:${two(s.minute)}';
  }

  void _showShareDialog() {
    final st = widget.state;
    final stats = st.stats;
    // 2.0.6: 分享卡片上的段位名按当前语言本地化 (港服名).
    final tierName = GameTerms.localizeRank(
            tier: st.profile?.currentTier,
            englishName: st.profile?.currentTierName,
            locale: st.locale) ??
        st.t('unranked');
    final updatedAt = st.dataUpdatedAt == null
        ? st.t('noData')
        : _fmtTime(st.dataUpdatedAt);
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(st.t('shareCard'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: SingleChildScrollView(
          child: RepaintBoundary(
            key: _shareBoundaryKey,
            child: PlayerShareCard(
              riotId: st.profile?.riotId ?? st.t('noData'),
              tierName: tierName,
              stats: stats,
              noDataLabel: st.t('noData'),
              updatedAtLabel:
                  '${st.t('dataUpdatedAt')} $updatedAt',
              winRateLabel: st.t('winRate'),
              matchesLabel: st.t('totalMatches'),
              kdLabel: st.t('kd'),
              acsLabel: st.t('acs'),
              adrLabel: st.t('adr'),
              headshotLabel: st.t('headshotRate'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(st.t('cancel')),
          ),
          TextButton(
            // 先截图分享、再关弹窗: 弹窗关掉后 RepaintBoundary 就不在
            // 树上了, 截图会失败.
            onPressed: () async {
              final ok = await shareCardPng(
                _shareBoundaryKey,
                'valorant-stats-${st.profile?.riotId ?? 'player'}',
                st.t('shareCardText'),
              );
              if (!mounted) return;
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content: Text(ok
                        ? st.t('shareCardShared')
                        : st.t('shareFailed'))),
              );
            },
            child: Text(st.t('shareCardShare')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        final stats = st.stats;
        final width = MediaQuery.of(context).size.width;
        final isDesktop = width > 1024;
        final rolling = _rollingWinRate(stats.recentForm);
        final review = buildAiReview(stats, st.matches, locale: st.locale);
        return Scaffold(
          appBar: AppBar(
            title: Text(st.t('stats')),
            actions: [
              IconButton(
                icon: const Icon(Icons.share_outlined),
                tooltip: st.t('shareCard'),
                onPressed: stats.hasData ? _showShareDialog : null,
              ),
            ],
          ),
          body: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isDesktop ? 48 : AppTheme.pagePadding,
              vertical: 11,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (st.profile != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          st.profile!.riotId,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    // 数据更新时间 (FINAL_SUPPLEMENTS §4): 分析数据标更新
                    // 时间, 不把旧数据当 live; 没拉到过数据时不写时间.
                    if (st.dataUpdatedAt != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          '${st.t('dataUpdatedAt')} ${_fmtTime(st.dataUpdatedAt)}',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ),
                    // 趋势窗口切换: 最近 20 场 / 最近 50 场.
                    Row(
                      children: [
                        ChoiceChip(
                          label: Text(st.t('statsWindow20')),
                          selected: _window == 20,
                          onSelected: (_) =>
                              setState(() => _window = 20),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text(st.t('statsWindow50')),
                          selected: _window == 50,
                          onSelected: (_) =>
                              setState(() => _window = 50),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // 1. 胜率趋势 (滚动胜率)
                    VCard(
                      child: TrendChart(
                        values: _windowed(rolling),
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
                        values: _windowed(stats.kdTrend),
                        title: st.t('kdTrend'),
                        unit: st.t('kd'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 3. ACS 趋势
                    VCard(
                      child: TrendChart(
                        values: _windowed(stats.acsTrend),
                        title: st.t('acsTrend'),
                        unit: st.t('acs'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 4. ADR 趋势 (2.0.0 G 新增: 每场 ADR, 同窗口).
                    VCard(
                      child: TrendChart(
                        values: _windowed(stats.adrTrend),
                        title: st.t('adrTrend'),
                        unit: st.t('adr'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 5. 地图胜率
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('mapWinRate'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 8),
                          HorizontalBars(
                            values: stats.mapWinRate,
                            counts: stats.mapMatches,
                            noDataLabel: st.t('noChartData'),
                            // v2.0.2: 胜率未知的地图也显示, 标暂无数据.
                            unknownLabel: st.t('noData'),
                            labelBuilder: (name) =>
                                GameTerms.localizeMap(name, st.locale),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 6. 每地图明细: 场次 / 胜率 / K-D (2.0.0 G 新增).
                    // 2.1.2: 点行进入该地图详情页.
                    VCard(
                      child: _DetailTable(
                        title: st.t('statsMapDetail'),
                        headers: [
                          st.t('map'),
                          st.t('totalMatches'),
                          st.t('winRate'),
                          st.t('kd'),
                        ],
                        rows: _mapRows(stats),
                        noDataLabel: st.t('noChartData'),
                        onRowTap: (i) {
                          final maps = _sortedMaps(stats);
                          if (i < maps.length) {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => MapDetailPage(
                                    state: st, mapName: maps[i]),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 7. 特工使用率
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('agentUsage'),
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 8),
                          HorizontalBars(
                            values: stats.agentUsage,
                            counts: stats.agentMatches,
                            noDataLabel: st.t('noChartData'),
                            labelBuilder: (name) =>
                                GameTerms.localizeAgent(name, st.locale),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 8. 每特工明细: 场次 / 胜率 / K-D / 使用率 (2.0.0 G 新增).
                    VCard(
                      child: _DetailTable(
                        title: st.t('statsAgentDetail'),
                        headers: [
                          st.t('agent'),
                          st.t('totalMatches'),
                          st.t('winRate'),
                          st.t('kd'),
                          st.t('agentUsage'),
                        ],
                        rows: _agentRows(stats),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 8b. 武器数据分析 (2.1.2): 点卡片进入跨场武器统计页.
                    VCard(
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                WeaponAnalysisPage(state: st),
                          ),
                        );
                      },
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  st.t('weaponAnalysis'),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  st.t('weaponViewReport'),
                                  style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right,
                              color: AppTheme.textSecondary),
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
                                    fontWeight: FontWeight.w500,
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
                    const SizedBox(height: 12),
                    // 9. AI 复盘 (2.0.0 G 新增): 事实与建议分开, 只用真实数据.
                    // 2.1.2: 点卡片进入完整教练报告页.
                    VCard(
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => AiCoachPage(state: st),
                          ),
                        );
                      },
                      child: _AiReviewSection(review: review, state: st),
                    ),
                    const SizedBox(height: 11),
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

  /// 每地图明细行: 按场次倒序. 胜率/K-D 缺失时显示暂无数据.
  /// 规范英文地图名 (与行顺序一致, 供点行跳转地图详情页用).
  List<String> _sortedMaps(PlayerStats stats) {
    final maps = stats.mapMatches.keys.toList()
      ..sort((a, b) =>
          (stats.mapMatches[b] ?? 0).compareTo(stats.mapMatches[a] ?? 0));
    return maps;
  }

  List<List<String>> _mapRows(PlayerStats stats) {
    final st = widget.state;
    final maps = _sortedMaps(stats);
    return maps.map((map) {
      final n = stats.mapMatches[map] ?? 0;
      final rate = stats.mapWinRate[map];
      final kd = stats.mapKd[map];
      return [
        GameTerms.localizeMap(map, st.locale),
        '$n',
        rate == null
            ? st.t('noData')
            : '${(rate * 100).toStringAsFixed(1)}%',
        kd == null ? st.t('noData') : kd.toStringAsFixed(2),
      ];
    }).toList();
  }

  /// 每特工明细行: 按场次倒序.
  List<List<String>> _agentRows(PlayerStats stats) {
    final st = widget.state;
    final agents = stats.agentMatches.keys.toList()
      ..sort((a, b) =>
          (stats.agentMatches[b] ?? 0).compareTo(stats.agentMatches[a] ?? 0));
    return agents.map((agent) {
      final n = stats.agentMatches[agent] ?? 0;
      final rate = stats.agentWinRate[agent];
      final kd = stats.agentKd[agent];
      final usage = stats.agentUsage[agent];
      return [
        GameTerms.localizeAgent(agent, st.locale),
        '$n',
        rate == null
            ? st.t('noData')
            : '${(rate * 100).toStringAsFixed(1)}%',
        kd == null ? st.t('noData') : kd.toStringAsFixed(2),
        usage == null
            ? st.t('noData')
            : '${(usage * 100).toStringAsFixed(1)}%',
      ];
    }).toList();
  }
}

/// 明细表: 首行表头 + 每行数据, 无数据时显示空文案.
/// [onRowTap] 不为空时每行可点 (2.1.2 地图明细点行进详情页).
class _DetailTable extends StatelessWidget {
  final String title;
  final List<String> headers;
  final List<List<String>> rows;
  final String noDataLabel;
  final void Function(int index)? onRowTap;
  const _DetailTable({
    required this.title,
    required this.headers,
    required this.rows,
    required this.noDataLabel,
    this.onRowTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty)
          Text(
            noDataLabel,
            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          )
        else
          Table(
            columnWidths: {
              0: const FlexColumnWidth(2),
              for (var i = 1; i < headers.length; i++)
                i: const FlexColumnWidth(1),
            },
            children: [
              TableRow(
                children: headers
                    .map((h) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            h,
                            style: const TextStyle(
                                fontSize: 11, color: AppTheme.textMuted),
                          ),
                        ))
                    .toList(),
              ),
              ...rows.asMap().entries.map(
                (e) => TableRow(
                  children: e.value
                      .map((c) => GestureDetector(
                            onTap: onRowTap == null
                                ? null
                                : () => onRowTap!(e.key),
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                c,
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500),
                              ),
                            ),
                          ))
                      .toList(),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// AI 复盘区: 事实与建议分两块写清楚; 数据不足时只显示一条说明.
class _AiReviewSection extends StatelessWidget {
  final AiReview review;
  final AppState state;
  const _AiReviewSection({required this.review, required this.state});

  @override
  Widget build(BuildContext context) {
    final st = state;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          st.t('aiReview'),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 4),
        Text(
          st.t('weaponViewReport'),
          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
        const SizedBox(height: 8),
        Text(
          st.t('aiReviewFacts'),
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 4),
        ...review.facts.map((f) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '· ${st.t(f.key, params: f.params)}',
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w500),
              ),
            )),
        if (review.suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            st.t('aiReviewAdvice'),
            style:
                const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          ...review.suggestions.map((s) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '· ${st.t(s.key, params: s.params)}',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500),
                ),
              )),
        ],
      ],
    );
  }
}
