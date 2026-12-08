// 正在对局中 (Live Match, 2.1.3): 实时对局页.
// 入口在查询页顶部卡片 (不占底导). 状态:
//   未绑定 / 电脑离线 / 无对局 / 选角 / 对局中 / 赛后 / 数据失败.
// 数据来源全程标注: 实时快照来自 PC Companion 本地客户端,
// 玩家历史统计来自 Henrik (点玩家进详情页).
// 赛后自动保存到本地 (我的页可查看历史).
// 不绑定任何 EXE: Companion 下载只给文字说明, 不附带安装文件.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/live_match_models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../state/live_match_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import 'account_page.dart';
import 'live_match_player_page.dart';
import 'settings_page.dart';

class LiveMatchPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final LiveMatchHistoryEntry? historyEntry;

  /// WS 推送总开关 (默认开; Widget 测试可关).
  final bool enableWs;
  const LiveMatchPage({
    super.key,
    required this.state,
    required this.prefs,
    this.historyEntry,
    this.enableWs = true,
  });

  @override
  State<LiveMatchPage> createState() => _LiveMatchPageState();
}

class _LiveMatchPageState extends State<LiveMatchPage> {
  late final LiveMatchState _lm;

  @override
  void initState() {
    super.initState();
    final st = widget.state;
    _lm = LiveMatchState(
      api: st.liveMatchApi,
      henrikFactory: () => st.api,
      prefs: widget.prefs,
      enableWs: widget.enableWs,
    );
    if (widget.historyEntry != null) {
      _lm.openHistory(widget.historyEntry!);
    } else {
      unawaited(_lm.initialize());
    }
  }

  @override
  void dispose() {
    _lm.dispose();
    super.dispose();
  }

