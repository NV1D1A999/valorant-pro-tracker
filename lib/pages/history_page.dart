import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/game_terms.dart';
import '../services/auth_api.dart';
import '../services/henrik_api.dart';
import '../services/history_filters.dart';
import '../services/models.dart';
import '../services/season_table.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import 'match_detail_page.dart';

/// 玩家页历史覆盖数据的活引用 (v2.0.4): HistoryPage 是独立路由,
/// PlayerPage 的 setState 不会重建它; 之前传的是构造时快照
/// (matchesOverride 列表 + hasMoreOverride + loadingMoreOverride),
/// 加载更多成功后屏幕永远不变 — 按钮不消失、新场次不出现、连
/// 「載入中」都看不到 (06:35 真机实测). 改为传这个 holder:
/// PlayerPage 改 _matches/_matchesHasMore/_matchesLoadingMore
/// 时同步调 update(), HistoryPage 在 AnimatedBuilder 里同时
/// 监听它, 读到的永远是最新值.
class PlayerMatchesOverride extends ChangeNotifier {
  List<MatchSummary> matches;
  bool hasMore;
  bool loadingMore;

  PlayerMatchesOverride({
    required this.matches,
    this.hasMore = true,
    this.loadingMore = false,
  });

  void update({
    List<MatchSummary>? matches,
    bool? hasMore,
    bool? loadingMore,
  }) {
    var changed = false;
    if (matches != null && !identical(matches, this.matches)) {
      this.matches = matches;
      changed = true;
    }
    if (hasMore != null && hasMore != this.hasMore) {
      this.hasMore = hasMore;
      changed = true;
    }
    if (loadingMore != null && loadingMore != this.loadingMore) {
      this.loadingMore = loadingMore;
      changed = true;
    }
    if (changed) notifyListeners();
  }
}

