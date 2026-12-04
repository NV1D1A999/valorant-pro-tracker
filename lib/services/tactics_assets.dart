// 战术地图素材 (valorant-api.com, 免费无需 Key, 与 ValorantAssets 同源).
// 地图: /v1/maps -> displayIcon 真实小地图 + callouts 点位名与游戏内坐标;
// 特工: /v1/agents?isPlayableCharacter=true -> 头像 + 全部技能图标.
// 绝不用 Mobalytics 的图, 绝不用 AI 生成假地图; 拉取失败时返回空,
// 界面显示"地图资源暂不可用", 不画假图.
// 内存缓存 + SharedPreferences 缓存 (7 天, 与 ValorantAssets 同策略).
// 点位坐标换算 (valorant-api.com 文档, x/y 互换):
//   px = y * xMultiplier + xScalarToAdd; py = x * yMultiplier + yScalarToAdd
// 再除以小地图边长 (displayIcon 为 1024x1024) 得到归一化 0..1 坐标,
// 越界时 clamp, 不丢弃点位.
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'proxy_client.dart';

class TacticsMapInfo {
  final String uuid;
  final String displayName;
  final String minimapUrl; // displayIcon 真实小地图
  final String splashUrl;
  final List<TacticsCallout> callouts;
  const TacticsMapInfo({
    required this.uuid,
    required this.displayName,
    required this.minimapUrl,
    required this.splashUrl,
    this.callouts = const [],
  });

  /// 选择器缩略图取图顺序 (v2.0.1): 第 0 次取小地图 (displayIcon,
  /// 约 27KB, 打开快), 第 1 次取 splash 大图, 第 2 次起返回 null
  /// (界面显示地图图标, 绝不留空白/破图). 空 URL 直接跳到下一级.
  String? thumbUrlForAttempt(int attempt) {
    if (attempt <= 0) {
      if (minimapUrl.isNotEmpty) return minimapUrl;
      if (splashUrl.isNotEmpty) return splashUrl;
      return null;
    }
    if (attempt == 1) {
      return splashUrl.isNotEmpty ? splashUrl : null;
    }
    return null;
  }
}

class TacticsCallout {
  final String regionName;
  final String superRegionName;
  final double x; // 归一化 0..1
  final double y;
  const TacticsCallout({required this.regionName, required this.superRegionName, required this.x, required this.y});
}

class TacticsAbilityInfo {
  final int slot; // 0..3 (Grenade=0, Ability1=1, Ability2=2, Ultimate=3)
  final String displayName;
  final String iconUrl;
  final String description;
  const TacticsAbilityInfo({required this.slot, required this.displayName, required this.iconUrl, required this.description});
}

class TacticsAgentInfo {
  final String uuid;
  final String displayName;
  final String iconUrl;
  final String role;
  final List<TacticsAbilityInfo> abilities;
  const TacticsAgentInfo({required this.uuid, required this.displayName, required this.iconUrl, required this.role, required this.abilities});
}

class TacticsAssets {
  static const String _base = 'https://valorant-api.com/v1';
  static const String _kMapsCache = 'tactics_assets_maps_v1';
  static const String _kAgentsCache = 'tactics_assets_agents_v1';
  static const String _kCacheAt = 'tactics_assets_cached_at_v1';
  static const Duration cacheTtl = Duration(days: 7);
  // displayIcon 小地图边长 (valorant-api.com 为 1024x1024).
  static const double minimapSize = 1024;

  final http.Client _client;
  List<TacticsMapInfo>? _maps;
  List<TacticsAgentInfo>? _agents;
  String? _gameVersion;
  bool _loaded = false;
  Future<void>? _loading;

  TacticsAssets({http.Client? client}) : _client = client ?? ProxyHttpClient();

  void dispose() => _client.close();

  Future<void> warmUp([SharedPreferences? prefs]) async {
    if (_loaded) return;
    if (_loading != null) return _loading!;
    _loading = _load(prefs);
    await _loading;
  }

  List<TacticsMapInfo> get maps => _maps ?? const [];
  List<TacticsAgentInfo> get agents => _agents ?? const [];
  String? get gameVersion => _gameVersion;
  bool get isLoaded => _loaded;

  TacticsMapInfo? mapByUuid(String uuid) {
    for (final m in maps) {
      if (m.uuid == uuid) return m;
    }
    return null;
  }

  TacticsAgentInfo? agentByUuid(String uuid) {
    for (final a in agents) {
      if (a.uuid == uuid) return a;
    }
    return null;
  }

