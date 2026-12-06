import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/ai_review.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../services/proxy_client.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// AI 个人竞技教练完整报告页 (2.1.2).
/// 入口: 分析页底部「AI 复盘」卡片. 只在点进页面时计算, 复用已缓存
/// 的比赛数据 (AppState.matches), 不发新查询.
/// 报告本身是纯规则引擎 (buildCoachReport), 不是大模型, 页面顶部
/// 有说明, 绝不宣称模型. 攻防表现需要逐场回合数据, 默认不加载,
/// 点「加载攻防数据」后才按需拉取窗口内最近 10 场的详情.
/// 历史报告: 优先走后端 POST /api/v1/ai-coach/reports 保存、
/// GET 列表; 后端未上线时 (当前后端 1.3.5 无此接口) 降级为仅保
/// 存在本机 (SharedPreferences), 不崩溃, 并在页面上说明.
class AiCoachPage extends StatefulWidget {
  final AppState state;
  const AiCoachPage({super.key, required this.state});

  @override
  State<AiCoachPage> createState() => _AiCoachPageState();
}

class _AiCoachPageState extends State<AiCoachPage> {
  static const _kLocalHistory = 'ai_coach_reports_v1';
  static const _kMaxHistory = 20;

  int _window = 10;
  late CoachReport _report;
  List<CoachReport> _history = [];
  bool _backendAvailable = false;
  bool _historyLoaded = false;
  bool _saving = false;
  CoachReport? _expandedSaved;

  // 攻防表现 (按需加载).
  bool _adLoading = false;
  AttackDefenseSplit? _adSplit;
  int _adLoaded = 0;
  int _adTotal = 0;
  bool _adFailed = false;

  @override
  void initState() {
    super.initState();
    _rebuild();
    _loadHistory();
  }

  void _rebuild() {
    final st = widget.state;
    _report = buildCoachReport(st.stats, st.matches,
        window: _window,
        locale: st.locale,
        riotId: st.profile?.riotId ?? '');
    _adSplit = null;
    _adLoaded = 0;
    _adTotal = 0;
    _adFailed = false;
  }

