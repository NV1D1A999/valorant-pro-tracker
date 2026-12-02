import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'player_page.dart';

/// 单局详情: 专业电竞记分板设计.
/// 红 = 进攻方, 绿 = 防守方 (用户确认, 不是红蓝).
/// 双方共 10 名玩家 (5v5), MVP 特殊标识, 点击玩家进其个人资料.
/// 胜负用文字徽章 + 图标, 不单靠颜色 (避免与队伍红/绿混淆).
class MatchDetailPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final String matchId;
  const MatchDetailPage({
    super.key,
    required this.state,
    required this.prefs,
    required this.matchId,
  });

  @override
  State<MatchDetailPage> createState() => _MatchDetailPageState();
}

class _MatchDetailPageState extends State<MatchDetailPage> {
  MatchDetail? _detail;
  HenrikException? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.state.fetchMatchDetail(widget.matchId);
      if (mounted) setState(() => _detail = d);
    } on HenrikException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _fmtDuration(int? ms) {
    if (ms == null) return '—';
    final totalSeconds = ms ~/ 1000;
    return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final width = MediaQuery.of(context).size.width;
    final sideBySide = width > 600;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('matchDetail'))),
      body: AnimatedBuilder(
        animation: st,
        builder: (context, _) {
          if (_loading) return const PlayerSkeleton();
          if (_error != null) {
            return StateScreen(
              icon: _error!.kind == HenrikErrorKind.rateLimited
                  ? Icons.timer_off_outlined
                  : Icons.error_outline,
              title: _error!.kind == HenrikErrorKind.rateLimited
                  ? st.t('rateLimited')
                  : st.t('errorTitle'),
              desc: _error!.kind == HenrikErrorKind.rateLimited &&
                      _error!.retryAfterSeconds != null
                  ? st.t('retryAfterSeconds',
                      params: {'s': '${_error!.retryAfterSeconds}'})
                  : _error!.message,
              actionLabel: st.t('retry'),
              onAction: _load,
            );
          }
          final d = _detail!;
          // 比分 = 回合胜场 (红队/蓝队 rounds_won); 无数据时显示 —, 不用击杀数冒充比分.
          final attackScore = d.roundsAttackWon;
          final defenseScore = d.roundsDefenseWon;
          final me = d.allPlayers
              .where((p) => p.isCurrentUser)
              .cast<MatchPlayer?>()
              .firstWhere((p) => p != null, orElse: () => null);
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 记分板头: 地图 / 模式 / 时长 / 总击杀
                VCard(
                  accentTop: true,
                  child: Column(
                    children: [
                      Text(
                        d.mapName ?? st.t('noData'),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${d.mode ?? ''} · ${_fmtDuration(d.durationMs)}',
                        style: const TextStyle(
                            color: AppTheme.textSecondary, fontSize: 13),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _teamScoreBox(
                              st.t('attack'), attackScore, AppTheme.attackRed),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            child: Text(':',
                                style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.textMuted)),
                          ),
                          _teamScoreBox(st.t('defense'), defenseScore,
                              AppTheme.defenseGreen),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        st.t('redAttackGreenDefense'),
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  st.t('tapPlayerTip'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textMuted),
                ),
                const SizedBox(height: 12),
                if (sideBySide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                          child: _teamColumn(
                              st, d.attackers, st.t('attack'),
                              AppTheme.attackRed)),
                      const SizedBox(width: 12),
                      Expanded(
                          child: _teamColumn(
                              st, d.defenders, st.t('defense'),
                              AppTheme.defenseGreen)),
                    ],
                  )
                else ...[
                  _teamColumn(st, d.attackers, st.t('attack'),
                      AppTheme.attackRed),
                  const SizedBox(height: 12),
                  _teamColumn(st, d.defenders, st.t('defense'),
                      AppTheme.defenseGreen),
                ],
                // 命中分布 (当前玩家的真实 shots 数据; 无则空状态)
                if (me != null) ...[
                  const SizedBox(height: 12),
                  VCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          st.t('hitDistribution'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Builder(builder: (_) {
                          final total = (me.headShots ?? 0) +
                              (me.bodyShots ?? 0) +
                              (me.legShots ?? 0);
                          if (total == 0) {
                            return HitDistribution(
                              headPct: null,
                              bodyPct: null,
                              legPct: null,
                              headLabel: st.t('head'),
                              bodyLabel: st.t('body'),
                              legsLabel: st.t('legs'),
                              noDataLabel: st.t('noData'),
                            );
                          }
                          return HitDistribution(
                            headPct: (me.headShots ?? 0) / total * 100,
                            bodyPct: (me.bodyShots ?? 0) / total * 100,
                            legPct: (me.legShots ?? 0) / total * 100,
                            headLabel: st.t('head'),
                            bodyLabel: st.t('body'),
                            legsLabel: st.t('legs'),
                            noDataLabel: st.t('noData'),
                          );
                        }),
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
          );
        },
      ),
    );
  }

  Widget _teamScoreBox(String label, int? score, Color color) {
    return Column(
      children: [
        Text(label,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w700, color: color)),
        Text('${score ?? '—'}', style: AppTheme.num(28)),
      ],
    );
  }

  Widget _teamColumn(
      AppState st, List<MatchPlayer> players, String title, Color color) {
    final sorted = [...players]
      ..sort((a, b) => (b.acs ?? -1).compareTo(a.acs ?? -1));
    return VCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                  width: 8, height: 8,
                  decoration: BoxDecoration(
                      color: color, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(
                '$title · ${players.length}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // 表头
          _playerHeaderRow(st),
          const Divider(height: 12),
          ...sorted.map((p) => _playerRow(context, st, p)),
        ],
      ),
    );
  }

  Widget _playerHeaderRow(AppState st) {
    const style = TextStyle(fontSize: 10, color: AppTheme.textMuted);
    return Row(
      children: [
        const SizedBox(width: 40),
        Expanded(child: Text(st.t('playerHome'), style: style)),
        SizedBox(width: 52, child: Text(st.t('acs'), style: style, textAlign: TextAlign.right)),
        SizedBox(width: 62, child: Text(st.t('kd'), style: style, textAlign: TextAlign.right)),
        SizedBox(width: 52, child: Text(st.t('headshotRate'), style: style, textAlign: TextAlign.right)),
      ],
    );
  }

  Widget _playerRow(BuildContext context, AppState st, MatchPlayer p) {
    return InkWell(
      onTap: () async {
        // 点击玩家进其个人资料: 查该 Riot ID.
        final ok = await st.searchPlayer(p.riotId, st.region, widget.prefs);
        if (!context.mounted) return;
        if (ok) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PlayerPage(state: st, prefs: widget.prefs),
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(st.t('notFound'))),
          );
        }
      },
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: p.isCurrentUser
            ? BoxDecoration(
                color: AppTheme.valorantRed.withOpacity(0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: AppTheme.valorantRed.withOpacity(0.4)),
              )
            : null,
        child: Row(
          children: [
            // 特工头像 (首字母占位; 真实特工图待 content 接口接入)
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: AppTheme.bgSecondary,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              alignment: Alignment.center,
              child: Text(
                (p.agentName ?? '?').isNotEmpty
                    ? (p.agentName ?? '?')[0].toUpperCase()
                    : '?',
                style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: AppTheme.valorantRed),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p.name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: p.isCurrentUser
                                ? FontWeight.w900
                                : FontWeight.w600,
                            color: AppTheme.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (p.isMvp) ...[
                        const SizedBox(width: 6),
                        MvpBadge(label: st.t('mvp')),
                      ],
                    ],
                  ),
                  Text(
                    '${p.agentName ?? st.t('noData')} · ${p.kills ?? '—'}/${p.deaths ?? '—'}/${p.assists ?? '—'}',
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textSecondary),
                  ),
                  if (p.economySpent != null)
                    Text(
                      '${st.t('economy')}: ${p.economySpent}',
                      style: const TextStyle(
                          fontSize: 10, color: AppTheme.textMuted),
                    ),
                ],
              ),
            ),
            SizedBox(
              width: 52,
              child: Text('${p.acs ?? '—'}',
                  textAlign: TextAlign.right, style: AppTheme.num(13)),
            ),
            SizedBox(
              width: 62,
              child: Text(
                p.kd?.toStringAsFixed(2) ?? '—',
                textAlign: TextAlign.right,
                style: AppTheme.num(13),
              ),
            ),
            SizedBox(
              width: 52,
              child: Text(
                p.headshotPct != null
                    ? '${p.headshotPct!.toStringAsFixed(0)}%'
                    : '—',
                textAlign: TextAlign.right,
                style: AppTheme.num(13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
