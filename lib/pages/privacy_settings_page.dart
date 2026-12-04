import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api.dart';
import '../services/henrik_api.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'binding_dialogs.dart';

/// 隐私设置 (我的页底部列表入口, FINAL_SUPPLEMENTS 第 1 条).
/// 主页可见性 (公开 / 仅自己可见)、隐藏 Riot ID、隐藏对局数据与段位、
/// 解绑游戏账号、删除账号入口.
///
/// 现状说明 (不伪装): 后端目前没有 user_profiles 表与隐私接口
/// (FINAL_PLAN §5.2 规划的新表未建), 因此这三个开关只保存在本机
/// SharedPreferences, 页面底部有如实说明; 服务端隐私同步是后续
/// 阶段的事. 删除账号是 H1 阶段已实现: 二次确认 + 软件密码确认,
/// 调 DELETE /api/v1/me/account, 删完本地退出登录.
class PrivacySettingsPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final GameBinding? binding;
  final VoidCallback onBindingChanged;
  const PrivacySettingsPage({
    super.key,
    required this.state,
    required this.prefs,
    required this.binding,
    required this.onBindingChanged,
  });

  @override
  State<PrivacySettingsPage> createState() => _PrivacySettingsPageState();
}

class _PrivacySettingsPageState extends State<PrivacySettingsPage> {
  static const _kVisibility = 'privacy_visibility';
  static const _kHideRiotId = 'privacy_hide_riot_id';
  static const _kHideStats = 'privacy_hide_stats';

  late String _visibility;
  late bool _hideRiotId;
  late bool _hideStats;
  GameBinding? _binding;

  @override
  void initState() {
    super.initState();
    _visibility = widget.prefs.getString(_kVisibility) ?? 'public';
    _hideRiotId = widget.prefs.getBool(_kHideRiotId) ?? false;
    _hideStats = widget.prefs.getBool(_kHideStats) ?? false;
    _binding = widget.binding;
  }

  Future<void> _unbind() async {
    final binding = _binding;
    if (binding == null) return;
    final ok = await showUnbindGameAccountDialog(
        context, widget.state, binding);
    if (!mounted || !ok) return;
    setState(() => _binding = null);
    widget.onBindingChanged();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('unbindSuccess'))),
    );
  }

  Future<void> _deleteAccount() async {
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _DeleteAccountDialog(
        state: widget.state,
        prefs: widget.prefs,
      ),
    );
    if (deleted != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('deleteAccountSuccess'))),
    );
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('privacySettings'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.t('privacyVisibility'),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w400)),
                  const SizedBox(height: 8),
                  RadioListTile<String>(
                    value: 'public',
                    groupValue: _visibility,
                    title: Text(st.t('visibilityPublic'),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w400)),
                    activeColor: AppTheme.primaryYellow,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    onChanged: (v) async {
                      if (v == null) return;
                      await widget.prefs.setString(_kVisibility, v);
                      setState(() => _visibility = v);
                    },
                  ),
                  RadioListTile<String>(
                    value: 'private',
                    groupValue: _visibility,
                    title: Text(st.t('visibilityPrivate'),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w400)),
                    activeColor: AppTheme.primaryYellow,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    onChanged: (v) async {
                      if (v == null) return;
                      await widget.prefs.setString(_kVisibility, v);
                      setState(() => _visibility = v);
                    },
                  ),
                  SwitchListTile(
                    value: _hideRiotId,
                    title: Text(st.t('hideRiotId'),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w400)),
                    activeColor: AppTheme.primaryYellow,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    onChanged: (v) async {
                      await widget.prefs.setBool(_kHideRiotId, v);
                      setState(() => _hideRiotId = v);
                    },
                  ),
                  SwitchListTile(
                    value: _hideStats,
                    title: Text(st.t('hideStats'),
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w400)),
                    activeColor: AppTheme.primaryYellow,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    onChanged: (v) async {
                      await widget.prefs.setBool(_kHideStats, v);
                      setState(() => _hideStats = v);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            VCard(
              child: Column(
                children: [
                  if (_binding != null)
                    InkWell(
                      onTap: _unbind,
                      child: Padding(
                        padding:
                            const EdgeInsets.symmetric(vertical: 14),
                        child: Row(
                          children: [
                            const Icon(Icons.link_off,
                                size: 20, color: AppTheme.lossRed),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(st.t('unbindAccount'),
                                  style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w400)),
                            ),
                            const Icon(Icons.chevron_right,
                                size: 20, color: AppTheme.textMuted),
                          ],
                        ),
                      ),
                    ),
                  if (_binding != null) const Divider(height: 1),
                  InkWell(
                    onTap: _deleteAccount,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Row(
                        children: [
                          const Icon(Icons.delete_outline,
                              size: 20, color: AppTheme.lossRed),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(st.t('deleteAccount'),
                                style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w400)),
                          ),
                          const Icon(Icons.chevron_right,
                              size: 20, color: AppTheme.textMuted),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              st.t('privacyLocalNote'),
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// 删除账号二次确认弹窗 (H1 2.0.0): 写清删除后不可恢复 + 输入软件
/// 账号密码确认. 密码错了明确提示, 什么都不会删; 成功返回 true,
/// 调用方本地退出登录.
class _DeleteAccountDialog extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const _DeleteAccountDialog({required this.state, required this.prefs});

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _passwordController = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final st = widget.state;
    final password = _passwordController.text;
    if (password.isEmpty) {
      setState(() => _error = st.t('authPasswordRequired'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.deleteAccount(password, widget.prefs);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on AuthException catch (e) {
      setState(() {
        _error = e.code == 'UNAUTHORIZED'
            ? st.t('currentPasswordWrong')
            : e.message;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AlertDialog(
      title: Text(st.t('deleteAccount'),
          style: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w400)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(st.t('deleteAccountWarning'),
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w400)),
            const SizedBox(height: 16),
            TextField(
              controller: _passwordController,
              obscureText: true,
              autocorrect: false,
              enabled: !_busy,
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w400),
              decoration: InputDecoration(
                labelText: st.t('deleteAccountPasswordHint'),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.lossRed)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(st.t('cancel')),
        ),
        TextButton(
          onPressed: _busy ? null : _confirm,
          child: Text(st.t('deleteAccountConfirmButton'),
              style:
                  const TextStyle(color: AppTheme.lossRed)),
        ),
      ],
    );
  }
}