  String _fmtTime(int ms) {
    if (ms <= 0) return '';
    final s = toShanghai(DateTime.fromMillisecondsSinceEpoch(ms));
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)} '
        '${two(s.hour)}:${two(s.minute)}';
  }

  Future<void> _loadHistory() async {
    final backend = await _fetchBackendHistory();
    if (!mounted) return;
    if (backend != null) {
      setState(() {
        _history = backend;
        _backendAvailable = true;
        _historyLoaded = true;
      });
      return;
    }
    // 后端未上线/失败: 读本机历史.
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kLocalHistory);
      final list = <CoachReport>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              list.add(
                  CoachReport.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _history = list;
        _backendAvailable = false;
        _historyLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _historyLoaded = true);
    }
  }

  /// GET /api/v1/ai-coach/reports: 成功返回报告列表, 失败返回 null
  /// (调用方降级本机). 后端 1.3.5 尚无此接口, 目前恒走降级分支.
  Future<List<CoachReport>?> _fetchBackendHistory() async {
    final st = widget.state;
    final base = st.effectiveBackendBaseUrl;
    final token = st.backendToken;
    if (base == null || base.isEmpty || token == null || token.isEmpty) {
      return null;
    }
    try {
      final client = ProxyHttpClient();
      final res = await client
          .get(
            Uri.parse('$base/api/v1/ai-coach/reports'),
            headers: {
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 10));
      client.close();
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      final items = decoded is List
          ? decoded
          : (decoded is Map ? decoded['reports'] : null);
      if (items is! List) return null;
      final out = <CoachReport>[];
      for (final item in items) {
        if (item is Map) {
          final m = Map<String, dynamic>.from(item);
          final inner = m['report'];
          if (inner is Map) {
            out.add(CoachReport.fromJson(Map<String, dynamic>.from(inner)));
          } else {
            out.add(CoachReport.fromJson(m));
          }
        }
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveReport() async {
    if (_saving || !_report.hasData) return;
    setState(() => _saving = true);
    var saved = false;
    // 先试后端.
    final st = widget.state;
    final base = st.effectiveBackendBaseUrl;
    final token = st.backendToken;
    if (base != null && base.isNotEmpty && token != null && token.isNotEmpty) {
      try {
        final client = ProxyHttpClient();
        final res = await client
            .post(
              Uri.parse('$base/api/v1/ai-coach/reports'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode({
                'riotId': _report.riotId,
                'window': _report.window,
                'generatedAtMs': _report.generatedAtMs,
                'report': _report.toJson(),
              }),
            )
            .timeout(const Duration(seconds: 10));
        client.close();
        if (res.statusCode == 200 || res.statusCode == 201) {
          saved = true;
          final backend = await _fetchBackendHistory();
          if (mounted && backend != null) {
            setState(() => _history = backend);
          }
        }
      } catch (_) {
        saved = false;
      }
    }
    // 后端不可用时存本机 (不丢报告, 不报错崩溃).
    if (!saved) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final list = [_report, ..._history]
            .take(_kMaxHistory)
            .toList();
        await prefs.setString(_kLocalHistory,
            jsonEncode(list.map((r) => r.toJson()).toList()));
        if (mounted) {
          setState(() {
            _history = list;
            _backendAvailable = false;
          });
        }
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(st.t('aiCoachSaveFailed'))),
          );
        }
        setState(() => _saving = false);
        return;
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(st.t('aiCoachSaved'))),
    );
  }

  /// 攻防表现: 按需拉取窗口内最近 10 场的详情, 用回合数据推导.
  /// 逐场拉, 失败的场跳过 (计入 _adLoaded, 不中断其余场次).
  Future<void> _loadAttackDefense() async {
    if (_adLoading) return;
    final st = widget.state;
    final puuid = st.profile?.puuid ?? '';
    final name = st.profile?.name ?? '';
    final tag = st.profile?.tag ?? '';
    final targets = st.matches.take(_window).take(10).toList();
    setState(() {
      _adLoading = true;
      _adTotal = targets.length;
      _adLoaded = 0;
      _adFailed = false;
    });
    var attackRounds = 0;
    var attackWon = 0;
    var defenseRounds = 0;
    var defenseWon = 0;
    var ok = 0;
    for (final m in targets) {
      MatchDetail? detail;
      try {
        detail = await st.fetchMatchDetail(m.matchId);
      } catch (_) {
        detail = null;
      }
      if (!mounted) return;
      if (detail != null) {
        MatchPlayer? me;
        for (final p in detail.allPlayers) {
          if ((puuid.isNotEmpty && p.puuid == puuid) ||
              (p.name == name && p.tag == tag)) {
            me = p;
            break;
          }
        }
        if (me != null) {
          final split = attackDefenseSplit(detail.rounds, me.teamId);
          attackRounds += split.attackRounds;
          attackWon += split.attackWon;
          defenseRounds += split.defenseRounds;
          defenseWon += split.defenseWon;
          ok++;
        }
      }
      setState(() => _adLoaded++);
    }
    if (!mounted) return;
    setState(() {
      _adLoading = false;
      _adFailed = ok == 0;
      _adSplit = ok > 0
          ? AttackDefenseSplit(
              attackRounds: attackRounds,
              attackWon: attackWon,
              defenseRounds: defenseRounds,
              defenseWon: defenseWon,
            )
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        final width = MediaQuery.of(context).size.width;
        final isDesktop = width > 1024;
        return Scaffold(
          appBar: AppBar(
            title: Text(st.t('aiCoach')),
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: st.t('aiCoachRegenerate'),
                onPressed: () => setState(_rebuild),
              ),
              IconButton(
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                tooltip: st.t('aiCoachSave'),
                onPressed: _report.hasData ? _saveReport : null,
              ),
            ],
          ),
          body: SingleChildScrollView(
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
                    Text(
                      st.t('aiCoachRulesNote'),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    if (!_backendAvailable && _historyLoaded)
                      VCard(
                        child: Text(
                          st.t('aiCoachLocalOnly'),
                          style: const TextStyle(
                              fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ),
                    if (!_backendAvailable && _historyLoaded)
                      const SizedBox(height: 12),
                    // 窗口切换: 最近 10 / 20 / 50 场.
                    Row(
                      children: [
                        for (final w in [10, 20, 50])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(st.t('recentMatchesWindow',
                                  params: {'n': '$w'})),
                              selected: _window == w,
                              onSelected: (_) => setState(() {
                                _window = w;
                                _rebuild();
                              }),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (!_report.hasData)
                      VCard(
                        child: Text(
                          st.t('aiCoachNoData'),
                          style: const TextStyle(
                              fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      )
                    else ...[
                      _ReportSections(
                        report: _report,
                        state: st,
                        adSplit: _adSplit,
                        adLoading: _adLoading,
                        adLoaded: _adLoaded,
                        adTotal: _adTotal,
                        adFailed: _adFailed,
                        onLoadAttackDefense: _loadAttackDefense,
                      ),
                    ],
                    const SizedBox(height: 12),
                    // 历史报告.
                    VCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            st.t('aiCoachHistory'),
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w400),
                          ),
                          const SizedBox(height: 8),
                          if (!_historyLoaded)
                            Text(
                              st.t('loading'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            )
                          else if (_history.isEmpty)
                            Text(
                              st.t('aiCoachHistoryEmpty'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            )
                          else
                            ..._history.map((saved) => Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    InkWell(
                                      onTap: () => setState(() {
                                        _expandedSaved =
                                            _expandedSaved == saved
                                                ? null
                                                : saved;
                                      }),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 6),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${_fmtTime(saved.generatedAtMs)} · '
                                                '${st.t('recentMatchesWindow', params: {'n': '${saved.window}'})}',
                                                style: const TextStyle(
                                                    fontSize: 13,
                                                    fontWeight:
                                                        FontWeight.w400),
                                              ),
                                            ),
                                            Text(
                                              saved.metrics.winRate == null
                                                  ? st.t('noData')
                                                  : '${(saved.metrics.winRate! * 100).toStringAsFixed(1)}%',
                                              style: const TextStyle(
                                                  fontSize: 12,
                                                  color:
                                                      AppTheme.textSecondary),
                                            ),
                                            const Icon(
                                                Icons.chevron_right,
                                                size: 18,
                                                color:
                                                    AppTheme.textSecondary),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (_expandedSaved == saved)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                            top: 4, bottom: 8),
                                        child: _ReportSections(
                                          report: saved,
                                          state: st,
                                          compact: true,
                                        ),
                                      ),
                                    const Divider(
                                        color: AppTheme.border, height: 1),
                                  ],
                                )),
                        ],
                      ),
                    ),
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
        );
      },
    );
  }
}

