import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/kill_timeline.dart';
import 'player_page.dart';

/// 单局详情: 专业电竞记分板设计.
/// 红 = 进攻方, 绿 = 防守方 (用户确认, 不是红蓝).
/// 按实际 team 分组渲染, 非 5v5 模式按实际人数, 不强制 5v5.
/// ACS = 总战斗分 / 回合数 (v1.4.4 修正, 之前误把 score 总分当 ACS).
/// 特工图取 assets.agent.small, 头像取 assets.card.small.
/// 伤害优先用 rounds[] damage_events 求和 (口径说明见 match_stats).
class MatchDetailPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final String matchId;

  /// v1.4.8 (跳转链路修复): 该场比赛属于哪位玩家 (name/tag),
  /// 供「本人」高亮与个人总览判定; 不传时回退共享档案, 两者都
  /// 没有时不标记任何人为本人, 详情照常返回.
  final String? currentName;
  final String? currentTag;

  const MatchDetailPage({
    super.key,
    required this.state,
    required this.prefs,
    required this.matchId,
    this.currentName,
    this.currentTag,
  });

  @override
  State<MatchDetailPage> createState() => _MatchDetailPageState();
}

class _MatchDetailPageState extends State<MatchDetailPage> {
  MatchDetail? _detail;
  HenrikException? _error;
  bool _loading = true;
  final Set<int> _expandedRounds = {};
  bool _roundsExpanded = false;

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
      final d = await widget.state.fetchMatchDetail(
        widget.matchId,
        currentName: widget.currentName,
        currentTag: widget.currentTag,
      );
      if (mounted) setState(() => _detail = d);
    } on HenrikException catch (e) {
      if (mounted) setState(() => _error = e);
    } catch (e) {
      // v1.4.6 (Bug #1): 畸形 JSON 等非 Henrik 异常 (TypeError /
      // FormatException) 也必须进错误态, 绝不能让 _detail 保持 null
      // 后在 build 里 `_detail!` 崩溃; 显示解析错误 + 重试.
      if (mounted) {
        setState(() => _error = HenrikException(
            HenrikErrorKind.server, widget.state.t('parseError')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _fmtDuration(int? ms) {
    if (ms == null) return '—';
    final totalSeconds = ms ~/ 1000;
    return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
  }

  String _fmtTimeInRound(int ms) {
    final s = ms ~/ 1000;
    final tenths = (ms % 1000) ~/ 100;
    return '$s.$tenths s';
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
          if (_detail == null) {
            // v1.4.6 (Bug #1): 兜底 — _error 与 _detail 都为空时
            // (如 _load 抛了未被捕获的异常) 显示错误页 + 重试,
            // 绝不走到下面的 `_detail!` 解包崩溃.
            return StateScreen(
              icon: Icons.error_outline,
              title: st.t('errorTitle'),
              desc: st.t('parseError'),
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
          final groups = groupPlayersByTeam(d.allPlayers);
          final totals = teamTotals(d.allPlayers);
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 记分板头: 地图 splash 背景 + 地图 / 模式 / 时长 / 比分
                VCard(
                  padding: EdgeInsets.zero,
                  child: ClipRRect(
                    borderRadius:
                        BorderRadius.circular(AppTheme.cardRadius),
                    child: Stack(
                      children: [
                        MapSplashBackground(
                          mapName: d.mapName,
                          mapImage: d.mapImage,
                          assets: st.valorantAssets,
                          opacity: 0.22,
                        ),
                        Padding(
                          padding: const EdgeInsets.all(16),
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
                                    color: AppTheme.textSecondary,
                                    fontSize: 13),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _teamScoreBox(st.t('attack'), attackScore,
                                      AppTheme.attackRed),
                                  const Padding(
                                    padding:
                                        EdgeInsets.symmetric(horizontal: 12),
                                    child: Text(':',
                                        style: TextStyle(
                                            fontSize: 24,
                                            fontWeight: FontWeight.w900,
                                            color: AppTheme.textMuted)),
                                  ),
                                  _teamScoreBox(st.t('defense'),
                                      defenseScore, AppTheme.defenseGreen),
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
                      ],
                    ),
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
                // 个人总览 (查询玩家本人)
                if (me != null) ...[
                  _personalCard(st, d, me),
                  const SizedBox(height: 12),
                ],
                // 队伍对比
                if (totals.length >= 2) ...[
                  _teamComparisonCard(st, totals),
                  const SizedBox(height: 12),
                ],
                // 队伍分栏: 按实际 team 分组, 红/蓝两栏并排 (宽屏),
                // 其它队伍 (非 5v5 模式) 另起一栏.
                ..._teamColumns(st, groups, sideBySide, d.roundsPlayed),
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
                // 武器击杀统计
                if (d.weaponKills.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _weaponKillsCard(st, d),
                ],
                // 首杀 (每回合最早击杀推导)
                if (d.firstBloods.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _firstBloodCard(st, d, me),
                ],
                // 击杀时间线 (v1.4.5): kills[] 逐条时间线, 回合/玩家/武器筛选,
                // 时间均为回合内相对时间; 无击杀数据时卡片内显示暂无数据.
                const SizedBox(height: 12),
                KillTimelineCard(kills: d.kills, t: st.t),
                // 逐回合 (查询玩家 + 点开看全员)
                if (d.rounds.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _roundsCard(st, d, me),
                ] else ...[
                  const SizedBox(height: 12),
                  VCard(
                    child: Row(
                      children: [
                        const Icon(Icons.replay,
                            size: 18, color: AppTheme.textSecondary),
                        const SizedBox(width: 10),
                        Text(
                          '${st.t('perRound')}: ${st.t('noData')}',
                          style: const TextStyle(
                              fontSize: 13, color: AppTheme.textSecondary),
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

  /// 个人总览: K/D/A、ACS、战斗分、伤害、经济、攻守拆分.
  Widget _personalCard(AppState st, MatchDetail d, MatchPlayer me) {
    final split = me.teamId.isEmpty
        ? null
        : attackDefenseSplit(d.rounds, me.teamId);
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CardAvatar(
                  cardSmallImage: me.cardSmallImage,
                  name: me.name,
                  size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      st.t('personalOverall'),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      me.riotId,
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              AgentAvatar(
                agentName: me.agentName,
                imageUrl: me.agentImage,
                assets: st.valorantAssets,
                size: 40,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _miniStat(st.t('acs'), '${me.acs ?? '—'}'),
              _miniStat(st.t('kd'), me.kd?.toStringAsFixed(2) ?? '—'),
              _miniStat('${me.kills ?? '—'}/${me.deaths ?? '—'}/${me.assists ?? '—'}',
                  st.t('kills')),
              _miniStat(st.t('damage'), '${me.damageMade ?? '—'}'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _miniStat(st.t('combatScore'), '${me.combatScore ?? '—'}'),
              _miniStat(st.t('economy'),
                  me.economySpent != null ? '${me.economySpent}' : '—'),
              _miniStat(st.t('loadoutValue'),
                  me.loadoutValue != null ? '${me.loadoutValue}' : '—'),
              _miniStat(
                  st.t('headshotRate'),
                  me.headshotPct != null
                      ? '${me.headshotPct!.toStringAsFixed(0)}%'
                      : '—'),
            ],
          ),
          // v1.4.6: ADR = 总伤害 / 回合数 (computeAdr); 伤害或回合数
          // 缺失时显示 —, 绝不编造.
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _miniStat(st.t('adr'),
                  '${computeAdr(me.damageMade, d.roundsPlayed) ?? '—'}'),
              _miniStat(
                  st.t('roundsPlayed'), '${d.roundsPlayed ?? '—'}'),
            ],
          ),
          if (split != null &&
              (split.attackRounds > 0 || split.defenseRounds > 0)) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _miniStat(st.t('attackSplit'),
                    '${split.attackWon}/${split.attackRounds}'),
                _miniStat(st.t('defenseSplit'),
                    '${split.defenseWon}/${split.defenseRounds}'),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              // 攻守由 rounds[] 的 winning_team + 所在队伍推导 (加时回合不计入).
              '${st.t('attackSplit')} ${split.attackWon}/${split.attackRounds} · ${st.t('defenseSplit')} ${split.defenseWon}/${split.defenseRounds}',
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textMuted),
            ),
          ],
        ],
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

  /// 队伍对比: 每队击杀 / 伤害 / 平均 ACS 合计.
  Widget _teamComparisonCard(
      AppState st, Map<String, TeamTotals> totals) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            st.t('teamComparison'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          ...totals.values.map((t) {
            final color = t.teamId.toLowerCase() == 'red'
                ? AppTheme.attackRed
                : t.teamId.toLowerCase() == 'blue'
                    ? AppTheme.defenseGreen
                    : AppTheme.textSecondary;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                          color: color, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      t.teamId.isEmpty
                          ? st.t('noData')
                          : '${t.teamId} · ${t.playerCount}',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    '${st.t('kills')} ${t.kills ?? '—'} · ${st.t('damage')} ${t.damage ?? '—'} · ACS ${t.avgAcs?.toStringAsFixed(0) ?? '—'}',
                    style: AppTheme.num(12),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  /// 队伍分栏: 红/蓝两栏 (宽屏并排), 其它队伍另起一栏.
  /// roundsPlayed 透传给每名玩家行, 供 ADR 计算 (总伤害 / 回合数).
  List<Widget> _teamColumns(AppState st,
      Map<String, List<MatchPlayer>> groups, bool sideBySide, int? roundsPlayed) {
    final red = groups['Red'] ?? groups['red'] ?? [];
    final blue = groups['Blue'] ?? groups['blue'] ?? [];
    final others = groups.entries
        .where((e) =>
            e.key.toLowerCase() != 'red' && e.key.toLowerCase() != 'blue')
        .expand((e) => e.value)
        .toList();
    final widgets = <Widget>[];
    Widget redCol = _teamColumn(
        st, red, st.t('attack'), AppTheme.attackRed, roundsPlayed);
    Widget blueCol = _teamColumn(
        st, blue, st.t('defense'), AppTheme.defenseGreen, roundsPlayed);
    if (sideBySide && red.isNotEmpty && blue.isNotEmpty) {
      widgets.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: redCol),
          const SizedBox(width: 12),
          Expanded(child: blueCol),
        ],
      ));
    } else {
      if (red.isNotEmpty) widgets.add(redCol);
      if (red.isNotEmpty && blue.isNotEmpty) {
        widgets.add(const SizedBox(height: 12));
      }
      if (blue.isNotEmpty) widgets.add(blueCol);
    }
    if (others.isNotEmpty) {
      widgets.add(const SizedBox(height: 12));
      widgets.add(_teamColumn(
          st, others, st.t('playerHome'), AppTheme.textSecondary, roundsPlayed));
    }
    return widgets;
  }

  Widget _teamColumn(
      AppState st, List<MatchPlayer> players, String title, Color color,
      int? roundsPlayed) {
    final sorted = [...players]
      ..sort((a, b) => (b.acs ?? -1).compareTo(a.acs ?? -1));
    final isOwnTeam = players.any((p) => p.isCurrentUser);
    return VCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                  width: 8,
                  height: 8,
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
              if (isOwnTeam) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.valorantRed.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    st.t('ownTeam'),
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.valorantRed),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          // 表头
          _playerHeaderRow(st),
          const Divider(height: 12),
          ...sorted.map((p) => _playerRow(context, st, p, roundsPlayed)),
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
        SizedBox(
            width: 52,
            child: Text(st.t('acs'),
                style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 62,
            child: Text(st.t('kd'),
                style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 52,
            child: Text(st.t('headshotRate'),
                style: style, textAlign: TextAlign.right)),
      ],
    );
  }

  Widget _playerRow(
      BuildContext context, AppState st, MatchPlayer p, int? roundsPlayed) {
    return InkWell(
      // 点人进档案 (v1.4.5): 只传身份进 PlayerPage, 由该页按 puuid
      // (优先) 或 name+tag 自行加载并自持数据; 不再先写共享 AppState
      // (旧 openPlayerLight 会覆盖当前档案, 导致返回后页面串位).
      // 无 puuid 时 (极少数旧数据) 用 name+tag 回退.
      onTap: () {
        final identity = PlayerIdentity(
          puuid: p.puuid.isEmpty ? null : p.puuid,
          name: p.name,
          tag: p.tag,
        );
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PlayerPage(
              state: st,
              prefs: widget.prefs,
              identity: identity,
            ),
          ),
        );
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
            // 头像: 玩家卡面小图 (assets.card.small), 失败回退首字母.
            CardAvatar(
              cardSmallImage: p.cardSmallImage,
              name: p.name,
              size: 32,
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
                  Row(
                    children: [
                      AgentAvatar(
                        agentName: p.agentName,
                        imageUrl: p.agentImage,
                        assets: st.valorantAssets,
                        size: 16,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '#${p.tag} · ${p.agentName ?? st.t('noData')} · ${p.kills ?? '—'}/${p.deaths ?? '—'}/${p.assists ?? '—'}',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.textSecondary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (p.economySpent != null || p.loadoutValue != null)
                    Text(
                      '${st.t('economy')}: ${p.economySpent ?? '—'} · ${st.t('loadoutValue')}: ${p.loadoutValue ?? '—'}',
                      style: const TextStyle(
                          fontSize: 10, color: AppTheme.textMuted),
                    ),
                  if (p.damageMade != null)
                    Text(
                      // v1.4.6: ADR = 总伤害 / 回合数; 回合数缺失时显示 —.
                      '${st.t('damage')}: ${p.damageMade} · ${st.t('adr')}: ${computeAdr(p.damageMade, roundsPlayed) ?? '—'}',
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

  /// 武器击杀统计 (全场 kills[] 按武器聚合, 图标来自响应自带资产).
  Widget _weaponKillsCard(AppState st, MatchDetail d) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            st.t('weaponKills'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ...d.weaponKills.take(8).map((w) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    if (w.iconUrl != null)
                      Image.network(
                        w.iconUrl!,
                        width: 48,
                        height: 18,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) =>
                            const SizedBox(width: 48, height: 18),
                      )
                    else
                      const SizedBox(width: 48, height: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(w.weaponName,
                          style: const TextStyle(fontSize: 13)),
                    ),
                    Text('${w.kills}',
                        style: AppTheme.num(13, w: FontWeight.w700)),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  /// 首杀列表 (每回合 kills[] 最早 time_in_round 推导, 非原生字段).
  Widget _firstBloodCard(AppState st, MatchDetail d, MatchPlayer? me) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            st.t('firstBlood'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          ...d.firstBloods.map((fb) {
            final involvesMe = me != null &&
                ((fb.killerName == me.name && fb.killerTag == me.tag) ||
                    (fb.victimName == me.name && fb.victimTag == me.tag));
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    child: Text('R${fb.roundNumber}',
                        style: AppTheme.num(12)),
                  ),
                  Expanded(
                    child: Text(
                      '${fb.killerName ?? '—'}#${fb.killerTag ?? ''} → ${fb.victimName ?? '—'}#${fb.victimTag ?? ''}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: involvesMe
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: involvesMe
                            ? AppTheme.valorantRed
                            : AppTheme.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(_fmtTimeInRound(fb.timeInRoundMs),
                      style: AppTheme.num(11)),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  /// 逐回合: 查询玩家的 damage / kills / score / economy, 点开看全员.
  Widget _roundsCard(AppState st, MatchDetail d, MatchPlayer? me) {
    return VCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () =>
                setState(() => _roundsExpanded = !_roundsExpanded),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${st.t('perRound')} (${d.rounds.length})',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                ),
                Icon(
                  _roundsExpanded
                      ? Icons.expand_less
                      : Icons.expand_more,
                  color: AppTheme.textMuted,
                ),
              ],
            ),
          ),
          // v1.4.6: 响应不带安包/拆除事件字段时如实说明, 不猜测.
          if (!d.bombEventsAvailable) ...[
            const SizedBox(height: 6),
            Text(
              st.t('noBombEvents'),
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textMuted),
            ),
          ],
          if (_roundsExpanded) ...[
            const SizedBox(height: 8),
            ...d.rounds.map((r) {
              final myStat = me == null
                  ? null
                  : r.playerStats
                      .where((s) => s.puuid == me.puuid)
                      .cast<RoundPlayerStat?>()
                      .firstWhere((s) => s != null, orElse: () => null);
              final expanded = _expandedRounds.contains(r.roundNumber);
              return Column(
                children: [
                  InkWell(
                    onTap: () => setState(() {
                      if (expanded) {
                        _expandedRounds.remove(r.roundNumber);
                      } else {
                        _expandedRounds.add(r.roundNumber);
                      }
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 40,
                            child: Text('${st.t('round')} ${r.roundNumber}',
                                style: AppTheme.num(12)),
                          ),
                          Icon(
                            r.winningTeam?.toLowerCase() == 'red'
                                ? Icons.circle
                                : Icons.circle_outlined,
                            size: 10,
                            color: r.winningTeam?.toLowerCase() == 'red'
                                ? AppTheme.attackRed
                                : AppTheme.defenseGreen,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              r.endType ?? '',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          // v1.4.6: 安包/拆除事件 — 仅当响应携带该字段且
                          // 本回合确实安包时显示; 已拆除绿色, 已安包未
                          // 拆除橙色 (是否引爆以 endType 为准, 不推断).
                          if (d.bombEventsAvailable && r.bombPlanted)
                            Padding(
                              padding:
                                  const EdgeInsets.only(right: 6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: (r.bombDefused
                                          ? AppTheme.defenseGreen
                                          : Colors.orange)
                                      .withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  r.bombDefused
                                      ? st.t('bombDefused')
                                      : st.t('bombPlanted'),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: r.bombDefused
                                        ? AppTheme.defenseGreen
                                        : Colors.orange,
                                  ),
                                ),
                              ),
                            ),
                          if (myStat != null)
                            Text(
                              '${st.t('damage')} ${myStat.damageEventsSum ?? myStat.damage ?? '—'} · ${st.t('kills')} ${myStat.kills ?? '—'} · ACS ${myStat.score ?? '—'}',
                              style: AppTheme.num(11),
                            )
                          else
                            Text(st.t('noData'),
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.textMuted)),
                          const SizedBox(width: 4),
                          Icon(
                            expanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 16,
                            color: AppTheme.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (expanded)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, bottom: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // v1.4.8 (用户 2026-12-04 要求): 本回合事件流 —
                          // 击杀 + 安包/拆包按回合内时间排成一条.
                          // 时间只用比赛相对时间 (timeInRoundMs -> m:ss),
                          // 缺失显示暂无数据; 安包/拆包时间来自
                          // rounds[].plant_events / defuse_events
                          // (之前只读布尔值是实现缺口, 不是接口缺失),
                          // 事件数组为空但布尔值为真时只显示事件本身.
                          Text(
                            st.t('roundEvents'),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Builder(builder: (_) {
                            final events =
                                buildRoundEvents(r, d.kills);
                            if (events.isEmpty) {
                              if (r.bombPlanted) {
                                return _roundSpikeRow(
                                  st,
                                  const SpikeEvent(
                                    isPlant: true,
                                    site: null,
                                    timeInRoundMs: null,
                                  ),
                                  // 布尔值回退: 只有「已安包/已拆除」,
                                  // 无安装者、无时间, 不编造.
                                  fallbackLabel: r.bombDefused
                                      ? st.t('bombDefused')
                                      : st.t('bombPlanted'),
                                );
                              }
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 2),
                                child: Text(
                                  d.kills.isEmpty &&
                                          r.plantEvents.isEmpty &&
                                          r.defuseEvents.isEmpty
                                      ? st.t('noData')
                                      : st.t('roundNoKills'),
                                  style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textMuted),
                                ),
                              );
                            }
                            return Column(
                              children: events
                                  .map((e) => e.kill != null
                                      ? _roundKillRow(st, e.kill!, me)
                                      : _roundSpikeRow(st, e.spike!))
                                  .toList(),
                            );
                          }),
                          const Divider(height: 16),
                          ...r.playerStats.map((s) {
                            final isMe = me != null && s.puuid == me.puuid;
                            return Padding(
                              padding:
                                  const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${s.name ?? '—'}#${s.tag ?? ''}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: isMe
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    '${st.t('damage')} ${s.damageEventsSum ?? s.damage ?? '—'} · ${st.t('kills')} ${s.kills ?? '—'} · ${s.score ?? '—'} · ${s.weapon ?? ''}',
                                    style: AppTheme.num(11),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                ],
              );
            }),
          ],
        ],
      ),
    );
  }

  /// 回合事件流里的一条击杀 (v1.4.8): m:ss (回合内相对时间) +
  /// 杀者#标签 → 受害者#标签 + 武器图标/名; 时间缺失显示暂无数据.
  Widget _roundKillRow(AppState st, KillEvent k, MatchPlayer? me) {
    final killerIsMe = me != null &&
        k.killerName == me.name &&
        k.killerTag == me.tag;
    final victimIsMe = me != null &&
        k.victimName == me.name &&
        k.victimTag == me.tag;
    final timeText = formatTimeInRound(k.timeInRoundMs) ?? st.t('noData');
    TextStyle lineStyle(bool isMe) => TextStyle(
          fontSize: 12,
          fontWeight: isMe ? FontWeight.w700 : FontWeight.w400,
          color: isMe ? AppTheme.valorantRed : AppTheme.textPrimary,
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(timeText, style: AppTheme.num(11)),
          ),
          // Phase 5 (截图问题 7): 杀者/受害者上下两行排, 各占整行宽度,
          // 全名看得清 (之前单行并排, 长名字全被截断); 本人那行仍加粗标红.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${k.killerName ?? st.t('noData')}#${k.killerTag ?? ''}',
                  style: lineStyle(killerIsMe),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '→ ${k.victimName ?? st.t('noData')}#${k.victimTag ?? ''}',
                  style: lineStyle(victimIsMe),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (k.weaponIconUrl != null)
            Image.network(
              k.weaponIconUrl!,
              width: 40,
              height: 15,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  const SizedBox(width: 40, height: 15),
            )
          else
            const SizedBox(width: 40, height: 15),
          const SizedBox(width: 4),
          SizedBox(
            width: 64,
            child: Text(
              k.weaponName ?? st.t('noData'),
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  /// 回合事件流里的一条安包/拆包 (v1.4.8): m:ss + 谁安包/拆包 +
  /// 点位 (有才显示); 安装者/时间缺失时只显示事件本身, 不编造.
  /// fallbackLabel 用于事件数组为空、只有布尔值时的回退显示.
  Widget _roundSpikeRow(AppState st, SpikeEvent e, {String? fallbackLabel}) {
    final isPlant = e.isPlant;
    final label = fallbackLabel ??
        (e.playerLabel.isNotEmpty
            ? (isPlant
                ? st.t('plantedBy', params: {'name': e.playerLabel})
                : st.t('defusedBy', params: {'name': e.playerLabel}))
            : (isPlant ? st.t('bombPlanted') : st.t('bombDefused')));
    final timeText = formatTimeInRound(e.timeInRoundMs) ?? st.t('noData');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 44,
            child: Text(timeText, style: AppTheme.num(11)),
          ),
          Icon(
            Icons.local_fire_department,
            size: 14,
            color: isPlant ? Colors.orange : AppTheme.defenseGreen,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              e.site != null && e.site!.isNotEmpty
                  ? '$label · ${st.t('spikeSite', params: {'site': e.site!})}'
                  : label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isPlant ? Colors.orange : AppTheme.defenseGreen,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
