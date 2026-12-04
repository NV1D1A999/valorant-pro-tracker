import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'account_page.dart';
import 'change_password_page.dart';
import 'query_history_page.dart';

/// 账号与安全 (我的页底部列表入口).
/// 修改密码 -> H 阶段空壳页 (ChangePasswordPage, 含 TODO);
/// 修改邮箱 / 设备管理 -> 现有 AccountPage (改邮箱三步流程 + 设备管理).
class AccountSecurityPage extends StatelessWidget {
  final AppState state;
  final SharedPreferences prefs;
  const AccountSecurityPage(
      {super.key, required this.state, required this.prefs});

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(state.t('accountSecurity'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: VCard(
          child: Column(
            children: [
              _row(
                context,
                icon: Icons.lock_outline,
                title: state.t('changePassword'),
                onTap: () => _open(
                    context,
                    ChangePasswordPage(state: state, prefs: prefs)),
              ),
              const Divider(height: 1),
              _row(
                context,
                icon: Icons.email_outlined,
                title: state.t('changeEmailTitle'),
                onTap: () => _open(
                    context,
                    AccountPage(state: state, prefs: prefs)),
              ),
              const Divider(height: 1),
              _row(
                context,
                icon: Icons.devices_outlined,
                title: state.t('devicesTitle'),
                onTap: () => _open(
                    context,
                    AccountPage(state: state, prefs: prefs)),
              ),
              const Divider(height: 1),
              _row(
                context,
                icon: Icons.history_outlined,
                title: state.t('queryHistory'),
                onTap: () => _open(
                    context, QueryHistoryPage(state: state)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context,
      {required IconData icon,
      required String title,
      required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppTheme.primaryYellow),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w400)),
            ),
            const Icon(Icons.chevron_right,
                size: 20, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }
}
