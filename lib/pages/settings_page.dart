import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/localization.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 设置页: 11 种语言独立选择 (三种中文分开)、默认地区、API Key 输入
/// (仅本机安全存储, 带说明)、缓存清理、关于/隐私 (无 IP、无实时状态).
class SettingsPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const SettingsPage({super.key, required this.state, required this.prefs});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _keyController = TextEditingController();
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _keyController.text = widget.state.apiKey ?? '';
  }

  @override
  void dispose() {
    _keyController.dispose();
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
                // API Key (仅本机)
                VCard(
                  accentTop: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionTitle(Icons.key, st.t('apiKey')),
                      const SizedBox(height: 8),
                      Text(
                        st.t('apiKeyDesc'),
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.6,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        st.t('keyHowTo'),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _keyController,
                        obscureText: _obscure,
                        autocorrect: false,
                        decoration: InputDecoration(
                          hintText: st.t('apiKeyHint'),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                              color: AppTheme.textSecondary,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: () async {
                            await st.setApiKey(
                                _keyController.text, widget.prefs);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                  content: Text(st.t('apiKeySaved'))),
                            );
                          },
                          child: Text(st.t('save')),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            st.apiKey != null && st.apiKey!.isNotEmpty
                                ? Icons.check_circle
                                : Icons.warning_amber,
                            size: 16,
                            color: st.apiKey != null && st.apiKey!.isNotEmpty
                                ? AppTheme.defenseGreen
                                : AppTheme.valorantRed,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            st.apiKey != null && st.apiKey!.isNotEmpty
                                ? st.t('apiKeySaved')
                                : st.t('apiKeyMissing'),
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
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
                        '${st.t('appName')} · ${st.t('version')} 1.1.0',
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
