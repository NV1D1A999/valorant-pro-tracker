import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api.dart';
import '../services/henrik_api.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../services/season_table.dart';
import '../services/time_format.dart';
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
/// 查询; 对局详情/关注页不传快照, 本页按 puuid (优先) 或 name+tag
/// 自行加载 (AppState.fetchPlayerPage, 轻量优先、守卫 403 回退完整查询).
/// Henrik 短赛季 id -> 人话赛季名 (D9, 2026-12-04 真机截图: 个人页直接
/// 显示 "e11a6" 这种原始 id, 用户看不懂).
/// Henrik by_season 的键是 e{episode}a{act} 形式的短 id, 按时间顺序数
/// Episode 组: e1–e9 = EPISODE 1–9 (各 3 Act), e10 = V25, e11 = V26
/// (各 6 Act). 校验: 2026-12-04 当前赛季是 V26 ACT VI, 截图里的
/// e11a6 正好是第 11 组第 6 个 Act, 对得上; 不是 EPISODE 11 (官方表
/// 里没有 EPISODE 11).
/// 传入 UUID 时直接按 uuid 查表; 映射不上 (未知 id / 越界, 如
/// "e12aV27" — act 部分不是数字, 不符合 e{ep}a{act} 形态) 时返回
/// unknownLabel (默认 "未知赛季"), 绝不把原始 id 显示给用户.
/// 纯函数, 可单测.
String seasonDisplayName(String seasonId, List<SeasonAct> acts,
    {String unknownLabel = '未知赛季'}) {
  final id = seasonId.trim();
  for (final a in acts) {
    if (a.uuid.toLowerCase() == id.toLowerCase()) return a.label;
  }
  final m =
      RegExp(r'^e(\d+)a(\d+)$', caseSensitive: false).firstMatch(id);
  if (m == null) return unknownLabel;
  final ep = int.tryParse(m.group(1)!);
  final act = int.tryParse(m.group(2)!);
  if (ep == null || act == null || ep < 1 || act < 1) return unknownLabel;
  // 按首次出现顺序给 Episode 分组 (acts 保证按时间升序).
  final groups = <String, List<SeasonAct>>{};
  final order = <String>[];
  for (final a in acts) {
    if (!groups.containsKey(a.episode)) {
      groups[a.episode] = [];
      order.add(a.episode);
    }
    groups[a.episode]!.add(a);
  }
  if (ep > order.length) return unknownLabel;
  final group = groups[order[ep - 1]]!;
  if (act > group.length) return unknownLabel;
  return group[act - 1].label;
}

/// 历史赛季表现里值得显示的行 (v2.0.2): 只留至少有一项真实数据的赛季
/// (场次 > 0, 或有最终段位, 或胜场 > 0); 全空的行 (如 Henrik 返回的
/// "e12aV27" 占位条目: 场次 —、段位/胜率全是暂无数据) 和 0 场 0 胜的
/// 行直接隐藏, 不占一行. 纯函数, 可单测.
List<SeasonStats> visibleSeasonRows(List<SeasonStats> seasons) {
  return seasons
      .where((s) =>
          (s.games ?? 0) > 0 || s.finalRankName != null || (s.wins ?? 0) > 0)
      .toList();
}

class PlayerPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;

  /// 本页玩家身份: puuid 优先 (对局详情自带), 无 puuid 时 name+tag.
  final PlayerIdentity identity;

  /// 已有数据快照 (搜索页传入, 免重复查询); 为 null 时本页自行加载.
  final PlayerPageData? initialData;

  /// 查询地区; 为 null 时用 AppState 当前地区.
  final String? region;

  /// 从排行榜点进来时带上的榜单名次 (v1.4.8): 在页顶以小徽章显示
  /// “AP #128”, 不写入玩家数据模型, 只是本次打开的榜单位置.
  final int? leaderboardRank;
  final String? leaderboardRegion;

  const PlayerPage({
    super.key,
    required this.state,
    required this.prefs,
    required this.identity,
    this.initialData,
    this.region,
    this.leaderboardRank,
    this.leaderboardRegion,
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
  // H2 (2.0.0): 后端缓存是否超过 6 小时 TTL + 生涯累积摘要.
  bool _cacheStale = false;
  LifetimeSummary? _lifetime;
  bool _loading = true;
  HenrikException? _error;
  // v2.0.1: 后台补全数据状态 (轻量路径数据不全时自动做一次完整查询).
  bool _completing = false;
  String? _completeError;
  bool _completeAttempted = false;
  // v2.0.1: 补全被免费次数用完挡住时为 true — 横幅只提示, 不给重试按钮.
  bool _completeBlocked = false;
  // v2.0.1: 刷新状态 — 有旧数据时刷新不清空页面, 只在顶部显示进度.
  bool _refreshing = false;
  String? _refreshError;
  // 最近一次成功加载的整页数据 (补全重试用).
  PlayerPageData? _lastData;
  // Phase 5 (截图问题 6): 本页历史「加载更多」状态 (size 20 -> 50).
  bool _matchesHasMore = true;
  bool _matchesLoadingMore = false;
  // v2.0.4: 历史页覆盖数据的活引用 (见 history_page.dart 的
  // PlayerMatchesOverride) — HistoryPage 是独立路由, 只传构造
  // 时快照的话加载更多永远刷不出新数据; 这里改字段就同步 holder.
  late final PlayerMatchesOverride _historyOverride;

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
      _cacheStale = snapshot.cacheStale;
      _lifetime = snapshot.lifetime;
      _loading = false;
      _lastData = snapshot;
      // v2.0.1: 带快照进来也一样 — 轻量快照数据不全就后台补全.
      _maybeComplete(snapshot);
    } else {
      _load();
    }
    _historyOverride = PlayerMatchesOverride(
      matches: _matches,
      hasMore: _matchesHasMore,
      loadingMore: _matchesLoadingMore,
    );
  }

  /// 把本页历史状态同步到 HistoryPage 的活引用 (v2.0.4).
  void _syncHistoryOverride() {
    _historyOverride.update(
      matches: _matches,
      hasMore: _matchesHasMore,
      loadingMore: _matchesLoadingMore,
    );
  }

  @override
  void dispose() {
    _historyOverride.dispose();
    super.dispose();
  }

  /// 本页加载: 只写本页字段, 不碰共享 AppState 的档案.
  /// v2.0.1: 45 秒超时 (超时进错误页 + 重试, 不无限转圈); 成功后若是
  /// 轻量数据且关键字段缺失, 后台自动补全一次完整查询.
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _completeAttempted = false;
      _completeError = null;
      _refreshError = null;
    });
    try {
      final data = await widget.state
          .fetchPlayerPage(widget.identity, _region, widget.prefs)
          .timeout(const Duration(seconds: 45));
      if (!mounted) return;
      setState(() {
        _profile = data.profile;
        _matches = data.matches;
        _stats = data.stats;
        _dataUpdatedAt = data.dataUpdatedAt;
        _cacheStale = data.cacheStale;
        _lifetime = data.lifetime;
        _loading = false;
        _lastData = data;
        // 新一批数据进来, 加载更多重新开放 (到顶后由 _loadMoreMatches 关).
        _matchesHasMore = true;
        _matchesLoadingMore = false;
      });
      _syncHistoryOverride();
      _maybeComplete(data);
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _error = HenrikException(
            HenrikErrorKind.timeout, widget.state.t('errTimeoutDesc'));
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
  /// v2.0.1: 有旧数据时刷新不清空页面 — 旧数据继续显示, 顶部只显示
  /// 一条细进度条; 30 秒超时 + 失败原因 + 重试 (横幅, 不丢旧数据).
  /// 无旧数据时 (首开) 仍走整页骨架 + 错误页.
  Future<void> _refresh() async {
    if (_loading || _refreshing) return;
    final hasData = _profile != null;
    // v2.0.3: 刷新必须重置补全尝试标记 — 之前它只在 _load 和
    // _retryComplete 里重置, 一次失败的自动补全后, 同页实例里点右上角
    // 刷新永远无法再触发补全 (04:43 用户实测: 横幅出现过, 补完仍是
    // 暂无数据, 刷新也救不回来). 重置后 _maybeComplete 会在数据仍需
    // 补全时再跑一次. 只在没有补全在跑时重置 — 补全在跑时刷新不应再
    // 起一个并发补全 (免费账号会多扣 1 次).
    if (!_completing) _completeAttempted = false;
    setState(() {
      if (hasData) {
        _refreshing = true;
      } else {
        _loading = true;
      }
      _error = null;
      _refreshError = null;
    });
    try {
      final data = await widget.state
          .refreshPlayerPage(widget.identity, _region, widget.prefs)
          .timeout(const Duration(seconds: 30));
      if (!mounted) return;
      setState(() {
        _profile = data.profile;
        _matches = data.matches;
        _stats = data.stats;
        _dataUpdatedAt = data.dataUpdatedAt;
        _cacheStale = data.cacheStale;
        _lifetime = data.lifetime;
        _loading = false;
        _refreshing = false;
        _lastData = data;
      });
      _syncHistoryOverride();
      _maybeComplete(data);
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (hasData) {
          _refreshError = widget.state.t('refreshTimeout');
        } else {
          _error = HenrikException(
              HenrikErrorKind.timeout, widget.state.t('errTimeoutDesc'));
        }
      });
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (hasData) {
          _refreshError = e.message;
        } else {
          _error = e;
        }
      });
    } catch (e) {
      // v1.4.6: 同 _load, 非 Henrik 异常也进错误态.
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        if (hasData) {
          _refreshError = widget.state.t('parseError');
        } else {
          _error = HenrikException(
              HenrikErrorKind.server, widget.state.t('parseError'));
        }
      });
    }
  }

  /// 后台补全 (v2.0.1): 轻量路径来的数据缺 ACS / 胜率 / 场均 ADR
  /// 时自动做一次完整查询, 顶部显示「正在补全数据…」横幅, 不清空页面.
  /// 免费账号会扣 1 次 (横幅里写明), 次数用完时不触发; PRO 不限次.
  /// 失败时横幅显示真实原因 + 重试按钮. 每次打开页面最多自动触发一次.
  /// 正在跑的补全任务 (v2.0.2): 点对局时若补全在跑, 先等它跑完再进详情页,
  /// 避免撞守卫 403.
  Future<void>? _completionFuture;

  /// 后台补全 (v2.0.1): 轻量路径来的数据缺 ACS / 胜率 / 场均 ADR
  /// 时自动做一次完整查询, 顶部显示「正在补全数据…」横幅, 不清空页面.
  /// 免费账号会扣 1 次 (横幅里写明), 次数用完时不触发; PRO 不限次.
  /// 失败时横幅显示真实原因 + 重试按钮. 每次打开页面最多自动触发一次.
  /// v2.0.2: 返回本次补全的 Future (已触发过/不需补全时返回已完成的
  /// Future), 供点对局时等待; 真正的跑动逻辑在 _runComplete.
  Future<void> _maybeComplete(PlayerPageData data) {
    if (!mounted || _completeAttempted || !data.needsCompletion) {
      return Future.value();
    }
    _completeAttempted = true;
    final st = widget.state;
    if (st.quotaPlan != 'pro' &&
        st.quotaRemaining != null &&
        st.quotaRemaining! <= 0) {
      if (mounted) {
        setState(() {
          _completeError = st.t('quotaExhausted');
          _completeBlocked = true;
        });
      }
      return Future.value();
    }
    final fut = _runComplete();
    _completionFuture = fut;
    return fut;
  }

  Future<void> _runComplete() async {
    final st = widget.state;
    if (mounted) {
      setState(() {
        _completing = true;
        _completeError = null;
        _completeBlocked = false;
      });
    }
    try {
      final fresh = await st
          .completePlayerPage(widget.identity, _region, widget.prefs)
          .timeout(const Duration(seconds: 45));
      if (!mounted) return;
      setState(() {
        _profile = fresh.profile;
        _matches = fresh.matches;
        _stats = fresh.stats;
        _dataUpdatedAt = fresh.dataUpdatedAt;
        _cacheStale = fresh.cacheStale;
        _lifetime = fresh.lifetime;
        _completing = false;
        _lastData = fresh;
        _matchesHasMore = true;
        _matchesLoadingMore = false;
      });
      _syncHistoryOverride();
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _completing = false;
        _completeError = st.t('refreshTimeout');
      });
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() {
        _completing = false;
        _completeError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _completing = false;
        _completeError = st.t('parseError');
      });
    }
  }

  /// 补全失败后点重试: 允许再自动触发一次.
  void _retryComplete() {
    final data = _lastData;
    if (data == null ||
        _completing ||
        _completeBlocked ||
        _completeError == null) {
      return;
    }
    _completeAttempted = false;
    _maybeComplete(data);
  }

  /// v2.0.2: 点对局前先保证已有完整查询 (详情页守卫要求已存完整结果).
  /// - 补全在跑: 等它跑完, 不要直接进详情页撞 403.
  /// - 还没补全 (自动补全失败/未触发): 现在补一次, 成功才进详情页.
  /// - 补全失败: 显示真实原因 + 重试, 不进详情页, 绝不给用户看
  ///   "HTTP 403 (COMPLETED_LOOKUP_REQUIRED)" 这种原始报错.
  Future<void> _openMatch(MatchSummary m) async {
    if (_completing && _completionFuture != null) {
      await _completionFuture;
      if (!mounted) return;
    }
    final data = _lastData;
    if (data != null && data.needsCompletion && !_completing) {
      _completeAttempted = false;
      await _maybeComplete(data);
      if (!mounted) return;
    }
    if (_completeError != null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_completeError!),
          action: _completeBlocked
              ? null
              : SnackBarAction(
                  label: widget.state.t('retry'),
                  onPressed: _retryComplete,
                ),
        ),
      );
      return;
    }
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MatchDetailPage(
            state: widget.state,
            prefs: widget.prefs,
            matchId: m.matchId,
            currentName: widget.identity.name,
            currentTag: widget.identity.tag),
      ),
    );
  }

  /// v2.0.1: 补全/刷新状态横幅 — 正在补全时显示进度 + 扣次说明
  /// (免费账号), 失败时显示真实原因 + 重试按钮; 无状态时不占高度.
  Widget _statusBanner(AppState st) {
    if (_completing) {
      final isPro = st.quotaPlan == 'pro';
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: VCard(
          child: Row(
            children: [
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isPro ? st.t('completingData') : st.t('completingDataCost'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final error = _completeError ?? _refreshError;
    if (error == null) return const SizedBox.shrink();
    final isCompleteError = _completeError != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: VCard(
        child: Row(
          children: [
            const Icon(Icons.error_outline,
                size: 18, color: AppTheme.lossRed),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                error,
                style: const TextStyle(fontSize: 13, color: AppTheme.lossRed),
              ),
            ),
            if (!(_completeBlocked && isCompleteError)) ...[
              const SizedBox(width: 8),
              InkWell(
                onTap: isCompleteError ? _retryComplete : _refresh,
                child: Text(
                  st.t('retry'),
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.ctaRed),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 本页历史「加载更多」 (v1.4.11, v4 分页): 从已载入场次数起取
  /// 下一页 (每页 10 场) 并去重合并, 统计随之重算; 本页不足 10 场、
  /// 无新增、或已到累计上限 100 场即视为到顶.
  /// v1.4.10: 失败时不再静默 — 显示失败原因 (限流带倒计时,
  /// 守卫 403 提示先完整查询一次), 且不关闭「加载更多」
  /// (用户可再试).
  /// v2.0.4: 任何一次点击都必须有反馈 — 正在加载时按钮显示
  /// 「載入中」且禁用 (页脚据 holder.loadingMore 渲染); 成功
  /// 到顶时明确提示「没有更多了」再关按钮; 未配后端/未登录时
  /// loadMoreMatchesForPlayer 会抛 AuthException, 这里显示
  /// 真实原因 (之前静默返回 fetched:0, 页面误以为到顶关按钮,
  /// 用户点了毫无反馈、服务器也收不到请求 — 06:35 真机实测).
  /// 第二个静默原因: HistoryPage 是独立路由, PlayerPage 的
  /// setState 不会重建它 — 之前传的是构造时快照, 即使请求成功
  /// 屏幕也永远不变; 现在每次改状态都同步 _historyOverride
  /// holder, HistoryPage 监听它重建.
  Future<void> _loadMoreMatches() async {
    // 正在加载中: 按钮已禁用并显示「載入中」, 重入直接忽略
    // (加载态本身就是反馈).
    if (_matchesLoadingMore) return;
    // 已到顶: 按钮已隐藏, 正常情况下点不到; 防御性提示.
    if (!_matchesHasMore) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.state.t('loadMoreNoMore'))),
        );
      }
      return;
    }
    // 无档案: 不静默 — 告诉用户原因.
    if (_profile == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.state.t('loadMoreFailed'))),
        );
      }
      return;
    }
    setState(() => _matchesLoadingMore = true);
    _syncHistoryOverride();
    try {
      final result = await widget.state.loadMoreMatchesForPlayer(
        name: widget.identity.name,
        tag: widget.identity.tag,
        regionCode: _region,
        current: _matches,
        puuid: widget.identity.puuid,
      );
      if (!mounted) return;
      final merged = result.merged;
      final grew = merged.length > _matches.length;
      final reachedTop = !grew ||
          result.fetched < AppState.matchesPageSize ||
          merged.length >= AppState.matchesMaxSize;
      setState(() {
        _matchesLoadingMore = false;
        if (grew) {
          _matches = merged;
          _stats = widget.state.aggregateMatches(_matches);
        }
        if (reachedTop) _matchesHasMore = false;
      });
      _syncHistoryOverride();
      // 成功但到顶: 明确告诉用户, 不再只关按钮.
      if (reachedTop && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.state.t('loadMoreNoMore'))),
        );
      }
    } on AuthException catch (e) {
      if (!mounted) return;
      setState(() => _matchesLoadingMore = false);
      _syncHistoryOverride();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.code == 'NOT_LOGGED_IN'
              ? widget.state.t('notLoggedIn')
              : widget.state.t('loadMoreFailed')),
        ),
      );
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() => _matchesLoadingMore = false);
      _syncHistoryOverride();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_loadMoreErrorText(e))),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _matchesLoadingMore = false);
      _syncHistoryOverride();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('loadMoreFailed'))),
      );
    }
  }

  /// 加载更多失败的提示文案: 限流带倒计时, 守卫 403 提示先完整查询.
  String _loadMoreErrorText(HenrikException e) {
    final st = widget.state;
    switch (e.kind) {
      case HenrikErrorKind.rateLimited:
        return e.retryAfterSeconds != null
            ? st.t('retryAfterSeconds',
                params: {'s': '${e.retryAfterSeconds}'})
            : st.t('rateLimited');
      case HenrikErrorKind.forbidden:
        return e.message.contains('COMPLETED_LOOKUP_REQUIRED')
            ? st.t('needCompleteLookup')
            : st.t('errForbiddenDesc');
      default:
        return st.t('loadMoreFailed');
    }
  }

  /// 最近活跃 = 本页最近一场比赛时间 (取列表里第一个有时间的, 不是只看
  /// 第一场 — Phase 5: 首场时间缺失时不能直接说「尚無比賽紀錄」);
  /// 实时状态恒为「未知」.
  DateTime? get _lastMatchTime {
    for (final m in _matches) {
      if (m.startedAt != null) return m.startedAt;
    }
    return null;
  }

  /// 段位显示名 (Phase 5, 截图问题 8): MMR 已确认无记录 (mmrLoaded 且
  /// tier 为 0) 显示「未定级」; 其它取不到段位的情况仍显示「暂无数据」.
  String _rankDisplayName(PlayerProfile profile, AppState st) {
    if (profile.mmrLoaded && profile.currentTier == 0) {
      return st.t('unranked');
    }
    return profile.currentTierName ?? st.t('noData');
  }

  String _fmtDate(DateTime? d, String locale) {
    if (d == null) return '—';
    // v1.4.10: 后端 ISO 时间是 UTC, 转北京时间再显示.
    d = toShanghai(d);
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
            onPressed: (_loading || _refreshing) ? null : _refresh,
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
          // v2.0.2: 补全/刷新状态横幅钉在顶部, 不随滚动消失 (之前在滚动区
          // 顶部, 往下翻就看不到补全失败的原因和重试按钮).
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktop ? 48 : AppTheme.pagePadding,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_refreshing)
                          const Padding(
                            padding:
                                EdgeInsets.only(top: 16, bottom: 12),
                            child: LinearProgressIndicator(),
                          ),
                        _statusBanner(st),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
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
                                    fontSize: 20,
                                    fontWeight: FontWeight.w400,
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
                                    // 从排行榜点进来: 显示榜单名次徽章
                                    // (如 AP #128; 只是本次打开的位置).
                                    if (widget.leaderboardRank != null)
                                      _chip(
                                          Icons.leaderboard,
                                          '${(widget.leaderboardRegion ?? _region).toUpperCase()} #${widget.leaderboardRank}'),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // 段位卡片: 左当前段位, 右历史最高段位 (v1.4.11:
                    // 右卡改成段位图标 + 段位名在上、分数在下).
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
                                          // Phase 5 (截图问题 8): 值太长时缩小
                                          // 显示, 不换行 (之前「尚無資料」在半宽卡
                                          // 里被截成两行); 未定级见 _rankDisplayName.
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              _rankDisplayName(profile, st),
                                              style: const TextStyle(
                                                fontSize: 20,
                                                fontWeight: FontWeight.w400,
                                                color: AppTheme.textPrimary,
                                              ),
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
                                // 历史最高段位 (v1.4.11): 段位图标 + 段位名
                                // 在上, 分数在下, 所属赛季在最下; 无最高
                                // 段位数据时只显示「暂无数据」, 不编造段位.
                                Row(
                                  children: [
                                    _rankIcon(profile.peakTier),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            st.t('peakRank'),
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.textSecondary,
                                            ),
                                          ),
                                          FittedBox(
                                            fit: BoxFit.scaleDown,
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              profile.peakTierName ??
                                                  st.t('noData'),
                                              style: const TextStyle(
                                                fontSize: 20,
                                                fontWeight: FontWeight.w400,
                                                color: AppTheme.textPrimary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  profile.rankingInTier != null
                                      ? '${profile.rankingInTier} RR'
                                      : st.t('noData'),
                                  style: AppTheme.num(18),
                                ),
                                if (profile.peakSeasonId != null) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    seasonDisplayName(profile.peakSeasonId!,
                                        widget.state.seasonTable.acts,
                                        unknownLabel:
                                            st.t('unknownSeason')),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // 本赛季段位 + 历史最高 (分开标注赛季, 均来自 MMR v2 by_season /
                    // highest_rank; 短赛季 id 转人话名, 转不了的原样显示, 不编造)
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
                    // Phase 3: 历史赛季表现 — by_season 全表 (按场次降序),
                    // 每行: 赛季 id + 当季最终段位 + 胜率 + 场次;
                    // 上游未返回赛季数据时不显示本卡, 不编造.
                    // v2.0.2: 只显示有真实数据的行 (visibleSeasonRows),
                    // 全空的行 (如 e12aV27 占位条目) 直接隐藏.
                    if (visibleSeasonRows(profile.seasons).isNotEmpty)
                      VCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              st.t('seasonHistory'),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ...visibleSeasonRows(profile.seasons).map((s) {
                              final isCurrent =
                                  s.seasonId == profile.currentSeasonId;
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${st.t('season')} ${seasonDisplayName(s.seasonId, widget.state.seasonTable.acts, unknownLabel: st.t('unknownSeason'))}'
                                        '${isCurrent ? ' · ${st.t('seasonRank')}' : ''}',
                                        style: const TextStyle(fontSize: 13),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      s.finalRankName ?? st.t('noData'),
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w400),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      s.winRate != null
                                          ? '${(s.winRate! * 100).toStringAsFixed(1)}%'
                                          : st.t('noData'),
                                      style: AppTheme.num(13),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      '${st.t('seasonGames')} ${s.games ?? '—'}',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    if (profile.seasons.isNotEmpty)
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
                          // H2 (2.0.0): 后端缓存超过 6 小时 TTL 时在旁边
                          // 标"数据可能过期", 旧数据不当 live 数据.
                          const Divider(height: 20),
                          _statusRow(
                            Icons.update,
                            st.t('dataUpdatedAt'),
                            _dataUpdatedAt != null
                                ? _fmtDate(_dataUpdatedAt, st.locale)
                                : st.t('noData'),
                            trailing: _cacheStale
                                ? Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primaryYellow
                                          .withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      st.t('dataMayBeStale'),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w400,
                                        color: AppTheme.primaryYellow,
                                      ),
                                    ),
                                  )
                                : null,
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
                                  fontWeight: FontWeight.w400,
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
                    // H2 (2.0.0): 生涯累积卡片 — 后端自首次查询起累积的
                    // 对局, 绝不把最近 50 场说成生涯; 尚未累积时显示
                    // "暂无数据", 不编造场次.
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('lifetimeTitle'),
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w400),
                          ),
                          const SizedBox(height: 8),
                          if (_lifetime == null)
                            Text(
                              st.t('lifetimeEmpty'),
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  color: AppTheme.textSecondary),
                            )
                          else if (_lifetime!.firstMatchAt == null)
                            Text(
                              st.t('lifetimeEmpty'),
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  color: AppTheme.textSecondary),
                            )
                          else
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  st.t('lifetimeSince').replaceAll(
                                      '{date}',
                                      _fmtDate(_lifetime!.firstMatchAt,
                                          st.locale)),
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w400),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  st.t('lifetimeMatches').replaceAll(
                                      '{count}',
                                      '${_lifetime!.matchCount}'),
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w400),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  st.t('lifetimeLastSync').replaceAll(
                                      '{time}',
                                      _lifetime!.lastSyncedAt != null
                                          ? _fmtDate(_lifetime!.lastSyncedAt,
                                              st.locale)
                                          : st.t('noData')),
                                  style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w400,
                                      color: AppTheme.textSecondary),
                                ),
                              ],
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
                        // Phase 3: 场均 ADR (Σ伤害/Σ回合, 只计有数据的场).
                        StatCard(
                          label: st.t('avgAdr'),
                          value: stats.avgAdr != null
                              ? stats.avgAdr!.toStringAsFixed(0)
                              : st.t('noData'),
                          icon: Icons.local_fire_department,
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
                                    fontWeight: FontWeight.w400,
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
                                fontWeight: FontWeight.w400,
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
                                            fontWeight: FontWeight.w400),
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
                                            w: FontWeight.w400),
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
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => HistoryPage(
                                  state: st,
                                  prefs: widget.prefs,
                                  matchesOverride: _historyOverride,
                                  playerLabel: widget.identity.riotId,
                                  dataUpdatedAt: _dataUpdatedAt,
                                  playerName: widget.identity.name,
                                  playerTag: widget.identity.tag,
                                  onLoadMoreOverride: _loadMoreMatches,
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
          ),
        ),
      ],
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
        // v1.4.10: 守卫拒绝 (缺已完成查询) 与其它 403 分开提示.
        desc = e.message.contains('COMPLETED_LOOKUP_REQUIRED')
            ? st.t('needCompleteLookup')
            : st.t('errForbiddenDesc');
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
        color: AppTheme.primaryYellow,
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Text(
        profile.name.isNotEmpty ? profile.name[0].toUpperCase() : '?',
        style: const TextStyle(
            fontSize: 20, fontWeight: FontWeight.w400, color: Colors.white),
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
            Text(value, style: AppTheme.num(13, w: FontWeight.w400)),
      ],
    );
  }

  /// 段位行: 段位名 + 赛季 (短 id 转人话名, 转不了的原样显示, 不编造).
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
            style: AppTheme.num(13, w: FontWeight.w400),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (seasonId != null)
          Flexible(
            child: Text(
              seasonDisplayName(seasonId, widget.state.seasonTable.acts,
                  unknownLabel: widget.state.t('unknownSeason')),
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
        child: const Icon(Icons.shield, size: 28, color: AppTheme.primaryYellow),
      ),
    );
  }

  Widget _matchCard(BuildContext context, MatchSummary m) {
    final st = widget.state;
    return VCard(
      // v2.0.2: 点对局先保证完整查询 (在跑就等, 没跑就补), 成功才进详情页;
      // 绝不直接进详情页撞守卫 403.
      onTap: () => _openMatch(m),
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
                      style: const TextStyle(fontWeight: FontWeight.w400),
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
