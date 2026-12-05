import '../l10n/game_terms.dart';
import 'models.dart';

/// AI 复盘 (2.0.0 G, 任务书 §六): 纯规则判断, 只用真实对局数据.
///
/// 硬规则:
/// - 事实 (facts) 与建议 (suggestions) 分开: 事实只陈述聚合数字,
///   建议只给通用训练方向, 两者绝不混写.
/// - 绝不编造没发生的回合/失误: 没有录像、位置、技能数据, 就不写
///   "你这里失误了" 这类话; 本模块不知道任何单回合里发生了什么,
///   只比较窗口均值与分地图/分特工聚合.
/// - 数据不足时只返回一条 "数据不足" 事实, 不硬凑结论.
/// - 所有文案以 l10n key + params 返回 (调用方用 st.t 翻译),
///   数字一律格式化成字符串后传入, 本模块不拼语言.
/// - matches 顺序与 AppState.matches 一致: 最新在前. 窗口一律取
///   最近 10 场 vs 再之前 10 场; 每个窗口至少 5 场有效数据才下结论.
///
/// 阈值 (写死在注释里, 不藏在魔法数字后):
/// - ADR / 胜率: 变化幅度 >= 10% 才算变化, 否则记 "变化不大";
/// - 爆头率: 变化 >= 5 个百分点才算变化;
/// - 地图: 至少 5 场才评价; 胜率 < 40% 为偏低, >= 70% 为较好.
class AiFinding {
  final String key;
  final Map<String, String> params;
  const AiFinding(this.key, [this.params = const {}]);
}

class AiReview {
  final List<AiFinding> facts;
  final List<AiFinding> suggestions;
  final bool hasData;
  const AiReview({
    required this.facts,
    required this.suggestions,
    required this.hasData,
  });
}

String _pct(double v, [int digits = 1]) => v.toStringAsFixed(digits);

