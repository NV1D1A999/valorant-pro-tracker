// 个人电竞名片 (2.1.2 新功能).
//
// VANTACORE 风格的个人页, 但属于战绩 APP: 软件账号 UID、软件
// 账号头像、Riot ID、当前段位 (+段位图标)、历史最高段位、主玩
// 特工、胜率 / K-D / ACS / 爆头率、个人成长图表; 多套模板、
// 自定义背景、一键生成分享图、个人主页分享链接、公开 / 隐藏、
// Riot 数据公开授权管理 (GET/PUT /api/v1/player-card, 接口未
// 上线时设置只存本机, 页面如实标注).
//
// 两条硬规则 (用户 2026-12-06 12:06):
// - 段位图标必须用 RankTierIcon (不只是段位文字);
// - 头像必须是用户自己的 V-TACTICS 软件账号头像 (我的页的云端
//   头像, AppState.avatarFile), 绝不用 Riot 玩家卡面图.
// 战绩卡片复用 widgets/share_card.dart 的 PlayerShareCard
// (组合扩展, 不重建、不改原文件); 软件账号与 Riot 账号相互独立,
// 名片只展示用户授权公开的数据.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/game_terms.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../services/player_card_api.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/rank_icon.dart';
import '../widgets/share_card.dart';

class PlayerCardPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const PlayerCardPage({super.key, required this.state, required this.prefs});

  @override
  State<PlayerCardPage> createState() => _PlayerCardPageState();
}

