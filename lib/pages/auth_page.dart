// 登录 / 注册页 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.3-1.4).
//
// 注册: 邮箱+密码 -> 成功后进验证码页 (purpose=register), 验证成功回登录.
// 登录: 邮箱+密码; 未验证 403 EMAIL_NOT_VERIFIED 时引导去验证 (含重发码入口).
// 密码只用于当次请求, 绝不保存、不留痕.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'forgot_password_page.dart';
import 'verify_code_page.dart';

class AuthPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final bool startRegister;
  const AuthPage({
    super.key,
    required this.state,
    required this.prefs,
    this.startRegister = false,
  });

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  late bool _isRegister;
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _pendingVerifyEmail;

  @override
  void initState() {
    super.initState();
    _isRegister = widget.startRegister;
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  /// 后端错误码 -> 界面真实文案.
  String _errorText(AuthException e) {
    final st = widget.state;
    if (e.mailNotConfigured) return st.t('authMailNotConfigured');
    if (e.emailTaken) return st.t('authEmailTaken');
    if (e.emailNotVerified) return st.t('authNotVerified');
    if (e.statusCode == 401) return st.t('authLoginFailed');
    if (e.statusCode == 429) {
      return st.t('authTryLater',
          params: {'s': '${e.retryAfterSeconds ?? 60}'});
    }
    return e.message;
  }

  /// 登錄錯誤後附代理路徑提示 (v1.4.4, v1.4.5 備援鏈全列出):
  /// 最近一次請求代理失敗後直連重試過時, 說明直連的錯誤不能掩蓋
  /// 真正的代理失敗 (附整條嘗試鏈). 代理正常 (如密碼錯誤 401)
  /// 時不附加.
  String _withProxyHint(String text) {
    final st = widget.state;
    if (!st.lastProxyFailed) return text;
    final route = st.proxyRouteText();
    return route.isEmpty ? text : '$text\n$route';
  }

  Future<void> _submit() async {
    final st = widget.state;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (email.isEmpty) {
      setState(() => _error = st.t('authEmailRequired'));
      return;
    }
    if (!isValidEmail(email)) {
      setState(() => _error = st.t('authEmailInvalid'));
      return;
    }
    if (password.isEmpty) {
      setState(() => _error = st.t('authPasswordRequired'));
      return;
    }
    if (_isRegister) {
      if (!isValidPassword(password)) {
        setState(() => _error = st.t('authPasswordWeak'));
        return;
      }
      if (_confirmController.text != password) {
        setState(() => _error = st.t('authPasswordMismatch'));
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _pendingVerifyEmail = null;
    });
    try {
      if (_isRegister) {
        final result = await st.register(email, password, widget.prefs);
        if (!mounted) return;
        // 注册成功不直接登录, 必须先验证邮箱.
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VerifyCodePage(
              state: st,
              authApi: st.authApi,
              email: email,
              purpose: 'register',
              initialResendAfter: result.resendAfterSeconds,
              onVerified: (_) async {
                if (!context.mounted) return;
                Navigator.of(context).pop();
                setState(() {
                  _isRegister = false;
                  _notice = st.t('authVerifySuccess');
                });
              },
            ),
          ),
        );
      } else {
        await st.loginWithEmail(email, password, widget.prefs);
        if (!mounted) return;
        Navigator.of(context).pop(true);
      }
    } on AuthException catch (e) {
      if (e.emailNotVerified) {
        setState(() => _pendingVerifyEmail = email);
      }
      setState(() => _error = _withProxyHint(_errorText(e)));
    } catch (e) {
      setState(() => _error = _withProxyHint(e.toString()));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _goVerify(String email) async {
    final st = widget.state;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VerifyCodePage(
          state: st,
          authApi: st.authApi,
          email: email,
          purpose: 'register',
          onVerified: (_) async {
            if (!context.mounted) return;
            Navigator.of(context).pop();
            setState(() => _notice = st.t('authVerifySuccess'));
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('authTitle'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VCard(
              accentTop: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 登录 / 注册切换
                  SegmentedButton<bool>(
                    segments: [
                      ButtonSegment(
                          value: false, label: Text(st.t('authLogin'))),
                      ButtonSegment(
                          value: true, label: Text(st.t('authRegister'))),
                    ],
                    selected: {_isRegister},
                    onSelectionChanged: (s) {
                      setState(() {
                        _isRegister = s.first;
                        _error = null;
                        _notice = null;
                        _pendingVerifyEmail = null;
                      });
                    },
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    decoration: InputDecoration(
                      hintText: st.t('authEmailHint'),
                      labelText: st.t('authEmail'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscure,
                    autocorrect: false,
                    decoration: InputDecoration(
                      hintText: _isRegister
                          ? st.t('authPasswordHint')
                          : st.t('authPassword'),
                      labelText: st.t('authPassword'),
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
                    onSubmitted: (_) => _submit(),
                  ),
                  if (_isRegister) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirmController,
                      obscureText: _obscure,
                      autocorrect: false,
                      decoration: InputDecoration(
                        hintText: st.t('authConfirmPassword'),
                        labelText: st.t('authConfirmPassword'),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                  ],
                  if (_notice != null) ...[
                    const SizedBox(height: 12),
                    Text(_notice!,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.defenseGreen)),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.primaryYellow)),
                  ],
                  if (_pendingVerifyEmail != null) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => _goVerify(_pendingVerifyEmail!),
                        child: Text(st.t('authGoVerify')),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(_busy
                          ? st.t('authWorking')
                          : _isRegister
                              ? st.t('authRegisterBtn')
                              : st.t('authLogin')),
                    ),
                  ),
                  if (!_isRegister) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ForgotPasswordPage(
                                  state: st, prefs: widget.prefs),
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
            // 代理診斷行 (v1.4.4): 偵測到的代理 + 模式 + 啟用狀態,
            // 與設定頁共用, 下次出問題一張截圖就能診斷;
            // 偵測完成後自動更新 (AnimatedBuilder 監聽 AppState).
            AnimatedBuilder(
              animation: st,
              builder: (context, _) {
                final route = st.proxyRouteText();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      st.proxyStatusText(),
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.6,
                        color: AppTheme.textMuted,
                      ),
                    ),
                    if (route.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        route,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.6,
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