  String _fmtTime(DateTime? d, AppState st) {
    if (d == null) return st.t('noData');
    final s = toShanghai(d);
    final y = s.year.toString().padLeft(4, '0');
    final m = s.month.toString().padLeft(2, '0');
    final day = s.day.toString().padLeft(2, '0');
    final h = s.hour.toString().padLeft(2, '0');
    final min = s.minute.toString().padLeft(2, '0');
    return '$y-$m-$day $h:$min';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: _lm,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: Text(st.t('lmTitle')),
            actions: [
              if (!_lm.viewingHistory)
                IconButton(
                  icon: const Icon(Icons.refresh),
                  tooltip: st.t('refresh'),
                  onPressed: () => _lm.refresh(),
                ),
            ],
          ),
          body: _body(st),
        );
      },
    );
  }

  Widget _body(AppState st) {
    // 未登录: 不发任何请求, 直接引导去登录.
    if (!st.backendLoggedIn) {
      return StateScreen(
        icon: Icons.lock_outline,
        title: st.t('lmNotLoggedIn'),
        desc: st.t('backendNotLoggedIn'),
        actionLabel: st.t('goToSettings'),
        onAction: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                SettingsPage(state: st, prefs: widget.prefs),
          ),
        ),
      );
    }
    switch (_lm.viewState) {
      case LiveMatchViewState.loading:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(st.t('lmLoading'),
                  style: const TextStyle(color: AppTheme.textSecondary)),
            ],
          ),
        );
      case LiveMatchViewState.dataFailed:
        return StateScreen(
          icon: Icons.error_outline,
          title: st.t(_lm.errorCode ?? 'lmErrCurrent'),
          desc: _lm.errorDetail ?? st.t(_lm.errorCode ?? 'lmErrCurrent'),
          actionLabel: st.t('retry'),
          onAction: () => _lm.refresh(),
        );
      case LiveMatchViewState.unbound:
        return _unboundBody(st);
      case LiveMatchViewState.noMatch:
        return _scrollable(st, [
          _infoCard(st, Icons.check_circle_outline, AppTheme.winGreen,
              st.t('lmNoMatchTitle'), st.t('lmNoMatchDesc')),
          const SizedBox(height: 12),
          _devicesCard(st),
        ]);
      case LiveMatchViewState.pcOffline:
        return _scrollable(st, [
          _infoCard(st, Icons.computer_outlined, AppTheme.lossRed,
              st.t('lmPcOfflineTitle'), st.t('lmPcOfflineDesc')),
          const SizedBox(height: 12),
          _devicesCard(st),
        ]);
      case LiveMatchViewState.live:
        return _liveBody(st);
    }
  }

  Widget _scrollable(AppState st, List<Widget> children) {
    return RefreshIndicator(
      onRefresh: () => _lm.refresh(),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  Widget _infoCard(AppState st, IconData icon, Color color, String title,
      String desc) {
    return VCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 16, color: AppTheme.textPrimary)),
                const SizedBox(height: 4),
                Text(desc,
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---- 未绑定 ----

  Widget _unboundBody(AppState st) {
    return _scrollable(st, [
      _infoCard(st, Icons.computer_outlined, AppTheme.textSecondary,
          st.t('lmUnboundTitle'), st.t('lmUnboundDesc')),
      const SizedBox(height: 12),
      VCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(st.t('lmDownloadCompanion'),
                style: const TextStyle(
                    fontSize: 15, color: AppTheme.textPrimary)),
            const SizedBox(height: 4),
            Text(st.t('lmDownloadNote'),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ],
        ),
      ),
      const SizedBox(height: 12),
      VCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(st.t('lmBindSteps'),
                style: const TextStyle(
                    fontSize: 15, color: AppTheme.textPrimary)),
            const SizedBox(height: 8),
            _stepRow('1', st.t('lmBindStep1')),
            _stepRow('2', st.t('lmBindStep2')),
            _stepRow('3', st.t('lmBindStep3')),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => _showPairingSheet(st),
              icon: const Icon(Icons.qr_code),
              label: Text(st.t('lmBindPc')),
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _stepRow(String n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppTheme.ctaRed,
              shape: BoxShape.circle,
            ),
            child: Text(n,
                style: const TextStyle(fontSize: 12, color: Colors.white)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
        ],
      ),
    );
  }

  Future<void> _showPairingSheet(AppState st) async {
    _lm.clearPairing();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppTheme.cardRadius)),
      ),
      builder: (ctx) => _PairingSheet(lm: _lm, state: st),
    );
    if (mounted) _lm.refresh();
  }

  // ---- 实时对局 ----

  Widget _liveBody(AppState st) {
    final snap = _lm.snapshot!;
    final children = <Widget>[];
    if (_lm.viewingHistory) {
      children.add(
        VCard(
          child: Row(
            children: [
              const Icon(Icons.history, color: AppTheme.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(st.t('lmViewingHistory'),
                    style: const TextStyle(
                        fontSize: 14, color: AppTheme.textPrimary)),
              ),
              TextButton(
                onPressed: () => _lm.exitHistory(),
                child: Text(st.t('lmBackToLive')),
              ),
            ],
          ),
        ),
      );
      children.add(const SizedBox(height: 12));
    }
    children.add(_statusBanner(st, snap));
    if (snap.isPostGame) {
      children.add(const SizedBox(height: 8));
      children.add(
        Text(st.t('lmPostGameSaved'),
            textAlign: TextAlign.center,
            style:
                const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
      );
    }
    if (!_lm.wsConnected && !_lm.viewingHistory) {
      children.add(const SizedBox(height: 8));
      children.add(
        Text(
          _lm.wsReconnecting
              ? st.t('lmWsReconnecting')
              : st.t('lmWsOffline'),
          textAlign: TextAlign.center,
          style:
              const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      );
    }
    children.add(const SizedBox(height: 12));
    children.add(_teamSection(st, st.t('lmTeamAlly'), snap.allies));
    children.add(const SizedBox(height: 12));
    children.add(_teamSection(st, st.t('lmTeamEnemy'), snap.enemies));
    if (!_lm.viewingHistory) {
      children.add(const SizedBox(height: 12));
      children.add(_devicesCard(st));
    }
    return _scrollable(st, children);
  }

  Widget _statusBanner(AppState st, LiveMatchSnapshot snap) {
    final String title;
    final IconData icon;
    switch (snap.status) {
      case LiveMatchStatus.agentSelect:
        title = st.t('lmAgentSelect');
        icon = Icons.group_add_outlined;
      case LiveMatchStatus.selectComplete:
      case LiveMatchStatus.mapLoading:
        title = st.t('lmInMatch');
        icon = Icons.sports_esports_outlined;
      case LiveMatchStatus.inGame:
        title = st.t('lmInMatch');
        icon = Icons.sports_esports_outlined;
      case LiveMatchStatus.postGame:
        title = st.t('lmPostGame');
        icon = Icons.flag_outlined;
      case LiveMatchStatus.lobby:
      case LiveMatchStatus.notStarted:
        title = st.t('lmNoMatchTitle');
        icon = Icons.hourglass_empty;
      case LiveMatchStatus.abnormalExit:
        title = snap.statusRaw ?? st.t('lmPostGame');
        icon = Icons.warning_amber_outlined;
      case null:
        title = snap.statusRaw ?? st.t('noData');
        icon = Icons.help_outline;
    }
    final sourceLine = StringBuffer();
    sourceLine.write(st.t('lmSrcRealtime'));
    if (snap.updatedAt != null) {
      sourceLine.write(' · ');
      sourceLine.write(st.t('lmUpdatedAt',
          params: {'time': _fmtTime(snap.updatedAt, st)}));
    }
    return VCard(
      accentTop: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: AppTheme.ctaRed),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 17, color: AppTheme.textPrimary)),
              ),
              if (snap.region.isNotEmpty)
                Text(snap.region.toUpperCase(),
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.textSecondary)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (snap.map != null && snap.map!.isNotEmpty) ...[
                Text('${st.t('map')}：${snap.map}',
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.textSecondary)),
                const SizedBox(width: 16),
              ],
              if (snap.mode != null && snap.mode!.isNotEmpty)
                Text('${st.t('mode')}：${snap.mode}',
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.textSecondary)),
            ],
          ),
          const SizedBox(height: 4),
          Text(sourceLine.toString(),
              style:
                  const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
        ],
      ),
    );
  }

  Widget _teamSection(
      AppState st, String title, List<LiveMatchPlayer> players) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 15, color: AppTheme.textPrimary)),
          const SizedBox(height: 8),
          if (players.isEmpty)
            Text(st.t('noData'),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          for (final p in players) _playerRow(st, p),
        ],
      ),
    );
  }

  Widget _playerRow(AppState st, LiveMatchPlayer p) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => LiveMatchPlayerPage(
                  appState: st,
                  liveState: _lm,
                  player: p,
                  prefs: widget.prefs,
                ),
              ),
            );
          },
          borderRadius: BorderRadius.circular(AppTheme.cardRadius),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                AgentAvatar(
                  agentName: p.agent,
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
                          Flexible(
                            child: Text(
                              p.nameHidden
                                  ? st.t('lmHiddenName')
                                  : p.displayName,
                              style: AppTheme.num(15, w: FontWeight.w500),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (p.isSelf) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.ctaRed.withOpacity(0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(st.t('lmSelf'),
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.ctaRed)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _playerSubLine(st, p),
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 队员行副行: 快照实时数据优先 (段位/RR/K-D/胜率);
  /// 哪项缺失就标暂无数据, 绝不拿历史数据冒充实时数据.
  String _playerSubLine(AppState st, LiveMatchPlayer p) {
    final parts = <String>[];
    if (p.agent != null && p.agent!.isNotEmpty) parts.add(p.agent!);
    if (p.rank != null && p.rank!.isNotEmpty) {
      parts.add(p.rr != null ? '${p.rank} · ${p.rr} RR' : p.rank!);
    }
    if (p.kd != null) parts.add('${st.t('kd')} ${p.kd!.toStringAsFixed(2)}');
    if (p.winRate != null) {
      parts.add('${st.t('winRate')} ${p.winRate!.toStringAsFixed(1)}%');
    }
    if (parts.isEmpty) return st.t('noData');
    return parts.join(' · ');
  }

  // ---- 设备 ----

  Widget _devicesCard(AppState st) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(st.t('lmDevices'),
                    style: const TextStyle(
                        fontSize: 15, color: AppTheme.textPrimary)),
              ),
              TextButton.icon(
                onPressed: () => _showPairingSheet(st),
                icon: const Icon(Icons.add, size: 16),
                label: Text(st.t('lmBindPc')),
              ),
            ],
          ),
          if (st.currentEmail != null && st.currentEmail!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      st.t('lmCurrentAccount',
                          params: {'email': st.currentEmail!}),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => AccountPage(
                            state: st, prefs: widget.prefs),
                      ),
                    ),
                    child: Text(st.t('lmSwitchAccount')),
                  ),
                ],
              ),
            ),
          if (_lm.devices.isEmpty)
            Text(st.t('lmNoDevices'),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          for (final d in _lm.devices) _deviceRow(st, d),
        ],
      ),
    );
  }

  Widget _deviceRow(AppState st, CompanionDevice d) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(Icons.computer_outlined,
              color: d.isOnline ? AppTheme.winGreen : AppTheme.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(d.name,
                    style: const TextStyle(
                        fontSize: 14, color: AppTheme.textPrimary)),
                Text(
                  d.isOnline
                      ? st.t('lmDeviceOnline')
                      : (d.lastSeenAt != null
                          ? st.t('lmLastSeen',
                              params: {'time': _fmtTime(d.lastSeenAt, st)})
                          : st.t('lmDeviceOffline')),
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  backgroundColor: AppTheme.card,
                  title: Text(st.t('lmRevokeConfirm')),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: Text(st.t('cancel')),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: Text(st.t('lmDeviceRevoke')),
                    ),
                  ],
                ),
              );
              if (ok == true && mounted) {
                final revoked = await _lm.revokeDevice(d.id);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(revoked
                        ? st.t('lmDeviceRevoked')
                        : st.t('lmErrDevices')),
                  ),
                );
              }
            },
            child: Text(st.t('lmDeviceRevoke')),
          ),
        ],
      ),
    );
  }
}

