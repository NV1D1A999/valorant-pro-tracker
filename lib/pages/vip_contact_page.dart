// 联系管理员开通 VIP 页 (v1.3, 契约 §2.3).
//
// 联系方式来自 GET /api/v1/contact-methods, 绝不写死; 顺序固定 Discord -> WeChat -> QQ.
// 每行左侧官方 SVG 图标 (统一 28px), 右侧独立「复制」按钮 (真实可用).
// 不生成、不显示任何 Discord 邀请链接.
// 点「提交申请」调 POST /api/v1/orders, 成功显示申请编号 (可复制) 与状态;
// 销售关闭 (vipSalesEnabled=false) 时提交按钮置灰不可点.
// 「我的申请」来自 GET /api/v1/users/me/orders.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/membership.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

class VipContactPage extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  final MembershipPlan plan;
  final MembershipPlansResult plans;
  final HenrikApi? api; // 仅测试注入; 生产用 state.api
  const VipContactPage({
    super.key,
    required this.state,
    required this.prefs,
    required this.plan,
    required this.plans,
    this.api,
  });

  @override
  State<VipContactPage> createState() => _VipContactPageState();
}

class _VipContactPageState extends State<VipContactPage> {
  List<ContactMethod>? _contacts;
  List<VipOrder> _orders = [];
  bool _loading = true;
  String? _error;
  String _paymentMethod = 'alipay';
  final _riotIdController = TextEditingController();
  bool _submitting = false;
  VipOrder? _submittedOrder;
  String? _submitError;

  bool get _salesEnabled => widget.plans.vipSalesEnabled;

  @override
  void initState() {
    super.initState();
    _riotIdController.text = widget.state.lastQueryRiotId ?? '';
    _load();
  }

  @override
  void dispose() {
    _riotIdController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = widget.api ?? widget.state.api;
    final contacts = await api.fetchContactMethods();
    var orders = <VipOrder>[];
    if (widget.state.backendLoggedIn) {
      orders = await api.fetchMyOrders();
    }
    if (!mounted) return;
    setState(() {
      _contacts = contacts;
      _orders = orders;
      _loading = false;
      _error = contacts == null ? widget.state.t('vipLoadFailed') : null;
    });
    api.dispose();
  }

