import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import 'match_detail_page.dart';

/// 历史对局: 筛选 (模式/地图/特工) + 每场独立卡片 (地图背景元素、胜负徽章、
/// KDA/ACS/爆头率重点突出), 点击展开动画, 再点进详情.
///
/// 默认读共享 AppState 的对局 (底部导航历史页).
/// v1.4.5: PlayerPage 可传入 matchesOverride + playerLabel, 此时
/// 只显示该页玩家自己的对局 (多页返回时各页历史互不串位), 不读共享档案.
class HistoryPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;

  /// 覆盖显示的对局列表 (为 null 时读共享 AppState.matches).
  final List<MatchSummary>? matchesOverride;

  /// 覆盖显示时的标题 (玩家 Riot ID); 为 null 时显示「历史」.
  final String? playerLabel;

  /// v1.4.6: 这批对局数据的更新时间 (后端 completed_lookups.updated_at);
  /// 为 null 时读共享 AppState.dataUpdatedAt, 再为 null 时不显示该行.
  final DateTime? dataUpdatedAt;

  const HistoryPage({
    super.key,
    required this.state,
    required this.prefs,
    this.matchesOverride,
    this.playerLabel,
    this.dataUpdatedAt,
  });

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  String? _modeFilter;
  String? _mapFilter;
  String? _agentFilter;
  final Set<String> _expanded = {};

  String _fmtDuration(int? ms) {
    if (ms == null) return '—';
    final totalSeconds = ms ~/ 1000;
    return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return '';
    return '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  /// 数据更新时间 (年月日 时:分, 供页顶「数据更新于」行).
  String _fmtDateTime(DateTime? d) {
    if (d == null) return '';
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        // v1.4.6: 有覆盖列表时用它 (某玩家页自己的对局), 否则读共享档案.
        final all = widget.matchesOverride ?? st.matches;
        // v1.4.6: 数据更新时间 — 覆盖列表优先用传入值, 否则读共享档案.
        final updatedAt = widget.dataUpdatedAt ?? st.dataUpdatedAt;
        final modes = <String>{};
        final maps = <String>{};
        final agents = <String>{};
        for (final m in all) {
          if (m.mode != null) modes.add(m.mode!);
          if (m.mapName != null) maps.add(m.mapName!);
          if (m.agentName != null) agents.add(m.agentName!);
        }
        final filtered = all.where((m) {
          if (_modeFilter != null && m.mode != _modeFilter) return false;
          if (_mapFilter != null && m.mapName != _mapFilter) return false;
          if (_agentFilter != null && m.agentName != _agentFilter) return false;
          return true;
        }).toList();
        return Scaffold(
          appBar: AppBar(
              title: Text(widget.playerLabel ?? st.t('history'))),
          body: Column(
            children: [
              if (all.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.pagePadding, vertical: 8),
                  child: Row(
                    children: [
                      _filterChip(st, st.t('allModes'), _modeFilter,
                          modes.toList(), (v) => setState(() => _modeFilter = v)),
                      const SizedBox(width: 8),
                      _filterChip(st, st.t('allMaps'), _mapFilter,
                          maps.toList(), (v) => setState(() => _mapFilter = v)),
                      const SizedBox(width: 8),
                      _filterChip(st, st.t('allAgents'), _agentFilter,
                          agents.toList(), (v) => setState(() => _agentFilter = v)),
                    ],
                  ),
                ),
              // v1.4.6: 数据更新时间 (后端拉取时间); 未知时显示暂无数据.
              if (all.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.pagePadding),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${st.t('dataUpdatedAt')} ${updatedAt != null ? _fmtDateTime(updatedAt) : st.t('noData')}',
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ),
                ),
              Expanded(
                child: st.isLoading && widget.matchesOverride == null
                    ? const PlayerSkeleton()
                    : all.isEmpty
                        ? StateScreen(
                            icon: Icons.sports_esports,
                            title: st.t('emptyMatches'),
                            desc: st.lastError == null
                                ? st.t('noChartData')
                                : st.t('errorTitle'),
                            // 覆盖列表无重试 (数据已随玩家页加载, 无共享查询可重试).
                            actionLabel: widget.matchesOverride == null &&
                                    st.lastError != null
                                ? st.t('retry')
                                : null,
                            onAction: widget.matchesOverride == null &&
                                    st.lastError != null &&
                                    st.lastQueryRiotId != null
                                ? () => st.searchPlayer(st.lastQueryRiotId!,
                                    st.region, widget.prefs)
                                : null,
                          )
                        : filtered.isEmpty
                            ? StateScreen(
                                icon: Icons.filter_list_off,
                                title: st.t('emptyMatches'),
                                desc: st.t('noData'),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.all(
                                    AppTheme.pagePadding),
                                itemCount: filtered.length,
                                itemBuilder: (context, i) =>
                                    _matchCard(context, filtered[i]),
                              ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _filterChip(AppState st, String allLabel, String? current,
      List<String> options, ValueChanged<String?> onChanged) {
    return DropdownButtonHideUnderline(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.border),
        ),
        child: DropdownButton<String?>(
          value: current,
          dropdownColor: AppTheme.card,
          icon: const Icon(Icons.arrow_drop_down,
              color: AppTheme.textSecondary),
          hint: Text(allLabel,
              style:
                  const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
          items: [
            DropdownMenuItem<String?>(
                value: null, child: Text(allLabel)),
            ...options.map((o) =>
                DropdownMenuItem<String?>(value: o, child: Text(o))),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _matchCard(BuildContext context, MatchSummary m) {
    final st = widget.state;
    final expanded = _expanded.contains(m.matchId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: VCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => setState(() {
            if (expanded) {
              _expanded.remove(m.matchId);
            } else {
              _expanded.add(m.matchId);
            }
          }),
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Column(
            children: [
              // 地图图片作为背景元素 (低透明度): 对局自带 mapImage 优先,
              // 否则按地图名查 valorant-api.com splash; 无图时不显示.
              Stack(
                children: [
                  MapSplashBackground(
                    mapName: m.mapName,
                    mapImage: m.mapImage,
                    assets: st.valorantAssets,
                    opacity: 0.25,
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Container(
                          width: 4,
                          height: 52,
                          decoration: BoxDecoration(
                            color: m.won == true
                                ? AppTheme.winGreen
                                : m.won == false
                                    ? AppTheme.lossRed
                                    : AppTheme.textMuted,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 12),
                        AgentAvatar(
                          agentName: m.agentName,
                          imageUrl: m.agentImage,
                          assets: st.valorantAssets,
                          size: 40,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  WinLossBadge(
                                    won: m.won,
                                    winLabel: st.t('win'),
                                    lossLabel: st.t('loss'),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      m.mapName ?? st.t('noData'),
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    m.teamScore != null &&
                                            m.enemyScore != null
                                        ? '${m.teamScore}:${m.enemyScore}'
                                        : '',
                                    style: AppTheme.num(15),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${m.agentName ?? st.t('noData')} · ${m.mode ?? ''} · ${_fmtDate(m.startedAt)} · ${_fmtDuration(m.durationMs)}',
                                style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${m.kills ?? '—'}/${m.deaths ?? '—'}/${m.assists ?? '—'}',
                              style: AppTheme.num(15),
                            ),
                            Text(
                              'K/D ${m.kdRatio?.toStringAsFixed(2) ?? '—'}',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                        Icon(
                          expanded
                              ? Icons.expand_less
                              : Icons.expand_more,
                          color: AppTheme.textMuted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              // 点击展开动画: KDA / ACS / 爆头率重点突出
              AnimatedSize(
                duration: AppTheme.animFast,
                curve: Curves.easeOut,
                child: expanded
                    ? Container(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          children: [
                            const Divider(height: 1),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment:
                                  MainAxisAlignment.spaceAround,
                              children: [
                                _miniStat(st.t('acs'), '${m.acs ?? '—'}'),
                                _miniStat(
                                    st.t('kd'),
                                    m.kdRatio?.toStringAsFixed(2) ??
                                        st.t('noData')),
                                _miniStat(
                                    st.t('headshotRate'),
                                    m.headshotPct != null
                                        ? '${m.headshotPct!.toStringAsFixed(1)}%'
                                        : st.t('noData')),
                                _miniStat(st.t('duration'),
                                    _fmtDuration(m.durationMs)),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => MatchDetailPage(
                                          state: widget.state,
                                          prefs: widget.prefs,
                                          matchId: m.matchId),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.scoreboard, size: 16),
                                label: Text(st.t('matchDetail')),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.valorantRed,
                                  side: const BorderSide(
                                      color: AppTheme.valorantRed),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniStat(String label, String value) {
    return Column(
      children: [
        Text(label,
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        const SizedBox(height: 4),
        Text(value, style: AppTheme.num(15)),
      ],
    );
  }
}
