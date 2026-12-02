import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'l10n/localization.dart';
import 'pages/history_page.dart';
import 'pages/search_page.dart';
import 'pages/settings_page.dart';
import 'pages/stats_page.dart';
import 'state/app_state.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  // 首次启动自动识别系统语言 (用户手动选择后优先保留).
  final systemLocale = ui.PlatformDispatcher.instance.locale;
  await state.autoLocale(
    SupportedLocales.fromSystem(
        systemLocale.languageCode, systemLocale.countryCode),
    prefs,
  );
  runApp(ValorantProTrackerApp(state: state, prefs: prefs));
}

class ValorantProTrackerApp extends StatelessWidget {
  final AppState state;
  final SharedPreferences prefs;
  const ValorantProTrackerApp({
    super.key,
    required this.state,
    required this.prefs,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        return MaterialApp(
          title: 'VALORANT PRO TRACKER',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          home: HomeShell(state: state, prefs: prefs),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('zh', 'Hans'),
            Locale('zh', 'Hant'),
            Locale('zh', 'TW'),
            Locale('en'),
            Locale('ja'),
            Locale('ko'),
            Locale('es'),
            Locale('pt'),
            Locale('fr'),
            Locale('de'),
            Locale('ru'),
          ],
          locale: _flutterLocale(state.locale),
        );
      },
    );
  }

  Locale _flutterLocale(String code) {
    switch (code) {
      case 'zh-Hans':
        return const Locale('zh', 'Hans');
      case 'zh-Hant-HK':
        return const Locale('zh', 'Hant');
      case 'zh-TW':
        return const Locale('zh', 'TW');
      default:
        return Locale(code);
    }
  }
}

/// 底部导航: 查询 / 历史 / 数据 / 设置.
/// 手机竖屏单列; 平板/桌面内容区居中 (各页内部按断点调整).
class HomeShell extends StatefulWidget {
  final AppState state;
  final SharedPreferences prefs;
  const HomeShell({super.key, required this.state, required this.prefs});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final pages = <Widget>[
      SearchPage(state: st, prefs: widget.prefs),
      HistoryPage(state: st, prefs: widget.prefs),
      StatsPage(state: st),
      SettingsPage(state: st, prefs: widget.prefs),
    ];
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        return Scaffold(
          body: IndexedStack(index: _index, children: pages),
          bottomNavigationBar: BottomNavigationBar(
            currentIndex: _index,
            onTap: (i) => setState(() => _index = i),
            items: [
              BottomNavigationBarItem(
                icon: const Icon(Icons.search),
                label: st.t('home'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.history),
                label: st.t('history'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.bar_chart),
                label: st.t('stats'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.settings),
                label: st.t('settings'),
              ),
            ],
          ),
        );
      },
    );
  }
}
