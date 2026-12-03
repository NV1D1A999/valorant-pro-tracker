import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/localization.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 设置页 (v1.2): 11 种语言独立选择 (三种中文分开)、默认地区、
/// 后端地址与后端账号登录 (查询统一走云端后端, 不再提供本机 Key 入口)、
/// 网络诊断、缓存清理、关于/隐私 (无 IP、无实时状态).
class SettingsPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const SettingsPage({super.key, required this.state, required this.prefs});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _backendUrlController = TextEditingController();
  final _backendEmailController = TextEditingController();
  final _backendPasswordController = TextEditingController();
  bool _backendObscure = true;

  @override
  void initState() {
    super.initState();
    _backendUrlController.text = widget.state.backendBaseUrl ?? '';
  }

  @override
  void dispose() {
    _backendUrlController.dispose();
    _backendEmailController.dispose();
    _backendPasswordController.dispose();
    super.dispose();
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
                        if (st.backendLoggedIn)
                          Row(
                            children: [
                              const Icon(Icons.check_circle,
                                  size: 16,
                                  color: AppTheme.defenseGreen),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(st.t('backendLoggedIn'),
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: AppTheme.textSecondary)),
                              ),
                              OutlinedButton(
                                onPressed: () async {
                                  await st.backendLogout(widget.prefs);
                                },
                                child: Text(st.t('backendLogout')),
                              ),
                            ],
                          )
                        else ...[
                          TextField(
                            controller: _backendEmailController,
                            autocorrect: false,
                            keyboardType: TextInputType.emailAddress,
                            decoration: InputDecoration(
                              hintText: st.t('backendEmailHint'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _backendPasswordController,
                            obscureText: _backendObscure,
                            autocorrect: false,
                            decoration: InputDecoration(
                              hintText: st.t('backendPasswordHint'),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _backendObscure
                                      ? Icons.visibility
                                      : Icons.visibility_off,
                                  color: AppTheme.textSecondary,
                                ),
                                onPressed: () => setState(
                                    () => _backendObscure = !_backendObscure),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: () async {
                                final err = await st.backendLogin(
                                  _backendEmailController.text,
                                  _backendPasswordController.text,
                                  widget.prefs,
                                );
                                _backendPasswordController.clear();
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(err ??
                                        st.t('backendLoggedIn')),
                                  ),
                                );
                              },
                              child: Text(st.t('backendLogin')),
                            ),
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
                        '${st.t('appName')} · ${st.t('version')} 1.2.0',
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
