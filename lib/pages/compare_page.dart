// 玩家数据对比 (2.1.2 新功能).
//
// 流程: 两个 Riot ID + 赛区 -> 点"开始对比"才发请求, 每位玩家
// 走一次现有完整查询 (AppState.completePlayerPage, 成功扣 1 次),
// 两次即本次对比的全部额度成本; 免费账号界面明示
// "本次对比计 2 次查询". 输入 300ms 防抖只做格式校验, 不发请求.
// 只展示接口真实返回的数据: 没有隐藏分 / ELO 预测, 没有赛前
// 对手侦察. 对比记录 POST /api/v1/compare/history 尽力保存,
// 接口未上线时静默跳过 (不崩溃, 缺口见最终报告).
// 图表按需渲染: 只有出结果后才画雷达图 / 成长曲线, 不常驻后台.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/game_terms.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../services/proxy_client.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/rank_icon.dart';
import '../widgets/share_card.dart';

/// 对比双方配色 (仅本页用): A 红 / B 蓝.
const Color _compareA = AppTheme.ctaRed;
const Color _compareB = Color(0xFF5B8DEF);

class ComparePage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const ComparePage({super.key, required this.state, required this.prefs});

  @override
  State<ComparePage> createState() => _ComparePageState();
}

class _ComparePageState extends State<ComparePage> {
  final _aController = TextEditingController();
  final _bController = TextEditingController();
  final _shareBoundaryKey = GlobalKey();
  late String _region;
  Timer? _debounce;
  String? _aHint;
  String? _bHint;
  bool _loading = false;
  String _progress = '';
  String? _error;
  PlayerPageData? _aData;
  PlayerPageData? _bData;
  bool _historySaved = true;

  @override
  void initState() {
    super.initState();
    _region = widget.state.region;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _aController.dispose();
    _bController.dispose();
    super.dispose();
  }

  String? _validateRiotId(String input) {
    final v = input.trim();
    if (v.isEmpty) return widget.state.t('enterRiotId');
    if (!v.contains('#') || v.split('#').length != 2) {
      return widget.state.t('invalidRiotId');
    }
    return null;
  }