class _PlayerCardPageState extends State<PlayerCardPage> {
  final _shareBoundaryKey = GlobalKey();
  late final PlayerCardApi _api;
  GameBinding? _binding;
  PlayerPageData? _gameData;
  PlayerCardSettings _settings = const PlayerCardSettings();
  bool _loading = true;
  bool _settingsSynced = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _api = PlayerCardApi(
      backendBaseUrl: widget.state.effectiveBackendBaseUrl ?? '',
      tokenProvider: () => widget.state.backendToken,
      prefs: widget.prefs,
    );
    _load();
  }

  Future<void> _load() async {
    final st = widget.state;
    if (!st.backendLoggedIn) {
      setState(() {
        _loading = false;
        _loadError = st.t('backendNotLoggedIn');
      });
      return;
    }
    _settings = await _api.load();
    _settingsSynced = _api.lastUsedBackend;
    GameBinding? binding;
    try {
      final client = st.api;
      try {
        binding = await client.fetchGameBinding();
      } finally {
        client.dispose();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = st.t('bindLoadFailed');
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _binding = binding;
      _loading = false;
    });
    if (binding != null) _loadGameData(binding);
  }

  Future<void> _loadGameData(GameBinding binding) async {
    try {
      final data = await widget.state.fetchPlayerPage(
        PlayerIdentity(
          puuid: binding.puuid,
          name: binding.riotName,
          tag: binding.riotTag,
        ),
        binding.affinity,
        widget.prefs,
      );
      if (mounted) setState(() => _gameData = data);
    } catch (_) {
      // 游戏资料拉不到时名片仍可看账号部分, 战绩区显示暂无数据.
    }
  }

  Future<void> _updateSettings(PlayerCardSettings next) async {
    setState(() => _settings = next);
    final synced = await _api.save(next);
    if (mounted) setState(() => _settingsSynced = synced);
  }

  String _fmtDateTime(DateTime d) {
    final s = toShanghai(d);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)} '
        '${two(s.hour)}:${two(s.minute)}';
  }

  Future<void> _share() async {
    final ok = await shareCardPng(
      _shareBoundaryKey,
      'player-card',
      widget.state.t('cardTitle'),
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('shareFailed'))),
      );
    }
  }

  Future<void> _copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('vipCopied'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(
        title: Text(st.t('cardTitle'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _loadError!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 14, color: AppTheme.textSecondary),
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(AppTheme.pagePadding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RepaintBoundary(
                        key: _shareBoundaryKey,
                        child: Container(
                          color: AppTheme.bg,
                          child: _cardPreview(st),
                        ),
                      ),
                      const SizedBox(height: 16),
                      _templateSection(st),
                      const SizedBox(height: 12),
                      _privacySection(st),
                      const SizedBox(height: 12),
                      _shareSection(st),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _share,
                          icon: const Icon(Icons.share_outlined),
                          label: Text(st.t('cardShareImage'),
                              style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400)),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        st.t('cardAvatarNote'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
    );
  }

  /// 软件账号头像: 只用 AppState.avatarFile (云端头像本机缓存),
  /// 无头像时红底首字母. 绝不用 Riot 玩家卡面图.
  Widget _accountAvatar(AppState st, String nickname) {
    final initial = nickname.isNotEmpty ? nickname[0].toUpperCase() : '?';
    final file = st.avatarFile;
    if (file != null) {
      return ClipOval(
        child: Image.file(file, width: 64, height: 64, fit: BoxFit.cover),
      );
    }
    return CircleAvatar(
      radius: 32,
      backgroundColor: AppTheme.ctaRed,
      child: Text(initial,
          style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w400,
              color: AppTheme.textPrimary)),
    );
  }

  Color _cardBackground() {
    final hex = _settings.backgroundHex;
    if (hex != null) {
      final v = int.tryParse(hex, radix: 16);
      if (v != null) return Color(v);
    }
    return Color(templateById(_settings.templateId).backgroundColor);
  }

  Widget _cardPreview(AppState st) {
    final email = st.currentEmail;
    final nickname = (email != null && email.contains('@'))
        ? email.split('@').first
        : (email ?? st.t('notLoggedIn'));
    final userId = st.currentUserId;
    final shortUid = (userId != null && userId.length >= 8)
        ? userId.substring(0, 8)
        : (userId ?? '');
    final data = _gameData;
    final profile = data?.profile;
    final tierName = profile?.currentTier == null
        ? st.t('unranked')
        : (GameTerms.localizeRank(
                tier: profile!.currentTier,
                englishName: profile.currentTierName,
                locale: st.locale) ??
            st.t('unranked'));
    final peakName = profile?.peakTier == null
        ? null
        : (GameTerms.localizeRank(
                tier: profile!.peakTier,
                englishName: profile.peakTierName,
                locale: st.locale) ??
            profile.peakTierName);
    final topAgents = _topAgents(data?.stats);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBackground(),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _accountAvatar(st, nickname),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(nickname,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w400),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      shortUid.isEmpty
                          ? st.t('uidLabel')
                          : '${st.t('uidLabel')}: $shortUid',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    if (_binding != null) ...[
                      const SizedBox(height: 2),
                      Text(_binding!.riotId,
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary)),
                    ],
                  ],
                ),
              ),
              // 段位图标必须显示 (RankTierIcon, 不只是段位文字).
              RankTierIcon(tier: profile?.currentTier, size: 48),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(tierName,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w400)),
              if (profile?.rankingInTier != null) ...[
                const SizedBox(width: 8),
                Text('${st.t('rr')}: ${profile!.rankingInTier}',
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary)),
              ],
              if (peakName != null) ...[
                const SizedBox(width: 8),
                Text('${st.t('peakRank')}: $peakName',
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary)),
              ],
            ],
          ),
          if (topAgents.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              st.t('cardMainAgents', params: {
                'agents': topAgents
                    .map((a) => GameTerms.localizeAgent(a, st.locale))
                    .join(' / '),
              }),
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary),
            ),
          ],
          const SizedBox(height: 16),
          if (data == null)
            Text(st.t('noData'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary))
          else if (!_settings.riotDataPublic)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 20),
              decoration: BoxDecoration(
                color: AppTheme.bgSecondary,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.border),
              ),
              alignment: Alignment.center,
              child: Text(
                st.t('cardRiotHidden'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary),
              ),
            )
          else
            // 战绩区复用 PlayerShareCard (组合扩展, 不重建).
            PlayerShareCard(
              riotId: profile!.riotId,
              tierName: tierName,
              stats: data.stats,
              noDataLabel: st.t('noData'),
              updatedAtLabel: data.dataUpdatedAt == null
                  ? st.t('noData')
                  : '${st.t('dataUpdatedAt')}: '
                      '${_fmtDateTime(data.dataUpdatedAt!)}',
              winRateLabel: st.t('winRate'),
              matchesLabel: st.t('totalMatches'),
              kdLabel: st.t('kd'),
              acsLabel: st.t('acs'),
              adrLabel: 'ADR',
              headshotLabel: st.t('headshotRate'),
            ),
          if (data != null &&
              _settings.riotDataPublic &&
              data.stats.acsTrend.isNotEmpty) ...[
            const SizedBox(height: 16),
            TrendChart(
              values: data.stats.acsTrend,
              title: st.t('cardAcsTrend'),
              unit: '',
              noDataLabel: st.t('noData'),
              lineColor: AppTheme.ctaRed,
            ),
          ],
        ],
      ),
    );
  }

  List<String> _topAgents(PlayerStats? stats, [int n = 3]) {
    if (stats == null) return const [];
    final entries = stats.agentUsage.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(n).map((e) => e.key).toList();
  }

  Widget _templateSection(AppState st) {
    const bgChoices = <int>[
      0xFF1D1D1F,
      0xFF3A0E0C,
      0xFF16202A,
      0xFF2A1A3A,
      0xFF0F2A1A,
      0xFF2A2A2A,
    ];
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            st.t('cardTemplate'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final t in playerCardTemplates)
                ChoiceChip(
                  label: Text(t.name),
                  selected: _settings.templateId == t.id &&
                      _settings.backgroundHex == null,
                  onSelected: (_) => _updateSettings(_settings.copyWith(
                    templateId: t.id,
                    backgroundHex: null,
                  )),
                  selectedColor: AppTheme.ctaRed,
                  backgroundColor: AppTheme.bgSecondary,
                  labelStyle: TextStyle(
                    color: _settings.templateId == t.id &&
                            _settings.backgroundHex == null
                        ? Colors.white
                        : AppTheme.textSecondary,
                    fontWeight: FontWeight.w400,
                  ),
                  side: const BorderSide(color: AppTheme.border),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            st.t('cardCustomBackground'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final c in bgChoices)
                GestureDetector(
                  onTap: () => _updateSettings(_settings.copyWith(
                    backgroundHex:
                        c.toRadixString(16).padLeft(8, '0').toUpperCase(),
                  )),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _settings.backgroundHex ==
                                c
                                    .toRadixString(16)
                                    .padLeft(8, '0')
                                    .toUpperCase()
                            ? AppTheme.ctaRed
                            : AppTheme.border,
                        width: 2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _privacySection(AppState st) {
    return VCard(
      child: Column(
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(st.t('cardPublic'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
            subtitle: Text(st.t('cardPublicDesc'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
            value: _settings.isPublic,
            activeColor: AppTheme.ctaRed,
            onChanged: (v) =>
                _updateSettings(_settings.copyWith(isPublic: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(st.t('cardPublicRiot'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
            subtitle: Text(st.t('cardPublicRiotDesc'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
            value: _settings.riotDataPublic,
            activeColor: AppTheme.ctaRed,
            onChanged: (v) =>
                _updateSettings(_settings.copyWith(riotDataPublic: v)),
          ),
          if (!_settingsSynced)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                st.t('cardSettingsLocalOnly'),
                style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _shareSection(AppState st) {
    final url = _settings.shareUrl;
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            st.t('cardProfileLink'),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w400),
          ),
          const SizedBox(height: 8),
          if (url != null && url.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: Text(url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary)),
                ),
                TextButton(
                  onPressed: () => _copyText(url),
                  child: Text(st.t('vipCopy')),
                ),
              ],
            )
          else
            Text(
              st.t('cardProfileLinkPending'),
              style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
        ],
      ),
    );
  }
}
