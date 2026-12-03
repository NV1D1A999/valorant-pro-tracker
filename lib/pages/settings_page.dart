import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/localization.dart';
import '../services/proxy_client.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'account_page.dart';
import 'auth_page.dart';
import 'forgot_password_page.dart';
import 'vip_page.dart';

/// 设置页 (v1.4): 11 种语言独立选择 (三种中文分开)、默认地区、
/// 后端地址与后端账号登录 (邮箱+密码+验证码, 查询统一走云端后端,
/// 不再提供本机 Key 入口)、网络诊断、缓存清理、关于/隐私
/// (无 IP、无实时状态).
class SettingsPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const SettingsPage({super.key, required this.state, required this.prefs});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _backendUrlController = TextEditingController();
  final _proxyHostController = TextEditingController();
  final _proxyPortController = TextEditingController();
  bool _proxyDetecting = false;

  @override
  void initState() {
    super.initState();
    _backendUrlController.text = widget.state.backendBaseUrl ?? '';
    _proxyHostController.text = widget.state.proxyConfig.host;
    _proxyPortController.text = '${widget.state.proxyConfig.port}';
    // 設定頁打開時重探測一次代理 (v1.4.4, best-effort 不拋錯).
    widget.state.redetectProxy(widget.prefs).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _backendUrlController.dispose();
    _proxyHostController.dispose();
    _proxyPortController.dispose();
    super.dispose();
  }

  Future<void> _openAuth({required bool startRegister}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AuthPage(
          state: widget.state,
          prefs: widget.prefs,
          startRegister: startRegister,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(title: Text(st.t('settings'))),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.pagePadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 语言 (11 个选项, 三种中文独立)
                VCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.language, st.t('language')),
                      const SizedBox(height: 8),
                      ...SupportedLocales.all.map((loc) {
                        final selected = st.locale == loc.$1;
                        return RadioListTile<String>(
                          value: loc.$1,
                          groupValue: st.locale,
                          onChanged: (v) async {
                            if (v != null) {
                              await st.setLocale(v, widget.prefs);
                            }
                          },
                          title: Text(
                            loc.$3,
                            style: TextStyle(
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.normal,
                            ),
                          ),
                          subtitle: Text(loc.$2,
                              style: const TextStyle(
                                  color: AppTheme.textSecondary,
                                  fontSize: 12)),
                          activeColor: AppTheme.valorantRed,
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                        );
                      }),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // VIP 会员 (v1.3): 套餐/权益/开通均走后端, 销售关闭时页内提示.
                VCard(
                  accentTop: true,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => VipPage(
                            state: widget.state, prefs: widget.prefs),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color:
                              AppTheme.valorantRed.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: AppTheme.valorantRed.withOpacity(0.5)),
                        ),
                        child: const Icon(Icons.diamond_outlined,
                            color: AppTheme.valorantRed),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(st.t('vipTitle'),
                                style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text(
                              st.quotaPlan == 'pro'
                                  ? st.t('vipProPlan')
                                  : st.t('vipFreePlan'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right,
                          color: AppTheme.textSecondary),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 默认地区
                VCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.public, st.t('defaultRegion')),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: AppState.regions.map((r) {
                          final selected = st.region == r;
                          return ChoiceChip(
                            label: Text(r.toUpperCase()),
                            selected: selected,
                            onSelected: (_) async {
                              await st.setRegion(r, widget.prefs);
                            },
                            selectedColor: AppTheme.valorantRed,
                            backgroundColor: AppTheme.bgSecondary,
                            labelStyle: TextStyle(
                              color: selected
                                  ? Colors.white
                                  : AppTheme.textSecondary,
                            ),
                            side: const BorderSide(color: AppTheme.border),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 后端服务 (v1.2 必须): 所有查询统一走云端后端, Key 只存
                // 服务器, 会员次数由服务器控制; 未配置后端时查询直接拒绝,
                // 不回落直连. 登录只保存返回的 JWT, 密码不保存.
                VCard(
                  accentTop: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.cloud, st.t('backendTitle')),
                      const SizedBox(height: 8),
                      Text(
                        st.t('backendDesc'),
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _backendUrlController,
                        autocorrect: false,
                        decoration: InputDecoration(
                          hintText: st.t('backendUrlHint'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            await st.setBackendBaseUrl(
                                _backendUrlController.text, widget.prefs);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(st.t('backendSaved'))),
                            );
                          },
                          child: Text(st.t('save')),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            st.useBackend
                                ? Icons.check_circle
                                : Icons.warning_amber,
                            size: 16,
                            color: st.useBackend
                                ? AppTheme.defenseGreen
                                : AppTheme.valorantRed,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              st.useBackend
                                  ? st.t('backendProxyMode')
                                  : st.t('backendNotConfigured'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            ),
                          ),
                        ],
                      ),
                      if (st.useBackend) ...[
                        const SizedBox(height: 12),
                        if (st.backendLoggedIn) ...[
                          Row(
                            children: [
                              const Icon(Icons.check_circle,
                                  size: 16,
                                  color: AppTheme.defenseGreen),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  st.currentEmail ?? st.t('backendLoggedIn'),
                                  style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => AccountPage(
                                            state: widget.state,
                                            prefs: widget.prefs),
                                      ),
                                    );
                                  },
                                  child: Text(st.t('accountTitle')),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () async {
                                  await st.backendLogout(widget.prefs);
                                },
                                child: Text(st.t('backendLogout')),
                              ),
                            ],
                          ),
                        ] else ...[
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () =>
                                      _openAuth(startRegister: false),
                                  child: Text(st.t('authLogin')),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () =>
                                      _openAuth(startRegister: true),
                                  child: Text(st.t('authRegister')),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => ForgotPasswordPage(
                                        state: widget.state,
                                        prefs: widget.prefs),
                                  ),
                                );
                              },
                              child: Text(st.t('authForgot')),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 本機代理 (v1.4.2, v1.4.3 自動跟隨系統代理,
                // v1.4.4 無系統代理時探測本機端口作備援):
                // 預設 auto: 先用 OS / Wi-Fi 提供的系統代理, 讀不到時
                // 探測本機常用端口 (見 proxy_probe.dart); Clash VPN
                // (TUN) 模式本身不設定系統代理, 但系統代理仍可能由
                // OS/代理 App 提供, 實測本機上確實可用. 診斷行顯示
                // 偵測到的代理 (來源: 系統 / 已探測 / 無)、模式與啟用
                // 狀態, 供截圖排查; 手動模式才需要填主機/端口.
                // 變更即時儲存並生效, 不用重啟 App.
                VCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.vpn_lock, st.t('proxyTitle')),
                      const SizedBox(height: 8),
                      Text(
                        st.t('proxyDesc'),
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      SwitchListTile(
                        value: st.proxyConfig.enabled,
                        onChanged: (v) async {
                          await st.setProxyEnabled(v, widget.prefs);
                        },
                        title: Text(st.t('proxyEnabled')),
                        activeColor: AppTheme.valorantRed,
                        contentPadding: EdgeInsets.zero,
                      ),
                      if (st.proxyConfig.enabled) ...[
                        Text(
                          st.t('proxyMode'),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        RadioListTile<ProxyMode>(
                          value: ProxyMode.auto,
                          groupValue: st.proxyConfig.mode,
                          onChanged: (v) async {
                            if (v != null) {
                              await st.setProxyMode(v, widget.prefs);
                            }
                          },
                          title: Text(st.t('proxyModeAuto')),
                          activeColor: AppTheme.valorantRed,
                          contentPadding: EdgeInsets.zero,
                        ),
                        RadioListTile<ProxyMode>(
                          value: ProxyMode.manual,
                          groupValue: st.proxyConfig.mode,
                          onChanged: (v) async {
                            if (v != null) {
                              await st.setProxyMode(v, widget.prefs);
                            }
                          },
                          title: Text(st.t('proxyModeManual')),
                          activeColor: AppTheme.valorantRed,
                          contentPadding: EdgeInsets.zero,
                        ),
                        const SizedBox(height: 4),
                        // 代理診斷行 (v1.4.4): 偵測到的代理 (來源: 系統 /
                        // 已探測 / 無) + 模式 + 啟用狀態, 與登錄頁頁尾共用.
                        Text(
                          st.proxyStatusText(),
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.6,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        // 最近一次請求實際走的路徑 (v1.4.4): 發過請求後才顯示.
                        if (st.proxyRouteText().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            st.proxyRouteText(),
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.6,
                              color: AppTheme.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _proxyDetecting
                              ? null
                              : () async {
                                  setState(() => _proxyDetecting = true);
                                  try {
                                    await st.redetectProxy(widget.prefs);
                                  } finally {
                                    if (mounted) {
                                      setState(
                                          () => _proxyDetecting = false);
                                    }
                                  }
                                },
                          child: Text(st.t('proxyRedetect')),
                        ),
                        if (st.proxyConfig.mode == ProxyMode.manual) ...[
                          const SizedBox(height: 8),
                          TextField(
                            controller: _proxyHostController,
                            autocorrect: false,
                            decoration: InputDecoration(
                              hintText: st.t('proxyHost'),
                            ),
                            onChanged: (v) async {
                              await st.setProxyHost(v, widget.prefs);
                            },
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _proxyPortController,
                            autocorrect: false,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              hintText: st.t('proxyPort'),
                            ),
                            onChanged: (v) async {
                              final port = int.tryParse(v.trim());
                              if (port != null) {
                                await st.setProxyPort(port, widget.prefs);
                              }
                            },
                            onSubmitted: (v) {
                              // 無效輸入時恢復成已儲存的值.
                              final port = int.tryParse(v.trim());
                              if (port == null || port < 1 || port > 65535) {
                                _proxyPortController.text =
                                    '${st.proxyConfig.port}';
                              }
                            },
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 网络诊断 (v1.1): 最后一次请求的错误类型 + 耗时 + 尝试次数,
                // 仅存本机, 方便用户截图排查; 无请求记录时显示“暂无请求记录”.
                VCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.network_check, st.t('netDiag')),
                      const SizedBox(height: 8),
                      Text(
                        st.netDiagText(),
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      if (st.lastNetDiag?.detail != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          st.lastNetDiag!.detail!,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.5,
                            color: AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 缓存
                VCard(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(st.t('clearCache'),
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(
                              st.t('recentSearches'),
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () async {
                          await st.clearCache(widget.prefs);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(st.t('cacheCleared'))),
                          );
                        },
                        child: Text(st.t('clearCache')),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 最近查询保存开关
                VCard(
                  child: SwitchListTile(
                    value: st.saveRecent,
                    onChanged: (v) async {
                      await st.setSaveRecent(v, widget.prefs);
                    },
                    title: Text(st.t('recentSearches')),
                    activeColor: AppTheme.valorantRed,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                const SizedBox(height: 12),
                // 关于 / 隐私
                VCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.info_outline, st.t('about')),
                      const SizedBox(height: 8),
                      Text(
                        '${st.t('appName')} · ${st.t('version')} 1.4.4',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        st.t('privacyTitle'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        st.t('privacyText'),
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        st.t('dataFromHenrik'),
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionTitle(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.valorantRed),
        const SizedBox(width: 8),
        Text(
          text,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }
}
