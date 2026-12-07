// 6 位邮箱验证码通用页 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.2-1.3).
//
// 用途 purpose: register | reset | change_email (三者隔离, 注册码不能用于重置).
// 60 秒重发倒计时 (服务端 resendAfterSeconds 为准); 错 5 次码作废须重发.
// 发码失败 503 EMAIL_NOT_CONFIGURED 显示真实文案「邮件服务暂未配置, 请联系管理员」,
// 绝不谎称验证码已发送. 验证码本身绝不写入日志.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 验证码页. 验证成功后调用 [onVerified] (传入用户输入的 code),
/// 由调用方决定下一步 (进登录 / 进新密码页 / 完成改邮箱).
class VerifyCodePage extends StatefulWidget {
  final AppState state;
  final AuthApi authApi;
  final String email;
  final String purpose;
  final int initialResendAfter;
  final Future<void> Function(String code) onVerified;
  const VerifyCodePage({
    super.key,
    required this.state,
    required this.authApi,
    required this.email,
    required this.purpose,
    this.initialResendAfter = 60,
    required this.onVerified,
  });

  @override
  State<VerifyCodePage> createState() => _VerifyCodePageState();
}

class _VerifyCodePageState extends State<VerifyCodePage> {
  final _codeController = TextEditingController();
  Timer? _timer;
  late int _countdown;
  bool _busy = false;
  String? _error;
  int? _attemptsLeft;

  @override
  void initState() {
    super.initState();
    _countdown = resendCountdownSeconds(widget.initialResendAfter);
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    if (_countdown <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _countdown--;
        if (_countdown <= 0) _timer?.cancel();
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  /// 后端错误码 -> 界面真实文案 (不编造、不谎称已发送).
  String _errorText(AuthException e) {
    final st = widget.state;
    if (e.mailNotConfigured) return st.t('authMailNotConfigured');
    if (e.codeWrong) {
      if (e.attemptsLeft != null) {
        return st.t('authCodeWrong',
            params: {'n': '${e.attemptsLeft}'});
      }
      return st.t('authCodeWrongNoCount');
    }
    if (e.codeExpired) return st.t('authCodeExpired');
    if (e.code == 'TOO_MANY_ATTEMPTS') return st.t('authTooManyAttempts');
    if (e.statusCode == 429) {
      return st.t('authTryLater',
          params: {'s': '${e.retryAfterSeconds ?? 60}'});
    }
    return e.message;
  }

  Future<void> _submit() async {
    final code = _codeController.text.trim();
    if (!isValidCode(code)) {
      setState(() => _error = widget.state.t('authCodeInvalid'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await widget.authApi.verifyEmail(widget.email, code,
          purpose: widget.purpose);
      if (!ok) {
        setState(() => _error = widget.state.t('authCodeWrongNoCount'));
        return;
      }
      await widget.onVerified(code);
    } on AuthException catch (e) {
      if (e.attemptsLeft != null) {
        setState(() => _attemptsLeft = e.attemptsLeft);
      }
      setState(() => _error = _errorText(e));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    if (_countdown > 0 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final after = await widget.authApi.resendCode(widget.email,
          purpose: widget.purpose);
      setState(() {
        _countdown = resendCountdownSeconds(after);
        _attemptsLeft = null;
      });
      _startTimer();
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
      appBar: AppBar(title: Text(st.t('authVerifyTitle'))),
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
                    st.t('authVerifyDesc', params: {'email': widget.email}),
                    style: const TextStyle(fontSize: 13, height: 1.6),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _codeController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    autocorrect: false,
                    textAlign: TextAlign.center,
                    style: AppTheme.num(18, w: FontWeight.w500),
                    decoration: InputDecoration(
                      hintText: st.t('authCodeHint'),
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                  if (_attemptsLeft != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      st.t('authCodeWrong',
                          params: {'n': '$_attemptsLeft'}),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.primaryYellow),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: const TextStyle(
                          fontSize: 13, color: AppTheme.primaryYellow),
                    ),
                  ],
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _busy ? null : _submit,
                      child: Text(_busy
                          ? st.t('authWorking')
                          : st.t('authVerifyBtn')),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed:
                          (_countdown > 0 || _busy) ? null : _resend,
                      child: Text(_countdown > 0
                          ? st.t('authResendIn',
                              params: {'s': '$_countdown'})
                          : st.t('authResend')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
