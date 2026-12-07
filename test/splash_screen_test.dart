import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/pages/splash_page.dart';

void main() {
  testWidgets('splash falls back to static image and navigates home',
      (tester) async {
    // 测试环境无 video_player 平台实现: 视频初始化失败 -> 静态图兜底.
    await tester.pumpWidget(
      const MaterialApp(
        home: SplashScreen(
          fallbackDelay: Duration(seconds: 1),
          child: Scaffold(body: Text('home')),
        ),
      ),
    );
    await tester.pump();
    // 静态图在显示 (Image widget 存在), 不是黑屏/报错屏.
    expect(find.byType(Image), findsWidgets);
    // 兜底延迟后自动进主页: 先把假时钟推过 fallbackDelay (Timer 触发导航),
    // 再 settle 走完 300ms 淡入.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('tapping the splash skips to home', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SplashScreen(
          child: Scaffold(body: Text('home')),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(SplashScreen));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });
}
