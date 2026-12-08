import 'package:flutter/material.dart';

import '../l10n/game_terms.dart';
import '../services/season_table.dart';
import '../theme.dart';
import 'rank_icon.dart';

/// 历史赛季表现 — 按大版本折叠分组 (2.1.7, 用户 2026-12-09 需求).
///
/// - 每个大版本 (V25 / EPISODE 9 ...) 一栏, 默认全部收起; 点击展开
///   对应 ACT, 再点收起; 各组独立展开/收起, 展开收起有流畅动画.
/// - 每 ACT 行: ACT 名 + 真实段位图标 + 当时段位名 (左侧),
///   该 ACT 场次 + 胜率 (右侧).
/// - 数据诚实边界: Henrik by_season 只提供 wins / number_of_games /
///   final_rank, 不提供单 ACT 的 RR; 因此 ACT 行不显示 RR, 绝不拿
///   当前 RR 冒充历史 ACT 的 RR. 缺失项显示暂无数据, 不编造.
/// - 全黑深灰电竞风: 页面底色纯黑, 分组栏深灰, 文字白/浅灰, 段位图标
///   保持真实颜色; 不出现白色卡片/背景/边框.
/// - 赛季名跟随 App 语言: 复用 season_table 的本地化
///   (localizeEpisodeName / localizeActName), 不另造格式器.
///
/// 本组件自持展开状态, 不依赖页面; 数据流不变
/// (调用方传入 groupSeasonsByEpisode 分好的组).
class SeasonHistoryGroups extends StatefulWidget {
  final List<SeasonEpisodeGroup> groups;
  final String? currentSeasonId;
  final String locale;
  final String Function(String key, {Map<String, String>? params}) t;

  const SeasonHistoryGroups({
    super.key,
    required this.groups,
    required this.currentSeasonId,
    required this.locale,
    required this.t,
  });

  @override
  State<SeasonHistoryGroups> createState() => _SeasonHistoryGroupsState();
}

class _SeasonHistoryGroupsState extends State<SeasonHistoryGroups> {
  /// 已展开的大版本 key; 默认空 = 全部收起.
  final Set<String> _expanded = {};

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in widget.groups) ...[
          _groupHeader(g),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: _expanded.contains(g.key)
                ? Column(
                    children: [
                      for (var i = 0; i < g.acts.length; i++) ...[
                        if (i > 0)
                          const Divider(
                              height: 1, color: AppTheme.border),
                        _actRow(g.acts[i]),
                      ],
                    ],
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          widget.t('seasonHistoryHint'),
          style: const TextStyle(
              fontSize: 11, color: AppTheme.textMuted),
        ),
      ],
    );
  }

  Widget _groupHeader(SeasonEpisodeGroup g) {
    final expanded = _expanded.contains(g.key);
    final title = g.episode.isEmpty
        ? widget.t('unknownSeason')
        : localizeEpisodeName(g.episode, widget.locale);
    final count =
        widget.t('seasonActCount', params: {'n': g.acts.length.toString()});
    return Material(
      color: AppTheme.bgSecondary,
      borderRadius: BorderRadius.circular(AppTheme.tileRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() {
          if (expanded) {
            _expanded.remove(g.key);
          } else {
            _expanded.add(g.key);
          }
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              const Text(
                'V',
                style: TextStyle(
                  color: AppTheme.ctaRed,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.segmentSelected,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  count,
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textSecondary),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                expanded
                    ? Icons.keyboard_arrow_up
                    : Icons.keyboard_arrow_down,
                color: AppTheme.textSecondary,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actRow(SeasonActRow row) {
    final s = row.stats;
    final isCurrent = s.seasonId == widget.currentSeasonId;
    final actLabel = row.act == null
        ? widget.t('unknownSeason')
        : localizeActName(row.act!.act, widget.locale);
    final rankName = GameTerms.localizeRank(
            tier: s.finalRank,
            englishName: s.finalRankName,
            locale: widget.locale) ??
        widget.t('noData');
    final winRate = s.winRate;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Text(
              actLabel,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppTheme.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          RankTierIcon(tier: s.finalRank, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rankName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isCurrent)
                  Text(
                    widget.t('seasonRank'),
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textSecondary),
                  ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                s.games != null
                    ? '${widget.t('seasonGames')} ${s.games}'
                    : widget.t('noData'),
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textPrimary),
              ),
              const SizedBox(height: 2),
              Text(
                winRate != null
                    ? '${(winRate * 100).toStringAsFixed(1)}% '
                        '${widget.t('winRate')}'
                    : widget.t('noData'),
                style: AppTheme.num(12, w: FontWeight.w500),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
