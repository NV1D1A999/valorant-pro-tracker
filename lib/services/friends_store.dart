// 好友列表 (v1.4.4): 用户手动添加的 Riot ID, 只存本机 SharedPreferences.
// 不含任何在线状态: Henrik 与 Riot 官方 API 均无 presence 端点,
// 好友行只显示轻量档案能查到的真实数据 (段位/RR/最近一场比赛时间),
// 状态一律「未知」并附说明 (见 friends_page.dart 与 l10n friendsNote).
// Riot ID 格式校验: 名字#标签, 两段均非空.
import 'package:shared_preferences/shared_preferences.dart';

class FriendsStore {
  static const String keyFriends = 'friends_riot_ids';

  static List<String> load(SharedPreferences prefs) =>
      prefs.getStringList(keyFriends) ?? <String>[];

  static Future<void> save(
      SharedPreferences prefs, List<String> friends) async {
    await prefs.setStringList(keyFriends, friends);
  }

  /// 校验并规范化 Riot ID (去空格). 格式不对返回 null.
  static String? normalize(String raw) {
    final parts = raw.split('#');
    if (parts.length != 2) return null;
    final name = parts[0].trim();
    final tag = parts[1].trim();
    if (name.isEmpty || tag.isEmpty) return null;
    return '$name#$tag';
  }

  static bool contains(List<String> friends, String riotId) =>
      friends.any((f) => f.toLowerCase() == riotId.toLowerCase());

  static List<String> add(List<String> friends, String riotId) {
    if (contains(friends, riotId)) return friends;
    return [...friends, riotId];
  }

  static List<String> remove(List<String> friends, String riotId) =>
      friends
          .where((f) => f.toLowerCase() != riotId.toLowerCase())
          .toList();
}
