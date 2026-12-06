import 'package:flutter/material.dart';

import '../l10n/game_terms.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/weapon_icon.dart';

/// 武器数据分析页 (2.1.2).
/// 入口: 分析页特工明细下方的「武器数据分析」卡片.
/// 点进页面后才按需拉取最近 20 场比赛的详情 (逐场拉, 失败跳过),
/// 用每场的玩家武器击杀聚合跨场统计; 复用已缓存的比赛列表,
/// 不动分析页本身.
/// 每武器: 使用场次 (拿到过击杀的场数) / 击杀数 / 使用频率 /
/// 击杀占比 / 排名 / 趋势 (最近一半场次 vs 之前一半).
/// 分类卡片: 步枪 / 狙击枪 / 冲锋枪 / 霰弹枪 / 机枪 / 手枪
/// (近战武器不属于这六类, 只在总排名里出现).
/// 每武器爆头数 / 伤害 / 命中率: Henrik 不提供, 本页不显示、
/// 不推算, 顶部有说明.
class WeaponAnalysisPage extends StatefulWidget {
  final AppState state;
  const WeaponAnalysisPage({super.key, required this.state});

  @override
  State<WeaponAnalysisPage> createState() => _WeaponAnalysisPageState();
}

class _WeaponAnalysisPageState extends State<WeaponAnalysisPage> {
  static const _kMaxMatches = 20;

  bool _loading = true;
  int _loaded = 0;
  int _total = 0;
  List<CrossMatchWeaponStat> _stats = [];
  WeaponCategory? _categoryFilter;

  @override
  void initState() {
    super.initState();
    _aggregate();
  }

  Future<void> _aggregate() async {
    final st = widget.state;
    final puuid = st.profile?.puuid ?? '';
    final name = st.profile?.name ?? '';
    final tag = st.profile?.tag ?? '';
    final targets = st.matches.take(_kMaxMatches).toList();
    setState(() {
      _loading = true;
      _total = targets.length;
      _loaded = 0;
    });
    final perMatch = <List<WeaponKillStat>>[];
    for (final m in targets) {
      MatchDetail? detail;
      try {
        detail = await st.fetchMatchDetail(m.matchId);
      } catch (_) {
        detail = null;
      }
      if (!mounted) return;
      if (detail != null) {
        MatchPlayer? me;
        for (final p in detail.allPlayers) {
          if ((puuid.isNotEmpty && p.puuid == puuid) ||
              (p.name == name && p.tag == tag)) {
            me = p;
            break;
          }
        }
        if (me != null) {
          perMatch.add(playerWeaponKills(detail.kills, me));
        }
      }
      setState(() => _loaded++);
    }
    if (!mounted) return;
    setState(() {
      _stats = aggregateCrossMatchWeapons(perMatch);
      _loading = false;
    });
  }

  String _categoryKey(WeaponCategory c) {
    switch (c) {
      case WeaponCategory.rifle:
        return 'weaponCategoryRifle';
      case WeaponCategory.sniper:
        return 'weaponCategorySniper';
      case WeaponCategory.smg:
        return 'weaponCategorySmg';
      case WeaponCategory.shotgun:
        return 'weaponCategoryShotgun';
      case WeaponCategory.heavy:
        return 'weaponCategoryHeavy';
      case WeaponCategory.sidearm:
        return 'weaponCategoryPistol';
      case WeaponCategory.melee:
        return 'weapon';
    }
  }

