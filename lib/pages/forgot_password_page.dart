// 忘记密码页 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.3).
//
// 流程: 输入注册邮箱 -> 验证码 (purpose=reset) -> 新密码+确认 -> 成功回登录.
// 忘记密码接口恒返回 200 通用文案, 绝不泄露邮箱是否注册;
// 重置成功后旧密码立即失效、全部会话被撤销 (服务端执行), VIP 状态与到期日不受影响.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'verify_code_page.dart';

class ForgotPasswordPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const ForgotPasswordPage(
      {super.key, required this.state, required this.prefs});

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  int _step = 0; // 0 输入邮箱, 1 验证码已发 (等待验证), 2 设新密码
  String? _code;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  String _errorText(AuthException e) {
    final st = widget.state;
    if (e.mailNotConfigured) return st.t('authMailNotConfigured');
    if (e.codeWrong) {
      if (e.attemptsLeft != null) {
        return st.t('authCodeWrong', params: {'n': '${e.attemptsLeft}'});
      }
      return st.t('authCodeWrongNoCount');
    }
    if (e.codeExpired) return st.t('authCodeExpired');
    if (e.statusCode == 429) {
      return st.t('authTryLater',
          params: {'s': '${e.retryAfterSeconds ?? 60}'});
    }
    return e.message;
  }

  Future<void> _sendCode() async {
    final st = widget.state;
    final email = _emailController.text.trim();
    if (!isValidEmail(email)) {
      setState(() => _error = st.t('authEmailInvalid'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.authApi.forgotPassword(email);
      if (!mounted) return;
      // 不泄露邮箱是否注册: 无论如何都显示通用文案并进验证码页.
      setState(() {
        _step = 1;
        _notice = st.t('authForgotSent');
      });
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => VerifyCodePage(
            state: st,
            authApi: st.authApi,
            email: email,
            purpose: 'reset',
            onVerified: (code) async {
              if (!context.mounted) return;
              Navigator.of(context).pop();
              setState(() {
                _code = code;
                _step = 2;
                _notice = null;
              });
            },
          ),
        ),
      );
    } on AuthException catch (e) {
      setState(() => _error = _errorText(e));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final st = widget.state;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (_code == null || _code!.isEmpty) {
      setState(() => _error = st.t('authCodeInvalid'));
      return;
    }
    if (!isValidPassword(password)) {
      setState(() => _error = st.t('authPasswordWeak'));
      return;
    }
    if (_confirmController.text != password) {
      setState(() => _error = st.t('authPasswordMismatch'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.authApi.resetPassword(
        email: email,
        code: _code!,
        newPassword: password,
        newPasswordConfirm: _confirmController.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(st.t('authResetSuccess'))),
      );
      Navigator.of(context).pop();
    } on AuthException catch (e) {
      setState(() => _error = _errorText(e));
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
      appBar: AppBar(title: Text(st.t('authForgotTitle'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _step == 2
                        ? st.t('authNewPassword')
                        : st.t('authForgotDesc'),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 16),
                  if (_step < 2) ...[
                    TextField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      enabled: _step == 0,
                      decoration: InputDecoration(
                        hintText: st.t('authEmailHint'),
                        labelText: st.t('authEmail'),
                      ),
                    ),
                    if (_notice != null) ...[
                      const SizedBox(height: 12),
                      Text(_notice!,
                          style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.defenseGreen)),
                    ],
                    if (_step == 1) ...[
                      const SizedBox(height: 12),
                      Text(st.t('authVerifyTitle'),
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w400)),
                    ],
                  ],
                  if (_step == 2) ...[
                    TextField(
                      controller: _passwordController,
                      obscureText: _obscure,
                      autocorrect: false,
                      decoration: InputDecoration(
                        hintText: st.t('authNewPasswordHint'),
                        labelText: st.t('authNewPassword'),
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
                    TextField(
                      controller: _confirmController,
                      obscureText: _obscure,
                      autocorrect: false,
                      decoration: InputDecoration(
                        hintText: st.t('authConfirmPassword'),
                        labelText: st.t('authConfirmPassword'),
                      ),
                      onSubmitted: (_) => _reset(),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.primaryYellow)),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _busy
                          ? null
                          : (_step == 2 ? _reset : _sendCode),
                      child: Text(_busy
                          ? st.t('authWorking')
                          : _step == 2
                              ? st.t('authResetBtn')
                              : st.t('authSendCode')),
                    ),
                  ),
                  if (_step == 1) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => setState(() => _step = 0),
                        child: Text(st.t('authBackToLogin')),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
