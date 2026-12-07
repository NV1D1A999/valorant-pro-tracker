import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';
import '../services/valorant_assets.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/common.dart';
import 'compare_page.dart';
import 'leaderboard_page.dart';
import 'live_match_page.dart';
import 'player_page.dart';
import 'settings_page.dart';

/// 首页 / 搜索页: 顶部品牌 Logo + 导航, 中间醒目搜索框 (柔和红色发光),
/// 搜索按钮交互动画, 下方最近查询玩家, 游戏视觉背景.
class SearchPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const SearchPage({super.key, required this.state, required this.prefs});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _pressed = false;
  String? _inlineError;

  @override
  void initState() {
    super.initState();
    // 后端代理模式: 进查询页时拉一次剩余次数 (只显示, 不自己算).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.state.fetchQuota();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 从剪贴板粘贴 Riot ID. HTTP 网页版上 Clipboard API 不可用
  /// (需要 HTTPS), 此时 getData 返回空或抛错, 不崩溃, 只提示
  /// 用户长按输入框粘贴.
  Future<void> _paste() async {
    String text = '';
    try {
      final data = await Clipboard.getData('text/plain');
      text = data?.text?.trim() ?? '';
    } catch (_) {
      text = '';
    }
    if (!mounted) return;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('pasteUnavailableHint'))),
      );
      return;
    }
    setState(() {
      _controller.text = text;
      _inlineError = null;
    });
  }

  Future<void> _search([String? preset]) async {
    final input = (preset ?? _controller.text).trim();
    if (input.isEmpty) {
      setState(() => _inlineError = widget.state.t('enterRiotId'));
      return;
    }
    if (!input.contains('#') || input.split('#').length != 2) {
      setState(() => _inlineError = widget.state.t('invalidRiotId'));
      return;
    }
    setState(() => _inlineError = null);
    final ok = await widget.state
        .searchPlayer(input, widget.state.region, widget.prefs);
    if (!mounted) return;
    if (ok) {
      // v1.4.5: 玩家页按身份 + 数据快照打开, 自持本页数据;
      // 搜索刚查到的档案 (含 puuid) 直接作快照, 不重复查询.
      final prof = widget.state.profile;
      final identity = PlayerIdentity.fromRiotId(
        input,
        puuid: (prof != null && prof.puuid.isNotEmpty) ? prof.puuid : null,
      );
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PlayerPage(
            state: widget.state,
            prefs: widget.prefs,
            identity: identity,
            initialData: prof == null
                ? null
                : PlayerPageData(
                    profile: prof,
                    matches: widget.state.matches,
                    stats: widget.state.stats,
                    // Phase 5 (截图问题 4): 之前漏传 dataUpdatedAt, 搜完
                    // 打开的个人页「资料更新于」永远是「尚无资料」, 而
                    // 历史页因回退读共享 AppState.dataUpdatedAt 反而能
                    // 显示 — 两页自相矛盾的根因就在这里.
                    dataUpdatedAt: widget.state.dataUpdatedAt,
                  ),
          ),
        ),
      );
    }
  }

  Widget _errorCard() {
    final e = widget.state.lastError;
    if (e == null) return const SizedBox.shrink();
    final st = widget.state;
    IconData icon;
    String title;
    String desc;
    switch (e.kind) {
      case HenrikErrorKind.noKey:
        icon = Icons.key_off;
        title = st.t('noKeyTitle');
        desc = st.t('noKeyDesc');
        break;
      case HenrikErrorKind.unauthorized:
        icon = Icons.lock_outline;
        title = st.t('unauthorized');
        desc = st.t('backendNotLoggedIn');
        break;
      case HenrikErrorKind.notFound:
        icon = Icons.person_search;
        title = st.t('notFound');
        // v1.4.6: 明确说明是该赛区没有此玩家, 而不是泛泛的输入提示.
        desc = st.t('regionNotFoundHint');
        break;
      case HenrikErrorKind.rateLimited:
        icon = Icons.timer_off_outlined;
        // 后端 403 免费次数用完 (FREE_DAILY_LIMIT_REACHED /
        // FREE_DAILY_QUOTA_EXCEEDED) 与普通 429 限流分开提示:
        // 前者是今日 5 次完整查询用完了, 后者是请求太频繁.
        if (e.message.contains('FREE_DAILY')) {
          title = st.t('rateLimited');
          desc = st.t('quotaExhausted');
        } else {
          title = st.t('rateLimited');
          desc = e.retryAfterSeconds != null
              ? st.t('retryAfterSeconds',
                  params: {'s': '${e.retryAfterSeconds}'})
              : st.t('rateLimited');
        }
        break;
      case HenrikErrorKind.timeout:
        icon = Icons.timer_off_outlined;
        title = st.t('errTimeout');
        desc = st.t('errTimeoutDesc');
        break;
      case HenrikErrorKind.dns:
        icon = Icons.dns_outlined;
        title = st.t('errDns');
        desc = st.t('errDnsDesc');
        break;
      case HenrikErrorKind.tls:
        icon = Icons.security_outlined;
        title = st.t('errTls');
        desc = st.t('errTlsDesc');
        break;
      case HenrikErrorKind.forbidden:
        icon = Icons.block_outlined;
        title = st.t('errForbidden');
        // v1.4.10: 守卫拒绝 (缺已完成查询) 与其它 403 分开提示.
        desc = e.message.contains('COMPLETED_LOOKUP_REQUIRED')
            ? st.t('needCompleteLookup')
            : st.t('errForbiddenDesc');
        break;
      case HenrikErrorKind.network:
        icon = Icons.wifi_off;
        title = st.t('networkError');
        desc = st.t('networkError');
        break;
      case HenrikErrorKind.serviceDown:
        // 2.1.0 (后端 1.3.5): Henrik 数据服务故障 — 友好提示是主
        // 文案; 技术码 (如 HTTP 502 (HENRIK_DOWN)) 保留在 desc
        // 里作诊断小字, 重试按钮与行为不变.
        icon = Icons.cloud_off_outlined;
        title = st.t('henrikDown');
        desc = e.message;
        break;
      case HenrikErrorKind.server:
        icon = Icons.error_outline;
        title = st.t('errorTitle');
        desc = e.message;
        break;
    }
    // 报错下方附网络诊断小字 (最后一次请求的错误类型 + 耗时 + 尝试次数),
    // 方便用户截图排查; 无请求记录时不显示.
    if (st.lastNetDiag != null) {
      desc = '$desc\n${st.t('netDiag')}：${st.netDiagText()}';
    }
    return Padding(
      padding: const EdgeInsets.only(top: 11),
      child: StateScreen(
        icon: icon,
        title: title,
        desc: desc,
        actionLabel: e.kind == HenrikErrorKind.noKey ||
                e.kind == HenrikErrorKind.unauthorized
            ? st.t('goToSettings')
            : st.t('retry'),
        onAction: e.kind == HenrikErrorKind.noKey ||
                e.kind == HenrikErrorKind.unauthorized
            ? () => _openSettings()
            : () => _search(),
      ),
    );
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsPage(state: widget.state, prefs: widget.prefs),
      ),
    );
  }

  /// 右上角分享 (v2.0.7): 调起系统分享, 文案为当前语言的 shareAppText
  /// (含下载页链接 http://47.82.110.117/download/).
  Future<void> _shareApp() async {
    try {
      await SharePlus.instance.share(
        ShareParams(text: widget.state.t('shareAppText')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('shareFailed'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width > 1024;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        return Scaffold(
          body: Container(
            color: AppTheme.bg,
            child: SafeArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 48 : AppTheme.pagePadding,
                  vertical: 11,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 顶部品牌 Logo + 分享 (v2.0.7: 右上角分享按钮).
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const BrandLogo(size: 34),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _keyChip(st),
                                IconButton(
                                  onPressed: _shareApp,
                                  icon: const Icon(Icons.share_outlined,
                                      color: AppTheme.ctaRed),
                                  tooltip: st.t('shareCardShare'),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                      minWidth: 40, minHeight: 40),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 28),
                        Text(
                          st.t('tagline'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            letterSpacing: 3,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          st.t('searchPlayer'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w500,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 20),
                        // 2.1.3: 正在对局中入口 (查询页顶部、搜索框上方;
                        // 不占底导, 点开进 LiveMatchPage).
                        VCard(
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => LiveMatchPage(
                                  state: widget.state,
                                  prefs: widget.prefs,
                                ),
                              ),
                            );
                          },
                          child: Row(
                            children: [
                              const Icon(Icons.sports_esports_outlined,
                                  color: AppTheme.ctaRed),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      st.t('lmTitle'),
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      st.t('lmEntrySubtitle'),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.chevron_right,
                                  color: AppTheme.textSecondary),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // 醒目搜索框: 柔和红色发光
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.ctaRed.withOpacity(
                                    _focus.hasFocus ? 0.45 : 0.22),
                                blurRadius: _focus.hasFocus ? 28 : 18,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: TextField(
                            controller: _controller,
                            focusNode: _focus,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _search(),
                            onChanged: (_) {
                              if (_inlineError != null) {
                                setState(() => _inlineError = null);
                              }
                            },
                            style: const TextStyle(
                                fontSize: 16, color: AppTheme.textPrimary),
                            decoration: InputDecoration(
                              hintText: st.t('searchHint'),
                              prefixIcon: const Icon(Icons.search,
                                  color: AppTheme.ctaRed),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.content_paste,
                                        color: AppTheme.textSecondary),
                                    tooltip: st.t('paste'),
                                    onPressed: _paste,
                                  ),
                                  if (_controller.text.isNotEmpty)
                                    IconButton(
                                      icon: const Icon(Icons.clear,
                                          color: AppTheme.textSecondary),
                                      onPressed: () {
                                        _controller.clear();
                                        setState(() {});
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (_inlineError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _inlineError!,
                              style: const TextStyle(
                                  color: AppTheme.primaryYellow, fontSize: 13),
                            ),
                          ),
                        const SizedBox(height: 8),
                        // 地区选择 (默认 ap 亚太; 不伪造「自动识别」——
                        // 地区需用户手动选择, 首次默认 ap).
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final r in AppState.regions)
                              _regionChip(st, r, r.toUpperCase()),
                          ],
                        ),
                        const SizedBox(height: 11),
                        // 搜索按钮: 按压缩放交互动画
                        AnimatedScale(
                          scale: _pressed ? 0.97 : 1.0,
                          duration: AppTheme.animFast,
                          child: SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: st.isLoading
                                  ? null
                                  : () async {
                                      setState(() => _pressed = true);
                                      await Future.delayed(
                                          const Duration(milliseconds: 120));
                                      if (mounted) {
                                        setState(() => _pressed = false);
                                      }
                                      await _search();
                                    },
                              icon: st.isLoading
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.search),
                              label: Text(
                                st.isLoading
                                    ? st.t('searching')
                                    : st.t('searchButton'),
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500),
                              ),
                            ),
                          ),
                        ),
                        // 剩余次数 (仅后端代理模式且已登录):
                        // 免费显示「今日还可查询 X/5 次」, PRO 显示不限次.
                        // 次数由后端统一计算, 这里只显示后端返回的值.
                        if (st.useBackend &&
                            st.backendLoggedIn &&
                            (st.quotaRemaining != null ||
                                st.quotaPlan == 'pro'))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              st.quotaPlan == 'pro'
                                  ? st.t('quotaProUnlimited')
                                  : st.t('quotaRemaining', params: {
                                      'remaining':
                                          '${st.quotaRemaining ?? st.quotaTotal}',
                                      'total': '${st.quotaTotal}',
                                    }),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        if (st.isLoading)
                          const Padding(
                            padding: EdgeInsets.only(top: 16),
                            child: PlayerSkeleton(),
                          )
                        else
                          _errorCard(),
                        if (!st.isLoading && st.lastError == null) ...[
                          const SizedBox(height: 22),
                          // v2.0.0 A 阶段: 排行榜不再是底导 Tab, 入口移到查询页;
                          // 点开就是现有的 LeaderboardPage, 功能一个不少.
                          VCard(
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => LeaderboardPage(
                                    state: widget.state,
                                    prefs: widget.prefs,
                                  ),
                                ),
                              );
                            },
                            child: Row(
                              children: [
                                const Icon(Icons.leaderboard,
                                    color: AppTheme.ctaRed),
                                const SizedBox(width: 12),
                                Text(
                                  st.t('leaderboard'),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                const Spacer(),
                                const Icon(Icons.chevron_right,
                                    color: AppTheme.textSecondary),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          // 2.1.2: 玩家数据对比入口 (排行榜卡片下方).
                          VCard(
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => ComparePage(
                                    state: widget.state,
                                    prefs: widget.prefs,
                                  ),
                                ),
                              );
                            },
                            child: Row(
                              children: [
                                const Icon(Icons.compare_arrows,
                                    color: AppTheme.ctaRed),
                                const SizedBox(width: 12),
                                Text(
                                  st.t('cmpTitle'),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                const Spacer(),
                                const Icon(Icons.chevron_right,
                                    color: AppTheme.textSecondary),
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                st.t('recentSearches'),
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              if (st.recentSearches.isNotEmpty)
                                TextButton(
                                  onPressed: () async {
                                    final ok = await showDialog<bool>(
                                      context: context,
                                      builder: (c) => AlertDialog(
                                        backgroundColor: AppTheme.card,
                                        title: Text(st.t('confirmClear')),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(c, false),
                                            child: Text(st.t('cancel')),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(c, true),
                                            child: Text(st.t('confirm')),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (ok == true) {
                                      await st.clearRecent(widget.prefs);
                                    }
                                  },
                                  child: Text(
                                    st.t('clearAll'),
                                    style: const TextStyle(
                                        color: AppTheme.textSecondary),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (st.recentSearches.isEmpty)
                            StateScreen(
                              icon: Icons.history,
                              title: st.t('recentSearches'),
                              desc: st.t('noRecent'),
                            )
                          else
...st.recentSearches.map((entry) {
                                  final riotId =
                                      AppState.recentRiotId(entry);
                                  return _RecentPlayerRow(
                                    state: st,
                                    prefs: widget.prefs,
                                    entry: entry,
                                    onTap: () {
                                      _controller.text = riotId;
                                      _search(riotId);
                                    },
                                  );
                                }),
                        ],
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
            ),
          ),
        );
      },
    );
  }

  /// 右上角状态芯片 (v1.2): 显示后端登录状态, 不再显示本机 Key 状态.
  /// 正式版: "请设定后端"警告只在有效后端地址为空时显示. 内置默认
  /// 地址后该警告不再出现 (已配置未登录时也不显示芯片, 登录入口
  /// 在搜索页与设置页); v2.0.5: 已登录也不显示芯片
  /// ("已登录后端代理"提示已去掉).
  Widget _keyChip(AppState st) {
    if (!st.useBackend) {
      return GestureDetector(
        onTap: _openSettings,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppTheme.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppTheme.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off,
                size: 14,
                color: AppTheme.primaryYellow,
              ),
              const SizedBox(width: 6),
              Text(
                st.t('backendSetupRequired'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _regionChip(AppState st, String value, String label) {
    final isSelected = st.region == value;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) async {
        await st.setRegion(value, widget.prefs);
      },
      selectedColor: AppTheme.ctaRed,
      backgroundColor: AppTheme.card,
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : AppTheme.textSecondary,
        fontWeight: FontWeight.w500,
      ),
      side: const BorderSide(color: AppTheme.border),
    );
  }
}

/// 最近查询行 (v2.0.1): 无卡面的旧条目在 initState 里后台补卡面
/// (AppState.fetchRecentCard, 附属调用不扣次), 补到后 AppState 通知
/// 界面刷新, 原位换上卡面头像; 补不到就继续显示字母 tile.
class _RecentPlayerRow extends StatefulWidget {
  const _RecentPlayerRow({
    required this.state,
    required this.prefs,
    required this.entry,
    required this.onTap,
  });

  final AppState state;
  final SharedPreferences prefs;
  final String entry;
  final VoidCallback onTap;

  @override
  State<_RecentPlayerRow> createState() => _RecentPlayerRowState();
}

class _RecentPlayerRowState extends State<_RecentPlayerRow> {
  @override
  void initState() {
    super.initState();
    if (AppState.recentCardId(widget.entry) == null) {
      unawaited(widget.state.fetchRecentCard(
          AppState.recentRiotId(widget.entry), widget.prefs));
    }
  }

  @override
  Widget build(BuildContext context) {
    // v1.4.12: 最近查询头像显示玩家卡面 (排行榜同款: card UUID ->
    // valorant-api.com displayicon); 无卡面时 CardAvatar 回落占位图.
    final riotId = AppState.recentRiotId(widget.entry);
    final cardId = AppState.recentCardId(widget.entry);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: VCard(
        onTap: widget.onTap,
        child: Row(
          children: [
            CardAvatar(
              cardSmallImage: ValorantAssets.playerCardIcon(cardId),
              name: riotId.split('#').first,
              size: 36,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                riotId,
                style: AppTheme.num(15, w: FontWeight.w500),
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }
}