  List<CrossMatchWeaponStat> get _visible => _categoryFilter == null
      ? _stats
      : _stats.where((s) => s.category == _categoryFilter).toList();

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        final width = MediaQuery.of(context).size.width;
        final isDesktop = width > 1024;
        final categories = [
          WeaponCategory.rifle,
          WeaponCategory.sniper,
          WeaponCategory.smg,
          WeaponCategory.shotgun,
          WeaponCategory.heavy,
          WeaponCategory.sidearm,
        ];
        return Scaffold(
          appBar: AppBar(title: Text(st.t('weaponAnalysis'))),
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
                    Text(
                      st.t('weaponNoHeadshotNote'),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    if (_loading)
                      VCard(
                        child: Text(
                          '${st.t('weaponLoading')} ($_loaded/$_total)',
                          style: const TextStyle(
                              fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      )
                    else if (_stats.isEmpty)
                      VCard(
                        child: Text(
                          st.t('weaponNoData'),
                          style: const TextStyle(
                              fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      )
                    else ...[
                      Text(
                        st.t('weaponAggregated', params: {
                          'n': '$_loaded',
                          'total': '$_total',
                        }),
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                      const SizedBox(height: 12),
                      // 分类卡片.
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 2.6,
                        ),
                        itemCount: categories.length,
                        itemBuilder: (context, i) {
                          final c = categories[i];
                          final inCat = _stats
                              .where((s) => s.category == c)
                              .toList();
                          final kills = inCat.fold<int>(
                              0, (sum, s) => sum + s.kills);
                          final selected = _categoryFilter == c;
                          return VCard(
                            onTap: () => setState(() {
                              _categoryFilter = selected ? null : c;
                            }),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  st.t(_categoryKey(c)),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w400,
                                    color: selected
                                        ? AppTheme.ctaRed
                                        : AppTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${st.t('kills')}: $kills · '
                                  '${inCat.length} ${st.t('weapon')}',
                                  style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      // 总排名表.
                      VCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _categoryFilter == null
                                        ? st.t('weaponAnalysis')
                                        : st.t(_categoryKey(
                                            _categoryFilter!)),
                                    style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w400),
                                  ),
                                ),
                                if (_categoryFilter != null)
                                  TextButton(
                                    onPressed: () => setState(
                                        () => _categoryFilter = null),
                                    child: Text(st.t('clearFilters')),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            if (_visible.isEmpty)
                              Text(
                                st.t('weaponNoData'),
                                style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary),
                              )
                            else
                              Table(
                                columnWidths: const {
                                  0: FlexColumnWidth(0.5),
                                  1: FlexColumnWidth(2.4),
                                  2: FlexColumnWidth(1),
                                  3: FlexColumnWidth(1),
                                  4: FlexColumnWidth(1),
                                  5: FlexColumnWidth(1),
                                },
                                children: [
                                  TableRow(
                                    children: [
                                      _th('#'),
                                      _th(st.t('weapon')),
                                      _th(st.t('weaponUsage')),
                                      _th(st.t('kills')),
                                      _th(st.t('weaponKillShare')),
                                      _th(st.t('weaponTrend')),
                                    ],
                                  ),
                                  ..._visible.asMap().entries.map((e) {
                                    final rank = _stats.indexOf(e.value) + 1;
                                    final s = e.value;
                                    final trendKey = s.trend == 'up'
                                        ? 'weaponTrendUp'
                                        : s.trend == 'down'
                                            ? 'weaponTrendDown'
                                            : 'weaponTrendStable';
                                    return TableRow(
                                      children: [
                                        _td('$rank'),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                              vertical: 4),
                                          child: Row(
                                            children: [
                                              WeaponIcon(
                                                weaponName: s.canonicalId,
                                                iconUrl: s.iconUrl,
                                                width: 48,
                                                height: 18,
                                              ),
                                              const SizedBox(width: 6),
                                              Expanded(
                                                child: Text(
                                                  GameTerms.localizeWeapon(
                                                      s.canonicalId,
                                                      st.locale),
                                                  style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w400),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        _td(
                                            '${s.matchesUsed} (${(s.usageFrequency * 100).toStringAsFixed(0)}%)'),
                                        _td('${s.kills}'),
                                        _td(
                                            '${(s.killShare * 100).toStringAsFixed(1)}%'),
                                        _td(st.t(trendKey)),
                                      ],
                                    );
                                  }),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ],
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

  Widget _th(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(text,
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
      );

  Widget _td(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(text,
            style:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
      );
}