/// 历史对局: 筛选 (模式/地图/特工) + 每场独立卡片 (地图背景元素、胜负徽章、
/// KDA/ACS/爆头率重点突出), 点击展开动画, 再点进详情.
///
/// 默认读共享 AppState 的对局 (底部导航历史页).
/// v1.4.5: PlayerPage 可传入 matchesOverride + playerLabel, 此时
/// 只显示该页玩家自己的对局 (多页返回时各页历史互不串位), 不读共享档案.
class HistoryPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;

  /// 覆盖显示的对局 (为 null 时读共享 AppState.matches).
  /// v2.0.4: 改为活引用 holder (见 PlayerMatchesOverride),
  /// 不再传构造时快照列表 — 快照会让独立路由里的加载更多
  /// 永远刷不出新数据.
  final PlayerMatchesOverride? matchesOverride;

  /// 覆盖显示时的标题 (玩家 Riot ID); 为 null 时显示「历史」.
  final String? playerLabel;

  /// v1.4.6: 这批对局数据的更新时间 (后端 completed_lookups.updated_at);
  /// 为 null 时读共享 AppState.dataUpdatedAt, 再为 null 时不显示该行.
  final DateTime? dataUpdatedAt;

  /// v1.4.8 (跳转链路修复): 这批对局属于哪位玩家 (name/tag),
  /// 点进详情时供「本人」判定; 不传时回退共享档案.
  final String? playerName;
  final String? playerTag;

  /// Phase 5 (截图问题 6): 覆盖列表的「加载更多」— PlayerPage 传入
  /// 回调后, 覆盖列表末尾同样显示加载更多行 (之前只有共享档案页有,
  /// 点开别人的历史最多只看到 20 场); 不传时覆盖列表没有加载更多.
  /// 加载态/是否到顶从 matchesOverride holder 里读 (活值).
  final Future<void> Function()? onLoadMoreOverride;

  const HistoryPage({
    super.key,
    required this.state,
    required this.prefs,
    this.matchesOverride,
    this.playerLabel,
    this.dataUpdatedAt,
    this.playerName,
    this.playerTag,
    this.onLoadMoreOverride,
  });

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  String? _modeFilter;
  String? _mapFilter;
  String? _agentFilter;
  // Phase 3: 胜负筛选 + 日期筛选 + 赛季筛选 (赛季按比赛开赛时间对照
  // 赛季表归属, 见 season_table.dart 的诚实边界说明).
  WinLossFilter _resultFilter = WinLossFilter.all;
  DateRangeFilter _dateFilter = DateRangeFilter.all;
  SeasonAct? _seasonFilter;
  final Set<String> _expanded = {};

  String _fmtDuration(int? ms) {
    if (ms == null) return '—';
    final totalSeconds = ms ~/ 1000;
    return '${totalSeconds ~/ 60}:${(totalSeconds % 60).toString().padLeft(2, '0')}';
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return '';
    // v1.4.10: 后端 ISO 时间是 UTC, 转北京时间再显示; 本地时间原样.
    d = toShanghai(d);
    return '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  /// 数据更新时间 (年月日 时:分, 供页顶「数据更新于」行).
  String _fmtDateTime(DateTime? d) {
    if (d == null) return '';
    // v1.4.10: 同上, UTC 转北京时间.
    d = toShanghai(d);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    // v2.0.4: 覆盖路径同时监听 holder — PlayerPage 的加载更多
    // 改 holder 时这里才重建 (只监听 AppState 永远刷不出新数据).
    final override = widget.matchesOverride;
    return AnimatedBuilder(
      animation: override == null
          ? st
          : Listenable.merge(<Listenable>[st, override]),
      builder: (context, _) {
        // v1.4.6: 有覆盖列表时用它 (某玩家页自己的对局), 否则读共享档案.
        final all = override?.matches ?? st.matches;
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
        // Phase 3: 胜负 + 日期 + 赛季筛选 (在模式/地图/特工筛选之后再过滤).
        // 赛季下拉只列实际出现过的赛季; 所选赛季若不在当前表里
        // (赛季表刷新后) 视为未选, 不让下拉因值对不上而报错.
        final seasonOptions =
            HistoryFilters.seasonsPresent(all, st.seasonTable.acts);
        // 所选赛季若不在当前表里 (赛季表刷新后) 视为未选, 不让下拉
        // 因值对不上而报错.
        SeasonAct? effectiveSeason;
        if (_seasonFilter != null) {
          for (final a in seasonOptions) {
            if (a.uuid == _seasonFilter!.uuid) effectiveSeason = a;
          }
        }
        final baseFiltered = HistoryFilters.apply(
          all.where((m) {
            if (_modeFilter != null && m.mode != _modeFilter) return false;
            if (_mapFilter != null && m.mapName != _mapFilter) return false;
            if (_agentFilter != null && m.agentName != _agentFilter) {
              return false;
            }
            return true;
          }).toList(),
          winLoss: _resultFilter,
          dateRange: _dateFilter,
        );
        final filtered = effectiveSeason == null
            ? baseFiltered
            : HistoryFilters.apply(
                baseFiltered,
                season: effectiveSeason,
                seasonActs: st.seasonTable.acts,
              );
        // 赛季筛选启用的当下, 因赛季待定/未知被排除的场次 (诚实告知).
        final seasonExcluded =
            effectiveSeason == null ? 0 : baseFiltered.length - filtered.length;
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
                          modes.toList(), (v) => setState(() => _modeFilter = v),
                          displayLabel: (v) =>
                              GameTerms.localizeMode(v, st.locale)),
                      const SizedBox(width: 8),
                      _filterChip(st, st.t('allMaps'), _mapFilter,
                          maps.toList(), (v) => setState(() => _mapFilter = v),
                          displayLabel: (v) =>
                              GameTerms.localizeMap(v, st.locale)),
                      const SizedBox(width: 8),
                      _filterChip(st, st.t('allAgents'), _agentFilter,
                          agents.toList(), (v) => setState(() => _agentFilter = v),
                          displayLabel: (v) =>
                              GameTerms.localizeAgent(v, st.locale)),
                    ],
                  ),
                ),
              // Phase 3: 胜负筛选 + 日期筛选 (第二排). 日期筛选启用时,
              // startedAt 缺失的场次无法证明在范围内, 会被排除.
              if (all.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.pagePadding, vertical: 4),
                  child: Row(
                    children: [
                      _enumChip<WinLossFilter>(
                        st,
                        value: _resultFilter,
                        options: const [
                          WinLossFilter.all,
                          WinLossFilter.win,
                          WinLossFilter.loss,
                          WinLossFilter.draw,
                        ],
                        label: (v) => switch (v) {
                          WinLossFilter.all => st.t('allResults'),
                          WinLossFilter.win => st.t('winOnly'),
                          WinLossFilter.loss => st.t('lossOnly'),
                          WinLossFilter.draw => st.t('drawOnly'),
                        },
                        onChanged: (v) => setState(() {
                          if (v != null) _resultFilter = v;
                        }),
                      ),
                      const SizedBox(width: 8),
                      _enumChip<DateRangeFilter>(
                        st,
                        value: _dateFilter,
                        options: const [
                          DateRangeFilter.all,
                          DateRangeFilter.days7,
                          DateRangeFilter.days30,
                          DateRangeFilter.days90,
                        ],
                        label: (v) => switch (v) {
                          DateRangeFilter.all => st.t('dateAll'),
                          DateRangeFilter.days7 => st.t('date7days'),
                          DateRangeFilter.days30 => st.t('date30days'),
                          DateRangeFilter.days90 => st.t('date90days'),
                        },
                        onChanged: (v) => setState(() {
                          if (v != null) _dateFilter = v;
                        }),
                      ),
                      // 赛季筛选: 只列实际出现过的赛季 (无比赛的赛季不凑数).
                      if (seasonOptions.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        _enumChip<SeasonAct?>(
                          st,
                          value: effectiveSeason,
                          options: [null, ...seasonOptions],
                          label: (v) =>
                              v == null ? st.t('seasonAll') : v.label,
                          onChanged: (v) =>
                              setState(() => _seasonFilter = v),
                        ),
                      ],
                    ],
                  ),
                ),
              // 赛季筛选启用时说明归属口径 + 待定场次 (不硬塞, 要让用户看见).
              if (effectiveSeason != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: AppTheme.pagePadding),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      seasonExcluded > 0
                          ? '${st.t('seasonNote')} ${st.t('seasonExcluded', params: {'n': '$seasonExcluded'})}'
                          : st.t('seasonNote'),
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textMuted),
                    ),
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
                                // Phase 3: 末尾加「加载更多」行 (共享档案页);
                                // Phase 5: 覆盖列表传入回调后同样加 (玩家页).
                                itemCount: filtered.length +
                                    ((widget.matchesOverride == null &&
                                            st.matchesHasMore)
                                        ? 1
                                        : (widget.matchesOverride != null &&
                                                widget.onLoadMoreOverride !=
                                                    null &&
                                                widget.matchesOverride!
                                                    .hasMore)
                                            ? 1
                                            : 0),
                                itemBuilder: (context, i) {
                                  if (i >= filtered.length) {
                                    return widget.matchesOverride == null
                                        ? _loadMoreFooter(context)
                                        : _loadMoreFooterOverride(context);
                                  }
                                  return _matchCard(context, filtered[i]);
                                },
                              ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 加载更多失败的提示文案 (v2.0.4): loadMoreMatches 不再静默
  /// 返回 false, 失败时抛错, 这里显示真实原因, 不关按钮可重试.
  String _loadMoreErrorText(AppState st, Object e) {
    if (e is AuthException) {
      return e.code == 'NOT_LOGGED_IN'
          ? st.t('notLoggedIn')
          : st.t('loadMoreFailed');
    }
    if (e is HenrikException) {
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
    return st.t('loadMoreFailed');
  }

  /// Phase 3: 「加载更多」页脚 — 已加载笔数 + 每页 10 场说明 + 按钮.
  /// 到顶 (100 场) 后按钮消失, 只留笔数与说明, 不假装还能翻页.
  Widget _loadMoreFooter(BuildContext context) {
    final st = widget.state;
    final loaded = st.matches.length;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Text(
            st.t('matchesLoaded', params: {'n': '$loaded'}),
            style: const TextStyle(
                fontSize: 12, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            st.t('matchesCapNote'),
            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          if (st.matchesHasMore)
            OutlinedButton(
              onPressed: st.matchesLoadingMore
                  ? null
                  : () async {
                      final riotId = st.lastQueryRiotId ??
                          st.profile?.riotId;
                      if (riotId == null) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(st.t('loadMoreFailed'))),
                          );
                        }
                        return;
                      }
                      // v2.0.4: loadMoreMatches 失败时抛错 — 接住并
                      // 显示真实原因, 不静默; hasMore 不变, 可重试.
                      try {
                        await st.loadMoreMatches(
                            riotId, st.region, widget.prefs);
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content:
                                    Text(_loadMoreErrorText(st, e))),
                          );
                        }
                      }
                    },
              child: Text(st.matchesLoadingMore
                  ? st.t('loadingMore')
                  : st.t('loadMore')),
            ),
        ],
      ),
    );
  }

  /// Phase 5: 覆盖列表 (玩家页) 的「加载更多」页脚 — 已加载笔数 +
  /// 每页 10 场说明 + 按钮; 到顶 (100 场) 后按钮消失, 只留笔数与说明.
  Widget _loadMoreFooterOverride(BuildContext context) {
    final st = widget.state;
    final loaded = widget.matchesOverride?.matches.length ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          Text(
            st.t('matchesLoaded', params: {'n': '$loaded'}),
            style: const TextStyle(
                fontSize: 12, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            st.t('matchesCapNote'),
            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          if (widget.matchesOverride!.hasMore)
            OutlinedButton(
              onPressed: widget.matchesOverride!.loadingMore
                  ? null
                  : () => widget.onLoadMoreOverride?.call(),
              child: Text(widget.matchesOverride!.loadingMore
                  ? st.t('loadingMore')
                  : st.t('loadMore')),
            ),
        ],
      ),
    );
  }

  /// 枚举筛选下拉 (胜负 / 日期范围共用).
  Widget _enumChip<T>(
    AppState st, {
    required T value,
    required List<T> options,
    required String Function(T) label,
    required ValueChanged<T?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          dropdownColor: AppTheme.card,
          icon: const Icon(Icons.arrow_drop_down,
              color: AppTheme.textSecondary),
          items: options
              .map((o) => DropdownMenuItem<T>(
                  value: o, child: Text(label(o))))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  /// 筛选下拉: value 永远是英文原名 (过滤按英文 key 比对),
  /// 显示文本可经 displayLabel 本地化 (2.0.6: 模式/地图/特工名按
  /// 当前语言显示, 不传时显示原名).
  Widget _filterChip(AppState st, String allLabel, String? current,
      List<String> options, ValueChanged<String?> onChanged,
      {String Function(String)? displayLabel}) {
    return DropdownButtonHideUnderline(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(8),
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
            ...options.map((o) => DropdownMenuItem<String?>(
                value: o,
                child: Text(displayLabel?.call(o) ?? o))),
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
                    padding: const EdgeInsets.all(11),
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
                                      m.mapName == null
                                          ? st.t('noData')
                                          : GameTerms.localizeMap(
                                              m.mapName!, st.locale),
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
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
                                    style: AppTheme.num(15, w: FontWeight.w500),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${m.agentName == null ? st.t('noData') : GameTerms.localizeAgent(m.agentName!, st.locale)} · ${m.mode == null ? '' : GameTerms.localizeMode(m.mode!, st.locale)} · ${_fmtDate(m.startedAt)} · ${_fmtDuration(m.durationMs)}',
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
                              style: AppTheme.num(15, w: FontWeight.w500),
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
                                // Phase 3: 每场 ADR (总伤害/回合数).
                                _miniStat(
                                    st.t('adr'),
                                    m.adr != null
                                        ? m.adr!.toStringAsFixed(0)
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
                                          matchId: m.matchId,
                                          currentName: widget.playerName,
                                          currentTag: widget.playerTag),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.scoreboard, size: 16),
                                label: Text(st.t('matchDetail')),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.ctaRed,
                                  side: const BorderSide(
                                      color: AppTheme.ctaRed),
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
        Text(value, style: AppTheme.num(15, w: FontWeight.w500)),
      ],
    );
  }
}
