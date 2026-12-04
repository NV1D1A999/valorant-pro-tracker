// 个人中心 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.3-1.4).
//
// 修改绑定邮箱 (三步, 服务端执行):
//   1. 输入新邮箱 -> 向当前邮箱发验证码 (purpose=change_email)
//   2. 输入当前邮箱验证码 -> 验证通过 (10 分钟内有效)
//   3. 向新邮箱发验证码 -> 输入新邮箱验证码 -> 确认修改
// 成功后保留 user id、会员、订单、查询记录, 只换邮箱.
// 设备管理: 列表 (设备名/类型/最近登录/当前设备标识), 可撤销他人设备;
// 撤销当前设备 = 退出登录. 系统公告: GET /api/v1/notices (只展示已发布的).

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/auth_api.dart';
import '../services/auth_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AccountPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const AccountPage({super.key, required this.state, required this.prefs});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _newEmailController = TextEditingController();
  final _currentCodeController = TextEditingController();
  final _newCodeController = TextEditingController();
  int _changeStep = 0; // 0 输入新邮箱, 1 验当前邮箱码, 2 验新邮箱码
  bool _busy = false;
  String? _error;
  String? _changeNotice;
  // Phase 5: 手动刷新配额进行中 / 失败提示.
  bool _quotaBusy = false;
  String? _quotaError;

  List<UserSession>? _sessions;
  String? _sessionsError;
  List<SystemNotice>? _notices;

  @override
  void initState() {
    super.initState();
    _loadSessions();
    _loadNotices();
    // 打开个人中心即拉一次最新剩余次数 (后端统一计算, 客户端只显示).
    _refreshQuota();
  }

  /// 手动刷新配额 (Phase 5): 读后端最新剩余次数; 失败不阻塞页面.
  Future<void> _refreshQuota() async {
    if (_quotaBusy) return;
    setState(() {
      _quotaBusy = true;
      _quotaError = null;
    });
    try {
      await widget.state.fetchQuota();
    } catch (e) {
      if (mounted) setState(() => _quotaError = e.toString());
    } finally {
      if (mounted) setState(() => _quotaBusy = false);
    }
  }

  @override
  void dispose() {
    _newEmailController.dispose();
    _currentCodeController.dispose();
    _newCodeController.dispose();
    super.dispose();
  }

  String _fmtTime(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return iso;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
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
    if (e.code == 'EMAIL_TAKEN') return st.t('changeEmailTaken');
    if (e.statusCode == 429) {
      return st.t('authTryLater',
          params: {'s': '${e.retryAfterSeconds ?? 60}'});
    }
    return e.message;
  }

  Future<void> _loadSessions() async {
    try {
      final list = await widget.state.fetchSessions();
      if (mounted) setState(() => _sessions = list);
    } on AuthException catch (e) {
      if (mounted) setState(() => _sessionsError = _errorText(e));
    } catch (e) {
      if (mounted) setState(() => _sessionsError = e.toString());
    }
  }

  Future<void> _loadNotices() async {
    try {
      final list = await widget.state.fetchNotices();
      if (mounted) setState(() => _notices = list);
    } catch (_) {
      // 公告拉不到不阻塞个人中心: 显示暂无公告.
      if (mounted) setState(() => _notices = []);
    }
  }

  Future<void> _requestChange() async {
    final st = widget.state;
    final newEmail = _newEmailController.text.trim();
    if (!isValidEmail(newEmail)) {
      setState(() => _error = st.t('authEmailInvalid'));
      return;
    }
    if (newEmail.toLowerCase() == (st.currentEmail ?? '').toLowerCase()) {
      setState(() => _error = st.t('changeEmailSame'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.requestEmailChange(newEmail);
      setState(() {
        _changeStep = 1;
        _changeNotice = st.t('changeEmailCodeSentCurrent');
      });
    } on AuthException catch (e) {
      setState(() => _error = _errorText(e));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyCurrent() async {
    final st = widget.state;
    final code = _currentCodeController.text.trim();
    if (!isValidCode(code)) {
      setState(() => _error = st.t('authCodeInvalid'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.verifyCurrentEmail(code);
      setState(() => _changeStep = 2);
      // 当前邮箱验证通过后, 再向新邮箱发码.
      await st.sendNewEmailCode(_newEmailController.text.trim());
      setState(() => _changeNotice = st.t('changeEmailCodeSentNew'));
    } on AuthException catch (e) {
      setState(() => _error = _errorText(e));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmChange() async {
    final st = widget.state;
    final newEmail = _newEmailController.text.trim();
    final code = _newCodeController.text.trim();
    if (!isValidCode(code)) {
      setState(() => _error = st.t('authCodeInvalid'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await st.confirmEmailChange(newEmail, code, widget.prefs);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(st.t('changeEmailSuccess'))),
      );
      setState(() {
        _changeStep = 0;
        _changeNotice = null;
        _newEmailController.clear();
        _currentCodeController.clear();
        _newCodeController.clear();
      });
    } on AuthException catch (e) {
      setState(() => _error = _errorText(e));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(UserSession s) async {
    final st = widget.state;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(st.t('deviceRevoke')),
        content: Text(s.current
            ? st.t('deviceRevokeCurrent')
            : st.t('deviceRevokeConfirm', params: {'name': s.displayName})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(st.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(st.t('deviceRevoke')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final revokedCurrent = await st.revokeSession(s.id, widget.prefs);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(st.t('deviceRevoked'))),
      );
      if (revokedCurrent) {
        Navigator.of(context).pop();
        return;
      }
      await _loadSessions();
    } on AuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_errorText(e))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('accountTitle'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 当前账号
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.t('accountEmail'),
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.textSecondary)),
                  const SizedBox(height: 4),
                  Text(st.currentEmail ?? st.t('noData'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w400)),
                  const SizedBox(height: 8),
                  Text(
                    st.quotaPlan == 'pro'
                        ? st.t('vipProPlan')
                        : st.t('vipFreePlan'),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // 查询次数 (Phase 5): 今日还可查询 X/5 次 (PRO 不限次);
            // 右侧为手动刷新入口. 次数由后端统一计算, 客户端只显示.
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          st.quotaPlan == 'pro'
                              ? st.t('quotaUnlimited')
                              : st.quotaRemaining != null
                                  ? st.t('quotaRemaining', params: {
                                      'remaining': '${st.quotaRemaining}',
                                      'total': '${st.quotaTotal}',
                                    })
                                  : st.t('noData'),
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w400),
                        ),
                      ),
                      IconButton(
                        icon: _quotaBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh, size: 18),
                        tooltip: st.t('refreshQuota'),
                        onPressed: _quotaBusy ? null : _refreshQuota,
                      ),
                    ],
                  ),
                  if (_quotaError != null) ...[
                    const SizedBox(height: 4),
                    Text(_quotaError!,
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.primaryYellow)),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            // 修改绑定邮箱
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.t('changeEmailTitle'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w400)),
                  const SizedBox(height: 12),
                  if (_changeStep == 0) ...[
                    TextField(
                      controller: _newEmailController,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: InputDecoration(
                        hintText: st.t('authEmailHint'),
                        labelText: st.t('changeEmailNewLabel'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _requestChange,
                        child: Text(_busy
                            ? st.t('authWorking')
                            : st.t('changeEmailSendCurrent')),
                      ),
                    ),
                  ],
                  if (_changeStep == 1) ...[
                    Text(st.t('changeEmailStepCurrent'),
                        style: const TextStyle(fontSize: 13, height: 1.6)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _currentCodeController,
                      keyboardType: TextInputType.number,
                      autocorrect: false,
                      maxLength: 6,
                      decoration: InputDecoration(
                        hintText: st.t('authCodeHint'),
                        labelText: st.t('authCodeLabel'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _verifyCurrent,
                        child: Text(_busy
                            ? st.t('authWorking')
                            : st.t('changeEmailVerifyCurrent')),
                      ),
                    ),
                  ],
                  if (_changeStep == 2) ...[
                    Text(st.t('changeEmailStepNew'),
                        style: const TextStyle(fontSize: 13, height: 1.6)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _newCodeController,
                      keyboardType: TextInputType.number,
                      autocorrect: false,
                      maxLength: 6,
                      decoration: InputDecoration(
                        hintText: st.t('authCodeHint'),
                        labelText: st.t('authCodeLabel'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _confirmChange,
                        child: Text(_busy
                            ? st.t('authWorking')
                            : st.t('changeEmailConfirm')),
                      ),
                    ),
                  ],
                  if (_changeNotice != null) ...[
                    const SizedBox(height: 8),
                    Text(_changeNotice!,
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.defenseGreen)),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.primaryYellow)),
                  ],
                  if (_changeStep > 0) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => setState(() {
                        _changeStep = 0;
                        _error = null;
                        _changeNotice = null;
                      }),
                      child: Text(st.t('cancel')),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            // 设备管理
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(st.t('devicesTitle'),
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w400)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh, size: 18),
                        tooltip: st.t('retry'),
                        onPressed: _loadSessions,
                      ),
                    ],
                  ),
                  Text(st.t('devicesDesc'),
                      style: const TextStyle(
                          fontSize: 12,
                          height: 1.6,
                          color: AppTheme.textSecondary)),
                  const SizedBox(height: 8),
                  if (_sessionsError != null)
                    Text(_sessionsError!,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.primaryYellow))
                  else if (_sessions == null)
                    const Center(
                        child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: CircularProgressIndicator(),
                    ))
                  else if (_sessions!.isEmpty)
                    Text(st.t('noData'),
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.textSecondary))
                  else
                    ..._sessions!.map((s) => Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: [
                              Icon(
                                s.deviceType == 'ios'
                                    ? Icons.phone_iphone
                                    : s.deviceType == 'web'
                                        ? Icons.language
                                        : Icons.smartphone,
                                size: 20,
                                color: AppTheme.textSecondary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(s.displayName,
                                              style: const TextStyle(
                                                  fontWeight:
                                                      FontWeight.w400)),
                                        ),
                                        if (s.current)
                                          Container(
                                            padding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppTheme.defenseGreen
                                                  .withOpacity(0.15),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              st.t('deviceCurrent'),
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppTheme
                                                      .defenseGreen),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${s.deviceType} · ${st.t('deviceLastSeen', params: {'time': _fmtTime(s.lastSeenAt)})}',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: () => _revoke(s),
                                child: Text(st.t('deviceRevoke')),
                              ),
                            ],
                          ),
                        )),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // 系统公告
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.t('noticesTitle'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w400)),
                  const SizedBox(height: 8),
                  if (_notices == null)
                    const Center(
                        child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: CircularProgressIndicator(),
                    ))
                  else if (_notices!.isEmpty)
                    Text(st.t('noticesEmpty'),
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.textSecondary))
                  else
                    ..._notices!.map((n) => Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: (n.isMaintenance
                                                  ? AppTheme.primaryYellow
                                                  : n.isWarning
                                                      ? Colors.orange
                                                      : AppTheme.defenseGreen)
                                              .withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      n.level,
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: n.isMaintenance
                                              ? AppTheme.primaryYellow
                                              : n.isWarning
                                                  ? Colors.orange
                                                  : AppTheme.defenseGreen),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(n.title,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w400)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(n.body,
                                  style: const TextStyle(
                                      fontSize: 13,
                                      height: 1.6,
                                      color: AppTheme.textSecondary)),
                              if (n.publishedAt != null) ...[
                                const SizedBox(height: 4),
                                Text(_fmtTime(n.publishedAt),
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppTheme.textMuted)),
                              ],
                            ],
                          ),
                        )),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
