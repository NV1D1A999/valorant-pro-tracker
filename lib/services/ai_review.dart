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

// ---- AI 个人竞技教练完整报告 (2.1.2) ----
// 纯规则引擎, 不是大模型: 只用 MatchSummary / PlayerStats 里的真实
// 结构化数据, 每条结论都附数据依据 (AiFinding key + params),
// 绝不编造没发生的回合/失误. 攻防表现不在本报告里 —— 攻防需要
// 逐场回合数据 (MatchDetail.rounds), 由页面按需加载后另行展示,
// 这里不猜.
//
// 阈值 (写死在注释里, 与 buildAiReview 同口径):
// - 窗口内有效场次 < 5 时不下结论, 只返回 aiCoachNoData;
// - 地图/特工: 至少 5 场才评价; 胜率 < 40% 为偏低, >= 70% 为较好,
//   特工胜率 >= 60% 为较好 (样本更小, 门槛略低);
// - 爆头率 >= 25% 为高于常见水平 (全服均值约 20-25%, 取上限,
//   只作"较好"提示, 不是排名);
// - K/D < 0.9 为偏低; 窗口胜率 < 45% (且 >= 10 场) 为偏低.
// - 历史平均 = 窗口之外的全部已加载比赛; 窗口外不足 5 场时不对比.

/// 窗口内一组指标的均值 (加权求和, 不对单场 K/D 取平均).
class CoachMetrics {
  final int matches;
  final int kills;
  final int deaths;
  final int assists;
  final double? kd;
  final double? kda;
  final double? avgAcs;
  final double? avgAdr;
  final double? winRate;
  final int wins;
  final double? headshotPct;
  const CoachMetrics({
    required this.matches,
    required this.kills,
    required this.deaths,
    required this.assists,
    this.kd,
    this.kda,
    this.avgAcs,
    this.avgAdr,
    this.winRate,
    required this.wins,
    this.headshotPct,
  });

  Map<String, dynamic> toJson() => {
        'matches': matches,
        'kills': kills,
        'deaths': deaths,
        'assists': assists,
        'kd': kd,
        'kda': kda,
        'avgAcs': avgAcs,
        'avgAdr': avgAdr,
        'winRate': winRate,
        'wins': wins,
        'headshotPct': headshotPct,
      };

  factory CoachMetrics.fromJson(Map<String, dynamic> j) {
    double? asDouble(dynamic v) => v is num ? v.toDouble() : null;
    int asInt(dynamic v) => v is num ? v.toInt() : 0;
    return CoachMetrics(
      matches: asInt(j['matches']),
      kills: asInt(j['kills']),
      deaths: asInt(j['deaths']),
      assists: asInt(j['assists']),
      kd: asDouble(j['kd']),
      kda: asDouble(j['kda']),
      avgAcs: asDouble(j['avgAcs']),
      avgAdr: asDouble(j['avgAdr']),
      winRate: asDouble(j['winRate']),
      wins: asInt(j['wins']),
      headshotPct: asDouble(j['headshotPct']),
    );
  }
}

CoachMetrics _metricsOf(List<MatchSummary> list) {
  var kills = 0;
  var deaths = 0;
  var assists = 0;
  var acsSum = 0;
  var acsN = 0;
  var adrSum = 0.0;
  var adrN = 0;
  var hsSum = 0.0;
  var hsN = 0;
  var wins = 0;
  var decided = 0;
  for (final m in list) {
    kills += m.kills ?? 0;
    deaths += m.deaths ?? 0;
    assists += m.assists ?? 0;
    if (m.acs != null) {
      acsSum += m.acs!;
      acsN++;
    }
    final adr = m.adr;
    if (adr != null) {
      adrSum += adr;
      adrN++;
    }
    if (m.headshotPct != null) {
      hsSum += m.headshotPct!;
      hsN++;
    }
    if (m.isTeamMode && m.won != null) {
      decided++;
      if (m.won == true) wins++;
    }
  }
  return CoachMetrics(
    matches: list.length,
    kills: kills,
    deaths: deaths,
    assists: assists,
    kd: deaths > 0 ? kills / deaths : (kills > 0 ? kills.toDouble() : null),
    kda: deaths > 0 ? (kills + assists) / deaths : null,
    avgAcs: acsN > 0 ? acsSum / acsN : null,
    avgAdr: adrN > 0 ? adrSum / adrN : null,
    winRate: decided > 0 ? wins / decided : null,
    wins: wins,
    headshotPct: hsN > 0 ? hsSum / hsN : null,
  );
}

