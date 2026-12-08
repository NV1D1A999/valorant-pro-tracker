import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/game_terms.dart';
import '../services/henrik_api.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/kill_timeline.dart';
import '../widgets/share_card.dart';
import 'player_page.dart';

/// 单局详情 (v1.4.9 改版): 记分板 / 选手 / 回合 / 时刻 四个页签
/// (按用户给的参考 App 改版, 目标「一清二楚、简单明了、数字为主、
/// 少串字符」).
/// - 记分板: 胜负大字 + 模式·地图 + 比分 + 对局时长 + 游戏时间;
///   队员行 (头像、名字#tag、段位、表现评分=ACS、K/D/A), 点行
///   展开详情, 点名字进档案; 展开详情只含核心数据: 个人 vs 团队
///   均值条 (伤害/击杀/助攻)、命中分布 (头/身/腿 % + 命中次数)、
///   首杀/下包/拆包/回合伤害 (只显示 API 真有的).
/// - 选手: 特工头像条 + 选手卡 (表现评分、K/D/A、K/D、伤害、ADR、
///   爆头率) + 每回合击杀条 + 攻防分表 + 武器表 (该选手每武器击杀).
/// - 回合: 回合数据表 (分数/K/A/经济/装备) + 回合事件流
///   (击杀方、死亡时间、武器、死亡方).
/// - 时刻: 击杀时间轴 + 回合/玩家/武器筛选 (选人后标 击杀/阵亡).
/// 砍掉的项 (用户确认, 一个不留): KAST、王牌小队、王牌精锐、
/// 高效火力、完美团灭、力克千钧; 首杀列表也不在新版里 (不在保留
/// 清单内). MVP 徽章与武器表是 1.4.9 补漏补回的 (1.4.8 里有、用户
/// 夸过好用): MVP = 整场 ACS 最高者 (解析层 isMvp, 平分取第一个);
/// 武器表数据源与旧武器击杀卡相同 (kills[] + aggregateWeaponKills).
/// 武器表只有武器 | 击杀两列: Henrik 不给每武器爆头与伤害 (击杀事件无爆头
/// 标记、伤害事件无武器字段), 诚实显示 —, 不编数据.
/// 总经济/装备总价值已删 (用户反馈 C; 回合级经济保留).
/// API 无数据的项 (诚实留空/不显示, 绝不编造): 击杀距离 (Henrik
/// 只有击杀点坐标、无米制距离)、KAST (无可靠来源).
/// 红 = 进攻方, 绿 = 防守方. 按实际 team 分组, 非 5v5 按实际人数.
/// ACS = 总战斗分 / 回合数. 伤害优先用 rounds[] damage_events 求和.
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

