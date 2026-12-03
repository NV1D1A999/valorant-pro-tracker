// v1.3 会员系统 + 自动更新测试 (契约 §2.5).
// 覆盖: 套餐月均/省钱计算、更新检查 JSON 解析 (新版/无新版/强制)、
// SHA-256 校验函数、11 语言新键齐全、复制按钮存在且可用.
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/l10n/strings.dart';
import 'package:valorant_pro_tracker/pages/vip_contact_page.dart';
import 'package:valorant_pro_tracker/pages/vip_page.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/services/membership.dart';
import 'package:valorant_pro_tracker/services/update_checker.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/widgets/update_dialog.dart';

const _plansJson = {
  'plans': [
    {
      'code': 'monthly',
      'name': 'PRO VIP 月度会员',
      'priceCents': 2990,
      'days': 30,
      'recommended': false,
      'enabled': true,
    },
    {
      'code': 'yearly',
      'name': 'PRO VIP 年度会员',
      'priceCents': 26990,
      'days': 365,
      'recommended': true,
      'enabled': true,
    },
  ],
  'vipSalesEnabled': false,
};

const _contactsJson = {
  'contacts': [
    {'kind': 'discord', 'value': 'NV1D1A999'},
    {'kind': 'wechat', 'value': '343322736'},
    {'kind': 'qq', 'value': '343322736'},
  ],
  'vipSalesEnabled': false,
};

const _membershipJson = {
  'plan': 'free',
  'queriesUsedToday': 1,
  'queriesRemainingToday': 4,
  'dailyLimit': 5,
  'expiresAt': null,
  'daysRemaining': 0,
  'suspended': false,
  'remind3Days': false,
  'remind1Day': false,
};

/// Mock JSON 响应 (必须用 Response.bytes + utf-8 头: http.Response(String)
/// 会把非 ASCII 体按 latin1 解码, 中文会乱码导致 jsonDecode 失败.
/// 真实服务端返回 application/json; charset=utf-8, 生产代码不受影响.
http.Response jsonResponse(Object body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

MockClient _mockClient() {
  return MockClient((http.Request req) async {
    final path = req.url.path;
    if (path.endsWith('/api/v1/membership-plans')) {
      return jsonResponse(_plansJson);
    }
    if (path.endsWith('/api/v1/contact-methods')) {
      return jsonResponse(_contactsJson);
    }
    if (path.endsWith('/api/v1/users/me/membership')) {
      return jsonResponse(_membershipJson);
    }
    if (path.endsWith('/api/v1/users/me/orders')) {
      return jsonResponse({'orders': []});
    }
    return http.Response('not found', 404);
  });
}

HenrikApi _mockApi() => HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://example.com',
      backendToken: 'test-token',
      client: _mockClient(),
    );

Future<AppState> _mockState() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  state.backendBaseUrl = 'https://example.com';
  state.backendToken = 'test-token';
  await state.load(prefs);
  // load() 会覆盖上面直接赋的值 (prefs 为空), 重新赋一次.
  state.backendBaseUrl = 'https://example.com';
  state.backendToken = 'test-token';
  return state;
}

