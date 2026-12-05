// v2.0.7: 查询页右上角分享按钮.
// 1. 顶栏右上角有分享按钮 (红色 Icons.share_outlined, tooltip 为「分享」).
// 2. 点分享调起系统分享, 文案为当前语言的 shareAppText
//    (含下载页链接 http://47.82.110.117/download/).
// share_plus 的平台通道在测试里用 mock 挡住, 断言传过去的文案.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/pages/search_page.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';
import 'package:valorant_pro_tracker/theme.dart';

const _base = 'https://backend.example.com';
const _shareChannel = MethodChannel('dev.fluttercommunity.plus/share');

Future<(AppState, SharedPreferences)> _backendState(
    Future<http.Response> Function(http.Request) handler) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  expect(state.backendLoggedIn, true);
  state.testHttpClient = MockClient(handler);
  return (state, prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.0.7 查询页分享按钮', () {
    testWidgets('顶栏右上角有分享按钮 (红色 share 图标, tooltip 为「分享」)',
        (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      final button = find.widgetWithIcon(IconButton, Icons.share_outlined);
      expect(button, findsOneWidget);
      final iconButton = tester.widget<IconButton>(button);
      expect(iconButton.onPressed, isNotNull);
      expect(iconButton.tooltip, state.t('shareCardShare'));
      final icon = tester.widget<Icon>(find.byIcon(Icons.share_outlined));
      expect(icon.color, AppTheme.ctaRed);
      // 页面其余部分照常: 搜索标题与查询按钮还在.
      expect(find.text(state.t('searchPlayer')), findsOneWidget);
      expect(tester.takeException(), isNull);
      // 启动时代理探测的 10 秒预算 Timer 还在跑, 测试结束前先放完,
      // 否则测试框架在 dispose 后报 "Timer is still pending".
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('点分享调起系统分享, 文案为当前语言 shareAppText',
        (tester) async {
      final (state, prefs) = await _backendState((req) async {
        return http.Response('{}', 404);
      });
      String? sharedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_shareChannel, (call) async {
        if (call.method == 'share') {
          sharedText = (call.arguments as Map)['text'] as String?;
        }
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance
          .defaultBinaryMessenger
          .setMockMethodCallHandler(_shareChannel, null));
      await tester.pumpWidget(MaterialApp(
        home: SearchPage(state: state, prefs: prefs),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.share_outlined));
      await tester.pumpAndSettle();
      expect(sharedText, state.t('shareAppText'));
      expect(sharedText, contains('http://47.82.110.117/download/'));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 11));
    });
  });
}
