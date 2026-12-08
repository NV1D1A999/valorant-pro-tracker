import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'l10n/localization.dart';
import 'pages/friends_page.dart';
import 'pages/profile_page.dart';
import 'pages/search_page.dart';
import 'pages/splash_page.dart';
import 'pages/stats_page.dart';
import 'pages/tactics_page.dart';
import 'services/update_checker.dart';
import 'state/app_state.dart';
import 'theme.dart';
import 'widgets/update_dialog.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final state = AppState();
  await state.load(prefs);
  // 关注同步 (v1.4.8, 后端为准; 失败静默保留本机缓存, 不阻塞启动).
  // 放这里而不是 AppState.load() 内: load() 会被单测直接调用,
  // 同步的网络请求不应在单测里对假后端地址发出.
  unawaited(state.syncFollows());
  // 首次启动自动识别系统语言 (用户手动选择后优先保留).
  final systemLocale = ui.PlatformDispatcher.instance.locale;
  await state.autoLocale(
    SupportedLocales.fromSystem(
        systemLocale.languageCode, systemLocale.countryCode),
    prefs,
  );
  // 设备头预解析 (不阻塞启动; 登录/注册前会再次确保已解析).
  unawaited(state.ensureDeviceHeaders(prefs));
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
          title: 'V-TACTICS',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          // 启动页 (v2.1.3): 先播 splash, 再进主页 (查询页).
          home: SplashScreen(child: HomeShell(state: state, prefs: prefs)),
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

/// 底部导航 (v2.0.0 B 阶段): 查询 / 分析 / 战术地图 / 关注 / 我的.
/// - 查询 = 原查询页 (SearchPage); 排行榜不再是底导 Tab,
///   入口移到查询页内 (SearchPage), 功能不变.
/// - 分析 = 原数据 Tab (StatsPage); 关注 = 原关注 Tab (FriendsPage).
/// - 图标 (用户 2026-12-04 13:44 定): 查询=放大镜, 分析=柱状图,
///   战术地图=折叠地图, 关注=人像加号, 我的=身份卡.
/// - 选中态珊瑚红 #FF2D55 (见 theme.dart, DailyVal 风格 2026-12-08); 亮黄只留给非可点点缀.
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
  bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    // 启动后首帧检查更新 (v1.3): 有新版才弹窗/横幅, 无新版与检查失败均静默跳过.
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkUpdate());
  }

  Future<void> _checkUpdate() async {
    if (_updateChecked) return;
    _updateChecked = true;
    final st = widget.state;
    if (!st.useBackend) return; // 未配置后端时不检查
    try {
      final info = await PackageInfo.fromPlatform();
      final buildNumber = int.tryParse(info.buildNumber) ?? 0;
      final checker =
          UpdateChecker(backendBaseUrl: st.effectiveBackendBaseUrl!);
      final update = await checker.check(buildNumber: buildNumber);
      checker.dispose();
      if (update == null || !mounted) return;
      st.setPendingUpdate(update);
      if (kIsWeb) return; // Web 只显示顶部横幅提示刷新, 不弹窗
      await showUpdateDialog(
        context: context,
        info: update,
        currentVersion: info.version,
        currentBuildNumber: buildNumber,
        checker: UpdateChecker(backendBaseUrl: st.effectiveBackendBaseUrl!),
      );
      // 普通更新用户点「稍后再说」后清除待处理标记, 下次启动重新检查
      // (不持久化"不再提醒"); 强制更新与 Web 横幅保留.
      if (mounted && !update.forceUpdate) {
        st.setPendingUpdate(null);
      }
    } catch (_) {
      // 检查失败静默跳过.
    }
  }

  void _showPendingUpdate() {
    final st = widget.state;
    final update = st.pendingUpdate;
    if (update == null || !st.useBackend) return;
    PackageInfo.fromPlatform().then((info) {
      if (!mounted) return;
      showUpdateDialog(
        context: context,
        info: update,
        currentVersion: info.version,
        currentBuildNumber: int.tryParse(info.buildNumber) ?? 0,
        checker: UpdateChecker(backendBaseUrl: st.effectiveBackendBaseUrl!),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final pages = <Widget>[
      SearchPage(state: st, prefs: widget.prefs),
      StatsPage(state: st),
      TacticsPage(state: st),
      FriendsPage(state: st, prefs: widget.prefs),
      ProfilePage(state: st, prefs: widget.prefs),
    ];
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        // 更新横幅: Web 有新版即显示; Android/iOS 只在强制更新时持续显示.
        final pending = st.pendingUpdate;
        final showBanner = pending != null &&
            (kIsWeb || pending.forceUpdate);
        return Scaffold(
          body: Column(
            children: [
              if (showBanner)
                UpdateBanner(info: pending, onTap: _showPendingUpdate),
              Expanded(
                child: IndexedStack(index: _index, children: pages),
              ),
            ],
          ),
          bottomNavigationBar: BottomNavigationBar(
            type: BottomNavigationBarType.fixed,
            currentIndex: _index,
            onTap: (i) => setState(() => _index = i),
            items: [
              BottomNavigationBarItem(
                icon: const Icon(Icons.search),
                label: st.t('home'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.bar_chart),
                label: st.t('stats'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.map),
                label: st.t('tactics'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.person_add),
                label: st.t('friends'),
              ),
              BottomNavigationBarItem(
                icon: const Icon(Icons.badge),
                label: st.t('profile'),
              ),
            ],
          ),
        );
      },
    );
  }
}
