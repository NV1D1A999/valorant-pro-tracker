// 个人电竞名片 — 数据层 (2.1.2 新功能).
//
// 名片公开设置走后端 GET/PUT /api/v1/player-card. 该接口未上线
// 时 (404 / 未实现 / 未登录) 设置只存本机 SharedPreferences,
// 页面如实标注"仅保存在本机", 绝不崩溃 — 接口缺口见最终报告.
// 软件账号与 Riot 游戏账号相互独立: 名片只展示用户授权公开的
// 数据; 公开开关默认关, 未授权时 Riot 战绩区显示"未公开".
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_client.dart';

/// 名片公开 / 授权设置.
class PlayerCardSettings {
  /// 整张名片是否公开 (他人凭链接可见).
  final bool isPublic;

  /// 是否公开 Riot 战绩数据 (段位 / 胜率 / K-D / ACS / 爆头率等).
  /// 关 = 名片只显示软件账号信息, 不显示任何游戏数据.
  final bool riotDataPublic;

  /// 模板 id (classic / crimson / frost).
  final String templateId;

  /// 自定义背景色 (ARGB hex, 如 FF1D1D1F; null = 跟模板).
  final String? backgroundHex;

  /// 后端返回的个人主页链接 (接口未上线时为 null).
  final String? shareUrl;

  const PlayerCardSettings({
    this.isPublic = false,
    this.riotDataPublic = false,
    this.templateId = 'classic',
    this.backgroundHex,
    this.shareUrl,
  });

  PlayerCardSettings copyWith({
    bool? isPublic,
    bool? riotDataPublic,
    String? templateId,
    String? backgroundHex,
    String? shareUrl,
  }) =>
      PlayerCardSettings(
        isPublic: isPublic ?? this.isPublic,
        riotDataPublic: riotDataPublic ?? this.riotDataPublic,
        templateId: templateId ?? this.templateId,
        backgroundHex: backgroundHex ?? this.backgroundHex,
        shareUrl: shareUrl ?? this.shareUrl,
      );

  factory PlayerCardSettings.fromJson(Map<String, dynamic> j) =>
      PlayerCardSettings(
        isPublic: j['isPublic'] == true,
        riotDataPublic: j['riotDataPublic'] == true,
        templateId: (j['templateId'] as String?) ?? 'classic',
        backgroundHex: j['backgroundHex'] as String?,
        shareUrl: j['shareUrl'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'isPublic': isPublic,
        'riotDataPublic': riotDataPublic,
        'templateId': templateId,
        if (backgroundHex != null) 'backgroundHex': backgroundHex,
      };

  @override
  bool operator ==(Object other) =>
      other is PlayerCardSettings &&
      isPublic == other.isPublic &&
      riotDataPublic == other.riotDataPublic &&
      templateId == other.templateId &&
      backgroundHex == other.backgroundHex &&
      shareUrl == other.shareUrl;

  @override
  int get hashCode => Object.hash(
        isPublic,
        riotDataPublic,
        templateId,
        backgroundHex,
        shareUrl,
      );
}

/// 名片模板 (仅配色, 不改数据): id / 名称 / 卡片底色.
class PlayerCardTemplate {
  final String id;
  final String name;
  final int backgroundColor;
  const PlayerCardTemplate({
    required this.id,
    required this.name,
    required this.backgroundColor,
  });
}

const List<PlayerCardTemplate> playerCardTemplates = [
  PlayerCardTemplate(id: 'classic', name: '经典黑', backgroundColor: 0xFF1D1D1F),
  PlayerCardTemplate(id: 'crimson', name: '深红', backgroundColor: 0xFF3A0E0C),
  PlayerCardTemplate(id: 'frost', name: '冷灰蓝', backgroundColor: 0xFF16202A),
];

PlayerCardTemplate templateById(String id) => playerCardTemplates.firstWhere(
      (t) => t.id == id,
      orElse: () => playerCardTemplates.first,
    );

class PlayerCardApiException implements Exception {
  final String code;
  final String message;
  const PlayerCardApiException(this.code, this.message);
}

/// 名片设置后端客户端 (与 TacticsApi 同款写法; 401 不自动刷新,
/// 调用方不持有 AppState 的私有刷新回调, 401 即按未登录处理).
class PlayerCardApi {
  final String backendBaseUrl;
  final String? Function() tokenProvider;
  final http.Client _client;
  final SharedPreferences? prefs;

  /// true = 最近一次读写走了后端; false = 只存本机 (接口未上线).
  bool lastUsedBackend = false;

  static const Duration requestTimeout = Duration(seconds: 30);
  static const String _localKey = 'player_card_settings_v1';

  PlayerCardApi({
    required this.backendBaseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.prefs,
  }) : _client = client ?? ProxyHttpClient();

  String get _base => backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> _headers(String? token) => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty)
          'Authorization': 'Bearer $token',
      };

  PlayerCardSettings _readLocal() {
    final raw = prefs?.getString(_localKey);
    if (raw == null) return const PlayerCardSettings();
    try {
      final j = jsonDecode(raw);
      if (j is Map<String, dynamic>) {
        return PlayerCardSettings.fromJson(j);
      }
    } catch (_) {
      // 本机损坏的设置丢弃, 用默认.
    }
    return const PlayerCardSettings();
  }

  Future<void> _writeLocal(PlayerCardSettings s) async {
    await prefs?.setString(_localKey, jsonEncode(s.toJson()));
  }

  /// 读设置: 后端优先, 失败回退本机. 绝不抛错.
  Future<PlayerCardSettings> load() async {
    if (_base.isEmpty) {
      lastUsedBackend = false;
      return _readLocal();
    }
    try {
      final uri = Uri.parse('$_base/api/v1/player-card');
      final res = await _client
          .get(uri, headers: _headers(tokenProvider()))
          .timeout(requestTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        lastUsedBackend = false;
        return _readLocal();
      }
      final body = jsonDecode(res.body);
      if (body is! Map<String, dynamic>) {
        lastUsedBackend = false;
        return _readLocal();
      }
      lastUsedBackend = true;
      final settings = PlayerCardSettings.fromJson(body);
      await _writeLocal(settings);
      return settings;
    } catch (_) {
      lastUsedBackend = false;
      return _readLocal();
    }
  }

  /// 写设置: 先存本机, 再尝试同步后端; 后端未上线时返回 false
  /// (仅本机生效), 页面据此标注. 绝不抛错.
  Future<bool> save(PlayerCardSettings settings) async {
    await _writeLocal(settings);
    if (_base.isEmpty) {
      lastUsedBackend = false;
      return false;
    }
    try {
      final uri = Uri.parse('$_base/api/v1/player-card');
      final res = await _client
          .put(uri,
              headers: _headers(tokenProvider()),
              body: jsonEncode(settings.toJson()))
          .timeout(requestTimeout);
      lastUsedBackend = res.statusCode >= 200 && res.statusCode < 300;
      return lastUsedBackend;
    } catch (_) {
      lastUsedBackend = false;
      return false;
    }
  }
}