/// 配对弹窗: 二维码 + 6 位配对码 + 倒计时 + 复制 + 重新获取.
class _PairingSheet extends StatefulWidget {
  final LiveMatchState lm;
  final AppState state;
  const _PairingSheet({required this.lm, required this.state});

  @override
  State<_PairingSheet> createState() => _PairingSheetState();
}

class _PairingSheetState extends State<_PairingSheet> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // 配对请求在首帧后发起, 避免 setState 落在弹窗构建期间.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => widget.lm.startPairing());
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  int? _remainingSeconds() {
    final exp = widget.lm.pairing?.expiresAt;
    if (exp == null) return null;
    return exp.difference(DateTime.now()).inSeconds;
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final lm = widget.lm;
    return AnimatedBuilder(
      animation: lm,
      builder: (context, _) {
        final pairing = lm.pairing;
        final remaining = _remainingSeconds();
        final expired = pairing != null &&
            remaining != null &&
            remaining <= 0;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(st.t('lmPairTitle'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 17, color: AppTheme.textPrimary)),
                const SizedBox(height: 11),
                if (lm.pairingLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (lm.pairingError != null || pairing == null)
                  Column(
                    children: [
                      Text(
                        lm.pairingError ?? st.t('lmErrPair'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () => lm.startPairing(),
                        child: Text(st.t('retry')),
                      ),
                    ],
                  )
                else ...[
                  Center(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppTheme.tileRadius),
                      ),
                      child: QrImageView(
                        data: pairing.qrPayload,
                        version: QrVersions.auto,
                        size: 200,
                      ),
                    ),
                  ),
                  const SizedBox(height: 11),
                  Text(st.t('lmPairCode'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 13, color: AppTheme.textSecondary)),
                  const SizedBox(height: 4),
                  Text(
                    pairing.pairingCode,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 32,
                      letterSpacing: 8,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    expired
                        ? st.t('lmPairExpired')
                        : (remaining != null
                            ? st.t('lmPairExpires',
                                params: {'s': '$remaining'})
                            : ''),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: expired
                          ? AppTheme.lossRed
                          : AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(
                                text: pairing.pairingCode));
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(st.t('lmCodeCopied'))),
                            );
                          },
                          icon: const Icon(Icons.copy, size: 16),
                          label: Text(st.t('lmCopyCode')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: () => lm.refreshPairing(),
                          child: Text(st.t('lmPairRefresh')),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