/// locale: 调用方传入当前 App 语言 (2.0.6); 地图名按它本地化后
/// 再放进 findings params, 调用方用 st.t 翻译模板时地图名已是
/// 对应语言. 不传时默认英文.
AiReview buildAiReview(PlayerStats stats, List<MatchSummary> matches,
    {String locale = 'en'}) {
  if (!stats.hasData || matches.isEmpty) {
    return const AiReview(
      facts: [AiFinding('aiReviewNoData')],
      suggestions: [],
      hasData: false,
    );
  }
  final facts = <AiFinding>[];
  final suggestions = <AiFinding>[];

  // ---- ADR: 最近 10 场 vs 之前 10 场 (只计有 ADR 的场次). ----
  final recentAdr = matches
      .take(10)
      .map((m) => m.adr)
      .whereType<double>()
      .toList();
  final prevAdr = matches
      .skip(10)
      .take(10)
      .map((m) => m.adr)
      .whereType<double>()
      .toList();
  if (recentAdr.length >= 5 && prevAdr.length >= 5) {
    final a = recentAdr.reduce((x, y) => x + y) / recentAdr.length;
    final b = prevAdr.reduce((x, y) => x + y) / prevAdr.length;
    final change = b > 0 ? (a - b) / b * 100 : 0.0;
    final p = {
      'recent': '${recentAdr.length}',
      'prev': '${prevAdr.length}',
      'a': _pct(a),
      'b': _pct(b),
      'pct': _pct(change.abs()),
    };
    if (change <= -10) {
      facts.add(AiFinding('aiReviewAdrDown', p));
      suggestions.add(const AiFinding('aiReviewAdviceAdr'));
    } else if (change >= 10) {
      facts.add(AiFinding('aiReviewAdrUp', p));
    } else {
      facts.add(AiFinding('aiReviewAdrStable', p));
    }
  }

  // ---- 胜率: 最近 10 场有胜负的 vs 之前 10 场. ----
  double? winRateOf(Iterable<MatchSummary> list) {
    var wins = 0;
    var decided = 0;
    for (final m in list) {
      if (m.won == true && m.isTeamMode) {
        wins++;
        decided++;
      } else if (m.won == false && m.isTeamMode) {
        decided++;
      }
    }
    return decided >= 5 ? wins / decided : null;
  }

  final recentWr = winRateOf(matches.take(10));
  final prevWr = winRateOf(matches.skip(10).take(10));
  if (recentWr != null && prevWr != null) {
    final change = (recentWr - prevWr) * 100;
    final p = {
      'a': _pct(recentWr * 100),
      'b': _pct(prevWr * 100),
      'pct': _pct(change.abs()),
    };
    if (change <= -10) {
      facts.add(AiFinding('aiReviewWinRateDown', p));
      suggestions.add(const AiFinding('aiReviewAdviceWinRate'));
    } else if (change >= 10) {
      facts.add(AiFinding('aiReviewWinRateUp', p));
    } else {
      facts.add(AiFinding('aiReviewWinRateStable', p));
    }
  }

  // ---- 爆头率: 最近 10 场 vs 之前 10 场 (只计有爆头率的场次). ----
  final recentHs = matches
      .take(10)
      .map((m) => m.headshotPct)
      .whereType<double>()
      .toList();
  final prevHs = matches
      .skip(10)
      .take(10)
      .map((m) => m.headshotPct)
      .whereType<double>()
      .toList();
  if (recentHs.length >= 5 && prevHs.length >= 5) {
    final a = recentHs.reduce((x, y) => x + y) / recentHs.length;
    final b = prevHs.reduce((x, y) => x + y) / prevHs.length;
    final change = a - b;
    final p = {
      'recent': '${recentHs.length}',
      'prev': '${prevHs.length}',
      'a': _pct(a),
      'b': _pct(b),
      'pct': _pct(change.abs()),
    };
    if (change <= -5) {
      facts.add(AiFinding('aiReviewHsDown', p));
      suggestions.add(const AiFinding('aiReviewAdviceHs'));
    } else if (change >= 5) {
      facts.add(AiFinding('aiReviewHsUp', p));
    } else {
      facts.add(AiFinding('aiReviewHsStable', p));
    }
  }

  // ---- 地图: 至少 5 场才评价; 只报最弱与最强各一张. ----
  String? worstMap;
  double worstRate = 1.0;
  String? bestMap;
  double bestRate = 0.0;
  stats.mapWinRate.forEach((map, rate) {
    final n = stats.mapMatches[map] ?? 0;
    if (n < 5) return;
    if (rate < worstRate) {
      worstRate = rate;
      worstMap = map;
    }
    if (rate > bestRate) {
      bestRate = rate;
      bestMap = map;
    }
  });
  if (worstMap != null && worstRate < 0.4) {
    facts.add(AiFinding('aiReviewMapLow', {
      'map': GameTerms.localizeMap(worstMap!, locale),
      'n': '${stats.mapMatches[worstMap] ?? 0}',
      'pct': _pct(worstRate * 100),
    }));
    suggestions.add(AiFinding(
        'aiReviewAdviceMap', {'map': GameTerms.localizeMap(worstMap!, locale)}));
  }
  if (bestMap != null && bestRate >= 0.7 && bestMap != worstMap) {
    facts.add(AiFinding('aiReviewMapHigh', {
      'map': GameTerms.localizeMap(bestMap!, locale),
      'n': '${stats.mapMatches[bestMap] ?? 0}',
      'pct': _pct(bestRate * 100),
    }));
  }

  if (facts.isEmpty) {
    return const AiReview(
      facts: [AiFinding('aiReviewNoData')],
      suggestions: [],
      hasData: false,
    );
  }
  if (suggestions.isEmpty) {
    suggestions.add(const AiFinding('aiReviewAdviceGeneral'));
  }
  return AiReview(facts: facts, suggestions: suggestions, hasData: true);
}