  /// 技能图标只从该特工的 abilities[slot] 取, 不允许把一张技能图贴到
  /// 别的特工身上.
  String? abilityIcon(String agentUuid, int slot) {
    final agent = agentByUuid(agentUuid);
    if (agent == null) return null;
    for (final a in agent.abilities) {
      if (a.slot == slot) return a.iconUrl.isEmpty ? null : a.iconUrl;
    }
    return null;
  }

  Future<void> _load(SharedPreferences? prefs) async {
    if (prefs != null) {
      final at = prefs.getInt(_kCacheAt);
      final fresh = at != null && DateTime.now().millisecondsSinceEpoch - at < cacheTtl.inMilliseconds;
      if (fresh) {
        final mapsRaw = prefs.getString(_kMapsCache);
        final agentsRaw = prefs.getString(_kAgentsCache);
        if (mapsRaw != null && agentsRaw != null) {
          try {
            _maps = _decodeMaps(jsonDecode(mapsRaw));
            _agents = _decodeAgents(jsonDecode(agentsRaw));
            _loaded = true;
            return;
          } catch (_) {
            // 缓存损坏: 继续走网络.
          }
        }
      }
    }
    try {
      final results = await Future.wait([
        _fetch('$_base/maps'),
        _fetch('$_base/agents?isPlayableCharacter=true'),
        _fetch('$_base/version'),
      ]);
      final mapsData = results[0];
      final agentsData = results[1];
      final versionData = results[2];
      if (mapsData.isNotEmpty) _maps = _parseMaps(mapsData);
      if (agentsData.isNotEmpty) _agents = _parseAgents(agentsData);
      final version = versionData['data']?['riotClientVersion'] as String?;
      if (version != null && version.isNotEmpty) _gameVersion = version;
      _loaded = true;
      if (prefs != null && (_maps != null || _agents != null)) {
        await prefs.setString(_kMapsCache, jsonEncode((_maps ?? []).map(_encodeMap).toList()));
        await prefs.setString(_kAgentsCache, jsonEncode((_agents ?? []).map(_encodeAgent).toList()));
        await prefs.setInt(_kCacheAt, DateTime.now().millisecondsSinceEpoch);
      }
    } catch (_) {
      _loaded = true; // 失败也不反复重试; 调用方显示"暂不可用".
    }
  }

  Future<Map<String, dynamic>> _fetch(String url) async {
    final res = await _client.get(Uri.parse(url), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) return {};
    final decoded = jsonDecode(res.body);
    return decoded is Map<String, dynamic> ? decoded : {};
  }

  static List<TacticsMapInfo> _parseMaps(Map<String, dynamic> decoded) {
    final data = decoded['data'] as List<dynamic>? ?? [];
    final out = <TacticsMapInfo>[];
    for (final raw in data) {
      if (raw is! Map<String, dynamic>) continue;
      final uuid = raw['uuid'] as String? ?? '';
      final name = raw['displayName'] as String? ?? '';
      final minimap = raw['displayIcon'] as String? ?? '';
      if (uuid.isEmpty || name.isEmpty || minimap.isEmpty) continue;
      final xMul = (raw['xMultiplier'] as num? ?? 1).toDouble();
      final yMul = (raw['yMultiplier'] as num? ?? 1).toDouble();
      final xAdd = (raw['xScalarToAdd'] as num? ?? 0).toDouble();
      final yAdd = (raw['yScalarToAdd'] as num? ?? 0).toDouble();
      final callouts = <TacticsCallout>[];
      final rawCallouts = raw['callouts'] as List<dynamic>? ?? [];
      for (final c in rawCallouts) {
        if (c is! Map<String, dynamic>) continue;
        final region = c['regionName'] as String? ?? '';
        if (region.isEmpty) continue;
        final loc = c['location'] as Map<String, dynamic>?;
        final wx = (loc?['x'] as num? ?? 0).toDouble();
        final wy = (loc?['y'] as num? ?? 0).toDouble();
        final px = (wy * xMul + xAdd) / minimapSize;
        final py = (wx * yMul + yAdd) / minimapSize;
        callouts.add(TacticsCallout(
          regionName: region,
          superRegionName: c['superRegionName'] as String? ?? '',
          x: px.clamp(0, 1),
          y: py.clamp(0, 1),
        ));
      }
      out.add(TacticsMapInfo(
        uuid: uuid,
        displayName: name,
        minimapUrl: minimap,
        splashUrl: raw['splash'] as String? ?? '',
        callouts: callouts,
      ));
    }
    return out;
  }

