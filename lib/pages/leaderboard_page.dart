import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/game_terms.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../services/time_format.dart';
import '../services/valorant_assets.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import '../widgets/rank_icon.dart';
import 'player_page.dart';
import 'settings_page.dart';

/// 排行榜页 (v1.4.8, 后端 1.2.8): 每赛区前 500 名 Radiant.
///
/// - 数据只来自后端快照 (GET /api/v1/leaderboard/{region}), App 不直连
///   Henrik; 读榜不扣配额. 首次点开从未查过的玩家走完整查询扣 1 次,
///   点之前用弹窗明说 (免费显示今日剩余次数, PRO 显示不限次).
/// - 赛区 AP / NA / EU / KR / BR / LATAM 可切换, 赛区之间绝不混排;
///   只显示当前赛季 (Henrik 排行榜无 Act 参数, 历史赛季未接入).
/// - 排名变化只能由后端最近两次快照按 puuid 对比得出; 只有一笔快照时
///   显示 "—" 并在页脚注明. 匿名行 (无 puuid、无名字) 置灰、不可点.
/// - 初始载入前 100 名, 点"加载更多"每次 +100, 直至 500; 搜寻框只在
///   已载入的 500 名内做本地过滤, 不发请求.
/// - 商用许可未确认 (Henrik ticket-01342, 用户尚未确认发出): 本页只
///   展示公开榜单快照, 不做批量玩家分析, 不拉取 500 名玩家的对局数据.
/// - 榜单是当前赛季快照, 不是生涯终身数据; 页脚标明数据来源与更新时间.
class LeaderboardPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const LeaderboardPage({super.key, required this.state, required this.prefs});

  @override
  State<LeaderboardPage> createState() => _LeaderboardPageState();
}

const _kRegions = ['ap', 'na', 'eu', 'kr', 'br', 'latam'];

// 2.0.6: 段位名按当前语言本地化 (港服名), 不再用本文件英文表.
// 榜单前 500 名原则上全是 Radiant, 但以实际 tier 值为准, 不硬写.
// 旧 _tierName 英文表已删除, 统一走 GameTerms.localizeRank.

class _LeaderboardPageState extends State<LeaderboardPage> {
  late String _region;
  LeaderboardSnapshot? _snapshot;
  bool _loading = true;
  bool _loadFailed = false;
  // v1.4.10: 未登录时显示登录提示, 不显示「同步中/载入失败」.
  bool _needsLogin = false;
  String _query = '';
  int _visibleCount = 100;
  final _searchController = TextEditingController();
  // 2.0.0 G (任务书 §三): 按地区缓存 + 缓存优先 + 有限次自动重试.
  // _cache: 每赛区最新一次成功快照, 切换赛区先显示缓存、后台再更新.
  final _cache = <String, LeaderboardSnapshot>{};
  // 后台刷新进行中 (已显示缓存时): 状态行转小圈, 不整页转圈.
  bool _backgroundLoading = false;
  // 并发守卫: 每次 _load / 切区 _loadSeq +1, 旧的在途结果直接丢弃,
  // 绝不出现两个同步同时跑、旧区数据盖住新区的情况.
  int _loadSeq = 0;
  // 自动重试上限 (首次无缓存时): 最多 4 次, 延迟 3s / 6s / 10s.
  static const _maxAttempts = 4;
  static const _retryDelays = [
    Duration(seconds: 3),
    Duration(seconds: 6),
    Duration(seconds: 10),
  ];

