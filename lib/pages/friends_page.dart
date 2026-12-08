import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/game_terms.dart';
import '../services/models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import '../widgets/rank_icon.dart';
import 'player_page.dart';

/// 关注列表 (v1.4.8, 后端 1.2.8): 只做真实存在的东西.
/// - 关注由用户手动按 Riot ID 添加, 以后端 /me/follows 为准
///   (App 启动/登录时同步, 换机/重登保留); 本机 SharedPreferences
///   只做离线缓存, 未登录或同步失败时照常用.
/// - 顶部 关注 / 收藏两个 Tab (v2.0.0 F): 关注 Tab 是原列表不变;
///   收藏 Tab 显示用户收藏的玩家. 收藏 = 关注的一种标记, 复用
///   follows 的数据结构与接口 (H1 2.0.0: 后端 follows.is_favorite,
///   PATCH /me/follows/:id/favorite, 随 GET /me/follows 同步,
///   换机登录后仍在); 本机 SharedPreferences 只做离线缓存.
///   没有收藏时显示空状态, 不编数据.
/// - 每行显示轻量档案查到的真实数据: 卡面头像、Riot ID、段位 + RR、
///   最近活跃 (= 最近一场比赛时间), 以及该行数据的更新时间
///   (轻量档案最后一次成功拉取的时间, 从未拉取显示暂无数据).
/// - 实时在线状态: Henrik 与 Riot 官方 API 均无 presence 端点,
///   无法查询任何人的在线状态, 因此状态一律显示「未知」,
///   绝不显示假的在线/游戏中/离线 (v2.0.5: 页顶说明卡已去掉).
/// - 手动刷新按钮重新拉取轻量档案; 未登录/无网络时各行显示暂无数据.
///
/// v1.4.5 限流保护: 10 个关注 × 每次 3 次附属调用 ≈ 30 次请求,
/// 已触免费 Key 30 req/min 上限. 因此刷新改为 AppState
/// refreshFriendsSequentially: 顺序一个一个拉 (不并行突发),
/// 结果进 10 分钟内存缓存, 窗口内重复刷新直接复用不发请求.
/// 本页不再每行一个 FutureBuilder 各自并行拉取.
class FriendsPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const FriendsPage({super.key, required this.state, required this.prefs});

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _FriendsPageState extends State<FriendsPage> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    // 进页即逐个刷新 (缓存命中不发请求); 行随拉取逐个填入.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.state.refreshFriendsSequentially(widget.state.friends);
    });
  }

  /// 星标收藏 (H1 2.0.0): 走 AppState.toggleFavorite, 有后端行时调
  /// PATCH /me/follows/:id/favorite, 换机登录后收藏仍在.
  Future<void> _toggleFavorite(String riotId) async {
    await widget.state.toggleFavorite(riotId, widget.prefs);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return '—';
    // v1.4.10: 后端 ISO 时间是 UTC, 转北京时间再显示; 本地时间原样.
    d = toShanghai(d);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _add() async {
    final ok =
        await widget.state.addFriend(_controller.text, widget.prefs);
    if (!mounted) return;
    if (ok) {
      _controller.clear();
      setState(() {});
      // 新关注立即拉取 (已在列表里的关注走缓存, 不重复发请求).
      widget.state.refreshFriendsSequentially(widget.state.friends);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('invalidRiotId'))),
      );
    }
  }

  Future<void> _remove(String riotId) async {
    final st = widget.state;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(st.t('removeFriend')),
        content: Text(
            st.t('confirmRemoveFriend', params: {'name': riotId})),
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
    if (confirmed == true && mounted) {
      await st.removeFriend(riotId, widget.prefs);
      setState(() {});
    }
  }

  void _open(String riotId) {
    final st = widget.state;
    // 关注行已拉到的轻量档案自带 puuid: 点人进档案优先用 puuid
    // (身份稳定, 不受改名影响); 无缓存时用后端关注行的 puuid,
    // 再没有才用 name+tag 回退.
    final cachedPuuid = st.cachedLightProfile(riotId)?.profile.puuid ??
        st.followRowFor(riotId)?.puuid;
    final identity = PlayerIdentity(
      puuid: (cachedPuuid == null || cachedPuuid.isEmpty)
          ? null
          : cachedPuuid,
      name: riotId.split('#').first,
      tag: riotId.split('#').length > 1 ? riotId.split('#')[1] : '',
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
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: AppBar(
              title: Text(st.t('friends')),
              actions: [
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: st.t('refresh'),
                  // 逐个刷新进行中禁用, 防止叠加突发; 10 分钟缓存窗口内
                  // 重复刷新直接复用缓存, 不发请求.
                  onPressed: st.friendsRefreshing
                      ? null
                      : () => st.refreshFriendsSequentially(st.friends),
                ),
              ],
              bottom: TabBar(
                labelColor: AppTheme.ctaRed,
                unselectedLabelColor: AppTheme.textSecondary,
                indicatorColor: AppTheme.ctaRed,
                labelStyle: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w500),
                unselectedLabelStyle: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w500),
                tabs: [
                  Tab(text: st.t('friends')),
                  Tab(text: st.t('favorites')),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                _followTab(st),
                _favoritesTab(st),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 关注 Tab: 原列表不变 (添加行 + 关注列表).
  Widget _followTab(AppState st) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.pagePadding, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  decoration: InputDecoration(
                    hintText: st.t('friendRiotIdHint'),
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _add,
                child: Text(st.t('addFriend')),
              ),
            ],
          ),
        ),
        Expanded(
          child: st.friends.isEmpty
              ? StateScreen(
                  icon: Icons.group_add_outlined,
                  title: st.t('friends'),
                  desc: st.t('friendsEmpty'),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(AppTheme.pagePadding),
                  itemCount: st.friends.length,
                  itemBuilder: (context, i) =>
                      _friendRow(st, st.friends[i]),
                ),
        ),
      ],
    );
  }

  /// 收藏 Tab: 只显示已星标的关注 (同一份关注数据, 按星标过滤);
  /// 没有收藏时显示空状态, 不编数据.
  Widget _favoritesTab(AppState st) {
    final favorites = st.friends
        .where((r) => st.favoriteRiotIds.contains(r.toLowerCase()))
        .toList();
    if (favorites.isEmpty) {
      return StateScreen(
        icon: Icons.star_border,
        title: st.t('favorites'),
        desc: st.t('favoritesEmpty'),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(AppTheme.pagePadding),
      itemCount: favorites.length,
      itemBuilder: (context, i) => _friendRow(st, favorites[i]),
    );
  }

  Widget _friendRow(AppState st, String riotId) {
    // 行数据只读内存缓存: 逐个刷新由 AppState 驱动, 行随之逐个填入,
    // 不再每行各自并行发请求.
    final result = st.cachedLightProfile(riotId);
    final profile = result?.profile;
    final lastMatch = (result == null || result.matches.isEmpty)
        ? null
        : result.matches.first.startedAt;
    final loading = result == null &&
        (st.friendsRefreshing || st.isLightProfileLoading(riotId));
    // v2.0.1: 拉取失败的行不再永远载入中 — 显示失败文案 + 重试点按.
    final loadError = st.lightProfileError(riotId);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: VCard(
        // 卡片用 VCard 默认内边距 (all 16), 与其他卡片一致.
        child: InkWell(
          onTap: () => _open(riotId),
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Row(
            children: [
              CardAvatar(
                cardSmallImage: profile?.cardSmallImage,
                name: riotId.split('#').first,
                size: 48,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      riotId,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    if (loading)
                      Text(st.t('loading'),
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary))
                    else if (profile == null && loadError != null)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              st.t(loadError),
                              style: const TextStyle(
                                  fontSize: 12, color: AppTheme.lossRed),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => st.retryLightProfile(riotId,
                                affinity:
                                    st.followRowFor(riotId)?.affinity),
                            child: Text(
                              st.t('retry'),
                              style: const TextStyle(
                                  fontSize: 12, color: AppTheme.ctaRed),
                            ),
                          ),
                        ],
                      )
                    else
                      // 2.1.2: 段位文字前加段位图标 (取自轻量档案的
                      // 真实 currentTier; tier 未知时只显示文字,
                      // 不编造图标).
                      Row(
                        children: [
                          if (profile != null &&
                              profile.currentTier != null &&
                              profile.currentTier! > 0) ...[
                            RankTierIcon(
                                tier: profile.currentTier, size: 16),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              profile == null
                                  ? st.t('noData')
                                  : '${GameTerms.localizeRank(tier: profile.currentTier, englishName: profile.currentTierName, locale: st.locale) ?? st.t('noData')}'
                                      '${profile.rankingInTier != null ? ' · ${profile.rankingInTier} RR' : ''}'
                                      '${profile.accountLevel != null ? ' · Lv ${profile.accountLevel}' : ''}',
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        const Icon(Icons.schedule,
                            size: 12, color: AppTheme.textMuted),
                        const SizedBox(width: 4),
                        Text(
                          '${st.t('lastActive')}: ${lastMatch != null ? _fmtDate(lastMatch) : st.t('noData')}',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        const Icon(Icons.update,
                            size: 12, color: AppTheme.textMuted),
                        const SizedBox(width: 4),
                        Text(
                          // 该行数据的更新时间 = 轻量档案最后成功拉取时间;
                          // 从未拉取显示暂无数据, 不编造.
                          '${st.t('dataUpdatedAt')}: ${st.lightProfileCachedAt(riotId) != null ? _fmtDate(st.lightProfileCachedAt(riotId)) : st.t('noData')}',
                          style: const TextStyle(
                              fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // 星标收藏 (H1 2.0.0): 点一下收藏 / 取消收藏, 走后端
                  // PATCH /me/follows/:id/favorite, 换机同步.
                  IconButton(
                    icon: Icon(
                      st.favoriteRiotIds.contains(riotId.toLowerCase())
                          ? Icons.star
                          : Icons.star_border,
                      size: 20,
                      color: st.favoriteRiotIds.contains(riotId.toLowerCase())
                          ? AppTheme.ctaRed
                          : AppTheme.textMuted,
                    ),
                    tooltip: st.t('favorites'),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => _toggleFavorite(riotId),
                  ),
                  const SizedBox(height: 4),
                  Container(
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
                        fontWeight: FontWeight.w500,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: () => _remove(riotId),
                    child: Text(
                      st.t('removeFriend'),
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.ctaRed),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