  void _onInputChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _aHint = _aController.text.trim().isEmpty
            ? null
            : _validateRiotId(_aController.text);
        _bHint = _bController.text.trim().isEmpty
            ? null
            : _validateRiotId(_bController.text);
      });
    });
  }

  Future<void> _compare() async {
    final aId = _aController.text.trim();
    final bId = _bController.text.trim();
    final aErr = _validateRiotId(aId);
    final bErr = _validateRiotId(bId);
    setState(() {
      _aHint = aErr;
      _bHint = bErr;
      _error = null;
    });
    if (aErr != null || bErr != null) return;
    if (aId.toLowerCase() == bId.toLowerCase()) {
      setState(() => _error = widget.state.t('cmpSamePlayerError'));
      return;
    }
    if (!widget.state.backendLoggedIn) {
      setState(() => _error = widget.state.t('backendNotLoggedIn'));
      return;
    }
    setState(() {
      _loading = true;
      _aData = null;
      _bData = null;
      _progress = widget.state.t('cmpQueryingA');
    });
    try {
      final a = await widget.state.completePlayerPage(
        PlayerIdentity.fromRiotId(aId),
        _region,
        widget.prefs,
      );
      if (!mounted) return;
      setState(() => _progress = widget.state.t('cmpQueryingB'));
      final b = await widget.state.completePlayerPage(
        PlayerIdentity.fromRiotId(bId),
        _region,
        widget.prefs,
      );
      if (!mounted) return;
      setState(() {
        _aData = a;
        _bData = b;
        _loading = false;
      });
      unawaited(_saveHistory(aId, bId));
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = widget.state.t('networkError');
      });
    }
  }

  /// 对比记录尽力保存; 接口未上线 / 失败时只记 flag, 不打断页面.
  Future<void> _saveHistory(String aId, String bId) async {
    final base = widget.state.effectiveBackendBaseUrl;
    final token = widget.state.backendToken;
    if (base == null || base.trim().isEmpty || token == null) {
      if (mounted) setState(() => _historySaved = false);
      return;
    }
    final client = ProxyHttpClient();
    try {
      final res = await client
          .post(
            Uri.parse(
                '${base.trim().replaceAll(RegExp(r'/+$'), '')}/api/v1/compare/history'),
            headers: {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'playerA': aId,
              'playerB': bId,
              'region': _region,
              'comparedAt': DateTime.now().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(
            () => _historySaved = res.statusCode >= 200 && res.statusCode < 300);
      }
    } catch (_) {
      if (mounted) setState(() => _historySaved = false);
    } finally {
      client.close();
    }
  }

  Future<void> _share() async {
    final ok = await shareCardPng(
      _shareBoundaryKey,
      'compare',
      widget.state.t('cmpTitle'),
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('shareFailed'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(
        title: Text(st.t('cmpTitle'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _inputCard(
              st,
              label: st.t('cmpPlayerA'),
              controller: _aController,
              hint: _aHint,
            ),
            const SizedBox(height: 12),
            _inputCard(
              st,
              label: st.t('cmpPlayerB'),
              controller: _bController,
              hint: _bHint,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final r in AppState.regions)
                  ChoiceChip(
                    label: Text(r.toUpperCase()),
                    selected: _region == r,
                    onSelected: (_) => setState(() => _region = r),
                    selectedColor: AppTheme.ctaRed,
                    backgroundColor: AppTheme.card,
                    labelStyle: TextStyle(
                      color: _region == r
                          ? Colors.white
                          : AppTheme.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                    side: const BorderSide(color: AppTheme.border),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // 额度明示: 免费账号一次对比计 2 次完整查询; PRO 不限次.
            if (st.quotaPlan != 'pro')
              Text(
                st.t('cmpQuotaCost'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              )
            else
              Text(
                st.t('cmpQuotaPro'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _loading ? null : _compare,
                child: Text(
                  _loading
                      ? _progress
                      : st.t('searchButton'),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w500),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 11),
              StateScreen(
                icon: Icons.error_outline,
                title: st.t('cmpFailed'),
                desc: _error!,
              ),
            ],
            if (_loading) ...[
              const SizedBox(height: 16),
              const Center(child: CircularProgressIndicator()),
            ],
            if (_aData != null && _bData != null) ...[
              const SizedBox(height: 16),
              _resultSection(st),
            ],
          ],
        ),
      ),
    );
  }

  Widget _inputCard(
    AppState st, {
    required String label,
    required TextEditingController controller,
    required String? hint,
  }) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            onChanged: (_) => _onInputChanged(),
            textInputAction: TextInputAction.next,
            style:
                const TextStyle(fontSize: 16, color: AppTheme.textPrimary),
            decoration: InputDecoration(
              hintText: st.t('searchHint'),
              prefixIcon: const Icon(Icons.person_search,
                  color: AppTheme.ctaRed),
            ),
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(hint,
                  style: const TextStyle(
                      color: AppTheme.ctaRed, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _resultSection(AppState st) {
    final a = _aData!;
    final b = _bData!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 分享图: 只包结果头 + 核心数据, 截图时才渲染.
        RepaintBoundary(
          key: _shareBoundaryKey,
          child: Container(
            color: AppTheme.bg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _versusHeader(st, a, b),
                const SizedBox(height: 12),
                _statCompareCard(st, a, b),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        _sectionTitle(st.t('cmpOverall')),
        const SizedBox(height: 8),
        VCard(
          child: _RadarChart(
            a: a.stats,
            b: b.stats,
            noDataLabel: st.t('noData'),
            axisLabels: [
              st.t('winRate'),
              st.t('kd'),
              st.t('acs'),
              st.t('headshotRate'),
              st.t('aiCoachKda'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionTitle(st.t('winRate')),
        const SizedBox(height: 8),
        VCard(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _winRateCell(st, a, _compareA),
              _winRateCell(st, b, _compareB),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionTitle(st.t('mostPlayedAgents')),
        const SizedBox(height: 8),
        VCard(child: _agentsCompare(st, a, b)),
        const SizedBox(height: 12),
        _sectionTitle(st.t('mapWinRate')),
        const SizedBox(height: 8),
        VCard(child: _mapsCompare(st, a, b)),
        const SizedBox(height: 12),
        _sectionTitle(st.t('cmpRecentForm')),
        const SizedBox(height: 8),
        VCard(child: _formCompare(st, a, b)),
        const SizedBox(height: 12),
        _sectionTitle(st.t('cmpGrowthCurve')),
        const SizedBox(height: 8),
        VCard(
          child: _GrowthChart(
            a: a.stats.acsTrend,
            b: b.stats.acsTrend,
            noDataLabel: st.t('noData'),
          ),
        ),
        const SizedBox(height: 11),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _share,
            icon: const Icon(Icons.share_outlined),
            label: Text(st.t('cmpShareImage'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          ),
        ),
        if (!_historySaved) ...[
          const SizedBox(height: 8),
          Text(
            st.t('cmpHistoryNotSynced'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          st.t('cmpDataScopeNote'),
          textAlign: TextAlign.center,
          style:
              const TextStyle(fontSize: 11, color: AppTheme.textMuted),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title) => Text(
        title,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      );

  Widget _versusHeader(AppState st, PlayerPageData a, PlayerPageData b) {
    return VCard(
      child: Row(
        children: [
          Expanded(child: _playerHead(st, a, _compareA)),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Text('VS',
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: AppTheme.textMuted)),
          ),
          Expanded(child: _playerHead(st, b, _compareB)),
        ],
      ),
    );
  }

  Widget _playerHead(AppState st, PlayerPageData d, Color accent) {
    final p = d.profile;
    final tierName = p.currentTier == null
        ? st.t('unranked')
        : (GameTerms.localizeRank(
                tier: p.currentTier,
                englishName: p.currentTierName,
                locale: st.locale) ??
            st.t('unranked'));
    final peakName = p.peakTier == null
        ? null
        : (GameTerms.localizeRank(
                tier: p.peakTier,
                englishName: p.peakTierName,
                locale: st.locale) ??
            p.peakTierName);
    return Column(
      children: [
        Container(
          width: 44,
          height: 4,
          decoration: BoxDecoration(
            color: accent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          p.riotId,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 8),
        RankTierIcon(tier: p.currentTier, size: 44),
        const SizedBox(height: 6),
        Text(
          tierName,
          textAlign: TextAlign.center,
          style:
              const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
        ),
        if (p.rankingInTier != null)
          Text(
            '${st.t('rr')}: ${p.rankingInTier}',
            style:
                const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
          ),
        if (peakName != null)
          Text(
            '${st.t('peakRank')}: $peakName',
            textAlign: TextAlign.center,
            style:
                const TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
      ],
    );
  }

  /// KDA = (场均击杀 + 场均助攻) / 场均死亡; 任一缺失为 null.
  static double? _kda(PlayerStats s) {
    final k = s.avgKills;
    final d = s.avgDeaths;
    final a = s.avgAssists;
    if (k == null || d == null || a == null || d == 0) return null;
    return (k + a) / d;
  }

  Widget _statCompareCard(AppState st, PlayerPageData a, PlayerPageData b) {
    final rows = <_StatRow>[
      _StatRow(st.t('winRate'), a.stats.winRate, b.stats.winRate,
          (v) => '${(v * 100).toStringAsFixed(1)}%'),
      _StatRow(st.t('kd'), a.stats.avgKd, b.stats.avgKd,
          (v) => v.toStringAsFixed(2)),
      _StatRow(st.t('aiCoachKda'), _kda(a.stats), _kda(b.stats),
          (v) => v.toStringAsFixed(2)),
      _StatRow(st.t('acs'), a.stats.avgAcs, b.stats.avgAcs,
          (v) => v.toStringAsFixed(1)),
      _StatRow(st.t('headshotRate'), a.stats.headshotPct, b.stats.headshotPct,
          (v) => '${v.toStringAsFixed(1)}%'),
      _StatRow(st.t('totalMatches'), a.stats.totalMatches.toDouble(),
          b.stats.totalMatches.toDouble(), (v) => '${v.toInt()}'),
    ];
    return VCard(
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _statRow(st, rows[i]),
          ],
        ],
      ),
    );
  }

  Widget _statRow(AppState st, _StatRow row) {
    String fmt(double? v) =>
        v == null ? st.t('noData') : row.format(v);
    final aLead = row.a != null && row.b != null && row.a! > row.b!;
    final bLead = row.a != null && row.b != null && row.b! > row.a!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (aLead)
                  _LeadTag(color: _compareA, label: st.t('cmpLeading')),
                Flexible(
                  child: Text(
                    fmt(row.a),
                    textAlign: TextAlign.right,
                    style: AppTheme.num(14, w: FontWeight.w500).copyWith(color: _compareA),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 76,
            child: Text(
              row.label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    fmt(row.b),
                    style: AppTheme.num(14, w: FontWeight.w500).copyWith(color: _compareB),
                  ),
                ),
                if (bLead)
                  _LeadTag(color: _compareB, label: st.t('cmpLeading')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _winRateCell(AppState st, PlayerPageData d, Color color) {
    return Column(
      children: [
        WinRateRing(winRate: d.stats.winRate, noDataLabel: st.t('noData')),
        const SizedBox(height: 6),
        Text(
          d.profile.riotId,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: color),
        ),
      ],
    );
  }

  List<MapEntry<String, double>> _topAgents(PlayerStats s, [int n = 3]) {
    final entries = s.agentUsage.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(n).toList();
  }

  Widget _agentsCompare(AppState st, PlayerPageData a, PlayerPageData b) {
    Widget col(PlayerPageData d, Color color) {
      final top = _topAgents(d.stats);
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d.profile.riotId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: color)),
            const SizedBox(height: 8),
            if (top.isEmpty)
              Text(st.t('noData'),
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary))
            else
              for (final e in top)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${GameTerms.localizeAgent(e.key, st.locale)} '
                    '${(e.value * 100).toStringAsFixed(0)}%',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        col(a, _compareA),
        const SizedBox(width: 16),
        col(b, _compareB),
      ],
    );
  }

  Widget _mapsCompare(AppState st, PlayerPageData a, PlayerPageData b) {
    Widget col(PlayerPageData d, Color color) {
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d.profile.riotId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: color)),
            const SizedBox(height: 4),
            HorizontalBars(
              values: d.stats.mapWinRate,
              counts: d.stats.mapMatches,
              noDataLabel: st.t('noData'),
              labelBuilder: (en) => GameTerms.localizeMap(en, st.locale),
            ),
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        col(a, _compareA),
        const SizedBox(width: 16),
        col(b, _compareB),
      ],
    );
  }

  Widget _formCompare(AppState st, PlayerPageData a, PlayerPageData b) {
    Widget col(PlayerPageData d, Color color) {
      final form = d.stats.recentForm;
      final last10 = form.length > 10 ? form.sublist(form.length - 10) : form;
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d.profile.riotId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: color)),
            const SizedBox(height: 8),
            FormBars(form: last10, noDataLabel: st.t('noData')),
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        col(a, _compareA),
        const SizedBox(width: 16),
        col(b, _compareB),
      ],
    );
  }
}

class _StatRow {
  final String label;
  final double? a;
  final double? b;
  final String Function(double) format;
  const _StatRow(this.label, this.a, this.b, this.format);
}

class _LeadTag extends StatelessWidget {
  final Color color;
  final String label;
  const _LeadTag({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withOpacity(0.18),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label,
          style: TextStyle(fontSize: 10, color: color)),
    );
  }
}

/// 双人雷达图 (5 轴, 各轴归一化上限见 _norm): 胜率 / K-D / ACS /
// 爆头率 / KDA. 缺失的轴按 0 画, 对应数值行显示暂无数据.
class _RadarChart extends StatelessWidget {
  final PlayerStats a;
  final PlayerStats b;
  final String noDataLabel;
  final List<String> axisLabels;
  const _RadarChart({
    required this.a,
    required this.b,
    required this.noDataLabel,
    required this.axisLabels,
  });

  static double _norm(double? v, double cap) =>
      v == null ? 0 : (v / cap).clamp(0.0, 1.0).toDouble();

  List<double> _values(PlayerStats s) => [
        _norm(s.winRate, 1),
        _norm(s.avgKd, 2),
        _norm(s.avgAcs, 300),
        _norm(s.headshotPct == null ? null : s.headshotPct! / 100, 1),
        _norm(_kdaOf(s), 3),
      ];

  static double? _kdaOf(PlayerStats s) {
    final k = s.avgKills;
    final d = s.avgDeaths;
    final a = s.avgAssists;
    if (k == null || d == null || a == null || d == 0) return null;
    return (k + a) / d;
  }

  @override
  Widget build(BuildContext context) {
    if (!a.hasData && !b.hasData) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text(noDataLabel,
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary)),
        ),
      );
    }
    final labels = axisLabels;
    return SizedBox(
      height: 260,
      child: CustomPaint(
        painter: _RadarPainter(
          aValues: _values(a),
          bValues: _values(b),
          labels: labels,
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final List<double> aValues;
  final List<double> bValues;
  final List<String> labels;
  const _RadarPainter({
    required this.aValues,
    required this.bValues,
    required this.labels,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2 - 6);
    final radius = math.min(size.width, size.height) / 2 - 34;
    final n = labels.length;
    Offset vertex(int i, double r) {
      final angle = -math.pi / 2 + i * 2 * math.pi / n;
      return Offset(
        center.dx + r * math.cos(angle),
        center.dy + r * math.sin(angle),
      );
    }

    final gridPaint = Paint()
      ..color = AppTheme.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final f in [0.33, 0.66, 1.0]) {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final p = vertex(i, radius * f);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      canvas.drawPath(path, gridPaint);
    }
    for (var i = 0; i < n; i++) {
      canvas.drawLine(center, vertex(i, radius), gridPaint);
    }
    void drawPolygon(List<double> values, Color color) {
      final path = Path();
      for (var i = 0; i < n; i++) {
        final p = vertex(i, radius * values[i].clamp(0.0, 1.0));
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withOpacity(0.22)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }

    drawPolygon(aValues, _compareA);
    drawPolygon(bValues, _compareB);
    for (var i = 0; i < n; i++) {
      final p = vertex(i, radius + 14);
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: const TextStyle(
            fontSize: 11,
            color: AppTheme.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(p.dx - tp.width / 2, p.dy - tp.height / 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RadarPainter old) =>
      old.aValues != aValues || old.bValues != bValues;
}

/// 双人 ACS 成长曲线 (各取最近 20 场, 旧 -> 新; 共用同一纵轴).
class _GrowthChart extends StatelessWidget {
  final List<double> a;
  final List<double> b;
  final String noDataLabel;
  const _GrowthChart({
    required this.a,
    required this.b,
    required this.noDataLabel,
  });

  @override
  Widget build(BuildContext context) {
    final av = a.length > 20 ? a.sublist(a.length - 20) : a;
    final bv = b.length > 20 ? b.sublist(b.length - 20) : b;
    if (av.isEmpty && bv.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text(noDataLabel,
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary)),
        ),
      );
    }
    return SizedBox(
      height: 150,
      child: CustomPaint(
        painter: _GrowthPainter(a: av, b: bv),
      ),
    );
  }
}

class _GrowthPainter extends CustomPainter {
  final List<double> a;
  final List<double> b;
  const _GrowthPainter({required this.a, required this.b});

  @override
  void paint(Canvas canvas, Size size) {
    final all = [...a, ...b];
    final maxV = all.reduce(math.max);
    final minV = all.reduce(math.min);
    final range = (maxV - minV).abs() < 0.001 ? 1.0 : (maxV - minV);
    const left = 8.0;
    const top = 8.0;
    final plotW = size.width - left * 2;
    final plotH = size.height - top - 16;
    final gridPaint = Paint()
      ..color = AppTheme.border.withOpacity(0.6)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = top + plotH * i / 3;
      canvas.drawLine(Offset(left, y), Offset(size.width - left, y), gridPaint);
    }
    void drawLine(List<double> values, Color color) {
      if (values.isEmpty) return;
      final path = Path();
      for (var i = 0; i < values.length; i++) {
        final x = left +
            plotW * (values.length == 1 ? 0.5 : i / (values.length - 1));
        final y = top + plotH * (1 - (values[i] - minV) / range);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    drawLine(a, _compareA);
    drawLine(b, _compareB);
  }

  @override
  bool shouldRepaint(covariant _GrowthPainter old) =>
      old.a != a || old.b != b;
}
