// 关注列表 (v1.4.8, 后端 1.2.8): 用户手动添加的 Riot ID.
// 以后端 /me/follows 为准 (App 启动/登录时同步); 这里的
// SharedPreferences 只做离线缓存 (未登录或同步失败时照常用).
// 不含任何在线状态: Henrik 与 Riot 官方 API 均无 presence 端点,
// 关注行只显示轻量档案能查到的真实数据 (段位/RR/最近一场比赛时间),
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

  /// 收藏 (H1 2.0.0): 关注的一种标记, 存在后端 follows.is_favorite
  /// 上, 随 GET /me/follows 同步, 换机登录后仍在. 这里的
  /// SharedPreferences 只做离线缓存 (未登录或同步失败时照常用).
  static const String keyFavorites = 'favorite_riot_ids';

  static List<String> loadFavorites(SharedPreferences prefs) =>
      prefs.getStringList(keyFavorites) ?? <String>[];

  static Future<void> saveFavorites(
      SharedPreferences prefs, List<String> favorites) async {
    await prefs.setStringList(keyFavorites, favorites);
  }

  static bool isFavorite(List<String> favorites, String riotId) =>
      favorites.any((f) => f.toLowerCase() == riotId.toLowerCase());

  static List<String> toggleFavorite(
      List<String> favorites, String riotId) {
    if (isFavorite(favorites, riotId)) {
      return favorites
          .where((f) => f.toLowerCase() != riotId.toLowerCase())
          .toList();
    }
    return [...favorites, riotId];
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
