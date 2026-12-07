import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 关于我们 (我的页底部列表入口).
/// 版本号动态读取 (PackageInfo), 不写死; 读不到时回退到当前
/// pubspec 版本 2.0.0 (仅为兜底, 不作展示值编造).
class AboutPage extends StatefulWidget {
  final AppState state;
  const AboutPage({super.key, required this.state});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  String _version = '2.0.0';

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _version = info.buildNumber.isEmpty
            ? info.version
            : '${info.version}+${info.buildNumber}';
      });
    } catch (_) {
      // 读不到时保留回退值 2.0.0 (当前 pubspec 版本).
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('aboutUs'))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTheme.pagePadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(st.t('appName'),
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(st.t('version'),
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.textSecondary)),
                      const SizedBox(width: 8),
                      Text(_version,
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w500)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(st.t('privacyText'),
                      style: const TextStyle(
                          fontSize: 12,
                          height: 1.6,
                          color: AppTheme.textSecondary)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
