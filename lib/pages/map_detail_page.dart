import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/game_terms.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'match_detail_page.dart';
import 'tactics_page.dart';

/// 单地图详情页 (2.1.2).
/// 入口: 分析页「每地图明细」表点任意地图行.
/// 内容: 场次/胜负/胜率、进攻胜率/防守胜率、每特工使用次数与
/// 地图胜率、最近比赛、筛选、直达战术地图.
/// 攻防胜率: 点进页面后按需拉取该地图最近 20 场的详情,
/// 用回合数据 (attackDefenseSplit) 推导; 加时回合 (25 回合起)
/// 不计入. 逐场拉, 失败的场跳过并在页面上标已加载场次.
/// 筛选「历史全部」= 本机已加载的全部比赛 (AppState 只有已加载
/// 的比赛, 不是完整生涯), 页面上有说明.
class MapDetailPage extends StatefulWidget {
  final AppState state;
  final String mapName; // 规范英文地图名 (如 'Bind')
  const MapDetailPage({super.key, required this.state, required this.mapName});

  @override
  State<MapDetailPage> createState() => _MapDetailPageState();
}

enum _MapFilter { all, last10, last20, season, history }

class _MapDetailPageState extends State<MapDetailPage> {
  _MapFilter _filter = _MapFilter.all;

