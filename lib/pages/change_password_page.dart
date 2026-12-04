import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 登录态改密码 (H1 2.0.0, 后端 POST /api/v1/me/change-password).
/// 验当前密码 (错了明确提示) + 新密码强度校验 (至少 8 位, 含字母和
/// 数字, 与 auth.ts 的 passwordSchema 同一条规则) + 两次输入一致.
/// 成功后其他设备会话被撤销, 当前会话保留; 旧 Token 无 sid 的极少数
/// 情况后端返回 currentSessionRevoked=true, 此时本地退出登录.
class ChangePasswordPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const ChangePasswordPage(
      {super.key, required this.state, required this.prefs});

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final st = widget.state;
    final current = _currentController.text;
    final fresh = _newController.text;
    final confirm = _confirmController.text;
    if (current.isEmpty) {
      setState(() => _error = st.t('authPasswordRequired'));
      return;
    }
    if (!isValidPassword(fresh)) {
      setState(() => _error = st.t('authPasswordWeak'));
      return;
    }
    if (fresh == current) {
      setState(() => _error = st.t('passwordSameAsCurrent'));
      return;
    }
    if (confirm != fresh) {
      setState(() => _error = st.t('authPasswordMismatch'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await st.changePassword(
        currentPassword: current,
        newPassword: fresh,
        newPasswordConfirm: confirm,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(st.t('changePasswordSuccess'))),
      );
      if (result.currentSessionRevoked) {
        // 旧 Token 无 sid: 服务端已撤销全部会话, 本地也退出.
        await st.backendLogout(widget.prefs);
        if (!mounted) return;
      }
      Navigator.of(context).pop();
    } on AuthException catch (e) {
      setState(() {
        if (e.code == 'UNAUTHORIZED') {
          _error = st.t('currentPasswordWrong');
        } else if (e.code == 'VALIDATION_ERROR') {
          _error = st.t('authPasswordWeak');
        } else {
          _error = e.message;
        }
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
    return Scaffold(
      appBar: AppBar(title: Text(st.t('changePassword'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: VCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                st.t('authPasswordHint'),
                style: const TextStyle(fontSize: 13, height: 1.6),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _currentController,
                obscureText: true,
                autocorrect: false,
                enabled: !_busy,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w400),
                decoration: InputDecoration(
                  labelText: st.t('currentPassword'),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _newController,
                obscureText: true,
                autocorrect: false,
                enabled: !_busy,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w400),
                decoration: InputDecoration(
                  labelText: st.t('newPassword'),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirmController,
                obscureText: true,
                autocorrect: false,
                enabled: !_busy,
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w400),
                decoration: InputDecoration(
                  labelText: st.t('confirmNewPassword'),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.lossRed)),
              ],
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _busy ? null : _submit,
                child: Text(
                  _busy ? st.t('loading') : st.t('changePassword'),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w400),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