  Future<void> _copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('vipCopied'))),
    );
  }

  Future<void> _submit() async {
    if (!_salesEnabled || _submitting) return;
    if (!widget.state.backendLoggedIn) {
      setState(() => _submitError = widget.state.t('vipNeedLogin'));
      return;
    }
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    final api = widget.api ?? widget.state.api;
    try {
      final order = await api.submitOrder(
        planCode: widget.plan.code,
        paymentMethod: _paymentMethod,
        riotId: _riotIdController.text.trim().isEmpty
            ? null
            : _riotIdController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _submittedOrder = order;
        _orders = [order, ..._orders];
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('vipOrderSubmitted'))),
      );
    } on HenrikException catch (e) {
      if (!mounted) return;
      setState(() {
        // 503 销售关闭等后端真实错误文案直接展示, 不编造.
        _submitError = e.statusCode == 503
            ? widget.state.t('vipSalesClosed')
            : e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitError = e.toString());
    } finally {
      if (mounted) setState(() => _submitting = false);
      api.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('vipContactTitle'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.pagePadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _planSummaryCard(st),
                  const SizedBox(height: 12),
                  if (!_salesEnabled) ...[
                    _salesClosedBanner(st),
                    const SizedBox(height: 12),
                  ],
                  _contactsCard(st),
                  const SizedBox(height: 12),
                  _applyCard(st),
                  const SizedBox(height: 12),
                  _myOrdersCard(st),
                ],
              ),
            ),
    );
  }

  Widget _planSummaryCard(AppState st) {
    return VCard(
      accentTop: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(st.t('vipSelectedPlan'),
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(widget.plan.name,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w500)),
              ),
              Text(widget.plan.priceText, style: AppTheme.num(18, w: FontWeight.w500)),
              const SizedBox(width: 4),
              Text('/ ${st.t('vipPerDays', params: {'days': '${widget.plan.days}'})}',
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary)),
            ],
          ),
          if (widget.plan.recommended) ...[
            const SizedBox(height: 6),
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
        ],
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
      child: Text(
        st.t('vipSalesClosed'),
        style: const TextStyle(
            fontSize: 13, height: 1.5, fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _contactsCard(AppState st) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(st.t('vipContactTitle'),
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          const SizedBox(height: 6),
          Text(
            st.t('vipContactHint'),
            style: const TextStyle(
                fontSize: 12, height: 1.6, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          if (_error != null)
            Text(_error!,
                style: const TextStyle(color: AppTheme.primaryYellow)),
          if (_contacts != null)
            ..._contacts!.map((c) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: _contactRow(st, c),
                )),
        ],
      ),
    );
  }

  Widget _contactRow(AppState st, ContactMethod c) {
    return Row(
      children: [
        // 官方品牌图标, 统一 28x28, 左侧.
        SvgPicture.asset(
          c.iconAsset,
          width: 28,
          height: 28,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(st.t(c.labelKey),
                  style: const TextStyle(
                      fontSize: 12, color: AppTheme.textSecondary)),
              const SizedBox(height: 2),
              Text(c.value,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w500)),
            ],
          ),
        ),
        // 独立复制按钮 (真实可用).
        OutlinedButton.icon(
          key: ValueKey('copy-${c.kind}'),
          onPressed: () => _copy(c.value),
          icon: const Icon(Icons.copy, size: 16),
          label: Text(st.t('vipCopy')),
        ),
      ],
    );
  }

  Widget _applyCard(AppState st) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(st.t('vipSubmitApplication'),
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          const SizedBox(height: 12),
          Text(st.t('vipSelectPayment'),
              style: const TextStyle(
                  fontSize: 13, color: AppTheme.textSecondary)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: Text(st.t('vipPaymentAlipay')),
                selected: _paymentMethod == 'alipay',
                onSelected: (_) =>
                    setState(() => _paymentMethod = 'alipay'),
                selectedColor: AppTheme.ctaRed,
                backgroundColor: AppTheme.bgSecondary,
                labelStyle: TextStyle(
                    color: _paymentMethod == 'alipay'
                        ? Colors.white
                        : AppTheme.textSecondary),
                side: const BorderSide(color: AppTheme.border),
              ),
              ChoiceChip(
                label: Text(st.t('vipPaymentWechat')),
                selected: _paymentMethod == 'wechat',
                onSelected: (_) =>
                    setState(() => _paymentMethod = 'wechat'),
                selectedColor: AppTheme.ctaRed,
                backgroundColor: AppTheme.bgSecondary,
                labelStyle: TextStyle(
                    color: _paymentMethod == 'wechat'
                        ? Colors.white
                        : AppTheme.textSecondary),
                side: const BorderSide(color: AppTheme.border),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _riotIdController,
            autocorrect: false,
            decoration: InputDecoration(hintText: st.t('vipRiotIdHint')),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              // 销售关闭时置灰不可点.
              onPressed: (_salesEnabled && !_submitting) ? _submit : null,
              child: _submitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(st.t('vipSubmitApplication')),
            ),
          ),
          if (_submitError != null) ...[
            const SizedBox(height: 8),
            Text(_submitError!,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.primaryYellow)),
          ],
          if (_submittedOrder != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.defenseGreen.withOpacity(0.1),
                borderRadius: BorderRadius.circular(AppTheme.buttonRadius),
                border: Border.all(
                    color: AppTheme.defenseGreen.withOpacity(0.5)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(st.t('vipApplicationNo'),
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary)),
                        const SizedBox(height: 2),
                        Text(_submittedOrder!.applicationNo,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500)),
                        const SizedBox(height: 4),
                        Text(
                          st.t(_submittedOrder!.statusKey),
                          style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.defenseGreen,
                              fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('copy-application-no'),
                    onPressed: () =>
                        _copy(_submittedOrder!.applicationNo),
                    icon: const Icon(Icons.copy, size: 16),
                    label: Text(st.t('vipCopy')),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _myOrdersCard(AppState st) {
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(st.t('vipMyOrders'),
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          const SizedBox(height: 10),
          if (_orders.isEmpty)
            Text(st.t('vipNoOrders'),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary))
          else
            ..._orders.map((o) {
              final matched = widget.plans.plans
                  .where((p) => p.code == o.planCode)
                  .toList();
              final planName =
                  matched.isEmpty ? null : matched.first.name;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(o.applicationNo,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500)),
                          const SizedBox(height: 2),
                          Text(
                            '${planName ?? o.planCode} · ${o.amountText}',
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      st.t(o.statusKey),
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