  // 攻防 (按需加载).
  bool _loading = false;
  AttackDefenseSplit? _split;
  int _loaded = 0;
  int _total = 0;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _loadAttackDefense();
  }

  List<MatchSummary> get _mapMatches => widget.state.matches
      .where((m) => m.mapName == widget.mapName)
      .toList();

  List<MatchSummary> get _filtered {
    final all = _mapMatches;
    switch (_filter) {
      case _MapFilter.all:
      case _MapFilter.history:
        return all;
      case _MapFilter.last10:
        return all.take(10).toList();
      case _MapFilter.last20:
        return all.take(20).toList();
      case _MapFilter.season:
        final acts = widget.state.seasonTable.acts;
        if (acts.isEmpty) return all;
        final current = acts.last;
        return all.where((m) {
          final attr = widget.state.seasonTable.seasonOf(m.startedAt);
          return attr.isCertain && attr.act == current;
        }).toList();
    }
  }

  (int wins, int losses, int decided) _wl(List<MatchSummary> list) {
    var wins = 0;
    var losses = 0;
    var decided = 0;
    for (final m in list) {
      if (m.isTeamMode && m.won != null) {
        decided++;
        if (m.won == true) {
          wins++;
        } else {
          losses++;
        }
      }
    }
    return (wins, losses, decided);
  }

  Future<void> _loadAttackDefense() async {
    if (_loading) return;
    final st = widget.state;
    final puuid = st.profile?.puuid ?? '';
    final name = st.profile?.name ?? '';
    final tag = st.profile?.tag ?? '';
    final targets = _mapMatches.take(20).toList();
    setState(() {
      _loading = true;
      _total = targets.length;
      _loaded = 0;
      _failed = false;
      _split = null;
    });
    var attackRounds = 0;
    var attackWon = 0;
    var defenseRounds = 0;
    var defenseWon = 0;
    var ok = 0;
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
          final split = attackDefenseSplit(detail.rounds, me.teamId);
          attackRounds += split.attackRounds;
          attackWon += split.attackWon;
          defenseRounds += split.defenseRounds;
          defenseWon += split.defenseWon;
          ok++;
        }
      }
      setState(() => _loaded++);
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = ok == 0;
      _split = ok > 0
          ? AttackDefenseSplit(
              attackRounds: attackRounds,
              attackWon: attackWon,
              defenseRounds: defenseRounds,
              defenseWon: defenseWon,
            )
          : null;
    });
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return '';
    final s = toShanghai(d);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(s.month)}-${two(s.day)} ${two(s.hour)}:${two(s.minute)}';
  }

  void _openMatch(MatchSummary m) async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final st = widget.state;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MatchDetailPage(
          state: st,
          prefs: prefs,
          matchId: m.matchId,
          currentName: st.profile?.name,
          currentTag: st.profile?.tag,
        ),
      ),
    );
  }

  void _openTactics() {
    // 按本图预选进入战术地图页 (initialMapUuid, 找不到则不过滤).
    String? mapUuid;
    for (final m in widget.state.tacticsAssets.maps) {
      if (m.displayName == widget.mapName) {
        mapUuid = m.uuid;
        break;
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TacticsPage(
          state: widget.state,
          initialMapUuid: mapUuid,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        final filtered = _filtered;
        final (wins, losses, decided) = _wl(filtered);
        final winRate = decided > 0 ? wins / decided : null;
        final agents = agentWinRates(filtered);
        final width = MediaQuery.of(context).size.width;
        final isDesktop = width > 1024;
        final mapLabel = GameTerms.localizeMap(widget.mapName, st.locale);
        return Scaffold(
          appBar: AppBar(title: Text(mapLabel)),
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
                    // 筛选.
                    Wrap(
                      spacing: 8,
                      children: [
                        _chip(st.t('mapDetailFilterAll'), _MapFilter.all),
                        _chip(st.t('mapDetailFilter10'), _MapFilter.last10),
                        _chip(st.t('mapDetailFilter20'), _MapFilter.last20),
                        _chip(st.t('mapDetailFilterSeason'),
                            _MapFilter.season),
                        _chip(st.t('mapDetailFilterHistory'),
                            _MapFilter.history),
                      ],
                    ),
                    if (_filter == _MapFilter.history)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          st.t('mapDetailHistoryNote'),
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ),
                    const SizedBox(height: 12),
                    // 总览: 场次/胜负/胜率.
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            mapLabel,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 24,
                            runSpacing: 8,
                            children: [
                              _metric(st.t('totalMatches'),
                                  '${filtered.length}'),
                              _metric(st.t('wins'), '$wins'),
                              _metric(st.t('losses'), '$losses'),
                              _metric(
                                  st.t('winRate'),
                                  winRate == null
                                      ? st.t('noData')
                                      : '${(winRate * 100).toStringAsFixed(1)}%'),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '${st.t('mapDetailAttackWinRate')} / '
                            '${st.t('mapDetailDefenseWinRate')}',
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 4),
                          if (_loading)
                            Text(
                              '${st.t('mapDetailLoading')} ($_loaded/$_total)',
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            )
                          else if (_failed || _split == null)
                            Text(
                              st.t('mapDetailNoRounds'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            )
                          else
                            Text(
                              '${st.t('attack')}: ${_split!.attackWon}/${_split!.attackRounds} '
                              '(${_split!.attackRounds > 0 ? (_split!.attackWon / _split!.attackRounds * 100).toStringAsFixed(1) : '—'}%) · '
                              '${st.t('defense')}: ${_split!.defenseWon}/${_split!.defenseRounds} '
                              '(${_split!.defenseRounds > 0 ? (_split!.defenseWon / _split!.defenseRounds * 100).toStringAsFixed(1) : '—'}%)',
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500),
                            ),
                          if (!_loading && _split != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                st.t('mapDetailPartial', params: {
                                  'loaded': '$_loaded',
                                  'total': '$_total',
                                }),
                                style: const TextStyle(
                                    fontSize: 11, color: AppTheme.textMuted),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              st.t('mapDetailAttackDefenseNote'),
                              style: const TextStyle(
                                  fontSize: 11, color: AppTheme.textMuted),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: _openTactics,
                              child: Text(st.t('mapDetailTactics')),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 每特工表现.
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('mapDetailAgents'),
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 8),
                          if (agents.isEmpty)
                            Text(
                              st.t('noData'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            )
                          else
                            Table(
                              columnWidths: const {
                                0: FlexColumnWidth(2),
                                1: FlexColumnWidth(1),
                                2: FlexColumnWidth(1),
                              },
                              children: [
                                TableRow(
                                  children: [
                                    _th(st.t('agent')),
                                    _th(st.t('totalMatches')),
                                    _th(st.t('winRate')),
                                  ],
                                ),
                                ...agents.map((a) => TableRow(
                                      children: [
                                        _td(GameTerms.localizeAgent(
                                            a.agent, st.locale)),
                                        _td('${a.matches}'),
                                        _td(a.winRate == null
                                            ? st.t('noData')
                                            : '${(a.winRate! * 100).toStringAsFixed(1)}%'),
                                      ],
                                    )),
                              ],
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 最近比赛.
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('mapDetailRecent'),
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                          const SizedBox(height: 8),
                          if (filtered.isEmpty)
                            Text(
                              st.t('mapDetailNoMatches'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            )
                          else
                            ...filtered.take(10).map((m) => InkWell(
                                  onTap: () => _openMatch(m),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 6),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 86,
                                          child: Text(
                                            _fmtDate(m.startedAt),
                                            style: const TextStyle(
                                                fontSize: 12,
                                                color:
                                                    AppTheme.textSecondary),
                                          ),
                                        ),
                                        Expanded(
                                          child: Text(
                                            GameTerms.localizeAgent(
                                                m.agentName ?? '', st.locale),
                                            style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w500),
                                          ),
                                        ),
                                        Text(
                                          '${m.teamScore ?? '—'} - ${m.enemyScore ?? '—'}',
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500),
                                        ),
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: 52,
                                          child: Text(
                                            m.won == null
                                                ? st.t('noData')
                                                : m.won == true
                                                    ? st.t('win')
                                                    : st.t('loss'),
                                            textAlign: TextAlign.right,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w500,
                                              color: m.won == null
                                                  ? AppTheme.textSecondary
                                                  : m.won == true
                                                      ? AppTheme.winGreen
                                                      : AppTheme.lossRed,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: 44,
                                          child: Text(
                                            m.kdRatio == null
                                                ? '—'
                                                : m.kdRatio!
                                                    .toStringAsFixed(2),
                                            textAlign: TextAlign.right,
                                            style: const TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w500),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )),
                        ],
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

  Widget _chip(String label, _MapFilter f) => ChoiceChip(
        label: Text(label),
        selected: _filter == f,
        onSelected: (_) => setState(() => _filter = f),
      );

  Widget _metric(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textMuted)),
          Text(value,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w500)),
        ],
      );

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
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
      );
}
