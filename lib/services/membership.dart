// 会员系统数据模型 (v1.3, 契约 API_CONTRACT_MEMBERSHIP_UPDATE.md §1.3-1.4).
//
// 所有价格、有效期、联系方式一律来自后端, 客户端绝不写死.
// 套餐月均价与省钱金额用服务端价格实时算, 不写死 ¥22.49 / ¥88.90.

/// 格式化分 -> 元 (保留两位小数, 如 2990 -> '¥29.90').
/// 金额一律以服务端返回的 priceCents 为准, 客户端只做展示换算.
String formatCents(int cents) => '¥${(cents / 100).toStringAsFixed(2)}';

/// 年卡平均每月价格 (元, 保留两位小数): 年价 / 12.
/// 例: 26990 分 -> 2249.166... 分 -> ¥22.49.
double monthlyAverageYuan(int yearlyPriceCents) =>
    yearlyPriceCents / 12 / 100;

/// 年卡相比连续买 12 个月月卡节省的金额 (元, 保留两位小数):
/// 月价 * 12 - 年价. 例: 2990*12 - 26990 = 8890 分 -> ¥88.90.
double yearlySavingsYuan(int monthlyPriceCents, int yearlyPriceCents) =>
    (monthlyPriceCents * 12 - yearlyPriceCents) / 100;

/// 会员套餐 (GET /api/v1/membership-plans).
class MembershipPlan {
  final String code; // 'monthly' | 'yearly'
  final String name;
  final int priceCents;
  final int days;
  final bool recommended;
  final bool enabled;
  const MembershipPlan({
    required this.code,
    required this.name,
    required this.priceCents,
    required this.days,
    required this.recommended,
    required this.enabled,
  });

  factory MembershipPlan.fromJson(Map<String, dynamic> j) => MembershipPlan(
        code: (j['code'] as String?) ?? '',
        name: (j['name'] as String?) ?? '',
        priceCents: (j['priceCents'] as num?)?.toInt() ?? 0,
        days: (j['days'] as num?)?.toInt() ?? 0,
        recommended: j['recommended'] == true,
        enabled: j['enabled'] != false,
      );

  bool get isMonthly => code == 'monthly';
  bool get isYearly => code == 'yearly';

  /// 展示价, 如 '¥29.90'.
  String get priceText => formatCents(priceCents);

  // 有效期不在模型里拼文案: 各语言由 l10n 键 vipPerDays 渲染
  // (如简中 '30 天'、英文 '30 days'), 避免硬编码中文 '天'.
  // 调用方: vip_page / vip_contact_page 用 st.t('vipPerDays') 拼接.
}

/// 套餐列表响应 (GET /api/v1/membership-plans).
class MembershipPlansResult {
  final List<MembershipPlan> plans;
  final bool vipSalesEnabled;
  const MembershipPlansResult({
    required this.plans,
    required this.vipSalesEnabled,
  });

  factory MembershipPlansResult.fromJson(Map<String, dynamic> j) {
    final raw = j['plans'] as List<dynamic>? ?? [];
    return MembershipPlansResult(
      plans: raw
          .map((e) => MembershipPlan.fromJson(e as Map<String, dynamic>))
          .toList(),
      vipSalesEnabled: j['vipSalesEnabled'] == true,
    );
  }

  MembershipPlan? get monthly {
    final found = plans.where((p) => p.isMonthly).toList();
    return found.isEmpty ? null : found.first;
  }

  MembershipPlan? get yearly {
    final found = plans.where((p) => p.isYearly).toList();
    return found.isEmpty ? null : found.first;
  }

  /// 年卡平均每月约 ¥x.xx (用服务端价格实时算).
  String? get yearlyMonthlyAverageText {
    final y = yearly;
    if (y == null) return null;
    return '¥${monthlyAverageYuan(y.priceCents).toStringAsFixed(2)}';
  }

  /// 年卡相比月卡连买 12 个月省 ¥x.xx (用服务端价格实时算).
  String? get yearlySavingsText {
    final m = monthly;
    final y = yearly;
    if (m == null || y == null) return null;
    return '¥${yearlySavingsYuan(m.priceCents, y.priceCents).toStringAsFixed(2)}';
  }
}

/// 联系方式 (GET /api/v1/contact-methods).
/// 顺序固定 discord -> wechat -> qq (服务端返回顺序为准, 客户端再按此排一次).
class ContactMethod {
  final String kind; // 'discord' | 'wechat' | 'qq'
  final String value;
  const ContactMethod({required this.kind, required this.value});

  factory ContactMethod.fromJson(Map<String, dynamic> j) => ContactMethod(
        kind: (j['kind'] as String?) ?? '',
        value: (j['value'] as String?) ?? '',
      );

  /// 官方品牌图标 (assets/icons/, Simple Icons CC0, 已就位).
  String get iconAsset {
    switch (kind) {
      case 'wechat':
        return 'assets/icons/wechat.svg';
      case 'qq':
        return 'assets/icons/qq.svg';
      case 'discord':
      default:
        return 'assets/icons/discord.svg';
    }
  }

  /// 展示名 (l10n key 由调用方按 kind 取 contactDiscord/contactWechat/contactQq).
  String get labelKey {
    switch (kind) {
      case 'wechat':
        return 'contactWechat';
      case 'qq':
        return 'contactQq';
      case 'discord':
      default:
        return 'contactDiscord';
    }
  }
}

const List<String> kContactKindOrder = ['discord', 'wechat', 'qq'];

/// 联系方式响应: 按 discord -> wechat -> qq 固定顺序排列.
List<ContactMethod> sortContacts(List<ContactMethod> contacts) {
  final sorted = List<ContactMethod>.from(contacts);
  sorted.sort((a, b) => kContactKindOrder
      .indexOf(a.kind)
      .compareTo(kContactKindOrder.indexOf(b.kind)));
  return sorted;
}

/// 会员申请 (POST /api/v1/orders 返回 + GET /api/v1/users/me/orders).
/// 状态: pending_review 待处理 / needs_verification 待核实 / approved 已开通 / rejected 已拒绝.
class VipOrder {
  final String id;
  final String applicationNo; // VIP-YYYYMMDD-XXXXXX, 唯一
  final String planCode; // 'monthly' | 'yearly'
  final int amountCents;
  final String status;
  final String? createdAt;
  const VipOrder({
    required this.id,
    required this.applicationNo,
    required this.planCode,
    required this.amountCents,
    required this.status,
    this.createdAt,
  });

  factory VipOrder.fromJson(Map<String, dynamic> j) {
    // POST /orders 成功返回 { order: {...} }, 列表返回直接是订单对象.
    final o = (j['order'] as Map<String, dynamic>?) ?? j;
    return VipOrder(
      id: (o['id'] ?? '').toString(),
      applicationNo: (o['applicationNo'] as String?) ?? '',
      planCode: (o['planCode'] as String?) ?? '',
      amountCents: (o['amountCents'] as num?)?.toInt() ?? 0,
      status: (o['status'] as String?) ?? '',
      createdAt: o['createdAt'] as String?,
    );
  }

  /// 状态对应的 l10n key.
  String get statusKey {
    switch (status) {
      case 'needs_verification':
        return 'vipStatusVerifying';
      case 'approved':
        return 'vipStatusApproved';
      case 'rejected':
        return 'vipStatusRejected';
      case 'pending_review':
      default:
        return 'vipStatusPending';
    }
  }

  String get amountText => formatCents(amountCents);
}

/// 校验 SHA-256 字符串格式 (64 位 hex), 用于更新发布表单与客户端比对前置检查.
bool isValidSha256(String value) =>
    RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value.trim());