  static List<TacticsAgentInfo> _parseAgents(Map<String, dynamic> decoded) {
    final data = decoded['data'] as List<dynamic>? ?? [];
    final out = <TacticsAgentInfo>[];
    for (final raw in data) {
      if (raw is! Map<String, dynamic>) continue;
      final uuid = raw['uuid'] as String? ?? '';
      final name = raw['displayName'] as String? ?? '';
      final icon = raw['displayIcon'] as String? ?? '';
      if (uuid.isEmpty || name.isEmpty || icon.isEmpty) continue;
      final abilities = <TacticsAbilityInfo>[];
      final rawAbilities = raw['abilities'] as List<dynamic>? ?? [];
      for (var i = 0; i < rawAbilities.length; i++) {
        final a = rawAbilities[i];
        if (a is! Map<String, dynamic>) continue;
        final slot = a['slot'] as String? ?? '';
        // slot 名 -> 序号: Grenade=0, Ability1=1, Ability2=2, Ultimate=3.
        final slotIndex = switch (slot) {
          'Grenade' => 0,
          'Ability1' => 1,
          'Ability2' => 2,
          'Ultimate' => 3,
          _ => i,
        };
        abilities.add(TacticsAbilityInfo(
          slot: slotIndex,
          displayName: a['displayName'] as String? ?? '',
          iconUrl: a['displayIcon'] as String? ?? '',
          description: a['description'] as String? ?? '',
        ));
      }
      out.add(TacticsAgentInfo(
        uuid: uuid,
        displayName: name,
        iconUrl: icon,
        role: (raw['role'] as Map<String, dynamic>?)?['displayName'] as String? ?? '',
        abilities: abilities,
      ));
    }
    out.sort((a, b) => a.displayName.compareTo(b.displayName));
    return out;
  }

  static Map<String, dynamic> _encodeMap(TacticsMapInfo m) => {
        'uuid': m.uuid,
        'displayName': m.displayName,
        'minimapUrl': m.minimapUrl,
        'splashUrl': m.splashUrl,
        'callouts': m.callouts.map((c) => {'regionName': c.regionName, 'superRegionName': c.superRegionName, 'x': c.x, 'y': c.y}).toList(),
      };

  static List<TacticsMapInfo> _decodeMaps(dynamic raw) {
    if (raw is! List) return [];
    return raw.whereType<Map<String, dynamic>>().map((m) {
      final callouts = (m['callouts'] as List<dynamic>? ?? []).whereType<Map<String, dynamic>>().map((c) => TacticsCallout(
            regionName: c['regionName'] as String? ?? '',
            superRegionName: c['superRegionName'] as String? ?? '',
            x: (c['x'] as num? ?? 0).toDouble(),
            y: (c['y'] as num? ?? 0).toDouble(),
          )).toList();
      return TacticsMapInfo(
        uuid: m['uuid'] as String? ?? '',
        displayName: m['displayName'] as String? ?? '',
        minimapUrl: m['minimapUrl'] as String? ?? '',
        splashUrl: m['splashUrl'] as String? ?? '',
        callouts: callouts,
      );
    }).toList();
  }

  static Map<String, dynamic> _encodeAgent(TacticsAgentInfo a) => {
        'uuid': a.uuid,
        'displayName': a.displayName,
        'iconUrl': a.iconUrl,
        'role': a.role,
        'abilities': a.abilities.map((x) => {'slot': x.slot, 'displayName': x.displayName, 'iconUrl': x.iconUrl, 'description': x.description}).toList(),
      };

  static List<TacticsAgentInfo> _decodeAgents(dynamic raw) {
    if (raw is! List) return [];
    return raw.whereType<Map<String, dynamic>>().map((a) {
      final abilities = (a['abilities'] as List<dynamic>? ?? []).whereType<Map<String, dynamic>>().map((x) => TacticsAbilityInfo(
            slot: (x['slot'] as num? ?? 0).toInt(),
            displayName: x['displayName'] as String? ?? '',
            iconUrl: x['iconUrl'] as String? ?? '',
            description: x['description'] as String? ?? '',
          )).toList();
      return TacticsAgentInfo(
        uuid: a['uuid'] as String? ?? '',
        displayName: a['displayName'] as String? ?? '',
        iconUrl: a['iconUrl'] as String? ?? '',
        role: a['role'] as String? ?? '',
        abilities: abilities,
      );
    }).toList();
  }

  /// 测试用: 直接注入数据, 不发请求.
  void injectForTest({List<TacticsMapInfo>? maps, List<TacticsAgentInfo>? agents}) {
    _maps = maps;
    _agents = agents;
    _loaded = true;
  }
}
