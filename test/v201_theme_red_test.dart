// 2.0.1 主按钮改红色测试 (用户 2026-12-05 决定, 覆盖之前的亮黄主按钮规则).
// 规则: 黄色 primaryYellow 只允许出现在非可点白名单位置 (品牌 Logo、
// 图表、状态提示、错误文案等); 所有可点控件必须用珊瑚红 ctaRed #FF2D55
// (v2.1.6 用户 2026-12-08 按 DailyVal 截图决定, 覆盖原来的 #E63329).
// 白名单以 (文件, 归一化行内容) 记, 总数 67 处; 新增黄色引用会让测试失败,
// 改白名单须同步说明理由.
// v2.0.5 改动: BrandLogo 的亮黄 tile 已去掉 (用户要求改用 App 图标图片),
// ('lib/widgets/common.dart', 'color: AppTheme.primaryYellow,') 这一处
// 从白名单删除, 总数 69 -> 68.
// v2.1.6 改动: VCard 顶部点缀线由黄改珊瑚红 (与注释「红线点缀」一致),
// ('lib/widgets/common.dart', 'Container(height: 2, color: AppTheme.primaryYellow),')
// 这一处从白名单删除, 总数 68 -> 67.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _norm(String line) => line.trim().replaceAll(RegExp(r'\s+'), ' ');

/// 非可点黄色白名单: (文件, 归一化行内容). 由 2.0.1 收尾时从源码实测生成,
// 每一处都已人工确认不是可点控件 (见 UI_THEME_DECISION.md 末节).
const _allowedYellow = <(String, String)>{
  ('lib/theme.dart', 'static const Color primaryYellow = Color(0xFFFBE406);'),
  ('lib/widgets/acs_chart.dart', 'color: AppTheme.primaryYellow,'),
  (
    'lib/widgets/acs_chart.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.15),'
  ),
  ('lib/widgets/agent_avatar.dart', 'color: AppTheme.primaryYellow),'),
  (
    'lib/widgets/agent_avatar.dart',
    'fontWeight: FontWeight.w500, color: AppTheme.primaryYellow),'
  ),
  ('lib/widgets/charts.dart', '..color = AppTheme.primaryYellow'),
  ('lib/widgets/charts.dart', 'this.lineColor = AppTheme.primaryYellow,'),
  ('lib/widgets/charts.dart', 'AppTheme.primaryYellow),'),
  (
    'lib/widgets/charts.dart',
    '(headLabel, headPct ?? 0, AppTheme.primaryYellow, headCount),'
  ),
  (
    'lib/widgets/common.dart',
    'child: Icon(icon, size: 34, color: AppTheme.primaryYellow),'
  ),
  ('lib/widgets/common.dart', 'AppTheme.primaryYellow),'),
  (
    'lib/widgets/kill_timeline.dart',
    "_badge(t('timelineKill'), AppTheme.primaryYellow),"
  ),
  (
    'lib/widgets/kill_timeline.dart',
    'chips.add(_badge(t(\'timelineKill\'), AppTheme.primaryYellow));'
  ),
  ('lib/widgets/kill_timeline.dart', 'color: AppTheme.primaryYellow,'),
  ('lib/widgets/share_card.dart', 'color: AppTheme.primaryYellow,'),
  (
    'lib/widgets/tactics_canvas.dart',
    'decoration: BoxDecoration(color: AppTheme.primaryYellow, borderRadius: BorderRadius.circular(4)),'
  ),
  (
    'lib/widgets/update_dialog.dart',
    'const Icon(Icons.system_update, color: AppTheme.primaryYellow),'
  ),
  (
    'lib/widgets/update_dialog.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.15),'
  ),
  (
    'lib/widgets/update_dialog.dart',
    'border: Border.all(color: AppTheme.primaryYellow),'
  ),
  ('lib/widgets/update_dialog.dart', 'color: AppTheme.primaryYellow,'),
  ('lib/widgets/update_dialog.dart', 'AppTheme.primaryYellow),'),
  (
    'lib/widgets/update_dialog.dart',
    'fontSize: 13, color: AppTheme.primaryYellow, height: 1.5),'
  ),
  (
    'lib/pages/account_page.dart',
    'fontSize: 12, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/account_page.dart',
    'fontSize: 13, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/account_page.dart',
    'fontSize: 13, color: AppTheme.primaryYellow))'
  ),
  ('lib/pages/account_page.dart', '? AppTheme.primaryYellow'),
  (
    'lib/pages/auth_page.dart',
    'fontSize: 13, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/forgot_password_page.dart',
    'fontSize: 13, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/leaderboard_page.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.2),'
  ),
  ('lib/pages/leaderboard_page.dart', 'color: AppTheme.primaryYellow),'),
  ('lib/pages/match_detail_page.dart', 'verdictColor = AppTheme.primaryYellow;'),
  (
    'lib/pages/match_detail_page.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.08),'
  ),
  (
    'lib/pages/match_detail_page.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.4)),'
  ),
  ('lib/pages/match_detail_page.dart', 'color: AppTheme.primaryYellow,'),
  (
    'lib/pages/match_detail_page.dart',
    "_legendDot(AppTheme.primaryYellow, st.t('personal')),"
  ),
  (
    'lib/pages/match_detail_page.dart',
    '_bar(personal?.toDouble(), maxV, AppTheme.primaryYellow),'
  ),
  (
    'lib/pages/match_detail_page.dart',
    '? AppTheme.primaryYellow.withOpacity(0.18)'
  ),
  ('lib/pages/match_detail_page.dart', '? AppTheme.primaryYellow'),
  (
    'lib/pages/match_detail_page.dart',
    'color: isMe ? AppTheme.primaryYellow : AppTheme.textPrimary,'
  ),
  ('lib/pages/notifications_page.dart', ': AppTheme.primaryYellow,'),
  (
    'lib/pages/notifications_page.dart',
    'size: 16, color: AppTheme.primaryYellow),'
  ),
  ('lib/pages/player_page.dart', 'color: AppTheme.primaryYellow'),
  ('lib/pages/player_page.dart', 'color: AppTheme.primaryYellow,'),
  (
    'lib/pages/player_page.dart',
    'child: const Icon(Icons.shield, size: 28, color: AppTheme.primaryYellow),'
  ),
  (
    'lib/pages/search_page.dart',
    'color: AppTheme.primaryYellow, fontSize: 13),'
  ),
  ('lib/pages/search_page.dart', 'color: AppTheme.primaryYellow,'),
  (
    'lib/pages/tactics_editor_page.dart',
    'Text(_limits.remainingText(widget.state.locale), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/tactics_page.dart',
    'child: Text(_limits.remainingText(widget.state.locale), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/tactics_page.dart',
    'if (plan.isFavorite) const Icon(Icons.star, size: 16, color: AppTheme.primaryYellow),'
  ),
  (
    'lib/pages/verify_code_page.dart',
    'fontSize: 12, color: AppTheme.primaryYellow),'
  ),
  (
    'lib/pages/verify_code_page.dart',
    'fontSize: 13, color: AppTheme.primaryYellow),'
  ),
  ('lib/pages/vip_contact_page.dart', 'color: AppTheme.primaryYellow,'),
  (
    'lib/pages/vip_contact_page.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.12),'
  ),
  (
    'lib/pages/vip_contact_page.dart',
    'border: Border.all(color: AppTheme.primaryYellow.withOpacity(0.5)),'
  ),
  (
    'lib/pages/vip_contact_page.dart',
    'style: const TextStyle(color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/vip_contact_page.dart',
    'fontSize: 13, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/vip_page.dart',
    'style: const TextStyle(color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/vip_page.dart',
    'color: AppTheme.primaryYellow.withOpacity(0.12),'
  ),
  (
    'lib/pages/vip_page.dart',
    'border: Border.all(color: AppTheme.primaryYellow.withOpacity(0.5)),'
  ),
  ('lib/pages/vip_page.dart', 'color: AppTheme.primaryYellow, size: 20),'),
  (
    'lib/pages/vip_page.dart',
    'fontSize: 12, color: AppTheme.primaryYellow)),'
  ),
  (
    'lib/pages/vip_page.dart',
    'Icon(icon, size: 16, color: AppTheme.primaryYellow),'
  ),
  ('lib/pages/vip_page.dart', 'color: AppTheme.primaryYellow,'),
};

