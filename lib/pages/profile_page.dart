import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/game_terms.dart';
import '../services/henrik_api.dart';
import '../services/live_match_models.dart';
import '../services/models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../state/live_match_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'about_page.dart';
import 'account_security_page.dart';
import 'auth_page.dart';
import 'binding_dialogs.dart';
import 'help_feedback_page.dart';
import 'live_match_page.dart';
import 'notifications_page.dart';
import 'player_card_page.dart';
import 'player_page.dart';
import 'privacy_settings_page.dart';
import 'settings_page.dart';
import 'vip_page.dart';

/// 我的页 (v2.0.0 B 阶段): 按 PROFILE_NAV_DECISION.md 与参考图
/// ~/workspace/user/files/1000003130_64_l5tu.png 的版式,
/// BetBoom 配色、全部文字 w500 字重 (用户 2026-12-07 细化).
/// 只做没打码的三部分: 账号头、我的游戏 ID 卡片 (含游戏资料)、底部 6 项.
/// 四个快捷入口 (我的收藏 / 战术方案 / 关注的玩家 / 消息通知) 不做.
///
/// - 账号头: 软件头像 (云端头像, v2.0.1: 点头像相册选图上传服务端,
///   换手机登录后也显示; 没头像时红底首字母)、软件昵称
///   (邮箱 @ 前的部分; 后端没有昵称字段, 不编造昵称)、「我的」+
///   VIP 徽章、软件 UID (用户 id 前 8 位)、口号、右上角设置齿轮 +
///   复制 UID 按钮 (点复制提示已复制).
/// - 游戏 ID 卡片: 按 BINDING_API_CONTRACT.md (后端 1.3.0) 接
///   GET /api/v1/me/binding; 点卡片: 已绑定跳自己的 PlayerPage
///   (等同于查了自己, 不用再搜一遍), 未绑定走绑定流程.
///   卡片下方游戏资料复用 AppState.fetchPlayerPage (先读已存的
///   完整查询结果, 不另写一套 Henrik 调用); 段位图标 + 段位名 +
///   RR、胜率、场次、K/D、ACS、爆头率, 拿不到的显示暂无数据.
///   胜率等聚合来自最近 {n} 场对局, 页内如实标注窗口, 不冒充全部历史.
/// - 底部 6 项 (一个不少, 都能点): 会员中心、账号与安全、隐私设置、
///   通用设置、关于我们、帮助与反馈. 会员中心行右边按真实会员状态变:
///   未开通显示「立即开通」, 已开通显示 VIP 状态与有效期/剩余天数.
/// - 数字全部按真实数据, 参考图里的只是示例, 不写死.
class ProfilePage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const ProfilePage({super.key, required this.state, required this.prefs});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  GameBinding? _binding;
  bool _bindingLoading = false;
  bool _bindingFailed = false;
  PlayerPageData? _gameData;
  bool _gameLoading = false;
  // 游戏资料加载失败时显示的文案 key (按错误种类区分, 见 _gameDataErrorKey);
  // null = 无错误. 旧的 bool _gameError 已改为按种类文案 (诊断报告 §6 根因 b).
  String? _gameErrorKey;
  // 未读消息数 (2.0.0 E): 只计个人通知未读, 系统公告不计入.
  int _unreadCount = 0;
  // 2.1.3: 赛后自动保存的对局记录 (本地, 仅本机).
  List<LiveMatchHistoryEntry> _liveHistory = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final st = widget.state;
    // 2.1.3: 先读本地赛后历史 (不依赖登录/联网).
    _liveHistory = LiveMatchState.loadHistory(widget.prefs);
    if (mounted) setState(() {});
    if (!st.backendLoggedIn) return;
    _loadUnreadCount();
    // 云端头像 (v2.0.1): 进我的页时从服务端校准一次 (换手机后取到新头像),
    // 失败不阻塞页面 (用本机缓存).
    unawaited(st.fetchMyAvatar());
    setState(() {
      _bindingLoading = true;
      _bindingFailed = false;
    });
    try {
      await st.fetchQuota();
    } catch (_) {
      // 会员信息拉不到不阻塞绑定卡片.
    }
    GameBinding? binding;
    try {
      final client = st.api;
      try {
        binding = await client.fetchGameBinding();
      } finally {
        client.dispose();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _bindingLoading = false;
          _bindingFailed = true;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _binding = binding;
      _bindingLoading = false;
      _bindingFailed = false;
      _gameData = null;
      _gameErrorKey = null;
    });
    if (binding != null) _loadGameData(binding);
  }

  /// 游戏资料: 复用 AppState.fetchPlayerPage (先读已存的完整查询
  /// 结果, 不扣次; 无已存结果走轻量调用, 守卫拒绝才回退完整查询).
  /// 失败时按 HenrikException.kind 显示不同文案, 不再统一显示
  /// 「檢查網路」 (诊断报告 §6 根因 b).
  Future<void> _loadGameData(GameBinding binding) async {
    setState(() {
      _gameLoading = true;
      _gameErrorKey = null;
    });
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
      if (mounted) {
        setState(() {
          _gameData = data;
          _gameLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _gameLoading = false;
          _gameErrorKey = _gameDataErrorKey(e);
        });
      }
    }
  }

  /// 游戏资料加载失败时按错误种类选文案 key (诊断报告 §6):
  /// - rateLimited + FREE_DAILY: 今日免费次数已用完 (00:00 重置);
  ///   普通 429: 请求太频繁, 稍后再试;
  /// - serviceDown: 数据服务暂时故障;
  /// - notFound: 已绑定玩家 (绑定时已验证账号存在), 404 最可能
  ///   是无近期对局 (旧后端 matches 404 会让整个查询失败);
  ///   新后端直接返回空对局列表, 不再走到这里;
  /// - timeout: 请求超时; dns / tls / network: 只有真正的
  ///   网络问题才显示检查网络的文案.
  /// 其余种类复用现有标题 key; 非 HenrikException 兜底沿用
  /// 通用加载失败文案.
  String _gameDataErrorKey(Object e) {
    if (e is HenrikException) {
      switch (e.kind) {
        case HenrikErrorKind.rateLimited:
          return e.message.contains('FREE_DAILY')
              ? 'quotaExhausted'
              : 'rateLimited';
        case HenrikErrorKind.serviceDown:
          return 'henrikDown';
        case HenrikErrorKind.notFound:
          return 'profileNoRecentMatches';
        case HenrikErrorKind.timeout:
          return 'errTimeout';
        case HenrikErrorKind.dns:
          return 'errDns';
        case HenrikErrorKind.tls:
          return 'errTls';
        case HenrikErrorKind.network:
          return 'networkError';
        case HenrikErrorKind.noKey:
          return 'noKeyTitle';
        case HenrikErrorKind.unauthorized:
          return 'unauthorized';
        case HenrikErrorKind.forbidden:
          return 'errForbidden';
        case HenrikErrorKind.server:
          return 'errorTitle';
      }
    }
    return 'vipLoadFailed';
  }

  /// 未读消息数: 只读第一页的 unreadCount, 不拉全量列表.
  /// 失败时保持 0 (不显示红点), 不阻塞绑定卡片.
  Future<void> _loadUnreadCount() async {
    try {
      final client = widget.state.api;
      final result = await client.fetchNotifications(limit: 1, offset: 0);
      client.dispose();
      if (mounted) {
        setState(() => _unreadCount = result.unreadCount);
      }
    } catch (_) {
      // 保持 0, 不显示红点.
    }
  }

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => NotificationsPage(state: widget.state),
      ),
    );
    if (!mounted) return;
    _loadUnreadCount();
  }

  String _fmtDateTime(DateTime d) {
    final s = toShanghai(d);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)} '
        '${two(s.hour)}:${two(s.minute)}';
  }

  String _fmtDate(DateTime d) {
    final s = toShanghai(d);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)}';
  }

  Future<void> _copyUid() async {
    final id = widget.state.currentUserId;
    if (id == null || id.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: id));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('vipCopied'))),
    );
  }

  void _openMyPlayerPage() {
    final binding = _binding;
    if (binding == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          state: widget.state,
          prefs: widget.prefs,
          identity: PlayerIdentity(
            puuid: binding.puuid,
            name: binding.riotName,
            tag: binding.riotTag,
          ),
          region: binding.affinity,
        ),
      ),
    );
  }

  Future<void> _bind() async {
    final st = widget.state;
    if (!st.backendLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(st.t('bindRequiresLogin'))),
      );
      return;
    }
    final ok = await showBindGameAccountDialog(context, st);
    if (!mounted || !ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(st.t('bindSuccess'))),
    );
    _load();
  }

  Future<void> _unbind() async {
    final binding = _binding;
    if (binding == null) return;
    final ok =
        await showUnbindGameAccountDialog(context, widget.state, binding);
    if (!mounted || !ok) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('unbindSuccess'))),
    );
    _load();
  }

  void _open(Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: Text(st.t('profile')),
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: st.t('refresh'),
                onPressed: _load,
              ),
              // 消息通知铃铛 (2.0.0 E): 有未读显示红点数量, 没未读不显示.
              Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    icon: const Icon(Icons.notifications_outlined),
                    tooltip: st.t('notifications'),
                    onPressed: _openNotifications,
                  ),
                  if (_unreadCount > 0)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _unreadCount > 99 ? '99+' : '$_unreadCount',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: Colors.white),
                        ),
                      ),
                    ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: st.t('settings'),
                onPressed: () => _open(
                    SettingsPage(state: st, prefs: widget.prefs)),
              ),
            ],
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _accountHeader(st),
                const SizedBox(height: 8),
                _bindingCard(st),
                if (_binding != null) ...[
                  const SizedBox(height: 8),
                  _gameStatsCard(st),
                ],
                if (_liveHistory.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _liveHistoryCard(st),
                ],
                const SizedBox(height: 8),
                _menuCard(st),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 云端头像 (v2.0.1): 有头像显示图片, 没头像红底首字母 (白字);
  /// 登录后点头像可换图 / 移除; 上传中显示转圈.
  Widget _avatar(AppState st, String nickname) {
    final initial = nickname.isNotEmpty ? nickname[0].toUpperCase() : '?';
    final file = st.avatarFile;
    final Widget inner;
    if (file != null) {
      inner = ClipOval(
        child: Image.file(file, width: 64, height: 64, fit: BoxFit.cover),
      );
    } else {
      inner = CircleAvatar(
        radius: 32,
        backgroundColor: AppTheme.ctaRed,
        child: Text(initial,
            style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w500,
                color: AppTheme.textPrimary)),
      );
    }
    return GestureDetector(
      onTap: st.backendLoggedIn ? () => _onAvatarTap(st) : null,
      child: Stack(
        children: [
          SizedBox(width: 64, height: 64, child: inner),
          if (st.avatarUploading)
            const Positioned.fill(
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          if (st.backendLoggedIn)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: AppTheme.ctaRed,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppTheme.bg, width: 2),
                ),
                child: const Icon(Icons.camera_alt,
                    size: 12, color: AppTheme.textPrimary),
              ),
            ),
        ],
      ),
    );
  }

  /// 点头像: 更换头像 (相册选图 -> 上传服务端) / 移除头像 / 取消.
  /// 失败时按 avatarError 显示真实原因.
  Future<void> _onAvatarTap(AppState st) async {
    if (!st.backendLoggedIn) return;
    final hasAvatar = st.avatarFile != null || st.avatarDataUrl != null;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        contentPadding: EdgeInsets.zero,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(st.t('changeAvatar'),
                  style: const TextStyle(fontWeight: FontWeight.w500)),
              onTap: () => Navigator.of(ctx).pop('change'),
            ),
            if (hasAvatar)
              ListTile(
                title: Text(st.t('removeAvatar'),
                    style: const TextStyle(fontWeight: FontWeight.w500)),
                onTap: () => Navigator.of(ctx).pop('remove'),
              ),
            ListTile(
              title: Text(st.t('cancel'),
                  style: const TextStyle(fontWeight: FontWeight.w500)),
              onTap: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'change') {
      final ok = await st.pickAndUploadAvatar();
      if (!mounted) return;
      if (!ok && st.avatarError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(st.t(st.avatarError!))),
        );
      }
    } else if (action == 'remove') {
      final ok = await st.deleteAvatar();
      if (!mounted) return;
      if (!ok && st.avatarError != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(st.t(st.avatarError!))),
        );
      }
    }
  }

  Widget _accountHeader(AppState st) {
    final loggedIn = st.backendLoggedIn;
    final email = st.currentEmail;
    final nickname = (email != null && email.contains('@'))
        ? email.split('@').first
        : (email ?? st.t('notLoggedIn'));
    final userId = st.currentUserId;
    final shortUid = (userId != null && userId.length >= 8)
        ? userId.substring(0, 8)
        : (userId ?? '');
    final membership = st.membershipQuota;
    final isPro = membership?.isProActive ?? false;
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // 云端头像 (v2.0.1): 点头像换图 (相册选图 -> 上传服务端,
              // 换手机登录后也显示); 没头像时红底首字母 (白字).
              _avatar(st, nickname),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(st.t('profile'),
                            style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500)),
                        const SizedBox(width: 6),
                        if (loggedIn && isPro)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.ctaRed,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            // v2.0.1 (我的页无黄色): VIP 徽章红底 + 白字.
                            child: const Text('VIP',
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.textPrimary)),
                          )
                        else if (loggedIn)
                          Text(st.t('vipFreePlan'),
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(nickname,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w500),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    if (loggedIn)
                      Row(
                        children: [
                          Text(
                            shortUid.isEmpty
                                ? st.t('uidLabel')
                                : '${st.t('uidLabel')}: $shortUid',
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: _copyUid,
                            child: const Icon(Icons.copy,
                                size: 14, color: AppTheme.textMuted),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(st.t('mySlogan'),
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary)),
          if (!loggedIn) ...[
            const SizedBox(height: 8),
            Text(st.t('loginToViewProfile'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () => _open(AuthPage(
                  state: st, prefs: widget.prefs, startRegister: false)),
              child: Text(st.t('loginNow')),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bindingCard(AppState st) {
    final binding = _binding;
    return VCard(
      child: InkWell(
        // 已绑定时点整张卡片进自己的 PlayerPage; 未绑定时只由卡片内的
        // 「绑定游戏账号」按钮触发绑定 (整卡不可点, 避免与按钮重复触发).
        onTap: _bindingLoading
            ? null
            : (binding != null ? _openMyPlayerPage : null),
        borderRadius: BorderRadius.circular(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(st.t('myGameId'),
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500)),
                const Spacer(),
                if (_bindingLoading)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (binding != null)
                  Row(
                    children: [
                      const Icon(Icons.check_circle,
                          size: 16, color: AppTheme.defenseGreen),
                      const SizedBox(width: 4),
                      Text(st.t('bound'),
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.defenseGreen)),
                    ],
                  )
                else
                  Row(
                    children: [
                      const Icon(Icons.circle_outlined,
                          size: 14, color: AppTheme.textMuted),
                      const SizedBox(width: 4),
                      Text(st.t('notBound'),
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary)),
                    ],
                  ),
                if (binding != null) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right,
                      size: 20, color: AppTheme.textMuted),
                ],
              ],
            ),
            const SizedBox(height: 8),
            if (_bindingFailed)
              Text(st.t('bindLoadFailed'),
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary))
            else if (binding != null)
              // 已绑定: Riot ID + 赛区放左边一列, 「解绑账号」放同一行
              // 右侧垂直居中, 不再让按钮独占一行留大片空白 (2.0.6).
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(binding.riotId,
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w500)),
                        const SizedBox(height: 4),
                        Text(binding.affinity.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: _unbind,
                    child: Text(st.t('unbindAccount')),
                  ),
                ],
              )
            else if (!_bindingLoading)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.t('bindHint'),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: _bind,
                    child: Text(st.t('bindGameAccount')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _gameStatsCard(AppState st) {
    final data = _gameData;
    final profile = data?.profile;
    final stats = data?.stats;
    final tierId = profile?.currentTier;
    // 2.0.6: 段位名按当前语言本地化 (港服名); tierId 为 null (没拉到
    // 数据) 时沿用原来的「未定级」文案, tierId 为 0 时显示牌阶未定.
    final tierName = tierId == null
        ? st.t('unranked')
        : (GameTerms.localizeRank(
                tier: tierId,
                englishName: profile?.currentTierName,
                locale: st.locale) ??
            st.t('unranked'));
    final rr = profile?.rankingInTier;
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(st.t('gameStats'),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500)),
              const Spacer(),
              if (data?.dataUpdatedAt != null)
                Text(
                  '${st.t('dataUpdatedAt')}: '
                  '${_fmtDateTime(data!.dataUpdatedAt!)}',
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textMuted),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_gameLoading)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 11),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (_gameErrorKey != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(st.t(_gameErrorKey!),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary)),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _binding != null
                      ? () => _loadGameData(_binding!)
                      : null,
                  child: Text(st.t('retry')),
                ),
              ],
            )
          else if (data == null)
            Text(st.t('noData'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary))
          else
            Column(
              children: [
                Row(
                  children: [
                    _rankIcon(tierId),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tierName,
                              style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text(
                            rr != null
                                ? '${st.t('rr')}: $rr'
                                : st.t('noData'),
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                // 对局聚合 (胜率/K-D/ACS/爆头率) 只有拉到对局时才有;
                // 有段位但暂无对局时段位块照常显示, 聚合区显示暂无数据.
                // 2.1.3: 对局列表为空 (新后端 matches 404 改为返回空
                // 列表) 是成功结果不是失败: 显示诚实的「暂无近期对局」
                // 空状态, 不显示错误、不用假数据.
                if (stats == null || !stats.hasData) ...[
                  const SizedBox(height: 11),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                        data.matches.isEmpty
                            ? st.t('profileNoRecentMatches')
                            : st.t('noData'),
                        style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary)),
                  ),
                ] else ...[
                  const SizedBox(height: 11),
                  Row(
                    children: [
                      _statCell(
                          st.t('winRate'),
                          stats.winRate != null
                              ? '${(stats.winRate! * 100).toStringAsFixed(1)}%'
                              : st.t('noData')),
                      _statCell(
                          st.t('totalMatches'), '${stats.totalMatches}'),
                      _statCell(
                          st.t('kd'),
                          stats.avgKd != null
                              ? stats.avgKd!.toStringAsFixed(2)
                              : st.t('noData')),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _statCell(
                          st.t('acs'),
                          stats.avgAcs != null
                              ? stats.avgAcs!.toStringAsFixed(1)
                              : st.t('noData')),
                      _statCell(
                          st.t('headshotRate'),
                          stats.headshotPct != null
                              ? '${stats.headshotPct!.toStringAsFixed(1)}%'
                              : st.t('noData')),
                      _statCell(st.t('wins'), '${stats.wins}'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      st.t('recentMatchesWindow',
                          params: {'n': '${stats.totalMatches}'}),
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.textMuted),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  /// 大段位图标 (与 PlayerPage 同一素材: valorant-api.com 竞技段位,
  /// 失败时回退到文字徽章). 段位 id / 名字走现有 MMR 映射逻辑
  /// (PlayerProfile.currentTier / currentTierName / tierNameFromId),
  /// 拿不到显示暂无数据, 不编造.
  Widget _rankIcon(int? tier) {
    if (tier == null || tier == 0) {
      return Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: AppTheme.bgSecondary,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        child: const Icon(Icons.shield_outlined,
            size: 28, color: AppTheme.textMuted),
      );
    }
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
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        child: const Icon(Icons.shield_outlined,
            size: 28, color: AppTheme.textMuted),
      ),
    );
  }

  Widget _statCell(String label, String value) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w500)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }

  /// 2.1.3: 最近对局记录 (赛后自动保存, 本地仅本机).
  /// 点一条进 LiveMatchPage 只读查看该局快照; 无记录时不显示本卡片.
  Widget _liveHistoryCard(AppState st) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.sports_esports_outlined,
                  color: AppTheme.ctaRed),
              const SizedBox(width: 8),
              Expanded(
                child: Text(st.t('lmHistory'),
                    style: const TextStyle(
                        fontSize: 15, color: AppTheme.textPrimary)),
              ),
              TextButton(
                onPressed: () => _open(LiveMatchPage(
                    state: st, prefs: widget.prefs)),
                child: Text(st.t('lmTitle')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final e in _liveHistory)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => _open(LiveMatchPage(
                      state: st,
                      prefs: widget.prefs,
                      historyEntry: e)),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                [
                                  if (e.snapshot.map != null &&
                                      e.snapshot.map!.isNotEmpty)
                                    e.snapshot.map!,
                                  if (e.snapshot.mode != null &&
                                      e.snapshot.mode!.isNotEmpty)
                                    e.snapshot.mode!,
                                ].join(' · '),
                                style: const TextStyle(
                                    fontSize: 14,
                                    color: AppTheme.textPrimary),
                              ),
                              Text(
                                '${_fmtDateTime(e.savedAt)} · ${st.t('lmPostGame')}',
                                style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right,
                            color: AppTheme.textMuted),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _menuCard(AppState st) {
    final membership = st.membershipQuota;
    final isPro = membership?.isProActive ?? false;
    return VCard(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: [
          // 2.1.2: 我的电竞名片 (菜单第一行, 会员中心上方).
          _menuRow(
            st,
            icon: Icons.badge_outlined,
            title: st.t('cardTitle'),
            onTap: () => _open(
                PlayerCardPage(state: st, prefs: widget.prefs)),
          ),
          const Divider(height: 1),
          _menuRow(
            st,
            icon: Icons.diamond_outlined,
            title: st.t('membershipCenter'),
            trailing: isPro
                ? _vipStatusText(st, membership)
                : ElevatedButton(
                    onPressed: () => _open(
                        VipPage(state: st, prefs: widget.prefs)),
                    child: Text(st.t('openNow'),
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w500)),
                  ),
            onTap: () =>
                _open(VipPage(state: st, prefs: widget.prefs)),
          ),
          const Divider(height: 1),
          _menuRow(
            st,
            icon: Icons.security_outlined,
            title: st.t('accountSecurity'),
            onTap: () => _open(AccountSecurityPage(
                state: st, prefs: widget.prefs)),
          ),
          const Divider(height: 1),
          _menuRow(
            st,
            icon: Icons.visibility_outlined,
            title: st.t('privacySettings'),
            onTap: () => _open(PrivacySettingsPage(
              state: st,
              prefs: widget.prefs,
              binding: _binding,
              onBindingChanged: _load,
            )),
          ),
          const Divider(height: 1),
          _menuRow(
            st,
            icon: Icons.tune_outlined,
            title: st.t('generalSettings'),
            onTap: () => _open(
                SettingsPage(state: st, prefs: widget.prefs)),
          ),
          const Divider(height: 1),
          _menuRow(
            st,
            icon: Icons.info_outline,
            title: st.t('aboutUs'),
            onTap: () => _open(AboutPage(state: st)),
          ),
          const Divider(height: 1),
          _menuRow(
            st,
            icon: Icons.help_outline,
            title: st.t('helpFeedback'),
            onTap: () => _open(HelpFeedbackPage(state: st)),
          ),
        ],
      ),
    );
  }

  /// 已开通会员的状态文字: 有效期至某年某月某日, 无到期日时显示剩余天数.
  /// 只用 AppState 现有的会员数据 (membershipQuota), 不另造.
  Widget _vipStatusText(AppState st, MembershipQuota? m) {
    final String text;
    if (m?.expiresAt != null) {
      text = st.t('vipValidUntil',
          params: {'date': _fmtDate(m!.expiresAt!)});
    } else if (m != null && m.daysRemaining > 0) {
      text = st.t('vipDaysLeft', params: {'n': '${m.daysRemaining}'});
    } else {
      text = st.t('vipActiveLabel');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(st.t('vipActiveLabel'),
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: AppTheme.defenseGreen)),
        const SizedBox(height: 2),
        Text(text,
            style: const TextStyle(
                fontSize: 11, color: AppTheme.textSecondary)),
      ],
    );
  }

  Widget _menuRow(AppState st,
      {required IconData icon,
      required String title,
      Widget? trailing,
      required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppTheme.ctaRed),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500)),
            ),
            if (trailing != null) ...[
              trailing,
              const SizedBox(width: 8),
            ],
            const Icon(Icons.chevron_right,
                size: 20, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }
}
