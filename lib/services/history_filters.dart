// 历史对局筛选与分页合并 (Phase 3, v1.4.8) — 纯函数, 可单元测试.
//
// 诚实边界:
// - 赛季筛选: Henrik v3 matches 响应里每场对局没有赛季字段, 但每场有
//   真实开赛时间 (startedAt), 赛季表 (season_table.dart, valorant-
//   api.com /v1/seasons, 2026-12-04 实测核对) 有每个赛季的真实起止
//   时间. 落在哪个区间就归哪个赛季, 是有依据的归类, 不是编造.
//   赛季交接前后 24 小时内的比赛标为「赛季待定」, 赛季筛选启用时
//   不计入; startedAt 缺失或超出赛季表范围的同样不计入, 界面注明.
// - 日期筛选: startedAt 缺失的场次无法证明在范围内, 启用日期筛选
//   时会被排除 (界面会注明「日期未知场次不计入」).
// - 分页: Henrik v3 matches 未证实支持 offset (无 Key 可实测, 见
//   V2_AUDIT_REPORT.md 附录「未验证」), 因此「加载更多」用加大 size
//   (20 -> 50, 后端代理上限 50) + 按 matchId 去重实现, 并在界面
//   诚实标注上限; 绝不假装能无限翻页.
import 'models.dart';
import 'season_table.dart';

enum WinLossFilter { all, win, loss, draw }

enum DateRangeFilter { all, days7, days30, days90 }

class HistoryFilters {
  static List<MatchSummary> apply(
    List<MatchSummary> list, {
    WinLossFilter winLoss = WinLossFilter.all,
    DateRangeFilter dateRange = DateRangeFilter.all,
    SeasonAct? season,
    List<SeasonAct> seasonActs = const [],
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    return list.where((m) {
      switch (winLoss) {
        case WinLossFilter.win:
          if (m.won != true) return false;
        case WinLossFilter.loss:
          if (m.won != false) return false;
        case WinLossFilter.draw:
          // v2.0.1: 平局只认 isDraw; 回合数未知 (won null, isDraw false)
          // 绝不是平局, 不进平局筛选.
          if (!m.isDraw) return false;
        case WinLossFilter.all:
          break;
      }
      switch (dateRange) {
        case DateRangeFilter.all:
          break;
        case DateRangeFilter.days7:
        case DateRangeFilter.days30:
        case DateRangeFilter.days90:
          final days = dateRange == DateRangeFilter.days7
              ? 7
              : dateRange == DateRangeFilter.days30
                  ? 30
                  : 90;
          final start = m.startedAt;
          if (start == null) return false;
          if (start.isBefore(ref.subtract(Duration(days: days)))) {
            return false;
          }
          if (start.isAfter(ref)) return false;
      }
      // 赛季筛选: 只有归属明确 (certain) 且落在所选赛季内的场次保留;
      // 交接模糊带 (boundary) 与无法归属 (unknown) 的场次不计入.
      if (season != null) {
        final attr = attributeSeason(m.startedAt, seasonActs);
        if (!attr.isCertain || attr.act?.uuid != season.uuid) return false;
      }
      return true;
    }).toList();
  }

  /// 这批对局里实际出现过的赛季 (只含归属明确的场次), 按时间倒序,
  /// 供赛季筛选下拉用 — 下拉里不出现没有比赛的赛季, 不凑数.
  static List<SeasonAct> seasonsPresent(
    List<MatchSummary> list,
    List<SeasonAct> seasonActs,
  ) {
    final found = <String, SeasonAct>{};
    for (final m in list) {
      final attr = attributeSeason(m.startedAt, seasonActs);
      if (attr.isCertain && attr.act != null) {
        found[attr.act!.uuid] = attr.act!;
      }
    }
    final out = found.values.toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    return out;
  }

  /// 按 matchId 去重合并: 已有场次保持原顺序, 新场次按返回顺序追加.
  /// matchId 为空的条目无法去重, 直接追加 (不丢数据, 不冒充去重过).
  static List<MatchSummary> mergeDeduped(
    List<MatchSummary> existing,
    List<MatchSummary> incoming,
  ) {
    final seen = <String>{};
    for (final m in existing) {
      if (m.matchId.isNotEmpty) seen.add(m.matchId);
    }
    final out = List<MatchSummary>.from(existing);
    for (final m in incoming) {
      if (m.matchId.isNotEmpty && seen.contains(m.matchId)) continue;
      if (m.matchId.isNotEmpty) seen.add(m.matchId);
      out.add(m);
    }
    return out;
  }
}