void main() {
  group('2.0.1 可点元素改红色: 黄色只留在非可点白名单', () {
    test('lib/ 源码里 primaryYellow 只出现在白名单位置, 总数 67', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue, reason: '须在项目根目录运行 flutter test');
      final offenders = <String>[];
      var total = 0;
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (!lines[i].contains('primaryYellow')) continue;
          total++;
          final key = (entity.path, _norm(lines[i]));
          if (!_allowedYellow.contains(key)) {
            offenders.add('${entity.path}:${i + 1}: ${lines[i].trim()}');
          }
        }
      }
      expect(offenders, isEmpty,
          reason:
              '以下位置用了黄色, 但不在非可点白名单里 — 可点控件必须用亮红 ctaRed:\n${offenders.join('\n')}');
      expect(total, 67,
          reason: '黄色引用总数变了 ($total != 67): 新增/删除黄色引用须同步更新白名单');
    });

    test('可点控件用珊瑚红 ctaRed (主题 + 关键页面)', () {
      String read(String path) => File(path).readAsStringSync();
      final theme = read('lib/theme.dart');
      expect(theme.contains('static const Color ctaRed = Color(0xFFFF2D55);'),
          true);
      expect(theme.contains('primary: ctaRed'), true);
      expect(theme.contains('backgroundColor: ctaRed'), true);
      expect(theme.contains('foregroundColor: textPrimary'), true);
      expect(theme.contains('floatingActionButtonTheme'), true);
      // 我的页: 头像 tile / VIP 徽章 / 列表行图标全红, 无黄色.
      final profile = read('lib/pages/profile_page.dart');
      expect(profile.contains('backgroundColor: AppTheme.ctaRed'), true);
      expect(profile.contains('color: AppTheme.ctaRed,'), true);
      expect(profile.contains('primaryYellow'), false,
          reason: '我的页不许有黄色');
      // 关注页: TabBar + 收藏星标 + 取消关注全红.
      final friends = read('lib/pages/friends_page.dart');
      expect(friends.contains('labelColor: AppTheme.ctaRed'), true);
      expect(friends.contains('indicatorColor: AppTheme.ctaRed'), true);
      // 搜索页: 搜索框辉光 + 搜索图标 + 赛区 chips 全红.
      final search = read('lib/pages/search_page.dart');
      expect(search.contains('color: AppTheme.ctaRed.withOpacity('), true);
      expect(search.contains('selectedColor: AppTheme.ctaRed'), true);
    });
  });
}