  @override
  void initState() {
    super.initState();
    _region = widget.state.region;
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// 排行榜读取 (2.0.0 G, 任务书 §三):
  /// - 有缓存: 先显示缓存 (不转整页圈), 后台读一次更新;
  ///   后台读失败只记日志, 继续显示缓存, 不弹失败.
  /// - 无缓存: 首次进入自动触发后端懒同步, 同步成功自动刷新页面;
  ///   读失败或后端仍在同步 (status syncing) 时自动重试, 最多
  ///   _maxAttempts 次, 每次间隔拉长; 耗尽后才显示失败态.
  /// - 切区 / 重复进入时 _loadSeq +1, 旧的在途结果直接丢弃,
  ///   不做重复 / 并发同步; 全程没有手动刷新按钮.
  Future<void> _load() async {
    // v1.4.10: 未登录时不发请求, 直接显示登录提示 (之前显示
    // 「排行榜同步中/载入失败」, 误导用户以为是同步问题; 查人页
    // 未登录时就是锁头 + 前往设置, 这里保持一致).
    if (!widget.state.backendLoggedIn) {
      setState(() {
        _loading = false;
        _loadFailed = false;
        _needsLogin = true;
      });
      return;
    }
    final region = _region;
    final seq = ++_loadSeq;
    final cached = _cache[region];
    if (cached != null) {
      setState(() {
        _snapshot = cached;
        _loading = false;
        _loadFailed = false;
        _needsLogin = false;
        _backgroundLoading = true;
      });
      final snap = await widget.state.api.fetchLeaderboard(region);
      if (!mounted || seq != _loadSeq || _region != region) return;
      setState(() {
        _backgroundLoading = false;
        // 同步中快照 (无榜) 绝不盖掉已显示的缓存榜.
        if (snap != null && snap.status != 'syncing') {
          _cache[region] = snap;
          _snapshot = snap;
          _loadFailed = false;
        }
      });
      if (snap == null) {
        debugPrint(
            '[leaderboard] background refresh failed region=$region (kept cache)');
      }
      return;
    }
    setState(() {
      _loading = true;
      _loadFailed = false;
      _needsLogin = false;
    });
    var attempt = 0;
    LeaderboardSnapshot? snap;
    while (attempt < _maxAttempts) {
      attempt++;
      snap = await widget.state.api.fetchLeaderboard(region);
      if (!mounted || seq != _loadSeq || _region != region) return;
      // 有榜且不在同步中: 成功, 直接出结果.
      if (snap != null && snap.status != 'syncing') break;
      if (attempt < _maxAttempts) {
        final delay = _retryDelays[attempt - 1];
        debugPrint(
            '[leaderboard] region=$region attempt=$attempt status=${snap?.status ?? 'read-failed'} retry in ${delay.inSeconds}s');
        await Future.delayed(delay);
        if (!mounted || seq != _loadSeq || _region != region) return;
      }
    }
    if (!mounted || seq != _loadSeq || _region != region) return;
    setState(() {
      _loading = false;
      // 同步中快照不进缓存: 下次进入重新走自动重试循环, 不会卡在
      // 一张空榜上.
      if (snap != null && snap.status != 'syncing') {
        _cache[region] = snap;
      }
      if (snap != null) {
        _snapshot = snap;
      }
      _loadFailed = snap == null || snap.status == 'syncing';
      _visibleCount = 100;
    });
    if (_loadFailed) {
      debugPrint(
          '[leaderboard] region=$region load failed after $attempt attempts');
    }
  }

  /// 去设置页登录, 返回后重载榜单 (登录状态可能已变).
  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SettingsPage(state: widget.state, prefs: widget.prefs),
      ),
    );
    if (!mounted) return;
    _load();
  }

  void _switchRegion(String region) {
    if (region == _region) return;
    setState(() {
      _region = region;
      _query = '';
      _searchController.clear();
      _visibleCount = 100;
    });
    widget.state.setRegion(region, widget.prefs);
    _load();
  }

  List<LeaderboardEntry> get _filtered {
    final snap = _snapshot;
    if (snap == null) return const [];
    return filterLeaderboardEntries(snap.players, _query);
  }

  String _fmtTime(DateTime? d) {
    if (d == null) return '—';
    // v1.4.10: 后端快照时间是 UTC, 转北京时间再显示.
    d = toShanghai(d);
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  /// 点榜单玩家进个人页: 先弹窗明说要扣 1 次查询 (免费显示今日剩余,
  /// PRO 显示不限次; 剩余次数未知时只说扣 1 次, 不编数字).
  /// 匿名行不调用本方法 (行本身不可点).
  Future<void> _openPlayer(LeaderboardEntry entry) async {
    final st = widget.state;
    final isPro = st.quotaPlan == 'pro';
    final remaining = st.quotaRemaining;
    final String message;
    if (isPro) {
      message = st.t('leaderboardQuotaPro');
    } else if (remaining != null) {
      message = st.t('leaderboardQuotaCost', params: {
        'remaining': '$remaining',
        'total': '${st.quotaTotal}',
      });
    } else {
      message = st.t('leaderboardQuotaCostUnknown');
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.riotId),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(st.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(st.t('confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final identity = PlayerIdentity(
      puuid: (entry.puuid == null || entry.puuid!.isEmpty)
          ? null
          : entry.puuid,
      name: entry.gameName ?? '',
      tag: entry.tagLine ?? '',
    );
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          state: st,
          prefs: widget.prefs,
          identity: identity,
          region: _region,
          leaderboardRank: entry.rank,
          leaderboardRegion: _region,
        ),
      ),
    );
  }

  Widget _rankChangeChip(LeaderboardEntry e) {
    final st = widget.state;
    if (e.isNew) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: AppTheme.primaryYellow.withOpacity(0.2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          st.t('leaderboardNew'),
          style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: AppTheme.primaryYellow),
        ),
      );
    }
    final c = e.rankChange;
    if (c == null) return const Text('—', style: TextStyle(fontSize: 12, color: AppTheme.textMuted));
    if (c == 0) return const Text('—', style: TextStyle(fontSize: 12, color: AppTheme.textMuted));
    final up = c > 0;
    return Text(
      up ? '▲ $c' : '▼ ${-c}',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: up ? Colors.green : Colors.red,
      ),
    );
  }

  Widget _row(LeaderboardEntry e, int index) {
    final st = widget.state;
    final isTop3 = e.rank <= 3 && _query.isEmpty;
    final rankColor = e.rank == 1
        ? const Color(0xFFFFD700)
        : e.rank == 2
            ? const Color(0xFFC0C0C0)
            : e.rank == 3
                ? const Color(0xFFCD7F32)
                : AppTheme.textPrimary;
    final name = e.isAnonymous
        ? st.t('leaderboardAnonymous')
        : e.riotId;
    // 玩家卡面头像 (v1.4.9): Henrik v3 card UUID -> valorant-api.com
    // media; 匿名玩家无 card, 用占位图 (名字传空串 -> 显示 '?').
    // v1.4.10: 匿名行点按不再是死点击, 弹提示说明原因.
    final avatarUrl = ValorantAssets.playerCardIcon(e.playerCardId);
    final tile = InkWell(
      onTap: e.isAnonymous
          ? () => ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                    content: Text(st.t('leaderboardAnonymousHint'))),
              )
          : () => _openPlayer(e),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppTheme.border)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 40,
              child: Text(
                '#${e.rank}',
                style: TextStyle(
                  fontSize: isTop3 ? 17 : 15,
                  fontWeight: FontWeight.w400,
                  color: rankColor,
                ),
              ),
            ),
            CardAvatar(
              cardSmallImage: avatarUrl,
              name: e.isAnonymous ? '' : e.riotId,
              size: 40,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: e.isAnonymous
                          ? AppTheme.textMuted
                          : AppTheme.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${GameTerms.localizeRank(tier: e.tier, locale: st.locale) ?? st.t('unranked')} · ${st.t('leaderboardWins')} ${e.wins ?? '—'}',
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // 2.1.2: 右侧显示段位图标 + RR (图标取自后端榜单
                // 每行的真实 tier, 不是由 RR 推算的; tier 未知时
                // 只显示 RR, 不编造图标).
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (e.tier != null && e.tier! > 0) ...[
                      RankTierIcon(tier: e.tier, size: 22),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      '${e.rr} RR',
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: AppTheme.textPrimary),
                    ),
                  ],
                ),
                _rankChangeChip(e),
              ],
            ),
            if (!e.isAnonymous) ...[
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right,
                  size: 18, color: AppTheme.textMuted),
            ],
          ],
        ),
      ),
    );
    return Opacity(opacity: e.isAnonymous ? 0.6 : 1.0, child: tile);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        final snap = _snapshot;
        final filtered = _filtered;
        final searching = _query.isNotEmpty;
        final shown =
            searching ? filtered : filtered.take(_visibleCount).toList();
        final canLoadMore =
            !searching && filtered.length > _visibleCount;
        return Scaffold(
          appBar: AppBar(
            // 2.0.0 G: 没有手动刷新按钮 — 首次同步、过期更新、失败重试
            // 全部自动做, 不要求用户手动刷新.
            title: Text(st.t('leaderboard')),
          ),
          body: Column(
            children: [
              // 赛区切换 (六区, 绝不混排); 默认用 AppState 当前赛区.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.pagePadding, vertical: 8),
                child: Row(
                  children: _kRegions.map((r) {
                    final selected = r == _region;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(r.toUpperCase()),
                        selected: selected,
                        onSelected: (_) => _switchRegion(r),
                      ),
                    );
                  }).toList(),
                ),
              ),
              // 搜寻框: 只在已载入的 500 名内本地过滤.
              Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.pagePadding, vertical: 4),
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: st.t('leaderboardSearchHint'),
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear, size: 20),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              // 状态行: 当前赛季 + 更新时间 (+ 数据较旧提示).
              Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: AppTheme.pagePadding, vertical: 4),
                child: Row(
                  children: [
                    Text(
                      st.t('leaderboardCurrentSeason'),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        snap == null
                            ? ''
                            : st.t('leaderboardUpdatedAt', params: {
                                'time': _fmtTime(snap.fetchedAt),
                              }),
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ),
                    if (_backgroundLoading)
                      Row(
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            st.t('leaderboardUpdating'),
                            style: const TextStyle(
                                fontSize: 11, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    if (snap != null && snap.stale)
                      Text(
                        st.t('leaderboardStaleNote'),
                        style: const TextStyle(
                            fontSize: 11, color: Colors.orange),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _needsLogin
                    ? StateScreen(
                        icon: Icons.lock_outline,
                        title: st.t('unauthorized'),
                        desc: st.t('backendNotLoggedIn'),
                        actionLabel: st.t('goToSettings'),
                        onAction: _openSettings,
                      )
                    : _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _loadFailed
                            ? StateScreen(
                                icon: Icons.leaderboard,
                                title: st.t('leaderboardLoadError'),
                                desc: st.t('leaderboardSyncing'),
                                actionLabel: st.t('leaderboardRetry'),
                                onAction: _load,
                              )
                            : snap != null && snap.status == 'syncing'
                                ? StateScreen(
                                    icon: Icons.leaderboard,
                                    title: st.t('leaderboardSyncing'),
                                    desc: st.t('leaderboardSourceNote'),
                                  )
                                : searching && filtered.isEmpty
                                    ? StateScreen(
                                        icon: Icons.search_off,
                                        title:
                                            st.t('leaderboardSearchNoResult'),
                                        desc: '',
                                      )
                                    : ListView.builder(
                                        itemCount: shown.length +
                                            (canLoadMore ? 1 : 0) +
                                            1,
                                        itemBuilder: (context, i) {
                                          if (i < shown.length) {
                                            return _row(shown[i], i);
                                          }
                                          if (canLoadMore && i == shown.length) {
                                            return Padding(
                                              padding: const EdgeInsets.symmetric(
                                                  vertical: 12),
                                              child: Center(
                                                child: OutlinedButton(
                                                  onPressed: () => setState(() {
                                                    _visibleCount += 100;
                                                  }),
                                                  child: Text(st.t(
                                                      'leaderboardLoadMore')),
                                                ),
                                              ),
                                            );
                                          }
                                          // 页脚: 数据来源 + 排名变化说明 (诚实标注,
                                          // 不是生涯终身数据, 只是当前赛季快照) +
                                          // 匿名行说明 (灰色行为匿名玩家, 点按有提示).
                                          return Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                                AppTheme.pagePadding,
                                                12,
                                                AppTheme.pagePadding,
                                                24),
                                            child: Text(
                                              '${st.t('leaderboardSourceNote')}\n${st.t('leaderboardRankChangeNote')}\n${st.t('leaderboardAnonymousNote')}',
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  height: 1.6,
                                                  color: AppTheme.textMuted),
                                            ),
                                          );
                                        },
                                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
