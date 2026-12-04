import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/localization.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'account_page.dart';
import 'auth_page.dart';
import 'forgot_password_page.dart';
import 'vip_page.dart';

/// 设置页 (v1.4.12): 11 种语言独立选择 (三种中文分开, 默认收起,
/// 点开才展开)、默认地区、我的帳號 (邮箱+密码+验证码登录/登出)、
/// 缓存清理、关于/隐私 (无 IP、无实时状态).
/// v1.4.12 清理: 后端地址、本机代理、网络诊断三栏已去掉 (后端地址
/// 编译时写死, 不再给用户改; 代理与诊断是调试工具, 不面向普通用户);
/// 底层代理请求逻辑保留 (登录页仍显示代理状态).
class SettingsPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const SettingsPage({super.key, required this.state, required this.prefs});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {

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
                // 语言 (v1.4.12: 默认收起, 点开才展开 11 个选项, 三种中文独立)
                VCard(
                  child: ExpansionTile(
                    leading: const Icon(Icons.language,
                        size: 18, color: AppTheme.valorantRed),
                    title: Text(st.t('language'),
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800)),
                    subtitle: Text(
                      _currentLocaleLabel(st),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary),
                    ),
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.zero,
                    children: SupportedLocales.all.map((loc) {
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
                    }).toList(),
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
                // 我的帳號 (v1.4.12): 只剩账号登录/登出入口; 后端地址栏已去掉
                // (后端地址编译时写死, 见 config.dart kDefaultBackendUrl).
                // 登录只保存返回的 JWT, 密码不保存.
                if (st.useBackend)
                  VCard(
                    accentTop: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionTitle(
                            Icons.account_circle, st.t('accountTitle')),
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
                        '${st.t('appName')} · ${st.t('version')} 1.4.12',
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

  /// 当前语言的本地名称 (语言栏收起时副标题显示).
  String _currentLocaleLabel(AppState st) {
    for (final loc in SupportedLocales.all) {
      if (loc.$1 == st.locale) return loc.$3;
    }
    return st.locale;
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