void main() {
  // flutter_test 默认不处理 SystemChannels.platform 调用, Clipboard.setData
  // 会永远挂起; 这里 mock 成空返回 (真机上 Clipboard 本来就会正常完成).
  // 系統代理 MethodChannel (v1.4.3) 同理: AppState.load() 的 refreshInto
  // 會永遠掛起, 連同 2 秒超時 Timer 一起讓測試失敗; mock 成空返回 (無代理).
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform, (_) async => null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'),
            (_) async => null);
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'), null);
  });

  group('套餐价格计算 (服务端价格实时算, 不写死)', () {
    test('月均 = 年价/12: 26990 分 -> ¥22.49', () {
      expect(monthlyAverageYuan(26990).toStringAsFixed(2), '22.49');
    });

    test('省钱 = 月价*12-年价: 2990*12-26990 = 8890 分 -> ¥88.90', () {
      expect(yearlySavingsYuan(2990, 26990).toStringAsFixed(2), '88.90');
    });

    test('formatCents: 2990 -> ¥29.90, 26990 -> ¥269.90', () {
      expect(formatCents(2990), '¥29.90');
      expect(formatCents(26990), '¥269.90');
    });

    test('套餐解析与月均/省钱文案来自服务端价格', () {
      final result = MembershipPlansResult.fromJson(_plansJson);
      expect(result.plans.length, 2);
      expect(result.monthly!.priceCents, 2990);
      expect(result.monthly!.days, 30);
      expect(result.yearly!.priceCents, 26990);
      expect(result.yearly!.days, 365);
      expect(result.yearly!.recommended, true);
      expect(result.vipSalesEnabled, false);
      expect(result.yearlyMonthlyAverageText, '¥22.49');
      expect(result.yearlySavingsText, '¥88.90');
    });

    test('30/365 天按语言渲染: 简中 30 天/365 天, 英文 30 days/365 days', () {
      String render(String locale, int days) =>
          kStrings[locale]!['vipPerDays']!.replaceAll('{days}', '$days');
      expect(render('zh-Hans', 30), '30 天');
      expect(render('zh-Hans', 365), '365 天');
      expect(render('en', 30), '30 days');
      expect(render('en', 365), '365 days');
    });

    test('统一价格格式: 所有金额一律 ¥ 在前, 两位小数, 不含 元/CNY/尾随 ¥', () {
      final prices = <String>[
        formatCents(2990),
        formatCents(26990),
        MembershipPlansResult.fromJson(_plansJson).yearlyMonthlyAverageText!,
        MembershipPlansResult.fromJson(_plansJson).yearlySavingsText!,
        MembershipPlansResult.fromJson(_plansJson).monthly!.priceText,
        MembershipPlansResult.fromJson(_plansJson).yearly!.priceText,
        VipOrder.fromJson({
          'order': {
            'id': '1',
            'applicationNo': 'VIP-20261203-ABCDEF',
            'planCode': 'yearly',
            'amountCents': 26990,
            'status': 'pending_review',
            'createdAt': '2026-12-03T12:00:00Z',
          }
        }).amountText,
      ];
      for (final p in prices) {
        expect(p, matches(RegExp(r'^¥\d+\.\d{2}$')), reason: p);
        expect(p.contains('元'), false, reason: p);
        expect(p.contains('CNY'), false, reason: p);
      }
      expect(formatCents(2990), '¥29.90');
      expect(formatCents(26990), '¥269.90');
    });
  });

  group('联系方式', () {
    test('顺序固定 Discord -> WeChat -> QQ (服务端乱序也纠正)', () {
      final shuffled = sortContacts([
        const ContactMethod(kind: 'qq', value: '343322736'),
        const ContactMethod(kind: 'discord', value: 'NV1D1A999'),
        const ContactMethod(kind: 'wechat', value: '343322736'),
      ]);
      expect(shuffled.map((c) => c.kind).toList(),
          ['discord', 'wechat', 'qq']);
    });

    test('官方图标路径按 kind 映射', () {
      expect(const ContactMethod(kind: 'discord', value: 'x').iconAsset,
          'assets/icons/discord.svg');
      expect(const ContactMethod(kind: 'wechat', value: 'x').iconAsset,
          'assets/icons/wechat.svg');
      expect(const ContactMethod(kind: 'qq', value: 'x').iconAsset,
          'assets/icons/qq.svg');
    });
  });

  group('订单状态', () {
    test('四种状态映射到 l10n key', () {
      VipOrder o(String status) => VipOrder(
          id: '1',
          applicationNo: 'VIP-20261203-ABCDEF',
          planCode: 'monthly',
          amountCents: 2990,
          status: status);
      expect(o('pending_review').statusKey, 'vipStatusPending');
      expect(o('needs_verification').statusKey, 'vipStatusVerifying');
      expect(o('approved').statusKey, 'vipStatusApproved');
      expect(o('rejected').statusKey, 'vipStatusRejected');
    });

    test('申请编号格式 VIP-YYYYMMDD-XXXXXX', () {
      final o = VipOrder.fromJson({
        'order': {
          'id': '1',
          'applicationNo': 'VIP-20261203-ABCDEF',
          'planCode': 'yearly',
          'amountCents': 26990,
          'status': 'pending_review',
          'createdAt': '2026-12-03T12:00:00Z',
        }
      });
      expect(
          RegExp(r'^VIP-\d{8}-[A-Z0-9]{6}$').hasMatch(o.applicationNo), true);
      expect(o.amountText, '¥269.90');
    });
  });

  group('更新检查 JSON 解析', () {
    test('有新版: 解析全部字段', () {
      final info = UpdateInfo.fromJson({
        'updateAvailable': true,
        'appId': 'tracker',
        'versionName': '1.3.0',
        'buildNumber': 4,
        'minSupportedBuild': 3,
        'latestVersion': '1.3.0',
        'forceUpdate': false,
        'updateNotes': '新增会员系统',
        'downloadUrl': 'https://example.com/app.apk',
        'fileSize': 22649241,
        'sha256': 'a' * 64,
        'publishedAt': '2026-12-03T12:00:00Z',
      });
      expect(info.updateAvailable, true);
      expect(info.latestVersion, '1.3.0');
      expect(info.buildNumber, 4);
      expect(info.fileSizeText, '21.6 MB');
      expect(info.canDownload, true);
    });

    test('无新版: updateAvailable=false, 其余为 null', () {
      final info = UpdateInfo.fromJson({
        'updateAvailable': false,
        'appId': 'tracker',
        'versionName': null,
        'buildNumber': null,
        'minSupportedBuild': null,
        'latestVersion': null,
        'forceUpdate': false,
        'updateNotes': null,
        'downloadUrl': null,
        'fileSize': null,
        'sha256': null,
        'publishedAt': null,
      });
      expect(info.updateAvailable, false);
      expect(info.canDownload, false);
    });

    test('强制更新: forceUpdate=true (服务端按 minSupportedBuild 算出)', () {
      final info = UpdateInfo.fromJson({
        'updateAvailable': true,
        'appId': 'tracker',
        'versionName': '1.4.0',
        'buildNumber': 5,
        'minSupportedBuild': 5,
        'latestVersion': '1.4.0',
        'forceUpdate': true,
        'updateNotes': '安全更新',
        'downloadUrl': 'https://example.com/app.apk',
        'fileSize': 22000000,
        'sha256': 'b' * 64,
        'publishedAt': '2026-12-03T12:00:00Z',
      });
      expect(info.forceUpdate, true);
      expect(info.canDownload, true);
    });

    test('不可下载: 非 https 地址或 sha256 非法时拒绝', () {
      final badUrl = UpdateInfo.fromJson({
        'updateAvailable': true,
        'appId': 'tracker',
        'versionName': '1.3.0',
        'buildNumber': 4,
        'latestVersion': '1.3.0',
        'forceUpdate': false,
        'downloadUrl': 'http://example.com/app.apk',
        'fileSize': 100,
        'sha256': 'a' * 64,
      });
      expect(badUrl.canDownload, false);
      final badSha = UpdateInfo.fromJson({
        'updateAvailable': true,
        'appId': 'tracker',
        'versionName': '1.3.0',
        'buildNumber': 4,
        'latestVersion': '1.3.0',
        'forceUpdate': false,
        'downloadUrl': 'https://example.com/app.apk',
        'fileSize': 100,
        'sha256': 'not-a-sha256',
      });
      expect(badSha.canDownload, false);
    });

    test('check() 无新版返回 null (不打扰)', () async {
      final checker = UpdateChecker(
        backendBaseUrl: 'https://example.com',
        client: MockClient((_) async =>
            jsonResponse({'updateAvailable': false, 'appId': 'tracker'})),
      );
      expect(await checker.check(buildNumber: 4), isNull);
      checker.dispose();
    });

    test('check() 网络失败返回 null (静默跳过)', () async {
      final checker = UpdateChecker(
        backendBaseUrl: 'https://example.com',
        client: MockClient((_) async => throw Exception('boom')),
      );
      expect(await checker.check(buildNumber: 4), isNull);
      checker.dispose();
    });

    test('check() 有新版返回 UpdateInfo', () async {
      final checker = UpdateChecker(
        backendBaseUrl: 'https://example.com',
        client: MockClient((req) async {
          expect(req.url.queryParameters['appId'], 'tracker');
          expect(req.url.queryParameters['buildNumber'], '3');
          expect(req.url.queryParameters['platform'], 'android');
          return jsonResponse({
            'updateAvailable': true,
            'appId': 'tracker',
            'versionName': '1.3.0',
            'buildNumber': 4,
            'minSupportedBuild': 3,
            'latestVersion': '1.3.0',
            'forceUpdate': false,
            'updateNotes': '新增会员系统',
            'downloadUrl': 'https://example.com/app.apk',
            'fileSize': 22649241,
            'sha256': 'c' * 64,
            'publishedAt': '2026-12-03T12:00:00Z',
          });
        }),
      );
      final info = await checker.check(buildNumber: 3, platform: 'android');
      expect(info, isNotNull);
      expect(info!.latestVersion, '1.3.0');
      checker.dispose();
    });
  });

  group('SHA-256 校验', () {
    test('已知向量: sha256("abc")', () {
      expect(
          sha256Hex([0x61, 0x62, 0x63]),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    });

    test('sha256 格式校验: 64 位 hex 才合法', () {
      expect(isValidSha256('a' * 64), true);
      expect(isValidSha256('A' * 64), true);
      expect(isValidSha256('z' * 64), false);
      expect(isValidSha256('abc'), false);
    });

    test('文件大小格式化', () {
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(1536), '1.5 KB');
      expect(formatFileSize(22649241), '21.6 MB');
    });
  });

  group('会员详情解析', () {
    test('fetchMembership 扩展字段: 到期提醒/暂停/剩余天数', () {
      final q = MembershipQuota.fromJson({
        'plan': 'pro',
        'queriesUsedToday': 0,
        'queriesRemainingToday': null,
        'dailyLimit': 5,
        'expiresAt': '2027-01-02T00:00:00Z',
        'daysRemaining': 2,
        'suspended': false,
        'remind3Days': true,
        'remind1Day': false,
      });
      expect(q.isProActive, true);
      expect(q.daysRemaining, 2);
      expect(q.remind3Days, true);
      expect(q.remind1Day, false);
      expect(q.expiresAt?.year, 2027);
    });

    test('暂停中的 PRO 视为免费', () {
      final q = MembershipQuota.fromJson({
        'plan': 'pro',
        'queriesUsedToday': 0,
        'dailyLimit': 5,
        'suspended': true,
        'daysRemaining': 10,
      });
      expect(q.isProActive, false);
    });
  });

  group('l10n: 11 个语言新键齐全', () {
    test('每个语言都含有全部 v1.3 新键 (不靠英文 fallback 凑数)', () {
      const newKeys = [
        'vipTitle',
        'vipCurrentPlan',
        'vipFreePlan',
        'vipProPlan',
        'vipExpiresAt',
        'vipDaysRemaining',
        'vipExpired',
        'vipSuspended',
        'vipRemind3Days',
        'vipRemind1Day',
        'vipSalesClosed',
        'vipRecommended',
        'vipAvgMonthly',
        'vipSaveYearly',
        'vipPerDays',
        'vipBenefits',
        'vipBenefit1',
        'vipBenefit2',
        'vipBenefit3',
        'vipBenefit4',
        'vipBenefit5',
        'vipBenefit6',
        'vipDataNote',
        'vipDataFootnote',
        'vipChoosePlan',
        'vipContactTitle',
        'vipContactHint',
        'vipCopy',
        'vipCopied',
        'vipSubmitApplication',
        'vipMyOrders',
        'vipApplicationNo',
        'vipStatusPending',
        'vipStatusVerifying',
        'vipStatusApproved',
        'vipStatusRejected',
        'vipOrderSubmitted',
        'vipSelectPayment',
        'vipPaymentAlipay',
        'vipPaymentWechat',
        'vipRiotIdHint',
        'vipNeedLogin',
        'vipNeedBackend',
        'vipLoadFailed',
        'vipNoPlans',
        'vipNoOrders',
        'vipSelectedPlan',
        'contactDiscord',
        'contactWechat',
        'contactQq',
        'updateTitle',
        'updateCurrent',
        'updateLatest',
        'updateNotes',
        'updateSize',
        'updateForce',
        'updateNow',
        'updateLater',
        'updateGoStore',
        'updateDownloading',
        'updateDownloadFailed',
        'updateVerifyFailed',
        'updateRetry',
        'updateCancelDownload',
        'updateCancelled',
        'updateBannerWeb',
        'updateBannerForce',
        'updateRefresh',
        'updateGoUpdate',
        'updateInstallReady',
      ];
      for (final code in SupportedLocales.codes) {
        for (final key in newKeys) {
          expect(kStrings[code]!.containsKey(key), true,
              reason: '$code 缺少 $key');
          expect(kStrings[code]![key]!.isNotEmpty, true);
        }
      }
    });
  });

  testWidgets('会员页显示服务端价格与年卡推荐/月均/省钱',
      (tester) async {
    final state = await _mockState();
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        home: VipPage(state: state, prefs: prefs, api: _mockApi()),
      ),
    );
    await tester.pumpAndSettle();
    // 价格来自服务端 JSON (2990/26990), 不是写死的文案.
    expect(find.text('¥29.90'), findsOneWidget);
    expect(find.text('¥269.90'), findsOneWidget);
    expect(find.text('推荐'), findsOneWidget);
    // 月均/省钱由服务端价格实时算出.
    expect(find.textContaining('¥22.49'), findsOneWidget);
    expect(find.textContaining('¥88.90'), findsOneWidget);
    // 销售关闭横幅可见.
    expect(find.textContaining('暂未开放'), findsOneWidget);
  });

  testWidgets('联系管理员页: 三个联系方式顺序固定, 复制按钮真实可用',
      (tester) async {
    final state = await _mockState();
    final prefs = await SharedPreferences.getInstance();
    final plans = MembershipPlansResult.fromJson(_plansJson);
    await tester.pumpWidget(
      MaterialApp(
        home: VipContactPage(
          state: state,
          prefs: prefs,
          plan: plans.monthly!,
          plans: plans,
          api: _mockApi(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 三个联系方式都出现, 顺序 Discord -> WeChat -> QQ.
    final discord = tester
        .getTopLeft(find.text('NV1D1A999').first)
        .dy;
    final qq =
        tester.getTopLeft(find.text('343322736').last).dy;
    expect(discord < qq, true);
    // 三个独立复制按钮存在.
    expect(find.byKey(const ValueKey('copy-discord')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-wechat')), findsOneWidget);
    expect(find.byKey(const ValueKey('copy-qq')), findsOneWidget);
    // 点复制 -> SnackBar「已复制」.
    // Clipboard.setData 是异步的: 第一帧跑 onPressed, 第二帧 SnackBar 出现.
    await tester.tap(find.byKey(const ValueKey('copy-discord')));
    await tester.pump();
    await tester.pump();
    expect(find.text('已复制'), findsOneWidget);
    // 销售关闭时提交按钮置灰不可点.
    final submit = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, '提交申请'));
    expect(submit.onPressed, isNull);
  });

  testWidgets('更新弹窗显示当前/最新版本、内容与大小',
      (tester) async {
    final info = UpdateInfo.fromJson({
      'updateAvailable': true,
      'appId': 'tracker',
      'versionName': '1.3.0',
      'buildNumber': 4,
      'minSupportedBuild': 3,
      'latestVersion': '1.3.0',
      'forceUpdate': false,
      'updateNotes': '新增会员系统与自动更新',
      'downloadUrl': 'https://example.com/app.apk',
      'fileSize': 22649241,
      'sha256': 'd' * 64,
      'publishedAt': '2026-12-03T12:00:00Z',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showUpdateDialog(
              context: context,
              info: info,
              currentVersion: '1.2.0',
              currentBuildNumber: 3,
              checker: UpdateChecker(
                  backendBaseUrl: 'https://example.com'),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('1.2.0'), findsOneWidget);
    expect(find.text('1.3.0'), findsWidgets);
    expect(find.text('新增会员系统与自动更新'), findsOneWidget);
    expect(find.text('21.6 MB'), findsOneWidget);
    expect(find.text('稍后再说'), findsOneWidget);
  });
}