/// 报告正文各分区 (当前报告与历史报告共用; 历史报告只读, 不带
/// 攻防加载按钮).
class _ReportSections extends StatelessWidget {
  final CoachReport report;
  final AppState state;
  final bool compact;
  final AttackDefenseSplit? adSplit;
  final bool adLoading;
  final int adLoaded;
  final int adTotal;
  final bool adFailed;
  final VoidCallback? onLoadAttackDefense;
  const _ReportSections({
    required this.report,
    required this.state,
    this.compact = false,
    this.adSplit,
    this.adLoading = false,
    this.adLoaded = 0,
    this.adTotal = 0,
    this.adFailed = false,
    this.onLoadAttackDefense,
  });

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style:
              const TextStyle(fontSize: 13, fontWeight: FontWeight.w400),
        ),
      );

  Widget _factLines(List<AiFinding> findings) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: findings
            .map((f) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '· ${state.t(f.key, params: f.params)}',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w400),
                  ),
                ))
            .toList(),
      );

  String _pct1(double? v) => v == null ? '—' : v.toStringAsFixed(1);
  String _pct2(double? v) => v == null ? '—' : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final st = state;
    final m = report.metrics;
    final h = report.historyAvg;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 综合表现报告 (关键指标一行).
        VCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(st.t('aiCoachOverall')),
              Wrap(
                spacing: 24,
                runSpacing: 8,
                children: [
                  _metric(st.t('kd'), _pct2(m.kd)),
                  _metric(st.t('aiCoachKda'), _pct2(m.kda)),
                  _metric(st.t('acs'),
                      m.avgAcs == null ? '—' : m.avgAcs!.toStringAsFixed(0)),
                  _metric(
                      st.t('winRate'),
                      m.winRate == null
                          ? '—'
                          : '${_pct1(m.winRate! * 100)}%'),
                  _metric(
                      st.t('headshotRate'),
                      m.headshotPct == null
                          ? '—'
                          : '${_pct1(m.headshotPct)}%'),
                  _metric(
                      st.t('adr'),
                      m.avgAdr == null ? '—' : m.avgAdr!.toStringAsFixed(0)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${st.t('recentMatchesWindow', params: {'n': '${m.matches}'})} · '
                '${st.t('aiCoachReportSavedAt')} '
                '${report.generatedAtMs > 0 ? _fmt(report.generatedAtMs) : st.t('noData')}',
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 2. 竞技数据分析 (事实 + 与历史平均对比).
        VCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(st.t('aiCoachData')),
              _factLines(report.facts),
              if (h != null) ...[
                const SizedBox(height: 8),
                Text(
                  st.t('aiCoachVsHistory'),
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 4),
                _factLines([
                  if (m.kd != null && h.kd != null)
                    AiFinding('aiCoachVsAvg', {
                      'metric': 'K/D',
                      'a': _pct2(m.kd),
                      'b': _pct2(h.kd),
                    }),
                  if (m.winRate != null && h.winRate != null)
                    AiFinding('aiCoachVsAvg', {
                      'metric': st.t('winRate'),
                      'a': '${_pct1(m.winRate! * 100)}%',
                      'b': '${_pct1(h.winRate! * 100)}%',
                    }),
                ]),
              ],
              // 攻防表现 (按需加载, 报告本身不含回合数据).
              if (!compact) ...[
                const SizedBox(height: 8),
                Text(
                  '${st.t('aiCoachAttack')} / ${st.t('aiCoachDefense')}',
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 4),
                if (adSplit == null && !adLoading)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        st.t('aiCoachAttackDefenseNote'),
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton(
                        onPressed: onLoadAttackDefense,
                        child: Text(st.t('aiCoachLoadAttackDefense')),
                      ),
                    ],
                  )
                else if (adLoading)
                  Text(
                    '${st.t('mapDetailLoading')} ($adLoaded/$adTotal)',
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  )
                else if (adFailed || adSplit == null)
                  Text(
                    st.t('mapDetailNoRounds'),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  )
                else
                  Text(
                    '${st.t('aiCoachAttack')}: ${adSplit!.attackWon}/${adSplit!.attackRounds} '
                    '(${adSplit!.attackRounds > 0 ? (adSplit!.attackWon / adSplit!.attackRounds * 100).toStringAsFixed(1) : '—'}%) · '
                    '${st.t('aiCoachDefense')}: ${adSplit!.defenseWon}/${adSplit!.defenseRounds} '
                    '(${adSplit!.defenseRounds > 0 ? (adSplit!.defenseWon / adSplit!.defenseRounds * 100).toStringAsFixed(1) : '—'}%)',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w400),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // 3. 优势分析.
        if (report.strengths.isNotEmpty)
          VCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(st.t('aiCoachStrengths')),
                _factLines(report.strengths),
              ],
            ),
          ),
        if (report.strengths.isNotEmpty) const SizedBox(height: 12),
        // 4. 短板分析.
        if (report.weaknesses.isNotEmpty)
          VCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(st.t('aiCoachWeaknesses')),
                _factLines(report.weaknesses),
              ],
            ),
          ),
        if (report.weaknesses.isNotEmpty) const SizedBox(height: 12),
        // 5. AI 训练建议.
        VCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(st.t('aiCoachTraining')),
              _factLines(report.training),
            ],
          ),
        ),
      ],
    );
  }

  Widget _metric(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textMuted)),
          Text(value,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w400)),
        ],
      );

  String _fmt(int ms) {
    final s = toShanghai(DateTime.fromMillisecondsSinceEpoch(ms));
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)} '
        '${two(s.hour)}:${two(s.minute)}';
  }
}
