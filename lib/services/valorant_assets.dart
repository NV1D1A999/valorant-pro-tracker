// valorant-api.com 免费素材 (无需 Key): 特工图标与地图图.
// /v1/agents -> displayName / displayIcon (另有 bustPortrait/fullPortrait)
// /v1/maps   -> displayName / splash / listViewIcon / displayIcon.
// Henrik v2/v3 的 character 是特工名字符串 (不是 UUID), 因此按名字
// (大小写不敏感) 查表; 名字对不上时返回 null, 界面回退到首字母占位,
// 绝不显示错图. 内存缓存 + SharedPreferences 缓存 (7 天有效期),
// 失败时静默返回 null (不阻塞查询, 不抛错).
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'proxy_client.dart';

class ValorantAssets {
  static const String _base = 'https://valorant-api.com/v1';
  static const String _kAgentsCache = 'valorant_assets_agents_v1';
  static const String _kMapsCache = 'valorant_assets_maps_v1';
  static const String _kCacheAt = 'valorant_assets_cached_at_v1';
  static const Duration cacheTtl = Duration(days: 7);

  final http.Client _client;
  Map<String, String>? _agentIcons; // 小写特工名 -> displayIcon
  Map<String, String>? _mapSplashes; // 小写地图名 -> splash
  bool _loaded = false;
  Future<void>? _loading;

  ValorantAssets({http.Client? client}) : _client = client ?? ProxyHttpClient();

  void dispose() => _client.close();

  /// 预热: 读本地缓存 (快), 后台有需要时再联网刷新.
  /// [prefs] 为 null 时只用内存缓存.
  Future<void> warmUp([SharedPreferences? prefs]) async {
    if (_loaded) return;
    if (_loading != null) return _loading!;
    _loading = _load(prefs);
    await _loading;
  }

  Future<void> _load(SharedPreferences? prefs) async {
    // 先读 SharedPreferences 缓存.
    if (prefs != null) {
      final at = prefs.getInt(_kCacheAt);
      final fresh = at != null &&
          DateTime.now().millisecondsSinceEpoch - at <
              cacheTtl.inMilliseconds;
      if (fresh) {
        _agentIcons = _decodeMap(prefs.getString(_kAgentsCache));
        _mapSplashes = _decodeMap(prefs.getString(_kMapsCache));
        if (_agentIcons != null && _mapSplashes != null) {
          _loaded = true;
          return;
        }
      }
    }
    // 缓存过期或缺失: 联网拉一次, 失败则保留内存空值 (调用方回退占位).
    try {
      final agents = await _fetchNameToUrl('$_base/agents?isPlayableCharacter=true',
          'displayIcon');
      final maps =
          await _fetchNameToUrl('$_base/maps', 'splash');
      if (agents.isNotEmpty) _agentIcons = agents;
      if (maps.isNotEmpty) _mapSplashes = maps;
      _loaded = true;
      if (prefs != null && (_agentIcons != null || _mapSplashes != null)) {
        await prefs.setString(
            _kAgentsCache, jsonEncode(_agentIcons ?? {}));
        await prefs.setString(
            _kMapsCache, jsonEncode(_mapSplashes ?? {}));
        await prefs.setInt(
            _kCacheAt, DateTime.now().millisecondsSinceEpoch);
      }
    } catch (_) {
      _loaded = true; // 失败也不反复重试, 本次会话内不再拉取.
    }
  }

  Future<Map<String, String>> _fetchNameToUrl(
      String url, String imageField) async {
    final res = await _client
        .get(Uri.parse(url), headers: {'Accept': 'application/json'}).timeout(
            const Duration(seconds: 30));
    if (res.statusCode != 200) return {};
    final decoded = jsonDecode(res.body);
    if (decoded is! Map<String, dynamic>) return {};
    final data = decoded['data'] as List<dynamic>? ?? [];
    final out = <String, String>{};
    for (final raw in data) {
      final m = raw as Map<String, dynamic>;
      final name = (m['displayName'] as String?)?.toLowerCase();
      final icon = m[imageField] as String?;
      if (name != null && name.isNotEmpty && icon != null && icon.isNotEmpty) {
        out[name] = icon;
      }
    }
    return out;
  }

  static Map<String, String>? _decodeMap(String? raw) {
    if (raw == null) return null;
    try {
      final d = jsonDecode(raw);
      if (d is! Map<String, dynamic>) return null;
      return d.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return null;
    }
  }

  /// 玩家卡面头像 (v1.4.9, 排行榜): Henrik v3 leaderboard 只给 card
  /// UUID, 图走 valorant-api.com media:
  /// https://media.valorant-api.com/playercards/{uuid}/displayicon.png
  /// (与响应自带的 assets.card.small 同源、同拼法). uuid 缺失/为空
  /// 时返回 null (界面回退占位图, 绝不拼假地址).
  static String? playerCardIcon(String? uuid) {
    if (uuid == null || uuid.trim().isEmpty) return null;
    return 'https://media.valorant-api.com/playercards/${uuid.trim()}/displayicon.png';
  }

  /// 玩家卡面小图 (v1.4.12): 与 playerCardIcon 同源, 小图版本;
  /// Henrik v1 account 只给 UUID 字符串时用它拼出 small 图.
  static String? playerCardSmallArt(String? uuid) {
    if (uuid == null || uuid.trim().isEmpty) return null;
    return 'https://media.valorant-api.com/playercards/${uuid.trim()}/smallart.png';
  }

  /// 特工 displayIcon (按名字, 大小写不敏感). 未加载/未命中返回 null.
  String? agentIcon(String? agentName) {
    if (agentName == null || agentName.isEmpty) return null;
    return _agentIcons?[agentName.toLowerCase()];
  }

  /// 地图 splash 图 (按名字, 大小写不敏感). 未命中返回 null.
  String? mapSplash(String? mapName) {
    if (mapName == null || mapName.isEmpty) return null;
    return _mapSplashes?[mapName.toLowerCase()];
  }

  /// 测试用: 直接注入映射, 不发请求.
  void injectForTest(
      {Map<String, String>? agents, Map<String, String>? maps}) {
    _agentIcons = agents;
    _mapSplashes = maps;
    _loaded = true;
  }
}