/// 完整教练报告: 窗口指标 + 历史平均对比 + 优势/短板/训练建议.
/// [window] 为窗口场次 (10/20/50); matches 最新在前.
class CoachReport {
  final int window;
  final int generatedAtMs;
  final String riotId;
  final CoachMetrics metrics;
  final CoachMetrics? historyAvg;
  final List<AiFinding> facts;
  final List<AiFinding> strengths;
  final List<AiFinding> weaknesses;
  final List<AiFinding> training;
  final bool hasData;
  const CoachReport({
    required this.window,
    required this.generatedAtMs,
    required this.riotId,
    required this.metrics,
    this.historyAvg,
    required this.facts,
    required this.strengths,
    required this.weaknesses,
    required this.training,
    required this.hasData,
  });

  Map<String, dynamic> toJson() => {
        'window': window,
        'generatedAtMs': generatedAtMs,
        'riotId': riotId,
        'metrics': metrics.toJson(),
        'historyAvg': historyAvg?.toJson(),
        'facts': facts
            .map((f) => {'key': f.key, 'params': f.params})
            .toList(),
        'strengths': strengths
            .map((f) => {'key': f.key, 'params': f.params})
            .toList(),
        'weaknesses': weaknesses
            .map((f) => {'key': f.key, 'params': f.params})
            .toList(),
        'training': training
            .map((f) => {'key': f.key, 'params': f.params})
            .toList(),
        'hasData': hasData,
      };

  factory CoachReport.fromJson(Map<String, dynamic> j) {
    List<AiFinding> findings(dynamic v) {
      final out = <AiFinding>[];
      if (v is List) {
        for (final raw in v) {
          if (raw is Map) {
            final m = Map<String, dynamic>.from(raw);
            final params = <String, String>{};
            final p = m['params'];
            if (p is Map) {
              p.forEach((k, val) => params[k.toString()] = val.toString());
            }
            out.add(AiFinding(m['key']?.toString() ?? '', params));
          }
        }
      }
      return out;
    }

    Map<String, dynamic>? asMap(dynamic v) =>
        v is Map ? Map<String, dynamic>.from(v) : null;
    final metricsMap = asMap(j['metrics']);
    final historyMap = asMap(j['historyAvg']);
    return CoachReport(
      window: j['window'] is num ? (j['window'] as num).toInt() : 10,
      generatedAtMs:
          j['generatedAtMs'] is num ? (j['generatedAtMs'] as num).toInt() : 0,
      riotId: j['riotId']?.toString() ?? '',
      metrics: metricsMap != null
          ? CoachMetrics.fromJson(metricsMap)
          : const CoachMetrics(matches: 0, kills: 0, deaths: 0, assists: 0, wins: 0),
      historyAvg:
          historyMap != null ? CoachMetrics.fromJson(historyMap) : null,
      facts: findings(j['facts']),
      strengths: findings(j['strengths']),
      weaknesses: findings(j['weaknesses']),
      training: findings(j['training']),
      hasData: j['hasData'] == true,
    );
  }
}

