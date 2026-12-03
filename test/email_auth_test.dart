// 邮箱认证 + 设备管理 + 公告 + ACS 图表测试 (v1.4).
//
// 覆盖: 邮箱/密码/验证码纯校验、设备头组装、AuthApi 各端点
// (MockClient, 不发真实请求)、验证码页 widget、账号页 widget、
// ACS 图表纯函数与 widget、69 个新 l10n 键 11 语言齐全.

import 'dart:convert';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/pages/account_page.dart';
import 'package:valorant_pro_tracker/pages/verify_code_page.dart';
import 'package:valorant_pro_tracker/services/auth_api.dart';
import 'package:valorant_pro_tracker/services/auth_models.dart';
import 'package:valorant_pro_tracker/services/device_info.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/widgets/acs_chart.dart';

const _base = 'https://api.example.test';

AuthApi _api(MockClient client) => AuthApi(
      backendBaseUrl: _base,
      client: client,
      deviceHeadersProvider: () => deviceHeadersFor(
        deviceId: 'dev-1234',
        deviceName: 'Test Device',
        deviceType: 'android',
      ),
    );

void main() {
  // 系統代理 MethodChannel (v1.4.3): flutter_test 不處理未 mock 的
  // 平台通道呼叫, AppState.load() 的 refreshInto 會永遠掛起, 連同
  // 2 秒超時 Timer 一起讓測試失敗; 這裡 mock 成空返回 (無代理).
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'),
            (_) async => null);
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.valorantpro/system_proxy'), null);
  });

  group('纯校验 (不编造、不依赖后端)', () {
    test('邮箱标准格式校验, 不做后缀白名单', () {
      expect(isValidEmail('a@qq.com'), true);
      expect(isValidEmail('user.name+tag@163.com'), true);
      expect(isValidEmail('user@custom-domain.xyz'), true);
      expect(isValidEmail('user@gmail.com'), true);
      expect(isValidEmail('not-an-email'), false);
      expect(isValidEmail('a@b'), false);
      expect(isValidEmail('a b@c.com'), false);
      expect(isValidEmail(''), false);
    });

    test('密码至少 8 位且含字母+数字', () {
      expect(isValidPassword('abc12345'), true);
      expect(isValidPassword('short1'), false);
      expect(isValidPassword('onlyletters'), false);
      expect(isValidPassword('12345678'), false);
    });

    test('验证码恰好 6 位数字', () {
      expect(isValidCode('123456'), true);
      expect(isValidCode('12345'), false);
      expect(isValidCode('1234567'), false);
      expect(isValidCode('12345a'), false);
      expect(isValidCode(' 123456 '), true);
    });

    test('重发倒计时秒数 (负数归零)', () {
      expect(resendCountdownSeconds(60), 60);
      expect(resendCountdownSeconds(null), 60);
      expect(resendCountdownSeconds(-5), 0);
    });

    test('设备 ID 为 UUID v4 格式且每次不同', () {
      final a = generateDeviceId();
      final b = generateDeviceId();
      expect(
          RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
              .hasMatch(a),
          true);
      expect(a == b, false);
      expect(maskDeviceId(a).startsWith(a.substring(0, 4)), true);
      expect(maskDeviceId(a).contains(a.substring(8)), false);
    });

    test('设备头包含 X-Device-Id/Name/Type', () {
      final h = deviceHeadersFor(
          deviceId: 'id-1', deviceName: 'OPPO Reno9 Pro', deviceType: 'android');
      expect(h['X-Device-Id'], 'id-1');
      expect(h['X-Device-Name'], 'OPPO Reno9 Pro');
      expect(h['X-Device-Type'], 'android');
    });
  });

  group('AuthApi (MockClient)', () {
    test('注册成功返回验证信息, 请求带设备头', () async {
      var sawHeaders = <String, String>{};
      final api = _api(MockClient((req) async {
        sawHeaders = Map.of(req.headers);
        expect(req.url.path, '/api/v1/auth/register');
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['email'], 'new@qq.com');
        return http.Response(
            jsonEncode({
              'userId': 'u1',
              'email': 'new@qq.com',
              'verificationRequired': true,
              'resendAfterSeconds': 60
            }),
            201,
            headers: {'content-type': 'application/json'});
      }));
      final r = await api.register('new@qq.com', 'abc12345');
      expect(r.verificationRequired, true);
      expect(r.resendAfterSeconds, 60);
      expect(sawHeaders['X-Device-Id'], 'dev-1234');
      expect(sawHeaders['X-Device-Type'], 'android');
      api.dispose();
    });

    test('注册 409 EMAIL_TAKEN', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode(
              {'error': 'EMAIL_TAKEN', 'message': 'Email already taken'}),
          409,
          headers: {'content-type': 'application/json'})));
      expect(
          () => api.register('used@qq.com', 'abc12345'),
          throwsA(isA<AuthException>()
              .having((e) => e.emailTaken, 'emailTaken', true)));
      api.dispose();
    });

    test('发码 503 EMAIL_NOT_CONFIGURED 不谎称已发送', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'error': 'EMAIL_NOT_CONFIGURED',
            'message': 'Email service not configured'
          }),
          503,
          headers: {'content-type': 'application/json'})));
      expect(
          () => api.resendCode('a@qq.com', purpose: 'register'),
          throwsA(isA<AuthException>()
              .having((e) => e.mailNotConfigured, 'mailNotConfigured', true)
              .having((e) => e.statusCode, 'statusCode', 503)));
      api.dispose();
    });

    test('登录 403 EMAIL_NOT_VERIFIED 与 401 区分', () async {
      final unverified = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'error': 'EMAIL_NOT_VERIFIED',
            'message': 'Email not verified'
          }),
          403,
          headers: {'content-type': 'application/json'})));
      expect(
          () => unverified.login('a@qq.com', 'abc12345'),
          throwsA(isA<AuthException>()
              .having((e) => e.emailNotVerified, 'emailNotVerified', true)));
      unverified.dispose();

      final wrongPass = _api(MockClient((_) async => http.Response(
          jsonEncode({'error': 'INVALID_CREDENTIALS', 'message': 'Bad login'}),
          401,
          headers: {'content-type': 'application/json'})));
      AuthException? err;
      try {
        await wrongPass.login('a@qq.com', 'wrongpass');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.statusCode, 401);
      expect(err?.emailNotVerified, false);
      wrongPass.dispose();
    });

    test('登录成功解析 access/refresh Token 与邮箱', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'accessToken': 'acc-1',
            'refreshToken': 'ref-1',
            'user': {'id': 'u1', 'email': 'a@qq.com'}
          }),
          200,
          headers: {'content-type': 'application/json'})));
      final r = await api.login('a@qq.com', 'abc12345');
      expect(r.accessToken, 'acc-1');
      expect(r.refreshToken, 'ref-1');
      expect(r.email, 'a@qq.com');
      api.dispose();
    });

    test('重发 429 返回 retryAfterSeconds', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({'error': 'RATE_LIMITED', 'message': 'Too fast'}),
          429,
          headers: {
            'content-type': 'application/json',
            'retry-after': '42',
          })));
      AuthException? err;
      try {
        await api.resendCode('a@qq.com', purpose: 'register');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.statusCode, 429);
      expect(err?.retryAfterSeconds, 42);
      api.dispose();
    });

    test('验码错误带剩余次数 (INVALID_CODE + attemptsLeft)', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'error': 'INVALID_CODE',
            'message': 'Wrong code',
            'attemptsLeft': 3
          }),
          400,
          headers: {'content-type': 'application/json'})));
      AuthException? err;
      try {
        await api.verifyEmail('a@qq.com', '000000', purpose: 'register');
      } on AuthException catch (e) {
        err = e;
      }
      expect(err?.codeWrong, true);
      expect(err?.attemptsLeft, 3);
      api.dispose();
    });

    test('忘记密码恒返回 200 (不泄露邮箱是否注册)', () async {
      final api = _api(MockClient((req) async {
        expect(req.url.path, '/api/v1/auth/forgot-password');
        return http.Response(jsonEncode({'message': 'ok'}), 200,
            headers: {'content-type': 'application/json'});
      }));
      await api.forgotPassword('ghost@example.com');
      api.dispose();
    });

    test('重置密码请求体含四字段', () async {
      var sawBody = <String, dynamic>{};
      final api = _api(MockClient((req) async {
        sawBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'message': 'ok'}), 200,
            headers: {'content-type': 'application/json'});
      }));
      await api.resetPassword(
          email: 'a@qq.com',
          code: '123456',
          newPassword: 'newpass123',
          newPasswordConfirm: 'newpass123');
      expect(sawBody['email'], 'a@qq.com');
      expect(sawBody['code'], '123456');
      expect(sawBody['newPassword'], 'newpass123');
      expect(sawBody['newPasswordConfirm'], 'newpass123');
      api.dispose();
    });

    test('会话列表解析 (current 标记与设备字段)', () async {
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'sessions': [
              {
                'id': 's1',
                'deviceName': 'OPPO Reno9 Pro',
                'deviceType': 'android',
                'deviceId': 'dev-1',
                'lastSeenAt': '2026-12-03T10:00:00Z',
                'current': true
              },
              {
                'id': 's2',
                'deviceName': 'iPhone',
                'deviceType': 'ios',
                'deviceId': 'dev-2',
                'lastSeenAt': '2026-12-02T10:00:00Z',
                'current': false
              }
            ]
          }),
          200,
          headers: {'content-type': 'application/json'})));
      final list = await api.fetchSessions('tok');
      expect(list.length, 2);
      expect(list[0].displayName, 'OPPO Reno9 Pro');
      expect(list[0].current, true);
      expect(list[1].current, false);
      api.dispose();
    });

    test('撤销会话返回是否当前会话', () async {
      final api = _api(MockClient((req) async {
        expect(req.url.path, '/api/v1/users/me/sessions/s1');
        return http.Response(jsonEncode({'revokedCurrent': true}), 200,
            headers: {'content-type': 'application/json'});
      }));
      expect(await api.revokeSession('tok', 's1'), true);
      api.dispose();
    });

    test('改邮箱四步端点与参数', () async {
      final paths = <String>[];
      final api = _api(MockClient((req) async {
        paths.add(req.url.path);
        if (req.url.path.endsWith('send-new-code')) {
          return http.Response(jsonEncode({'resendAfterSeconds': 60}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode({'message': 'ok'}), 200,
            headers: {'content-type': 'application/json'});
      }));
      await api.requestEmailChange('tok', 'new@qq.com');
      await api.verifyCurrentEmail('tok', '111111');
      final after = await api.sendNewEmailCode('tok', 'new@qq.com');
      await api.confirmEmailChange('tok', 'new@qq.com', '222222');
      expect(after, 60);
      expect(paths, [
        '/api/v1/users/me/email/change-request',
        '/api/v1/users/me/email/verify-current',
        '/api/v1/users/me/email/send-new-code',
        '/api/v1/users/me/email/change-confirm',
      ]);
      api.dispose();
    });

    test('公告列表解析 (只展示已发布, 客户端不过滤状态)', () async {
      final api = _api(MockClient((req) async {
        expect(req.url.queryParameters['audience'], 'tracker');
        return http.Response(
            jsonEncode({
              'notices': [
                {
                  'id': 'n1',
                  'title': '维护公告',
                  'body': '今晚维护',
                  'level': 'maintenance',
                  'publishedAt': '2026-12-03T09:00:00Z'
                }
              ]
            }),
            200,
            headers: {'content-type': 'application/json'});
      }));
      final list = await api.fetchNotices(audience: 'tracker');
      expect(list.length, 1);
      expect(list[0].isMaintenance, true);
      api.dispose();
    });
  });

  group('ACS 图表 (fl_chart, 只用真实数据)', () {
    test('acsSpots 过滤无 ACS 的场次并保持时间顺序', () {
      final spots = acsSpots([180, null, 210, 195]);
      expect(spots.length, 3);
      expect(spots[0], const FlSpot(0, 180));
      expect(spots[1], const FlSpot(1, 210));
      expect(spots[2], const FlSpot(2, 195));
      expect(acsSpots([null, null]), isEmpty);
    });

    test('acsYRange 上下留边距, 全相等时留 10', () {
      final r = acsYRange([const FlSpot(0, 200), const FlSpot(1, 220)]);
      expect(r.minY, 198);
      expect(r.maxY, 222);
      final flat = acsYRange([const FlSpot(0, 200), const FlSpot(1, 200)]);
      expect(flat.minY, 190);
      expect(flat.maxY, 210);
    });

    testWidgets('有数据渲染 LineChart, 无数据显示暂无数据',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: AcsChart(
            acsValues: [180, 210, 195],
            title: '近 10 场 ACS 趋势',
            noDataLabel: '暂无数据',
          ),
        ),
      ));
      expect(find.byType(LineChart), findsOneWidget);
      expect(find.text('暂无数据'), findsNothing);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: AcsChart(
            acsValues: [null, null],
            title: '近 10 场 ACS 趋势',
            noDataLabel: '暂无数据',
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('暂无数据'), findsOneWidget);
      expect(find.byType(LineChart), findsNothing);
    });
  });

  group('验证码页 widget', () {
    testWidgets('初始显示 60 秒倒计时, 重发按钮禁用; 验码成功回调',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      var verifiedCode = '';
      final api = _api(MockClient((req) async {
        if (req.url.path.endsWith('verify-email')) {
          return http.Response(jsonEncode({'verified': true}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{}', 200,
            headers: {'content-type': 'application/json'});
      }));
      await tester.pumpWidget(MaterialApp(
        home: VerifyCodePage(
          state: state,
          authApi: api,
          email: 'a@qq.com',
          purpose: 'register',
          initialResendAfter: 60,
          onVerified: (code) async {
            verifiedCode = code;
          },
        ),
      ));
      await tester.pump();
      // 倒计时文案与禁用态 (周期 Timer 不推进, 不用 pumpAndSettle).
      expect(find.text('60 秒后可重新发送'), findsOneWidget);
      final resendBtn = find.widgetWithText(OutlinedButton, '60 秒后可重新发送');
      expect(tester.widget<OutlinedButton>(resendBtn).onPressed, isNull);

      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.widgetWithText(ElevatedButton, '验证'));
      await tester.pump();
      expect(verifiedCode, '123456');
      api.dispose();
      await tester.pumpWidget(Container());
    });

    testWidgets('验码 503 显示邮件未配置真实文案', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      final api = _api(MockClient((_) async => http.Response(
          jsonEncode({
            'error': 'EMAIL_NOT_CONFIGURED',
            'message': 'Email service not configured'
          }),
          503,
          headers: {'content-type': 'application/json'})));
      await tester.pumpWidget(MaterialApp(
        home: VerifyCodePage(
          state: state,
          authApi: api,
          email: 'a@qq.com',
          purpose: 'register',
          onVerified: (_) async {},
        ),
      ));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.widgetWithText(ElevatedButton, '验证'));
      await tester.pump();
      expect(find.text('邮件服务暂未配置，请联系管理员'), findsOneWidget);
      api.dispose();
      await tester.pumpWidget(Container());
    });
  });

  group('账号页 widget (空态)', () {
    testWidgets('未登录后端时显示暂无公告与空设备列表', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState();
      await state.load(prefs);
      await tester.pumpWidget(MaterialApp(
        home: AccountPage(state: state, prefs: prefs),
      ));
      await tester.pump();
      expect(find.text('我的账号'), findsOneWidget);
      expect(find.text('设备管理'), findsOneWidget);
      expect(find.text('暂无公告'), findsOneWidget);
      expect(find.text('暂无数据'), findsWidgets);
    });
  });

  group('l10n: 69 个新键 11 语言齐全', () {
    const newKeys = [
      'authTitle', 'authLogin', 'authRegister', 'authEmail', 'authPassword',
      'authEmailHint', 'authPasswordHint', 'authPasswordWeak', 'authEmailInvalid',
      'authEmailRequired', 'authPasswordRequired', 'authRegisterBtn',
      'authWorking', 'authVerifyTitle', 'authVerifyDesc', 'authCodeLabel',
      'authCodeHint', 'authCodeInvalid', 'authCodeWrong', 'authCodeWrongNoCount',
      'authCodeExpired', 'authTooManyAttempts', 'authResend', 'authResendIn',
      'authVerifyBtn', 'authVerifySuccess', 'authNotVerified', 'authGoVerify',
      'authForgot', 'authForgotTitle', 'authForgotDesc', 'authForgotSent',
      'authNewPassword', 'authNewPasswordHint', 'authConfirmPassword',
      'authPasswordMismatch', 'authResetBtn', 'authResetSuccess', 'authSendCode',
      'authMailNotConfigured', 'authEmailTaken', 'authLoginFailed',
      'authTryLater', 'authBackToLogin', 'accountTitle', 'accountEmail',
      'changeEmailTitle', 'changeEmailNewLabel', 'changeEmailStepCurrent',
      'changeEmailStepNew', 'changeEmailSendCurrent', 'changeEmailVerifyCurrent',
      'changeEmailConfirm', 'changeEmailSuccess', 'changeEmailTaken',
      'changeEmailSame', 'changeEmailCodeSentCurrent', 'changeEmailCodeSentNew',
      'devicesTitle', 'devicesDesc', 'deviceCurrent', 'deviceRevoke',
      'deviceRevoked', 'deviceRevokeConfirm', 'deviceRevokeCurrent',
      'deviceLastSeen', 'noticesTitle', 'noticesEmpty', 'acsTrendTitle',
    ];
    test('每个新键在 11 种语言里都有非空翻译', () {
      expect(newKeys.length, 69);
      for (final code in SupportedLocales.codes) {
        for (final key in newKeys) {
          final v = tr(code, key);
          expect(v.isNotEmpty, true, reason: '$code/$key 为空');
          expect(v, isNot(key), reason: '$code/$key 缺翻译回退到 key 本身');
        }
      }
    });
  });
}