class _MatchDetailPageState extends State<MatchDetailPage>
    with SingleTickerProviderStateMixin {
  MatchDetail? _detail;
  HenrikException? _error;
  bool _loading = true;
  late final TabController _tabController;
  // 记分板: 展开的队员 (puuid, 无 puuid 时用 name#tag).
  String? _expandedPlayerKey;
  // 选手页: 选中的队员 (默认本人, 无本人时第一位).
  MatchPlayer? _selectedPlayer;
  // 回合页: 选中的回合号 (默认第一回合).
  int? _selectedRound;

  final _shareBoundaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _load();
  }

  /// 单局分享卡片 (2.0.0 G): 用当前选中选手 (默认本人) 的真实数据
  /// 生成 PNG, 走系统分享. 胜负只在双方比分都真实存在时才写.
  void _showMatchShareDialog() {
    final d = _detail;
    final p = _selectedPlayer;
    if (d == null || p == null) return;
    final st = widget.state;
    final isAttacker =
        d.attackers.any((a) => _playerKey(a) == _playerKey(p));
    final teamScore =
        isAttacker ? d.roundsAttackWon : d.roundsDefenseWon;
    final enemyScore =
        isAttacker ? d.roundsDefenseWon : d.roundsAttackWon;
    // 本局 ADR = 伤害 / 回合数 (伤害优先用 rounds 求和, 与记分板同口径);
    // 伤害或回合数缺失时为 null, 卡片显示暂无数据.
    final damage = p.roundsDamage ?? p.damageMade;
    final adr = damage != null &&
            d.roundsPlayed != null &&
            d.roundsPlayed! > 0
        ? damage / d.roundsPlayed!
        : null;
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(st.t('shareCard'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: SingleChildScrollView(
          child: RepaintBoundary(
            key: _shareBoundaryKey,
            child: MatchShareCard(
              mapName: d.mapName == null
                  ? st.t('noData')
                  : GameTerms.localizeMap(d.mapName!, st.locale),
              mode: d.mode == null
                  ? st.t('noData')
                  : GameTerms.localizeMode(d.mode!, st.locale),
              teamScore: teamScore,
              enemyScore: enemyScore,
              playerName: p.riotId,
              agentName: p.agentName == null
                  ? st.t('noData')
                  : GameTerms.localizeAgent(p.agentName!, st.locale),
              kills: p.kills,
              deaths: p.deaths,
              assists: p.assists,
              acs: p.acs,
              adr: adr,
              damage: damage,
              headshotPct: p.headshotPct,
              isMvp: p.isMvp,
              noDataLabel: st.t('noData'),
              mvpLabel: st.t('mvp'),
              kdLabel: st.t('kd'),
              acsLabel: st.t('acs'),
              adrLabel: st.t('adr'),
              damageLabel: st.t('damage'),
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
            // 先截图分享、再关弹窗 (见 StatsPage 同款说明).
            onPressed: () async {
              final ok = await shareCardPng(
                _shareBoundaryKey,
                'valorant-match-${d.matchId}',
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
  void dispose() {
    _tabController.dispose();
    super.dispose();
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
      if (mounted) {
        setState(() {
          _detail = d;
          final me = d.allPlayers
              .where((p) => p.isCurrentUser)
              .cast<MatchPlayer?>()
              .firstWhere((p) => p != null, orElse: () => null);
          _selectedPlayer ??=
              me ?? (d.allPlayers.isNotEmpty ? d.allPlayers.first : null);
          _expandedPlayerKey ??= _selectedPlayer == null
              ? null
              : _playerKey(_selectedPlayer!);
          _selectedRound ??=
              d.rounds.isEmpty ? null : d.rounds.first.roundNumber;
        });
      }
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

  String _playerKey(MatchPlayer p) =>
      p.puuid.isNotEmpty ? p.puuid : p.riotId;

  /// v2.0.2: 守卫 403 (缺已完成查询) 不给用户看原始 "HTTP 403
  /// (COMPLETED_LOOKUP_REQUIRED)", 显示人话提示; 其余错误保持原样.
  String _errorDesc(AppState st) {
    final e = _error!;
    if (e.kind == HenrikErrorKind.rateLimited &&
        e.retryAfterSeconds != null) {
      return st.t('retryAfterSeconds',
          params: {'s': '${e.retryAfterSeconds}'});
    }
    if (e.kind == HenrikErrorKind.forbidden &&
        e.message.contains('COMPLETED_LOOKUP_REQUIRED')) {
      return st.t('needCompleteLookup');
    }
    return e.message;
  }

  String _fmtDuration(int? ms) {
    if (ms == null) return '—';
    final totalSeconds = ms ~/ 1000;
    return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
  }

  /// 记分板段位后缀 (2.0.6): 段位名按当前语言本地化 (港服名);
  /// tier 与名字都没有时返回空串 (界面不显示段位, 不猜).
  /// 2.1.2 (牌階未定修复): 一般對戰 (Unrated) 没有段位, Henrik
  /// 对全场 10 人都返回 currenttier=0, 逐个显示「牌階未定」只是
  /// 噪音 — 该模式下直接不显示段位后缀. 競技對戰里 tier 0 是
  /// 真实的「未定级」, 仍照常显示. mode 未知时不隐藏 (维持原样).
  String _tierSuffix(int? tier, String? englishName, AppState st,
      {String? mode}) {
    if (mode != null && mode.toLowerCase() == 'unrated') return '';
    final t = GameTerms.localizeRank(
        tier: tier, englishName: englishName, locale: st.locale);
    return t == null ? '' : ' · $t';
  }

  /// 游戏时间 yyyy-MM-dd HH:mm (startedAt 为比赛开始的本地时间;
  /// 缺失时调用方不显示, 不编造).
  String _fmtGameTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  void _openPlayer(AppState st, MatchPlayer p) {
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
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(
        title: Text(st.t('matchDetail')),
        actions: [
          IconButton(
            icon: const Icon(Icons.share_outlined),
            tooltip: st.t('shareCard'),
            onPressed:
                _detail != null && _selectedPlayer != null ? _showMatchShareDialog : null,
          ),
        ],
      ),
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
              desc: _errorDesc(st),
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
          final me = d.allPlayers
              .where((p) => p.isCurrentUser)
              .cast<MatchPlayer?>()
              .firstWhere((p) => p != null, orElse: () => null);
          final groups = groupPlayersByTeam(d.allPlayers);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    AppTheme.pagePadding, 12, AppTheme.pagePadding, 0),
                child: _headerCard(st, d, me),
              ),
              const SizedBox(height: 8),
              TabBar(
                controller: _tabController,
                isScrollable: true,
                labelColor: AppTheme.textPrimary,
                unselectedLabelColor: AppTheme.textSecondary,
                indicatorColor: AppTheme.ctaRed,
                tabs: [
                  Tab(text: st.t('scoreboardTab')),
                  Tab(text: st.t('playersTab')),
                  Tab(text: st.t('roundsTab')),
                  Tab(text: st.t('momentsTab')),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _scoreboardTab(st, d, groups),
                    _playersTab(st, d),
                    _roundsTab(st, d),
                    _momentsTab(st, d),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Center(
                  child: Text(
                    st.t('dataFromHenrik'),
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textMuted),
                  ),
                ),
              ),
            ],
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
                fontSize: 12, fontWeight: FontWeight.w500, color: color)),
        Text('${score ?? '—'}', style: AppTheme.num(18, w: FontWeight.w500)),
      ],
    );
  }

  Widget _miniStat(String label, String value) {
    return Column(
      children: [
        Text(label,
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        const SizedBox(height: 4),
        Text(value, style: AppTheme.num(15, w: FontWeight.w500)),
      ],
    );
  }

  /// 记分板头: 胜负大字 (以查询玩家所在队为准; 无本人时只显示比分,
  /// 不猜胜负) + 模式·地图 + 双方比分 + 对局时长 + 游戏时间.
  Widget _headerCard(AppState st, MatchDetail d, MatchPlayer? me) {
    final attackScore = d.roundsAttackWon;
    final defenseScore = d.roundsDefenseWon;
    String? verdict;
    Color? verdictColor;
    if (me != null) {
      final myScore = me.teamId.toLowerCase() == 'red'
          ? attackScore
          : me.teamId.toLowerCase() == 'blue'
              ? defenseScore
              : null;
      final oppScore = me.teamId.toLowerCase() == 'red'
          ? defenseScore
          : me.teamId.toLowerCase() == 'blue'
              ? attackScore
              : null;
      if (myScore != null && oppScore != null) {
        if (myScore > oppScore) {
          verdict = st.t('win');
          verdictColor = AppTheme.defenseGreen;
        } else if (myScore < oppScore) {
          verdict = st.t('loss');
          verdictColor = AppTheme.primaryYellow;
        } else {
          verdict = st.t('drawOnly');
          verdictColor = AppTheme.textSecondary;
        }
      }
    }
    final infoParts = [
      d.mode == null ? null : GameTerms.localizeMode(d.mode!, st.locale),
      d.mapName == null ? null : GameTerms.localizeMap(d.mapName!, st.locale),
      d.durationMs == null ? null : _fmtDuration(d.durationMs),
    ].whereType<String>().where((s) => s.isNotEmpty).toList();
    return VCard(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Stack(
          children: [
            MapSplashBackground(
              mapName: d.mapName,
              mapImage: d.mapImage,
              assets: st.valorantAssets,
              opacity: 0.22,
            ),
            Padding(
              padding: const EdgeInsets.all(11),
              child: Column(
                children: [
                  if (verdict != null)
                    Text(
                      verdict,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        color: verdictColor,
                      ),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _teamScoreBox(
                          st.t('attack'), attackScore, AppTheme.attackRed),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(':',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w500,
                                color: AppTheme.textMuted)),
                      ),
                      _teamScoreBox(st.t('defense'), defenseScore,
                          AppTheme.defenseGreen),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    infoParts.isEmpty
                        ? st.t('noData')
                        : infoParts.join(' · '),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: AppTheme.textSecondary, fontSize: 13),
                  ),
                  if (d.startedAt != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${st.t('gameTime')}: ${_fmtGameTime(d.startedAt!)}',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textMuted),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- 记分板页签 ----

  /// 记分板页签: 两队分栏, 队员行 (头像、名字#tag、段位、表现评分、
  /// K/D/A), 点行展开详情, 点名字进档案.
  Widget _scoreboardTab(AppState st, MatchDetail d,
      Map<String, List<MatchPlayer>> groups) {
    final red = groups['Red'] ?? groups['red'] ?? [];
    final blue = groups['Blue'] ?? groups['blue'] ?? [];
    final others = groups.entries
        .where((e) =>
            e.key.toLowerCase() != 'red' && e.key.toLowerCase() != 'blue')
        .expand((e) => e.value)
        .toList();
    final sections = <Widget>[];
    if (red.isNotEmpty) {
      sections.add(_scoreboardTeamSection(
          st, d, red, st.t('attack'), AppTheme.attackRed));
    }
    if (blue.isNotEmpty) {
      sections.add(_scoreboardTeamSection(
          st, d, blue, st.t('defense'), AppTheme.defenseGreen));
    }
    if (others.isNotEmpty) {
      sections.add(_scoreboardTeamSection(
          st, d, others, st.t('playerHome'), AppTheme.textSecondary));
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.pagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            sections[i],
          ],
        ],
      ),
    );
  }

  Widget _scoreboardTeamSection(AppState st, MatchDetail d,
      List<MatchPlayer> players, String title, Color color) {
    final sorted = [...players]
      ..sort((a, b) => (b.acs ?? -1).compareTo(a.acs ?? -1));
    const headerStyle =
        TextStyle(fontSize: 11, color: AppTheme.textMuted);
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
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(
                '$title · ${players.length}',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              const SizedBox(width: 40),
              Expanded(
                  child: Text(st.t('playerColumn'), style: headerStyle)),
              SizedBox(
                  width: 64,
                  child: Text(st.t('performanceScore'),
                      style: headerStyle, textAlign: TextAlign.right)),
              const SizedBox(width: 20),
            ],
          ),
          const Divider(height: 12),
          ...sorted.map((p) => _scoreboardPlayerRow(st, d, p, players)),
        ],
      ),
    );
  }

  Widget _scoreboardPlayerRow(AppState st, MatchDetail d, MatchPlayer p,
      List<MatchPlayer> team) {
    final key = _playerKey(p);
    final expanded = _expandedPlayerKey == key;
    return Column(
      children: [
        InkWell(
          onTap: () =>
              setState(() => _expandedPlayerKey = expanded ? null : key),
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            decoration: p.isCurrentUser
                ? BoxDecoration(
                    color: AppTheme.primaryYellow.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(AppTheme.tileRadius),
                    border: Border.all(
                        color: AppTheme.primaryYellow.withOpacity(0.4)),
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
                      // 点名字进档案 (内层手势优先于整行的展开).
                      // MVP 徽章 (1.4.9 补漏): 整场 ACS 最高者, 复用
                      // 解析层 isMvp (henrik_api 按 ACS 取最高, 平分
                      // 取第一个); 不是 MVP 时不显示, 不占位.
                      GestureDetector(
                        onTap: () => _openPlayer(st, p),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                p.name,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (p.isMvp) ...[
                              const SizedBox(width: 6),
                              _mvpBadge(st),
                            ],
                          ],
                        ),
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
                              '#${p.tag} · ${p.agentName == null ? st.t('noData') : GameTerms.localizeAgent(p.agentName!, st.locale)}'
                              '${_tierSuffix(p.currentTier, p.currentTierName, st, mode: d.mode)}',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                // 表现评分 (ACS) + K/D/A: 数字为主.
                SizedBox(
                  width: 64,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('${p.acs ?? '—'}', style: AppTheme.num(15, w: FontWeight.w500)),
                      Text(
                          '${p.kills ?? '—'}/${p.deaths ?? '—'}/${p.assists ?? '—'}',
                          style: AppTheme.num(11)),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  expanded ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: AppTheme.textMuted,
                ),
              ],
            ),
          ),
        ),
        if (expanded) _scoreboardPlayerDetail(st, d, p, team),
      ],
    );
  }

  /// 本局 MVP 徽章 (1.4.9 补漏, 复用旧逻辑: 整场 ACS 最高者).
  Widget _mvpBadge(AppState st) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.primaryYellow,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '★ ${st.t('mvp')}',
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: Colors.white,
        ),
      ),
    );
  }

  /// 记分板展开详情 (只保留核心数据, 用户确认): 个人 vs 团队均值条
  /// (伤害/击杀/助攻)、命中分布 (头/身/腿 % + 命中次数)、首杀/
  /// 下包/拆包/回合伤害. 全缺失的项不显示, 不补 0、不画假条.
  Widget _scoreboardPlayerDetail(AppState st, MatchDetail d, MatchPlayer p,
      List<MatchPlayer> team) {
    final dmgAvg = teamMean(team, (x) => x.damageMade);
    final killAvg = teamMean(team, (x) => x.kills);
    final astAvg = teamMean(team, (x) => x.assists);
    // 首杀: firstBloods 为空 = 本场无击杀数据可推导, 不显示 (不写 0).
    final fbCount = d.firstBloods.isEmpty
        ? null
        : countPlayerFirstBloods(d.firstBloods, p.name, p.tag);
    // 下包/拆包: 响应没带安包/拆除事件字段时不显示.
    final spike = d.bombEventsAvailable
        ? countPlayerSpikeEvents(d.rounds, p.puuid)
        : null;
    final adr = computeAdr(p.damageMade, d.roundsPlayed);
    final headTotal =
        (p.headShots ?? 0) + (p.bodyShots ?? 0) + (p.legShots ?? 0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 16),
          // 个人 vs 团队均值 (图例: 红条 = 个人, 灰条 = 团队均值).
          Row(
            children: [
              _legendDot(AppTheme.primaryYellow, st.t('personal')),
              const SizedBox(width: 12),
              _legendDot(AppTheme.textMuted, st.t('teamAvg')),
            ],
          ),
          const SizedBox(height: 4),
          if (dmgAvg != null)
            _avgBarRow(st.t('damage'), p.damageMade, dmgAvg),
          if (killAvg != null)
            _avgBarRow(st.t('kills'), p.kills, killAvg),
          if (astAvg != null)
            _avgBarRow(st.t('assists'), p.assists, astAvg),
          const SizedBox(height: 8),
          Text(
            st.t('hitDistribution'),
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          HitDistribution(
            headPct: headTotal == 0
                ? null
                : (p.headShots ?? 0) / headTotal * 100,
            bodyPct: headTotal == 0
                ? null
                : (p.bodyShots ?? 0) / headTotal * 100,
            legPct: headTotal == 0
                ? null
                : (p.legShots ?? 0) / headTotal * 100,
            headCount: headTotal == 0 ? null : p.headShots,
            bodyCount: headTotal == 0 ? null : p.bodyShots,
            legCount: headTotal == 0 ? null : p.legShots,
            headLabel: st.t('head'),
            bodyLabel: st.t('body'),
            legsLabel: st.t('legs'),
            noDataLabel: st.t('noData'),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 20,
            runSpacing: 4,
            children: [
              if (fbCount != null)
                _countChip(st.t('firstBlood'), '$fbCount'),
              if (spike != null) ...[
                _countChip(st.t('plants'), '${spike.plants}'),
                _countChip(st.t('defuses'), '${spike.defuses}'),
              ],
              if (adr != null)
                _countChip(st.t('roundDamage'), '$adr'),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _openPlayer(st, p),
              child: Text(st.t('viewProfile')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
            width: 8,
            height: 8,
            decoration:
                BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label,
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
      ],
    );
  }

  /// 个人 vs 团队均值条: 上行红条 = 个人值, 下行灰条 = 团队均值;
  /// 右侧 "个人 / 均值" 数字. 个人值缺失显示 —, 不补 0.
  Widget _avgBarRow(String label, int? personal, double avg) {
    final maxV = [
      personal?.toDouble() ?? 0,
      avg,
    ].reduce((a, b) => a > b ? a : b);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 52,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _bar(personal?.toDouble(), maxV, AppTheme.primaryYellow),
                const SizedBox(height: 2),
                _bar(avg, maxV, AppTheme.textMuted),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 76,
            child: Text(
              '${personal ?? '—'} / ${_fmtAvg(avg)}',
              textAlign: TextAlign.right,
              style: AppTheme.num(12),
            ),
          ),
        ],
      ),
    );
  }

  String _fmtAvg(double v) =>
      v.truncateToDouble() == v ? '${v.toInt()}' : v.toStringAsFixed(1);

  Widget _bar(double? value, double max, Color color) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: max > 0 ? ((value ?? 0) / max).clamp(0.0, 1.0) : 0,
        minHeight: 6,
        backgroundColor: AppTheme.border,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }

  Widget _countChip(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        Text(value, style: AppTheme.num(14, w: FontWeight.w500)),
      ],
    );
  }

  // ---- 选手页签 ----

  /// 选手页签: 特工头像条 + 选手卡 (表现评分、K/D/A、K/D、伤害、
  /// ADR、爆头率) + 每回合击杀条 + 攻防分表.
  Widget _playersTab(AppState st, MatchDetail d) {
    final selected = _selectedPlayer;
    if (selected == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Text(st.t('noData'),
            style:
                const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
      );
    }
    final ordered = _orderedPlayers(d);
    final split = selected.teamId.isEmpty
        ? null
        : attackDefensePlayerStats(
            d.rounds, d.kills, selected.puuid, selected.teamId);
    // 该选手的每武器击杀 (武器表用, 复用旧武器击杀卡逻辑).
    final weapons = playerWeaponKills(d.kills, selected);
    final strip = perRoundKills(d.rounds, selected.puuid);
    final adr = computeAdr(selected.damageMade, d.roundsPlayed);
    final showSplit = split != null &&
        (split.attack.rounds > 0 || split.defense.rounds > 0);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.pagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 特工头像条 (按表现评分排序, 选中描红边).
          SizedBox(
            height: 64,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: ordered.map((p) {
                final isSel = _playerKey(p) == _playerKey(selected);
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedPlayer = p),
                    child: Column(
                      children: [
                        Container(
                          decoration: isSel
                              ? BoxDecoration(
                                  border: Border.all(
                                      color: AppTheme.ctaRed, width: 2),
                                  borderRadius: BorderRadius.circular(AppTheme.tileRadius),
                                )
                              : null,
                          child: AgentAvatar(
                            agentName: p.agentName,
                            imageUrl: p.agentImage,
                            assets: st.valorantAssets,
                            size: 40,
                          ),
                        ),
                        const SizedBox(height: 2),
                        SizedBox(
                          width: 56,
                          child: Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              color: isSel
                                  ? AppTheme.textPrimary
                                  : AppTheme.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          // 选手卡.
          VCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CardAvatar(
                      cardSmallImage: selected.cardSmallImage,
                      name: selected.name,
                      size: 48,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            selected.riotId,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w500),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${selected.agentName == null ? st.t('noData') : GameTerms.localizeAgent(selected.agentName!, st.locale)}'
                            '${_tierSuffix(selected.currentTier, selected.currentTierName, st, mode: d.mode)}',
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    AgentAvatar(
                      agentName: selected.agentName,
                      imageUrl: selected.agentImage,
                      assets: st.valorantAssets,
                      size: 48,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _miniStat(
                        st.t('performanceScore'), '${selected.acs ?? '—'}'),
                    _miniStat(st.t('kills'), '${selected.kills ?? '—'}'),
                    _miniStat(st.t('deaths'), '${selected.deaths ?? '—'}'),
                    _miniStat(
                        st.t('assists'), '${selected.assists ?? '—'}'),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _miniStat(st.t('kd'),
                        selected.kd?.toStringAsFixed(2) ?? '—'),
                    _miniStat(
                        st.t('damage'), '${selected.damageMade ?? '—'}'),
                    _miniStat(st.t('adr'), '${adr ?? '—'}'),
                    _miniStat(
                        st.t('headshotRate'),
                        selected.headshotPct != null
                            ? '${selected.headshotPct!.toStringAsFixed(0)}%'
                            : '—'),
                  ],
                ),
              ],
            ),
          ),
          // 每回合击杀条 (绿 = 该回合所在队获胜, 红 = 落败, 灰 = 未知).
          if (d.rounds.isNotEmpty) ...[
            const SizedBox(height: 12),
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    st.t('perRoundKills'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: strip.map((c) {
                        final team = selected.teamId.toLowerCase();
                        final winningTeam = c.winningTeam;
                        final won = winningTeam != null &&
                            team.isNotEmpty &&
                            winningTeam.toLowerCase() == team;
                        final lost = winningTeam != null &&
                            team.isNotEmpty &&
                            winningTeam.toLowerCase() != team;
                        final bg = won
                            ? AppTheme.defenseGreen.withOpacity(0.18)
                            : lost
                                ? AppTheme.primaryYellow.withOpacity(0.18)
                                : AppTheme.bgSecondary;
                        return Container(
                          width: 34,
                          margin: const EdgeInsets.only(right: 4),
                          padding:
                              const EdgeInsets.symmetric(vertical: 4),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Column(
                            children: [
                              Text('R${c.roundNumber}',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textMuted)),
                              Text('${c.kills ?? '—'}',
                                  style: AppTheme.num(13, w: FontWeight.w500)),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ],
          // 攻防分表 (有攻守回合才显示; 某侧无回合时该行全为 —).
          if (showSplit) ...[
            const SizedBox(height: 12),
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    st.t('attackDefenseTable'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  _splitRowHeader(st),
                  const Divider(height: 12),
                  _splitRow(st, st.t('attack'), split.attack),
                  const SizedBox(height: 6),
                  _splitRow(st, st.t('defense'), split.defense),
                ],
              ),
            ),
          ],
          // 武器表 (1.4.9 补漏, 参考 App 选手页下半部分): 该选手
          // 每武器击杀, 只有武器 | 击杀两列. 爆头/伤害列 Henrik 不提供
          // 每武器数据 (击杀事件无爆头标记、伤害事件无武器字段), 直接
          // 不画这两列, 不编数据. 该选手无武器击杀时整块显示暂无数据
          // (不隐藏标题).
          const SizedBox(height: 12),
          VCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.t('weaponKills'),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 8),
                if (weapons.isEmpty)
                  Text(st.t('noData'),
                      style: const TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary))
                else ...[
                  _weaponTableHeader(st),
                  const Divider(height: 12),
                  ...weapons.map((w) => _weaponTableRow(st, w)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 全员按队排序 (红队、蓝队、其它队; 队内按表现评分降序).
  List<MatchPlayer> _orderedPlayers(MatchDetail d) {
    final groups = groupPlayersByTeam(d.allPlayers);
    List<MatchPlayer> sorted(List<MatchPlayer> ps) => [...ps]
      ..sort((a, b) => (b.acs ?? -1).compareTo(a.acs ?? -1));
    final red = sorted(groups['Red'] ?? groups['red'] ?? []);
    final blue = sorted(groups['Blue'] ?? groups['blue'] ?? []);
    final others = sorted(groups.entries
        .where((e) =>
            e.key.toLowerCase() != 'red' && e.key.toLowerCase() != 'blue')
        .expand((e) => e.value)
        .toList());
    return [...red, ...blue, ...others];
  }

  Widget _splitRowHeader(AppState st) {
    const style = TextStyle(fontSize: 11, color: AppTheme.textMuted);
    return Row(
      children: [
        Expanded(child: Text(st.t('playerColumn'), style: style)),
        SizedBox(
            width: 36,
            child:
                Text(st.t('kills'), style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 36,
            child: Text(st.t('deaths'),
                style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 36,
            child: Text(st.t('assists'),
                style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 56,
            child: Text(st.t('roundDamage'),
                style: style, textAlign: TextAlign.right)),
      ],
    );
  }

  Widget _splitRow(AppState st, String label, SidePlayerStats s) {
    final empty = s.rounds == 0;
    return Row(
      children: [
        Expanded(
          child: Text(label,
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w500)),
        ),
        SizedBox(
            width: 36,
            child: Text(empty ? '—' : '${s.kills}',
                textAlign: TextAlign.right, style: AppTheme.num(13, w: FontWeight.w500))),
        SizedBox(
            width: 36,
            child: Text(empty ? '—' : '${s.deaths}',
                textAlign: TextAlign.right, style: AppTheme.num(13, w: FontWeight.w500))),
        SizedBox(
            width: 36,
            child: Text(empty ? '—' : '${s.assists}',
                textAlign: TextAlign.right, style: AppTheme.num(13, w: FontWeight.w500))),
        SizedBox(
            width: 56,
            child: Text(
                empty
                    ? '—'
                    : (s.adr == null ? '—' : s.adr!.toStringAsFixed(0)),
                textAlign: TextAlign.right,
                style: AppTheme.num(13, w: FontWeight.w500))),
      ],
    );
  }

  /// 武器表表头: 武器 | 击杀 (与 _splitRowHeader 同款式).
  /// 只有两列: Henrik 不提供每武器爆头与伤害 (击杀事件无爆头标记、
  /// 伤害事件无武器字段), 爆头/伤害列直接不画, 不用 — 占位, 不编数据.
  Widget _weaponTableHeader(AppState st) {
    const style = TextStyle(fontSize: 11, color: AppTheme.textMuted);
    return Row(
      children: [
        Expanded(child: Text(st.t('weapon'), style: style)),
        SizedBox(
            width: 52,
            child:
                Text(st.t('kills'), style: style, textAlign: TextAlign.right)),
      ],
    );
  }

  /// 武器表一行: 武器图标 + 名字 | 击杀数.
  Widget _weaponTableRow(AppState st, WeaponKillStat w) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          if (w.iconUrl != null)
            Image.network(
              w.iconUrl!,
              width: 40,
              height: 15,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  const SizedBox(width: 40, height: 15),
            )
          else
            const SizedBox(width: 40, height: 15),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              GameTerms.localizeWeapon(w.weaponName, st.locale),
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
              width: 52,
              child: Text('${w.kills}',
                  textAlign: TextAlign.right, style: AppTheme.num(13, w: FontWeight.w500))),
        ],
      ),
    );
  }

  // ---- 回合页签 ----

  /// 回合页签: 回合选择 + 回合数据表 (分数/K/A/经济/装备) +
  /// 回合事件流 (击杀方、死亡时间、武器、死亡方).
  /// 回合级经济保留 (用户反馈 C 只删整场总经济/装备总价值).
  Widget _roundsTab(AppState st, MatchDetail d) {
    if (d.rounds.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: VCard(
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
      );
    }
    final round = d.rounds.firstWhere(
        (r) => r.roundNumber == _selectedRound,
        orElse: () => d.rounds.first);
    final assists = assistsByRoundAndPlayer(d.kills);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.pagePadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: d.rounds.map((r) {
                final selected = r.roundNumber == round.roundNumber;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('R${r.roundNumber}'),
                    selected: selected,
                    onSelected: (_) =>
                        setState(() => _selectedRound = r.roundNumber),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          VCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${st.t('roundData')} · R${round.roundNumber}',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 8),
                _roundTableHeader(st),
                const Divider(height: 12),
                ..._roundTableRows(st, d, round, assists),
              ],
            ),
          ),
          const SizedBox(height: 12),
          VCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  st.t('roundEvents'),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500),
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
                const SizedBox(height: 8),
                ..._roundEventsWidgets(st, d, round),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundTableHeader(AppState st) {
    const style = TextStyle(fontSize: 11, color: AppTheme.textMuted);
    return Row(
      children: [
        Expanded(child: Text(st.t('playerColumn'), style: style)),
        SizedBox(
            width: 36,
            child: Text(st.t('roundScore'),
                style: style, textAlign: TextAlign.right)),
        const SizedBox(
            width: 28,
            child:
                Text('K', style: style, textAlign: TextAlign.right)),
        const SizedBox(
            width: 28,
            child:
                Text('A', style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 44,
            child: Text(st.t('economy'),
                style: style, textAlign: TextAlign.right)),
        SizedBox(
            width: 64,
            child: Text(st.t('roundWeapon'),
                style: style, textAlign: TextAlign.right)),
      ],
    );
  }

  /// 回合数据表行: 按队分组 (红/蓝/其它), 队内按本回合分数降序.
  /// RoundPlayerStat 不带 teamId (解析器未填), 按 puuid 查
  /// MatchPlayer.teamId 归队; 查不到的进其它组, 不丢行.
  List<Widget> _roundTableRows(AppState st, MatchDetail d, MatchRound r,
      Map<int, Map<String, int>> assists) {
    final teamByPuuid = <String, String>{};
    for (final p in d.allPlayers) {
      if (p.puuid.isNotEmpty) teamByPuuid[p.puuid] = p.teamId;
    }
    final me = d.allPlayers
        .where((p) => p.isCurrentUser)
        .cast<MatchPlayer?>()
        .firstWhere((p) => p != null, orElse: () => null);
    final red = <RoundPlayerStat>[];
    final blue = <RoundPlayerStat>[];
    final others = <RoundPlayerStat>[];
    for (final s in r.playerStats) {
      final team = (teamByPuuid[s.puuid ?? ''] ?? '').toLowerCase();
      if (team == 'red') {
        red.add(s);
      } else if (team == 'blue') {
        blue.add(s);
      } else {
        others.add(s);
      }
    }
    int byScore(RoundPlayerStat a, RoundPlayerStat b) =>
        (b.score ?? -1).compareTo(a.score ?? -1);
    red.sort(byScore);
    blue.sort(byScore);
    others.sort(byScore);
    final widgets = <Widget>[];
    void addGroup(List<RoundPlayerStat> list, String? label, Color color) {
      if (list.isEmpty) return;
      if (label != null) {
        widgets.add(Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 2),
          child: Row(
            children: [
              Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: color)),
            ],
          ),
        ));
      }
      for (final s in list) {
        final isMe = me != null && s.puuid != null && s.puuid == me.puuid;
        final assistCount = assists[r.roundNumber]?[s.puuid ?? ''] ?? 0;
        widgets.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${s.name ?? '—'}#${s.tag ?? ''}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isMe
                        ? AppTheme.primaryYellow
                        : AppTheme.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(
                  width: 36,
                  child: Text('${s.score ?? '—'}',
                      textAlign: TextAlign.right, style: AppTheme.num(12))),
              SizedBox(
                  width: 28,
                  child: Text('${s.kills ?? '—'}',
                      textAlign: TextAlign.right, style: AppTheme.num(12))),
              SizedBox(
                  width: 28,
                  child: Text('$assistCount',
                      textAlign: TextAlign.right, style: AppTheme.num(12))),
              SizedBox(
                  width: 44,
                  child: Text('${s.credits ?? '—'}',
                      textAlign: TextAlign.right, style: AppTheme.num(12))),
              SizedBox(
                width: 64,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      s.weapon == null
                          ? '—'
                          : GameTerms.localizeWeapon(s.weapon!, st.locale),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textPrimary),
                    ),
                    if (s.armor != null && s.armor!.isNotEmpty)
                      Text(
                        s.armor!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textSecondary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ));
      }
    }

    addGroup(red, st.t('attack'), AppTheme.attackRed);
    addGroup(blue, st.t('defense'), AppTheme.defenseGreen);
    addGroup(others, null, AppTheme.textSecondary);
    return widgets;
  }

  /// 本回合事件流 (v1.4.8, v1.4.10 改版): 击杀 + 安包/拆包按回合内
  /// 时间排成一条. 时间只用比赛相对时间 (timeInRoundMs -> 0m3s),
  /// 缺失显示暂无数据; 击杀行显示杀者特工头像 + ID、死亡时间、
  /// 武器图标、击杀距离、受害者特工头像 (距离缺失显示 —);
  /// 安包/拆包时间来自 rounds[].plant_events / defuse_events,
  /// 事件数组为空但布尔值为真时只显示事件本身.
  List<Widget> _roundEventsWidgets(
      AppState st, MatchDetail d, MatchRound r) {
    final me = d.allPlayers
        .where((p) => p.isCurrentUser)
        .cast<MatchPlayer?>()
        .firstWhere((p) => p != null, orElse: () => null);
    final events = buildRoundEvents(r, d.kills);
    // v1.4.10: 击杀行按 puuid 查特工头像.
    final playersByPuuid = <String, MatchPlayer>{
      for (final p in d.allPlayers) p.puuid: p,
    };
    if (events.isEmpty) {
      if (r.bombPlanted) {
        return [
          _roundSpikeRow(
            st,
            const SpikeEvent(
              isPlant: true,
              site: null,
              timeInRoundMs: null,
            ),
            // 布尔值回退: 只有「已安包/已拆除」, 无安装者、无时间, 不编造.
            fallbackLabel:
                r.bombDefused ? st.t('bombDefused') : st.t('bombPlanted'),
          ),
        ];
      }
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            d.kills.isEmpty &&
                    r.plantEvents.isEmpty &&
                    r.defuseEvents.isEmpty
                ? st.t('noData')
                : st.t('roundNoKills'),
            style:
                const TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
        ),
      ];
    }
    return events
        .map((e) => e.kill != null
            ? _roundKillRow(st, e.kill!, me, playersByPuuid)
            : _roundSpikeRow(st, e.spike!))
        .toList();
  }

  /// 回合事件流里的一条击杀 (v1.4.10 改版, 对照国服参考 App):
  /// 杀者特工头像 + ID | 死亡时间 0m3s | 武器图标 | 击杀距离 |
  /// 受害者特工头像 + ID. 距离缺失显示 —, 时间缺失显示暂无数据;
  /// 本人名字仍加粗标红. 特工头像按 puuid 从对局玩家列表取,
  /// 找不到则按 name#tag 匹配, 再找不到显示首字母占位.
  Widget _roundKillRow(AppState st, KillEvent k, MatchPlayer? me,
      Map<String, MatchPlayer> playersByPuuid) {
    MatchPlayer? byPuuid(String? puuid) =>
        puuid == null ? null : playersByPuuid[puuid];
    MatchPlayer? byNameTag(String? name, String? tag) {
      if (name == null || tag == null) return null;
      for (final p in playersByPuuid.values) {
        if (p.name == name && p.tag == tag) return p;
      }
      return null;
    }

    final killer =
        byPuuid(k.killerPuuid) ?? byNameTag(k.killerName, k.killerTag);
    final victim =
        byPuuid(k.victimPuuid) ?? byNameTag(k.victimName, k.victimTag);
    final killerIsMe = me != null &&
        ((k.killerPuuid != null && k.killerPuuid == me.puuid) ||
            (k.killerName == me.name && k.killerTag == me.tag));
    final victimIsMe = me != null &&
        ((k.victimPuuid != null && k.victimPuuid == me.puuid) ||
            (k.victimName == me.name && k.victimTag == me.tag));
    final timeText =
        formatTimeInRoundShort(k.timeInRoundMs) ?? st.t('noData');
    final distance = k.killDistanceM;
    final distanceText =
        distance == null ? '—' : '${distance.toStringAsFixed(0)}m';
    TextStyle nameStyle(bool isMe) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: isMe ? AppTheme.primaryYellow : AppTheme.textPrimary,
        );
    Widget agentAvatar(MatchPlayer? p) => AgentAvatar(
          agentName: p?.agentName,
          imageUrl: p?.agentImage,
          assets: st.valorantAssets,
          size: 28,
        );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          agentAvatar(killer),
          const SizedBox(width: 6),
          Expanded(
            flex: 2,
            child: Text(
              '${k.killerName ?? st.t('noData')}#${k.killerTag ?? ''}',
              style: nameStyle(killerIsMe),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(timeText, style: AppTheme.num(11)),
          ),
          if (k.weaponIconUrl != null)
            Image.network(
              k.weaponIconUrl!,
              width: 36,
              height: 14,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  const SizedBox(width: 36, height: 14),
            )
          else
            const SizedBox(width: 36, height: 14),
          SizedBox(
            width: 32,
            child: Text(
              distanceText,
              style: AppTheme.num(11),
              textAlign: TextAlign.center,
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '${k.victimName ?? st.t('noData')}#${k.victimTag ?? ''}',
              style: nameStyle(victimIsMe),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
            ),
          ),
          const SizedBox(width: 6),
          agentAvatar(victim),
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
                fontWeight: FontWeight.w500,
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

  // ---- 时刻页签 ----

  /// 时刻页签: 击杀时间轴 + 回合/玩家/武器筛选 (v1.4.9 选人后标
  /// 击杀/阵亡徽章 + 击杀数 · 阵亡数).
  Widget _momentsTab(AppState st, MatchDetail d) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.pagePadding),
      child: KillTimelineCard(kills: d.kills, t: st.t),
    );
  }
}