CoachReport buildCoachReport(PlayerStats stats, List<MatchSummary> matches,
    {int window = 10, String locale = 'en', String riotId = ''}) {
  final windowMatches = matches.take(window).toList();
  if (!stats.hasData || windowMatches.length < 5) {
    return CoachReport(
      window: window,
      generatedAtMs: DateTime.now().millisecondsSinceEpoch,
      riotId: riotId,
      metrics: _metricsOf(windowMatches),
      facts: const [AiFinding('aiCoachNoData')],
      strengths: const [],
      weaknesses: const [],
      training: const [],
      hasData: false,
    );
  }
  final metrics = _metricsOf(windowMatches);
  final rest = matches.skip(window).toList();
  final historyAvg = rest.length >= 5 ? _metricsOf(rest) : null;
  final facts = <AiFinding>[];
  final strengths = <AiFinding>[];
  final weaknesses = <AiFinding>[];
  final training = <AiFinding>[];

  // ---- 竞技数据事实 (K/D / KDA / ACS / 胜率 / 爆头率 / ADR). ----
  if (metrics.kd != null) {
    facts.add(AiFinding('aiCoachKdFact', {
      'kd': _pct(metrics.kd!, 2),
      'kills': '${metrics.kills}',
      'deaths': '${metrics.deaths}',
      'n': '${metrics.matches}',
    }));
    if (metrics.kd! < 0.9) {
      weaknesses.add(AiFinding('aiCoachWeakKd', {
        'kd': _pct(metrics.kd!, 2),
        'n': '${metrics.matches}',
      }));
      training.add(const AiFinding('aiCoachAdviceKd'));
    }
  }
  if (metrics.kda != null) {
    facts.add(AiFinding('aiCoachKdaFact', {
      'kda': _pct(metrics.kda!, 2),
      'kills': '${metrics.kills}',
      'deaths': '${metrics.deaths}',
      'assists': '${metrics.assists}',
      'n': '${metrics.matches}',
    }));
  }
  if (metrics.avgAcs != null) {
    facts.add(AiFinding('aiCoachAcsFact', {
      'acs': _pct(metrics.avgAcs!),
      'n': '${metrics.matches}',
    }));
  }
  if (metrics.winRate != null) {
    facts.add(AiFinding('aiCoachWinRateFact', {
      'pct': _pct(metrics.winRate! * 100),
      'wins': '${metrics.wins}',
      'n': '${metrics.matches}',
    }));
    if (metrics.winRate! < 0.45 && metrics.matches >= 10) {
      weaknesses.add(AiFinding('aiCoachWeakWinRate', {
        'pct': _pct(metrics.winRate! * 100),
        'wins': '${metrics.wins}',
        'n': '${metrics.matches}',
      }));
      training.add(const AiFinding('aiCoachAdviceWinRate2'));
    }
  }
  if (metrics.headshotPct != null) {
    facts.add(AiFinding('aiCoachHsFact', {
      'pct': _pct(metrics.headshotPct!),
      'n': '${metrics.matches}',
    }));
    if (metrics.headshotPct! >= 25) {
      strengths.add(AiFinding('aiCoachStrongHs', {
        'pct': _pct(metrics.headshotPct!),
        'n': '${metrics.matches}',
      }));
    }
  }
  if (metrics.avgAdr != null) {
    facts.add(AiFinding('aiCoachAdrFact', {
      'adr': _pct(metrics.avgAdr!),
      'n': '${metrics.matches}',
    }));
  }
  // ---- 与历史平均对比由页面直接按 historyAvg 渲染 (不重复进 facts). ----
  // ---- 地图 / 特工: 只评价窗口内 >= 5 场的. ----
  final mapMatches = <String, List<MatchSummary>>{};
  final agentMatches = <String, List<MatchSummary>>{};
  for (final m in windowMatches) {
    if (m.mapName != null && m.mapName!.isNotEmpty) {
      mapMatches.putIfAbsent(m.mapName!, () => []).add(m);
    }
    if (m.agentName != null && m.agentName!.isNotEmpty) {
      agentMatches.putIfAbsent(m.agentName!, () => []).add(m);
    }
  }
  double? winRateOfList(List<MatchSummary> list) {
    var wins = 0;
    var decided = 0;
    for (final m in list) {
      if (m.isTeamMode && m.won != null) {
        decided++;
        if (m.won == true) wins++;
      }
    }
    return decided > 0 ? wins / decided : null;
  }

  for (final e in mapMatches.entries) {
    if (e.value.length < 5) continue;
    final rate = winRateOfList(e.value);
    if (rate == null) continue;
    final mapName = GameTerms.localizeMap(e.key, locale);
    if (rate >= 0.7) {
      strengths.add(AiFinding('aiCoachStrongMap', {
        'map': mapName,
        'pct': _pct(rate * 100),
        'n': '${e.value.length}',
      }));
    } else if (rate < 0.4) {
      weaknesses.add(AiFinding('aiCoachWeakMap', {
        'map': mapName,
        'pct': _pct(rate * 100),
        'n': '${e.value.length}',
      }));
      training.add(AiFinding('aiCoachAdviceMap2', {'map': mapName}));
    }
  }
  for (final e in agentMatches.entries) {
    if (e.value.length < 5) continue;
    final rate = winRateOfList(e.value);
    if (rate == null) continue;
    final agentName = GameTerms.localizeAgent(e.key, locale);
    if (rate >= 0.6) {
      strengths.add(AiFinding('aiCoachStrongAgent', {
        'agent': agentName,
        'pct': _pct(rate * 100),
        'n': '${e.value.length}',
      }));
    } else if (rate < 0.4) {
      weaknesses.add(AiFinding('aiCoachWeakAgent', {
        'agent': agentName,
        'pct': _pct(rate * 100),
        'n': '${e.value.length}',
      }));
      training.add(AiFinding('aiCoachAdviceAgent', {'agent': agentName}));
    }
  }
  // ---- 旧版 AI 复盘的事实与建议也并入 (窗口 10/10 对比逻辑不变). ----
  final review = buildAiReview(stats, matches, locale: locale);
  if (review.hasData) {
    facts.addAll(review.facts);
    for (final s in review.suggestions) {
      if (!training.any((t) => t.key == s.key)) training.add(s);
    }
  }
  if (training.isEmpty) {
    training.add(const AiFinding('aiReviewAdviceGeneral'));
  }
  return CoachReport(
    window: window,
    generatedAtMs: DateTime.now().millisecondsSinceEpoch,
    riotId: riotId,
    metrics: metrics,
    historyAvg: historyAvg,
    facts: facts,
    strengths: strengths,
    weaknesses: weaknesses,
    training: training,
    hasData: true,
  );
}
