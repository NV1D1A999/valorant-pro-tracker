// 会员页 (v1.3, 契约 §2.2): 高级电竞暗黑风, 与现有深色主题一致.
//
// 套餐价格/有效期一律来自 GET /api/v1/membership-plans, 绝不写死.
// 年卡「平均每月约 ¥22.49」「省 ¥88.90」用服务端价格实时算 (月均=年价/12,
// 省钱=月价*12-年价), 不是写死的文案.
// 销售关闭 (vipSalesEnabled=false) 时横幅提示, 提交按钮置灰, 但套餐/权益/
// 联系方式仍可查看. 权益中数据源不支持的功能不得显示为已实现.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/membership.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'vip_contact_page.dart';

class VipPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final HenrikApi? api; // 仅测试注入; 生产用 state.api
  const VipPage({super.key, required this.state, required this.prefs, this.api});

  @override
  State<VipPage> createState() => _VipPageState();
}

class _VipPageState extends State<VipPage> {
  MembershipPlansResult? _plans;
  MembershipQuota? _membership;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = widget.api ?? widget.state.api;
    final plans = await api.fetchMembershipPlans();
    MembershipQuota? membership;
    if (widget.state.backendLoggedIn) {
      membership = await api.fetchMembership();
    }
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _membership = membership;
      _loading = false;
      _error = plans == null ? widget.state.t('vipLoadFailed') : null;
    });
    api.dispose();
  }

  String _dateText(DateTime? d) {
    if (d == null) return widget.state.t('noData');
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('vipTitle'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.pagePadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _statusCard(st),
                  const SizedBox(height: 12),
                  if (_plans != null && !_plans!.vipSalesEnabled)
                    _salesClosedBanner(st),
                  if (_plans != null && !_plans!.vipSalesEnabled)
                    const SizedBox(height: 12),
                  if (_error != null) ...[
                    Text(_error!,
                        style: const TextStyle(color: AppTheme.primaryYellow)),
                    const SizedBox(height: 12),
                  ],
                  if (_plans != null) ...[
                    ..._plans!.plans.map((p) => Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _planCard(st, p),
                        )),
                    const SizedBox(height: 4),
                    _benefitsCard(st),
                  ] else
                    VCard(
                      child: Text(st.t('vipNoPlans'),
                          style: const TextStyle(
                              color: AppTheme.textSecondary)),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _salesClosedBanner(AppState st) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.primaryYellow.withOpacity(0.12),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppTheme.primaryYellow.withOpacity(0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.pause_circle_outline,
              color: AppTheme.primaryYellow, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              st.t('vipSalesClosed'),
              style: const TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusCard(AppState st) {
    final m = _membership;
    final isPro = m?.isProActive ?? false;
    final planLabel = m == null
        ? st.t('noData')
        : isPro
            ? st.t('vipProPlan')
            : st.t('vipFreePlan');
    return VCard(
      accentTop: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.diamond_outlined,
                  color: AppTheme.primaryYellow, size: 20),
              const SizedBox(width: 8),
              Text(st.t('vipCurrentPlan'),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w500)),
              const Spacer(),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (isPro
                          ? AppTheme.defenseGreen
                          : AppTheme.textSecondary)
                      .withOpacity(0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                      color: isPro
                          ? AppTheme.defenseGreen
                          : AppTheme.textSecondary),
                ),
                child: Text(
                  planLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isPro
                        ? AppTheme.defenseGreen
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _statusRow(st.t('vipExpiresAt'),
              m == null ? st.t('noData') : _dateText(m.expiresAt)),
          _statusRow(
              st.t('vipDaysRemaining'),
              m == null
                  ? st.t('noData')
                  : (m.daysRemaining <= 0 && m.plan == 'pro'
                      ? st.t('vipExpired')
                      : '${m.daysRemaining}')),
          if (m?.suspended == true) ...[
            const SizedBox(height: 8),
            Text(st.t('vipSuspended'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.primaryYellow)),
          ],
          if (m?.remind1Day == true) ...[
            const SizedBox(height: 8),
            _remindLine(Icons.warning_amber, st.t('vipRemind1Day')),
          ] else if (m?.remind3Days == true) ...[
            const SizedBox(height: 8),
            _remindLine(Icons.warning_amber, st.t('vipRemind3Days')),
          ],
          if (m == null && !st.backendLoggedIn) ...[
            const SizedBox(height: 8),
            Text(st.t('vipNeedLogin'),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
          ],
        ],
      ),
    );
  }

  Widget _remindLine(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppTheme.primaryYellow),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.primaryYellow,
                  fontWeight: FontWeight.w500)),
        ),
      ],
    );
  }

  Widget _statusRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
          Expanded(
            child: Text(value,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Widget _planCard(AppState st, MembershipPlan plan) {
    final isYearly = plan.isYearly;
    final avg = isYearly ? _plans!.yearlyMonthlyAverageText : null;
    final save = isYearly ? _plans!.yearlySavingsText : null;
    return VCard(
      accentTop: isYearly,
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => VipContactPage(
              state: widget.state,
              prefs: widget.prefs,
              plan: plan,
              plans: _plans!,
              api: widget.api,
            ),
          ),
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  plan.name.isEmpty ? plan.code : plan.name,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w500),
                ),
              ),
              if (plan.recommended)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryYellow,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    st.t('vipRecommended'),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(plan.priceText, style: AppTheme.num(18, w: FontWeight.w500)),
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '/ ${st.t('vipPerDays', params: {'days': '${plan.days}'})}',
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.textSecondary),
                ),
              ),
            ],
          ),
          if (avg != null) ...[
            const SizedBox(height: 6),
            Text(
              st.t('vipAvgMonthly', params: {'price': avg}),
              style: const TextStyle(
                  fontSize: 13, color: AppTheme.textSecondary),
            ),
          ],
          if (save != null) ...[
            const SizedBox(height: 2),
            Text(
              st.t('vipSaveYearly', params: {'amount': save}),
              style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.defenseGreen,
                  fontWeight: FontWeight.w500),
            ),
          ],
          const SizedBox(height: 10),
          Text(
            st.t('vipChoosePlan'),
            style:
                const TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _benefitsCard(AppState st) {
    // 权益 5/6 (完整比赛详情、逐回合分析) 标注「以真实数据源支持为准」;
    // 脚注明确: 不支持的内容显示「暂无数据」, 不伪装成已实现.
    const benefitKeys = [
      'vipBenefit1',
      'vipBenefit2',
      'vipBenefit3',
      'vipBenefit4',
      'vipBenefit5',
      'vipBenefit6',
    ];
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(st.t('vipBenefits'),
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          const SizedBox(height: 10),
          ...benefitKeys.asMap().entries.map((e) {
            final needsDataNote = e.key >= 4; // 权益 5、6
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.check_circle,
                      size: 18, color: AppTheme.defenseGreen),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(st.t(e.value),
                            style: const TextStyle(
                                fontSize: 13, height: 1.5)),
                        if (needsDataNote)
                          Text(
                            st.t('vipDataNote'),
                            style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.textMuted),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          Text(
            st.t('vipDataFootnote'),
            style: const TextStyle(
                fontSize: 11, height: 1.6, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }
}
