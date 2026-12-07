// 正在对局中 (Live Match, 2.1.3): 对局内玩家详情页.
// 数据分区独立加载: 基础信息先出, 再段位、再近期战绩.
// 每个分区都标注来源 (Henrik 历史 / 本地缓存) 与更新时间;
// 缺失显示暂无数据, 绝不把历史平均当实时数据、估算当真实数据、
// 缺失当 0. 窗口 5/10/20 场可切换, 20 场需要时再拉第 2 页.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/game_terms.dart';
import '../services/live_match_models.dart';
import '../services/models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../state/live_match_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import '../widgets/rank_icon.dart';

class LiveMatchPlayerPage extends StatefulWidget {
  final AppState appState;
  final LiveMatchState liveState;
  final LiveMatchPlayer player;
  final SharedPreferences prefs;
  const LiveMatchPlayerPage({
    super.key,
    required this.appState,
    required this.liveState,
    required this.player,
    required this.prefs,
  });

  @override
  State<LiveMatchPlayerPage> createState() => _LiveMatchPlayerPageState();
}

class _LiveMatchPlayerPageState extends State<LiveMatchPlayerPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.liveState.loadPlayerDetail(widget.player);
    });
  }

  String _fmtTime(DateTime? d, AppState st) {
    if (d == null) return st.t('noData');
    final s = toShanghai(d);
    final y = s.year.toString().padLeft(4, '0');
    final m = s.month.toString().padLeft(2, '0');
    final day = s.day.toString().padLeft(2, '0');
    final h = s.hour.toString().padLeft(2, '0');
    final min = s.minute.toString().padLeft(2, '0');
    return '$y-$m-$day $h:$min';
  }

  String _num(double? v, {int digits = 2}) =>
      v == null ? '—' : v.toStringAsFixed(digits);

  @override
  Widget build(BuildContext context) {
    final st = widget.appState;
    final lm = widget.liveState;
    final p = widget.player;
    final title = p.nameHidden ? st.t('lmHiddenName') : p.displayName;
    return AnimatedBuilder(
      animation: lm,
      builder: (context, _) {
        final detail = lm.detailFor(p);
        return Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _header(st, p),
                const SizedBox(height: 12),
                _basicSection(st, detail),
                const SizedBox(height: 12),
                _rankSection(st, detail),
                const SizedBox(height: 12),
                _recentSection(st, lm, p, detail),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(AppState st, LiveMatchPlayer p) {
    return VCard(
      child: Row(
        children: [
          AgentAvatar(
            agentName: p.agent,
            assets: st.valorantAssets,
            size: 56,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        p.nameHidden ? st.t('lmHiddenName') : p.displayName,
                        style: AppTheme.num(17, w: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (p.isSelf) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.ctaRed.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(st.t('lmSelf'),
                            style: const TextStyle(
                                fontSize: 11, color: AppTheme.ctaRed)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  p.agent ?? st.t('noData'),
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.textSecondary),
                ),
                // 快照实时数据 (来源: 本地实时), 缺失即暂无数据.
                if (p.rank != null ||
                    p.kd != null ||
                    p.winRate != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (p.rank != null) p.rank!,
                      if (p.kd != null)
                        '${st.t('kd')} ${_num(p.kd)}',
                      if (p.winRate != null)
                        '${st.t('winRate')} ${_num(p.winRate, digits: 1)}%',
                    ].join(' · '),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  Text(st.t('lmSrcRealtime'),
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textMuted)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(AppState st, String title,
      PlayerDetailSection section) {
    return Row(
      children: [
        Expanded(
          child: Text(title,
              style:
                  const TextStyle(fontSize: 15, color: AppTheme.textPrimary)),
        ),
        Text(
          '${st.t(section.source.labelKey)} · ${st.t('lmUpdatedAt', params: {'time': _fmtTime(section.updatedAt, st)})}',
          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
      ],
    );
  }

  Widget _sectionBody<T>(AppState st, PlayerDetailSection<T> section,
      Widget Function(T value) loaded, VoidCallback onRetry) {
    switch (section.state) {
      case PlayerSectionState.loading:
      case PlayerSectionState.idle:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(st.t('lmLoading'),
                  style: const TextStyle(color: AppTheme.textSecondary)),
            ],
          ),
        );
      case PlayerSectionState.unavailable:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            st.t(section.reasonKey ?? 'lmUnresolvable'),
            style:
                const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
        );
      case PlayerSectionState.error:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                st.t(section.reasonKey ?? 'lmErrHenrik'),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary),
              ),
              if (section.reasonDetail != null &&
                  section.reasonDetail!.isNotEmpty)
                Text(section.reasonDetail!,
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textMuted)),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: onRetry,
                child: Text(st.t('retry')),
              ),
            ],
          ),
        );
      case PlayerSectionState.loaded:
        return loaded(section.value as T);
    }
  }

  Widget _basicSection(AppState st, PlayerDetailData? detail) {
    final section = detail?.basic ??
        const PlayerDetailSection<PlayerProfile>();
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(st, st.t('lmBasicInfo'), section),
          const SizedBox(height: 8),
          _sectionBody<PlayerProfile>(st, section, (prof) {
            return Column(
              children: [
                _kvRow(st.t('lmAccountLevel'),
                    prof.accountLevel?.toString() ?? st.t('noData')),
                _kvRow('Riot ID', prof.riotId),
              ],
            );
          }, () => widget.liveState.loadPlayerDetail(widget.player)),
        ],
      ),
    );
  }

  Widget _rankSection(AppState st, PlayerDetailData? detail) {
    final section =
        detail?.rank ?? const PlayerDetailSection<PlayerProfile>();
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(st, st.t('rank'), section),
          const SizedBox(height: 8),
          _sectionBody<PlayerProfile>(st, section, (prof) {
            final tierName = GameTerms.localizeRank(
                    tier: prof.currentTier, locale: st.locale) ??
                (prof.currentTierName ?? st.t('noData'));
            final peakName = prof.peakTier == null || prof.peakTier == 0
                ? null
                : (GameTerms.localizeRank(
                        tier: prof.peakTier, locale: st.locale) ??
                    prof.peakTierName);
            return Column(
              children: [
                Row(
                  children: [
                    RankTierIcon(tier: prof.currentTier, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            prof.mmrLoaded && prof.currentTier == 0
                                ? st.t('unranked')
                                : tierName,
                            style: const TextStyle(
                                fontSize: 16, color: AppTheme.textPrimary),
                          ),
                          if (prof.rankingInTier != null)
                            Text('${prof.rankingInTier} RR',
                                style: const TextStyle(
                                    fontSize: 13,
                                    color: AppTheme.textSecondary)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _kvRow(st.t('lmPeakRank'), peakName ?? st.t('noData')),
                if (!prof.mmrLoaded)
                  Text(st.t('noData'),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
              ],
            );
          }, () => widget.liveState.loadPlayerDetail(widget.player)),
        ],
      ),
    );
  }

  Widget _recentSection(AppState st, LiveMatchState lm, LiveMatchPlayer p,
      PlayerDetailData? detail) {
    final section = detail?.recent ??
        const PlayerDetailSection<PlayerRecentStats>();
    final window = detail?.window ?? 10;
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionTitle(
              st,
              st.t('recentMatchesWindow',
                  params: {'n': '$window'}),
              section),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final w in [5, 10, 20])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(st.t(
                        w == 5 ? 'lmLast5' : w == 10 ? 'lmLast10' : 'lmLast20')),
                    selected: window == w,
                    onSelected: (_) =>
                        lm.setDetailWindow(p, w),
                    selectedColor: AppTheme.ctaRed,
                    backgroundColor: AppTheme.card,
                    labelStyle: TextStyle(
                      color: window == w
                          ? Colors.white
                          : AppTheme.textSecondary,
                    ),
                    side: const BorderSide(color: AppTheme.border),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _sectionBody<PlayerRecentStats>(st, section, (recent) {
            final agg = recent.windowAggregate(window);
            final matches = recent.windowMatches(window);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _statGrid(st, agg, matches.length),
                const SizedBox(height: 12),
                Text(st.t('lmMostPlayedAgents'),
                    style: const TextStyle(
                        fontSize: 14, color: AppTheme.textPrimary)),
                const SizedBox(height: 4),
                ..._topAgents(st, agg),
                const SizedBox(height: 12),
                Text(st.t('lmMapPerformance'),
                    style: const TextStyle(
                        fontSize: 14, color: AppTheme.textPrimary)),
                const SizedBox(height: 4),
                ..._mapRows(st, agg),
                const SizedBox(height: 12),
                for (final m in matches) _matchRow(st, m),
                if (matches.isEmpty)
                  Text(st.t('noData'),
                      style: const TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary)),
              ],
            );
          }, () => widget.liveState.loadPlayerDetail(widget.player)),
        ],
      ),
    );
  }

  Widget _statGrid(AppState st, PlayerStats agg, int count) {
    Widget cell(String label, String value) {
      return Expanded(
        child: Column(
          children: [
            Text(value,
                style: AppTheme.num(16, w: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.textSecondary)),
          ],
        ),
      );
    }

    final kda = agg.avgKills != null && agg.avgDeaths != null
        ? '${_num(agg.avgKills, digits: 1)} / ${_num(agg.avgDeaths, digits: 1)} / ${_num(agg.avgAssists, digits: 1)}'
        : '—';
    return Column(
      children: [
        Row(
          children: [
            cell(st.t('winRate'),
                agg.winRate == null ? '—' : '${(agg.winRate! * 100).toStringAsFixed(1)}%'),
            cell(st.t('kd'), _num(agg.avgKd)),
            cell(st.t('acs'), agg.avgAcs == null ? '—' : '${agg.avgAcs!.round()}'),
            cell(st.t('headshotRate'),
                agg.headshotPct == null ? '—' : '${agg.headshotPct!.toStringAsFixed(1)}%'),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            cell('K/D/A', kda),
            cell(st.t('lmMatchesCount', params: {'n': '$count'}), '$count'),
            const Expanded(child: SizedBox()),
            const Expanded(child: SizedBox()),
          ],
        ),
      ],
    );
  }

  List<Widget> _topAgents(AppState st, PlayerStats agg) {
    final entries = agg.agentMatches.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (entries.isEmpty) {
      return [
        Text(st.t('noData'),
            style:
                const TextStyle(fontSize: 13, color: AppTheme.textSecondary))
      ];
    }
    return entries.take(3).map((e) {
      final wr = agg.agentWinRate[e.key];
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          '${e.key} · ${st.t('lmMatchesCount', params: {'n': '${e.value}'})}'
          '${wr == null ? '' : ' · ${st.t('winRate')} ${(wr * 100).toStringAsFixed(1)}%'}',
          style:
              const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
        ),
      );
    }).toList();
  }

  List<Widget> _mapRows(AppState st, PlayerStats agg) {
    final entries = agg.mapMatches.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (entries.isEmpty) {
      return [
        Text(st.t('noData'),
            style:
                const TextStyle(fontSize: 13, color: AppTheme.textSecondary))
      ];
    }
    return entries.map((e) {
      final wr = agg.mapWinRate[e.key];
      final wins = agg.mapWins[e.key] ?? 0;
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          '${e.key} · ${st.t('lmMatchesCount', params: {'n': '${e.value}'})} · ${st.t('wins')} $wins'
          '${wr == null ? '' : ' · ${st.t('winRate')} ${(wr * 100).toStringAsFixed(1)}%'}',
          style:
              const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
        ),
      );
    }).toList();
  }

  Widget _matchRow(AppState st, MatchSummary m) {
    final kda =
        '${m.kills ?? '—'}/${m.deaths ?? '—'}/${m.assists ?? '—'}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          WinLossBadge(
            won: m.won,
            winLabel: st.t('win'),
            lossLabel: st.t('loss'),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${m.mapName ?? st.t('noData')} · ${m.agentName ?? ''}',
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.textPrimary),
                ),
                Text(
                  'K/D/A $kda · ACS ${m.acs ?? '—'}',
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          Text(
            m.startedAt != null
                ? _fmtTime(m.startedAt, st)
                : '',
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _kvRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style:
                  const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.right,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textPrimary)),
          ),
        ],
      ),
    );
  }
}
