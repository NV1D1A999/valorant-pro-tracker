import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/acs_chart.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'history_page.dart';
import 'match_detail_page.dart';

/// 玩家主页: Riot ID 突出、头像、等级、大段位图标、RR 独立卡片、
/// 胜率/KDA 独立统计模块、胜率环、K/D 趋势、最近对局、最近活跃 + 实时状态(未知).
///
/// v1.4.5 结构修正: 每页自持一份档案数据 (PlayerPageData), 身份由
/// 路由参数 PlayerIdentity (puuid + name/tag) 传入, 不再读共享
/// AppState 的 profile/matches. A→B→C 再返回时, 各页仍显示自己的
/// 玩家, 不会被后打开的页面覆盖. 搜索页传入 initialData 快照免重复
/// 查询; 对局详情/好友页不传快照, 本页按 puuid (优先) 或 name+tag
/// 自行加载 (AppState.fetchPlayerPage, 轻量优先、守卫 403 回退完整查询).
class PlayerPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;

  /// 本页玩家身份: puuid 优先 (对局详情自带), 无 puuid 时 name+tag.
  final PlayerIdentity identity;

  /// 已有数据快照 (搜索页传入, 免重复查询); 为 null 时本页自行加载.
  final PlayerPageData? initialData;

  /// 查询地区; 为 null 时用 AppState 当前地区.
  final String? region;

  const PlayerPage({
    super.key,
    required this.state,
    required this.prefs,
    required this.identity,
    this.initialData,
    this.region,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  PlayerProfile? _profile;
  List<MatchSummary> _matches = [];
  PlayerStats _stats = const PlayerStats();
  // v1.4.6: 本页数据的更新时间 (后端 completed_lookups.updated_at),
  // 档案页与对局页显示.
  DateTime? _dataUpdatedAt;
  bool _loading = true;
  HenrikException? _error;

  String get _region => widget.region ?? widget.state.region;

  @override
  void initState() {
    super.initState();
    final snapshot = widget.initialData;
    if (snapshot != null) {
      _profile = snapshot.profile;
      _matches = snapshot.matches;
      _stats = snapshot.stats;
      _dataUpdatedAt = snapshot.dataUpdatedAt;
      _loading = false;
    } else {
      _load();
    }
  }

  /// 本页加载: 只写本页字段, 不碰共享 AppState 的档案.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.state
          .fetchPlayerPage(widget.identity, _region, widget.prefs);
      if (!mounted) return;
      setState(() {
        _profile = data.profile;
        _matches = data.matches;
        _stats = data.stats;
        _dataUpdatedAt = data.dataUpdatedAt;
        _loading = false;
      });
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } catch (e) {
      // v1.4.6: 非 Henrik 异常也进错误态 (同对局详情页 Bug #1),
      // 避免 _profile 保持 null 又无 _error 的空白页.
      if (!mounted) return;
      setState(() {
        _error = HenrikException(
            HenrikErrorKind.server, widget.state.t('parseError'));
        _loading = false;
      });
    }
  }

  /// 本页刷新: 读已完成结果 (不扣次), 无已完成结果时回退新查询.
  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.state
          .refreshPlayerPage(widget.identity, _region, widget.prefs);
      if (!mounted) return;
      setState(() {
        _profile = data.profile;
        _matches = data.matches;
        _stats = data.stats;
        _dataUpdatedAt = data.dataUpdatedAt;
        _loading = false;
      });
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } catch (e) {
      // v1.4.6: 同 _load, 非 Henrik 异常也进错误态.
      if (!mounted) return;
      setState(() {
        _error = HenrikException(
            HenrikErrorKind.server, widget.state.t('parseError'));
        _loading = false;
      });
    }
  }

  /// 最近活跃 = 本页最近一场比赛时间; 实时状态恒为「未知」.
  DateTime? get _lastMatchTime =>
      _matches.isEmpty ? null : _matches.first.startedAt;

  String _fmtDate(DateTime? d, String locale) {
    if (d == null) return '—';
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    final h = d.hour.toString().padLeft(2, '0');
    final min = d.minute.toString().padLeft(2, '0');
    if (locale == 'zh-TW') return '$y/$m/$day $h:$min';
    return '$y-$m-$day $h:$min';
  }

  String _fmtDuration(int? ms, AppState st) {
    if (ms == null) return st.t('noData');
    final totalSeconds = ms ~/ 1000;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(
        title: Text(_profile?.riotId ?? widget.identity.riotId),
        actions: [
          IconButton(
            // 刷新本页: 读后端缓存结果, 不扣次数;
            // 后端没有已完成结果时回退为一次新查询 (扣 1 次).
            icon: const Icon(Icons.refresh),
            tooltip: st.t('retry'),
            onPressed: _loading ? null : _refresh,
          ),
        ],
      ),
      body: Builder(
        builder: (_) {
          if (_loading) return const PlayerSkeleton();
          if (_error != null && _profile == null) {
            return _errorBody(context, st);
          }
          final profile = _profile;
          if (profile == null) {
            return StateScreen(
              icon: Icons.person_search,
              title: st.t('searchPlayer'),
              desc: st.t('noRecent'),
              actionLabel: st.t('back'),
              onAction: () => Navigator.of(context).pop(),
            );
          }
          final stats = _stats;
          // 近 10 场 ACS (时间顺序旧 -> 新, 只取最近 10 场).
          final acsRecent = stats.acsTrend.length > 10
              ? stats.acsTrend.sublist(stats.acsTrend.length - 10)
              : stats.acsTrend;
          final width = MediaQuery.of(context).size.width;
          final isDesktop = width > 1024;
          return SingleChildScrollView(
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
                    // 头像 + 昵称突出
                    VCard(
                      accentTop: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _avatar(profile),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profile.name,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                Text(
                                  '#${profile.tag}',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _chip(Icons.military_tech,
                                        '${st.t('level')} ${profile.accountLevel ?? st.t('noData')}'),
                                    if (profile.region != null)
                                      _chip(Icons.public,
                                          profile.region!.toUpperCase()),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 段位 + RR 独立数据卡片
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: VCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    _rankIcon(profile.currentTier),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            st.t('rank'),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color:
                                                  AppTheme.textSecondary,
                                            ),
                                          ),
                                          Text(
                                            profile.currentTierName ??
                                                st.t('noData'),
                                            style: const TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w900,
                                              color: AppTheme.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (profile.rankingInTier != null)
                                  RankProgressBar(
                                    rr: profile.rankingInTier!,
                                    label: st.t('rankProgress'),
                                  )
                                else
                                  Text(st.t('noData'),
                                      style: const TextStyle(
                                          color: AppTheme.textMuted)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: VCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  st.t('rr'),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  profile.rankingInTier != null
                                      ? '${profile.rankingInTier} RR'
                                      : st.t('noData'),
                                  style: AppTheme.num(24),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${st.t('peakRank')}: ${profile.peakTierName ?? st.t('noData')}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // 本赛季段位 + 历史最高 (分开标注赛季, 均来自 MMR v2 by_season /
                    // highest_rank; 赛季 id 直接展示, 不编造赛季名)
                    if (profile.currentSeason != null ||
                        profile.peakTierName != null)
                      VCard(
                        child: Column(
                          children: [
                            _seasonRow(
                              Icons.calendar_month,
                              st.t('seasonRank'),
                              profile.currentSeason?.finalRankName ??
                                  st.t('noData'),
                              profile.currentSeasonId,
                            ),
                            if (profile.currentSeason != null) ...[
                              const Divider(height: 20),
                              _statusRow(
                                Icons.emoji_events,
                                st.t('rankedWinRate'),
                                profile.currentSeason!.winRate != null
                                    ? '${(profile.currentSeason!.winRate! * 100).toStringAsFixed(1)}% · ${st.t('rankedGames')} ${profile.currentSeason!.games ?? '—'}'
                                    : st.t('noData'),
                              ),
                            ],
                            if (profile.peakTierName != null) ...[
                              const Divider(height: 20),
                              _seasonRow(
                                Icons.military_tech,
                                st.t('peakRank'),
                                profile.peakTierName!,
                                profile.peakSeasonId,
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (profile.currentSeason != null ||
                        profile.peakTierName != null)
                      const SizedBox(height: 12),
                    // 最近活跃 + 实时状态 (严格区分, 不伪造)
                    VCard(
                      child: Column(
                        children: [
                          _statusRow(
                            Icons.schedule,
                            st.t('lastActive'),
                            _lastMatchTime != null
                                ? _fmtDate(_lastMatchTime, st.locale)
                                : st.t('neverPlayed'),
                          ),
                          // v1.4.6: 数据更新时间 (后端拉取时间, 非本地
                          // 打开时间); 未知时显示暂无数据, 不编造.
                          const Divider(height: 20),
                          _statusRow(
                            Icons.update,
                            st.t('dataUpdatedAt'),
                            _dataUpdatedAt != null
                                ? _fmtDate(_dataUpdatedAt, st.locale)
                                : st.t('noData'),
                          ),
                          const Divider(height: 20),
                          _statusRow(
                            Icons.circle_outlined,
                            st.t('liveStatus'),
                            st.t('liveUnknown'),
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.textMuted.withOpacity(0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                st.t('liveUnknown'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              st.t('noIpNote'),
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 独立统计模块
                    GridView.count(
                      crossAxisCount: isDesktop ? 3 : 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 1.7,
                      children: [
                        StatCard(
                          label: st.t('winRate'),
                          value: stats.winRate != null
                              ? '${(stats.winRate! * 100).toStringAsFixed(1)}%'
                              : st.t('noData'),
                          // v1.4.6: 平局单独列出, 不再并入负场.
                          sub: stats.draws > 0
                              ? '${st.t('wins')} ${stats.wins} · ${st.t('losses')} ${stats.losses} · ${st.t('draws')} ${stats.draws}'
                              : '${st.t('wins')} ${stats.wins} · ${st.t('losses')} ${stats.losses}',
                          icon: Icons.emoji_events,
                        ),
                        StatCard(
                          label: st.t('kd'),
                          value: stats.avgKd != null
                              ? stats.avgKd!.toStringAsFixed(2)
                              : st.t('noData'),
                          icon: Icons.leaderboard,
                        ),
                        StatCard(
                          label: st.t('headshotRate'),
                          value: stats.headshotPct != null
                              ? '${stats.headshotPct!.toStringAsFixed(1)}%'
                              : st.t('noData'),
                          icon: Icons.gps_fixed,
                        ),
                        StatCard(
                          label: st.t('avgKills'),
                          value: stats.avgKills != null
                              ? stats.avgKills!.toStringAsFixed(1)
                              : st.t('noData'),
                          icon: Icons.bolt,
                        ),
                        StatCard(
                          label: st.t('totalMatches'),
                          value: '${stats.totalMatches}',
                          // v1.4.6: 诚实标注窗口 — 统计只覆盖最近 N 场,
                          // 不是全部历史对局.
                          sub: stats.totalMatches > 0
                              ? st.t('recentMatchesWindow',
                                  params: {'n': '${stats.totalMatches}'})
                              : null,
                          icon: Icons.sports_esports,
                        ),
                        StatCard(
                          label: st.t('seasonWinRate'),
                          // v1.4.6 (Bug #2): 赛季胜率只用 MMR v2
                          // by_season 的当前赛季数据, 绝不用总胜率冒充;
                          // 当前赛季数据缺失时显示暂无数据.
                          value: profile.currentSeason?.winRate != null
                              ? '${(profile.currentSeason!.winRate! * 100).toStringAsFixed(1)}%'
                              : st.t('noData'),
                          icon: Icons.trending_up,
                        ),
                      ],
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
                    const SizedBox(height: 12),
                    // K/D 趋势
                    VCard(
                      child: TrendChart(
                        values: stats.kdTrend,
                        title: st.t('kdTrend'),
                        unit: st.t('kd'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 近 10 场 ACS 趋势 (v1.4, fl_chart): 只用已有比赛的
                    // 真实 ACS 数据, 无数据时显示「暂无数据」, 不编造曲线.
                    VCard(
                      child: AcsChart(
                        acsValues:
                            acsRecent.map((v) => v.round()).toList(),
                        title: st.t('acsTrendTitle'),
                        noDataLabel: st.t('noChartData'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 常用特工 + 各特工胜率 (对局列表按特工聚合, 只计真实对局)
                    if (agentWinRates(_matches).isNotEmpty)
                      VCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              st.t('mostPlayedAgents'),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ...agentWinRates(_matches).take(5).map((a) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 6),
                                child: Row(
                                  children: [
                                    AgentAvatar(
                                      agentName: a.agent,
                                      assets: st.valorantAssets,
                                      size: 28,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        a.agent,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    Text(
                                      '${a.matches}',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary),
                                    ),
                                    const SizedBox(width: 12),
                                    SizedBox(
                                      width: 56,
                                      child: Text(
                                        a.winRate != null
                                            ? '${(a.winRate! * 100).toStringAsFixed(1)}%'
                                            : st.t('noData'),
                                        textAlign: TextAlign.right,
                                        style: AppTheme.num(13,
                                            w: FontWeight.w700),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    if (agentWinRates(_matches).isNotEmpty)
                      const SizedBox(height: 12),
                    // 最近对局 (本页自己的对局, 不是共享档案的)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          st.t('history'),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => HistoryPage(
                                  state: st,
                                  prefs: widget.prefs,
                                  matchesOverride: _matches,
                                  playerLabel: widget.identity.riotId,
                                  dataUpdatedAt: _dataUpdatedAt,
                                ),
                              ),
                            );
                          },
                          child: Text(st.t('history')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_matches.isEmpty)
                      StateScreen(
                        icon: Icons.sports_esports,
                        title: st.t('emptyMatches'),
                        desc: st.t('noChartData'),
                      )
                    else
                      ..._matches.take(5).map((m) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _matchCard(context, m),
                          )),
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
          );
        },
      ),
    );
  }

  Widget _errorBody(BuildContext context, AppState st) {
    final e = _error!;
    IconData icon;
    String title;
    String desc;
    switch (e.kind) {
      case HenrikErrorKind.noKey:
        icon = Icons.key_off;
        title = st.t('noKeyTitle');
        desc = st.t('noKeyDesc');
        break;
      case HenrikErrorKind.unauthorized:
        icon = Icons.lock_outline;
        title = st.t('unauthorized');
        desc = st.t('backendNotLoggedIn');
        break;
      case HenrikErrorKind.notFound:
        icon = Icons.person_search;
        title = st.t('notFound');
        // v1.4.6: 明确说明是该赛区没有此玩家, 而不是泛泛的输入提示.
        desc = st.t('regionNotFoundHint');
        break;
      case HenrikErrorKind.rateLimited:
        icon = Icons.timer_off_outlined;
        title = st.t('rateLimited');
        desc = e.retryAfterSeconds != null
            ? st.t('retryAfterSeconds', params: {'s': '${e.retryAfterSeconds}'})
            : st.t('rateLimited');
        break;
      case HenrikErrorKind.timeout:
        icon = Icons.timer_off_outlined;
        title = st.t('errTimeout');
        desc = st.t('errTimeoutDesc');
        break;
      case HenrikErrorKind.dns:
        icon = Icons.dns_outlined;
        title = st.t('errDns');
        desc = st.t('errDnsDesc');
        break;
      case HenrikErrorKind.tls:
        icon = Icons.security_outlined;
        title = st.t('errTls');
        desc = st.t('errTlsDesc');
        break;
      case HenrikErrorKind.forbidden:
        icon = Icons.block_outlined;
        title = st.t('errForbidden');
        desc = st.t('errForbiddenDesc');
        break;
      case HenrikErrorKind.network:
        icon = Icons.wifi_off;
        title = st.t('networkError');
        desc = st.t('networkError');
        break;
      case HenrikErrorKind.server:
        icon = Icons.error_outline;
        title = st.t('errorTitle');
        desc = e.message;
        break;
    }
    // 报错下方附网络诊断小字 (错误类型 + 耗时 + 尝试次数), 方便截图排查.
    if (st.lastNetDiag != null) {
      desc = '$desc\n${st.t('netDiag')}：${st.netDiagText()}';
    }
    return StateScreen(
      icon: icon,
      title: title,
      desc: desc,
      actionLabel: st.t('retry'),
      onAction: _load,
      secondaryLabel: st.t('back'),
      onSecondary: () => Navigator.of(context).pop(),
    );
  }

  Widget _avatar(PlayerProfile profile) {
    if (profile.cardSmallImage != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          profile.cardSmallImage!,
          width: 72,
          height: 72,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _initialAvatar(profile),
        ),
      );
    }
    return _initialAvatar(profile);
  }

  Widget _initialAvatar(PlayerProfile profile) {
    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        color: AppTheme.valorantRed,
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Text(
        profile.name.isNotEmpty ? profile.name[0].toUpperCase() : '?',
        style: const TextStyle(
            fontSize: 32, fontWeight: FontWeight.w900, color: Colors.white),
      ),
    );
  }

  Widget _chip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: AppTheme.textSecondary),
          const SizedBox(width: 5),
          Text(text,
              style:
                  const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }

  Widget _statusRow(IconData icon, String label, String value,
      {Widget? trailing}) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.textSecondary),
        const SizedBox(width: 10),
        Text(label,
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
        const Spacer(),
        trailing ??
            Text(value, style: AppTheme.num(13, w: FontWeight.w600)),
      ],
    );
  }

  /// 段位行: 段位名 + 赛季 id (赛季 id 直接展示, 不编造赛季名).
  Widget _seasonRow(
      IconData icon, String label, String rankName, String? seasonId) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.textSecondary),
        const SizedBox(width: 10),
        Text(label,
            style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            rankName,
            style: AppTheme.num(13, w: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (seasonId != null)
          Flexible(
            child: Text(
              seasonId,
              style:
                  const TextStyle(fontSize: 11, color: AppTheme.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }

  /// 大段位图标 (valorant-api.com 高清素材, 失败时回退到文字徽章).
  Widget _rankIcon(int? tier) {
    if (tier == null) {
      return Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: AppTheme.bgSecondary,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.border),
        ),
        child: const Icon(Icons.shield_outlined,
            size: 28, color: AppTheme.textMuted),
      );
    }
    // 当前赛季段位图标集 (valorant-api.com 竞技段位).
    final url =
        'https://media.valorant-api.com/competitivetiers/03621f52-342b-cf4e-4f86-9350a49c6d04/$tier/largeicon.png';
    return Image.network(
      url,
      width: 56,
      height: 56,
      errorBuilder: (_, __, ___) => Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: AppTheme.bgSecondary,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppTheme.border),
        ),
        child: const Icon(Icons.shield, size: 28, color: AppTheme.valorantRed),
      ),
    );
  }

  Widget _matchCard(BuildContext context, MatchSummary m) {
    final st = widget.state;
    return VCard(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MatchDetailPage(
                state: st, prefs: widget.prefs, matchId: m.matchId),
          ),
        );
      },
      child: Row(
        children: [
          Container(
            width: 4,
            height: 48,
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
                    Text(
                      m.mapName ?? st.t('noData'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      m.teamScore != null && m.enemyScore != null
                          ? '${m.teamScore}:${m.enemyScore}'
                          : '',
                      style: AppTheme.num(13),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${m.agentName ?? st.t('noData')} · ${m.mode ?? ''} · ${_fmtDuration(m.durationMs, st)}',
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${m.kills ?? '—'}/${m.deaths ?? '—'}/${m.assists ?? '—'}',
                style: AppTheme.num(14),
              ),
              Text(
                'ACS ${m.acs ?? '—'}',
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
