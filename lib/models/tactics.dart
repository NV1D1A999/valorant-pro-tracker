// 战术地图 MVP 数据模型 (2.0.0 D 阶段, 与后端 tactics_pages.data JSONB
// 结构一一对应, 见 TACTICS_TECH_REVIEW.md §4.1).
// 全部坐标归一化 (相对小地图图片的 0..1), 与缩放/平移无关.
// 校验规则与服务端一致: 每队最多 5 人; 同一步最多 1 人带爆能器;
// 技能标记的特工必须已在本步放置; 坐标须在 0..1 内.
import 'dart:math' as math;

import '../l10n/localization.dart';

class TacticsPlayer {
  final String id;
  final String side; // ally | enemy
  final String agentUuid;
  final String agentName;
  final String label;
  final double x;
  final double y;
  final bool hasSpike;

  const TacticsPlayer({
    required this.id,
    required this.side,
    required this.agentUuid,
    required this.agentName,
    this.label = '',
    required this.x,
    required this.y,
    this.hasSpike = false,
  });

  TacticsPlayer copyWith({double? x, double? y, bool? hasSpike, String? label, String? agentUuid, String? agentName}) {
    return TacticsPlayer(
      id: id,
      side: side,
      agentUuid: agentUuid ?? this.agentUuid,
      agentName: agentName ?? this.agentName,
      label: label ?? this.label,
      x: x ?? this.x,
      y: y ?? this.y,
      hasSpike: hasSpike ?? this.hasSpike,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'side': side,
        'agentUuid': agentUuid,
        'agentName': agentName,
        'label': label,
        'x': x,
        'y': y,
        'hasSpike': hasSpike,
      };

  static TacticsPlayer fromJson(Map<String, dynamic> json) {
    return TacticsPlayer(
      id: json['id'] as String? ?? '',
      side: json['side'] as String? ?? 'ally',
      agentUuid: json['agentUuid'] as String? ?? '',
      agentName: json['agentName'] as String? ?? '',
      label: json['label'] as String? ?? '',
      x: (json['x'] as num? ?? 0).toDouble(),
      y: (json['y'] as num? ?? 0).toDouble(),
      hasSpike: json['hasSpike'] as bool? ?? false,
    );
  }
}

class TacticsPoint {
  final double x;
  final double y;
  const TacticsPoint(this.x, this.y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  static TacticsPoint fromJson(Map<String, dynamic> json) {
    return TacticsPoint((json['x'] as num? ?? 0).toDouble(), (json['y'] as num? ?? 0).toDouble());
  }
}

class TacticsRoute {
  final String id;
  final String? playerId;
  final List<TacticsPoint> points;
  final bool dashed;
  final String color;
  const TacticsRoute({required this.id, this.playerId, required this.points, this.dashed = true, this.color = '#FFFFFF'});

  Map<String, dynamic> toJson() => {
        'id': id,
        if (playerId != null) 'playerId': playerId,
        'points': points.map((p) => p.toJson()).toList(),
        'dashed': dashed,
        'color': color,
      };

  static TacticsRoute fromJson(Map<String, dynamic> json) {
    final raw = json['points'] as List<dynamic>? ?? [];
    return TacticsRoute(
      id: json['id'] as String? ?? '',
      playerId: json['playerId'] as String?,
      points: raw.map((p) => TacticsPoint.fromJson(p as Map<String, dynamic>)).toList(),
      dashed: json['dashed'] as bool? ?? true,
      color: json['color'] as String? ?? '#FFFFFF',
    );
  }
}

class TacticsDrawing {
  final String id;
  final String kind; // pen | arrow | circle | rect | text
  final List<TacticsPoint> points;
  final TacticsPoint? from;
  final TacticsPoint? to;
  final TacticsPoint? center;
  final double? rx;
  final double? ry;
  final double? x;
  final double? y;
  final double? w;
  final double? h;
  final String? text;
  final String color;
  final double width;
  const TacticsDrawing({
    required this.id,
    required this.kind,
    this.points = const [],
    this.from,
    this.to,
    this.center,
    this.rx,
    this.ry,
    this.x,
    this.y,
    this.w,
    this.h,
    this.text,
    this.color = '#FFFFFF',
    this.width = 3,
  });

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{'id': id, 'kind': kind, 'color': color, 'width': width};
    if (points.isNotEmpty) m['points'] = points.map((p) => p.toJson()).toList();
    if (from != null) m['from'] = from!.toJson();
    if (to != null) m['to'] = to!.toJson();
    if (center != null) m['center'] = center!.toJson();
    if (rx != null) m['rx'] = rx;
    if (ry != null) m['ry'] = ry;
    if (x != null) m['x'] = x;
    if (y != null) m['y'] = y;
    if (w != null) m['w'] = w;
    if (h != null) m['h'] = h;
    if (text != null) m['text'] = text;
    return m;
  }

  static TacticsDrawing fromJson(Map<String, dynamic> json) {
    List<TacticsPoint> pts(List<dynamic>? raw) =>
        (raw ?? []).map((p) => TacticsPoint.fromJson(p as Map<String, dynamic>)).toList();
    TacticsPoint? pt(Object? v) => v is Map<String, dynamic> ? TacticsPoint.fromJson(v) : null;
    return TacticsDrawing(
      id: json['id'] as String? ?? '',
      kind: json['kind'] as String? ?? 'pen',
      points: pts(json['points'] as List<dynamic>?),
      from: pt(json['from']),
      to: pt(json['to']),
      center: pt(json['center']),
      rx: (json['rx'] as num?)?.toDouble(),
      ry: (json['ry'] as num?)?.toDouble(),
      x: (json['x'] as num?)?.toDouble(),
      y: (json['y'] as num?)?.toDouble(),
      w: (json['w'] as num?)?.toDouble(),
      h: (json['h'] as num?)?.toDouble(),
      text: json['text'] as String?,
      color: json['color'] as String? ?? '#FFFFFF',
      width: (json['width'] as num? ?? 3).toDouble(),
    );
  }
}

class TacticsAbility {
  final String id;
  final String agentUuid;
  final int abilitySlot;
  final double x;
  final double y;
  final double rotation;
  final String note;
  const TacticsAbility({
    required this.id,
    required this.agentUuid,
    required this.abilitySlot,
    required this.x,
    required this.y,
    this.rotation = 0,
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'agentUuid': agentUuid,
        'abilitySlot': abilitySlot,
        'x': x,
        'y': y,
        'rotation': rotation,
        'note': note,
      };

  static TacticsAbility fromJson(Map<String, dynamic> json) {
    return TacticsAbility(
      id: json['id'] as String? ?? '',
      agentUuid: json['agentUuid'] as String? ?? '',
      abilitySlot: (json['abilitySlot'] as num? ?? 0).toInt(),
      x: (json['x'] as num? ?? 0).toDouble(),
      y: (json['y'] as num? ?? 0).toDouble(),
      rotation: (json['rotation'] as num? ?? 0).toDouble(),
      note: json['note'] as String? ?? '',
    );
  }
}

/// 一步 (页) 的全部画布内容.
class TacticsPageData {
  final List<TacticsPlayer> players;
  final List<TacticsRoute> routes;
  final List<TacticsDrawing> drawings;
  final List<TacticsAbility> abilities;
  const TacticsPageData({
    this.players = const [],
    this.routes = const [],
    this.drawings = const [],
    this.abilities = const [],
  });

  factory TacticsPageData.empty() => const TacticsPageData();

  TacticsPageData copyWith({
    List<TacticsPlayer>? players,
    List<TacticsRoute>? routes,
    List<TacticsDrawing>? drawings,
    List<TacticsAbility>? abilities,
  }) {
    return TacticsPageData(
      players: players ?? this.players,
      routes: routes ?? this.routes,
      drawings: drawings ?? this.drawings,
      abilities: abilities ?? this.abilities,
    );
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'players': players.map((p) => p.toJson()).toList(),
        'routes': routes.map((r) => r.toJson()).toList(),
        'drawings': drawings.map((d) => d.toJson()).toList(),
        'abilities': abilities.map((a) => a.toJson()).toList(),
      };

  static TacticsPageData fromJson(Map<String, dynamic> json) {
    List<T> list<T>(Object? raw, T Function(Map<String, dynamic>) f) {
      if (raw is! List) return [];
      return raw.whereType<Map<String, dynamic>>().map(f).toList();
    }

    return TacticsPageData(
      players: list(json['players'], TacticsPlayer.fromJson),
      routes: list(json['routes'], TacticsRoute.fromJson),
      drawings: list(json['drawings'], TacticsDrawing.fromJson),
      abilities: list(json['abilities'], TacticsAbility.fromJson),
    );
  }

  /// 与服务端一致的校验, 返回第一条错误码 (2.0.8: 不再直接返回中文,
  /// 调用方用 state.t(tacticsErrorKey(code)) 显示本地化文案), 通过返回 null.
  String? validate() {
    final ally = players.where((p) => p.side == 'ally').length;
    final enemy = players.where((p) => p.side == 'enemy').length;
    if (ally > 5 || enemy > 5) return 'tooManyPlayers';
    if (players.where((p) => p.hasSpike).length > 1) return 'tooManySpikes';
    final ids = players.map((p) => p.id).toSet();
    if (ids.length != players.length) return 'duplicatePlayerId';
    final placedAgents = players.map((p) => p.agentUuid).toSet();
    for (final p in players) {
      if (p.agentUuid.isEmpty || p.agentName.isEmpty) return 'playerMissingAgent';
      if (p.x < 0 || p.x > 1 || p.y < 0 || p.y > 1) return 'playerOutOfBounds';
    }
    for (final r in routes) {
      if (r.points.length < 2) return 'routeTooShort';
      if (r.playerId != null && r.playerId!.isNotEmpty && !ids.contains(r.playerId)) return 'routeUnknownPlayer';
      for (final pt in r.points) {
        if (pt.x < 0 || pt.x > 1 || pt.y < 0 || pt.y > 1) return 'routePointOutOfBounds';
      }
    }
    for (final a in abilities) {
      if (!placedAgents.contains(a.agentUuid)) return 'abilityAgentNotPlaced';
      if (a.abilitySlot < 0 || a.abilitySlot > 3) return 'abilitySlotInvalid';
      if (a.x < 0 || a.x > 1 || a.y < 0 || a.y > 1) return 'abilityOutOfBounds';
    }
    for (final d in drawings) {
      if (d.kind == 'text' && (d.text == null || d.text!.trim().isEmpty)) return 'textEmpty';
    }
    return null;
  }

  /// 播放动画用: 某玩家沿其路线按弧长匀速插值的位置 (t: 0..1).
  /// 无路线时返回原位置.
  TacticsPoint playerPositionAt(String playerId, double t) {
    final player = players.where((p) => p.id == playerId).toList();
    if (player.isEmpty) return const TacticsPoint(0.5, 0.5);
    final base = TacticsPoint(player.first.x, player.first.y);
    final route = routes.where((r) => r.playerId == playerId).toList();
    if (route.isEmpty || route.first.points.length < 2) return base;
    final pts = route.first.points;
    final lengths = <double>[];
    var total = 0.0;
    for (var i = 0; i < pts.length - 1; i++) {
      final dx = pts[i + 1].x - pts[i].x;
      final dy = pts[i + 1].y - pts[i].y;
      final len = math.sqrt(dx * dx + dy * dy);
      lengths.add(len);
      total += len;
    }
    if (total <= 0) return base;
    var dist = t.clamp(0, 1) * total;
    for (var i = 0; i < lengths.length; i++) {
      if (dist <= lengths[i] || i == lengths.length - 1) {
        final f = lengths[i] <= 0 ? 0.0 : (dist / lengths[i]).clamp(0, 1);
        return TacticsPoint(
          pts[i].x + (pts[i + 1].x - pts[i].x) * f,
          pts[i].y + (pts[i + 1].y - pts[i].y) * f,
        );
      }
      dist -= lengths[i];
    }
    return pts.last;
  }
}

class TacticsPage {
  final String id;
  final int pageIndex;
  final String name;
  final String notes;
  final TacticsPageData data;
  const TacticsPage({required this.id, required this.pageIndex, required this.name, required this.notes, required this.data});

  TacticsPage copyWith({String? name, String? notes, TacticsPageData? data}) {
    return TacticsPage(id: id, pageIndex: pageIndex, name: name ?? this.name, notes: notes ?? this.notes, data: data ?? this.data);
  }

  Map<String, dynamic> toJson() => {'name': name, 'notes': notes, 'data': data.toJson()};

  static TacticsPage fromJson(Map<String, dynamic> json) {
    return TacticsPage(
      id: json['id'] as String? ?? '',
      pageIndex: (json['pageIndex'] as num? ?? 0).toInt(),
      name: json['name'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      data: TacticsPageData.fromJson(json['data'] as Map<String, dynamic>? ?? {}),
    );
  }
}

class TacticsPlan {
  final String id;
  final String ownerUserId;
  final String name;
  final String mapUuid;
  final String mapName;
  final String? mapAssetVersion;
  final String side; // attack | defense
  final String category; // a | b | fake | clutch | custom
  final String? folderId;
  final bool isFavorite;
  final int version;
  final int pageCount;
  final String access; // owner | edit | view
  final bool sharedWithMe;
  final String createdAt;
  final String updatedAt;

  const TacticsPlan({
    required this.id,
    required this.ownerUserId,
    required this.name,
    required this.mapUuid,
    required this.mapName,
    this.mapAssetVersion,
    required this.side,
    required this.category,
    this.folderId,
    this.isFavorite = false,
    required this.version,
    this.pageCount = 0,
    this.access = 'owner',
    this.sharedWithMe = false,
    this.createdAt = '',
    this.updatedAt = '',
  });

  static const List<String> categoryCodes = ['a', 'b', 'fake', 'clutch', 'custom'];

  static const Map<String, String> _categoryKeys = {
    'a': 'tacticsCatA',
    'b': 'tacticsCatB',
    'fake': 'tacticsCatFake',
    'clutch': 'tacticsCatClutch',
    'custom': 'tacticsCatCustom',
  };

  /// 分类名本地化 (2.0.8): 旧 categoryNames/sideName 只返回中文, 改走 tr().
  static String categoryNameForCode(String code, String locale) =>
      tr(locale, _categoryKeys[code] ?? 'tacticsCatCustom');

  String categoryNameFor(String locale) => categoryNameForCode(category, locale);
  String sideNameFor(String locale) =>
      tr(locale, side == 'attack' ? 'tacticsAttack' : 'tacticsDefense');
  bool get canEdit => access == 'owner' || access == 'edit';

  static TacticsPlan fromJson(Map<String, dynamic> json) {
    return TacticsPlan(
      id: json['id'] as String? ?? '',
      ownerUserId: json['ownerUserId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      mapUuid: json['mapUuid'] as String? ?? '',
      mapName: json['mapName'] as String? ?? '',
      mapAssetVersion: json['mapAssetVersion'] as String?,
      side: json['side'] as String? ?? 'attack',
      category: json['category'] as String? ?? 'custom',
      folderId: json['folderId'] as String?,
      isFavorite: json['isFavorite'] as bool? ?? false,
      version: (json['version'] as num? ?? 1).toInt(),
      pageCount: (json['pageCount'] as num? ?? 0).toInt(),
      access: json['access'] as String? ?? 'owner',
      sharedWithMe: json['sharedWithMe'] as bool? ?? false,
      createdAt: json['createdAt'] as String? ?? '',
      updatedAt: json['updatedAt'] as String? ?? '',
    );
  }
}

class TacticsLimits {
  final String plan; // free | pro
  final int? limit;
  final int used;
  final int? remaining;
  final String day;
  final String resetAt;
  final bool enabled;

  const TacticsLimits({
    required this.plan,
    required this.limit,
    required this.used,
    required this.remaining,
    required this.day,
    required this.resetAt,
    required this.enabled,
  });

  factory TacticsLimits.empty() => const TacticsLimits(
        plan: 'free',
        limit: 5,
        used: 0,
        remaining: 5,
        day: '',
        resetAt: '',
        enabled: true,
      );

  static TacticsLimits fromJson(Map<String, dynamic> json) {
    return TacticsLimits(
      plan: json['plan'] as String? ?? 'free',
      limit: (json['limit'] as num?)?.toInt(),
      used: (json['used'] as num? ?? 0).toInt(),
      remaining: (json['remaining'] as num?)?.toInt(),
      day: json['day'] as String? ?? '',
      resetAt: json['resetAt'] as String? ?? '',
      enabled: json['enabled'] as bool? ?? true,
    );
  }

  /// 今日剩余新建次数 (2.0.8: 按 locale 本地化; 旧 getter 只返回中文).
  String remainingText(String locale) {
    if (!enabled || limit == null) return tr(locale, 'tacticsRemainingUnlimited');
    return tr(locale, 'tacticsRemaining', params: {'n': '${remaining ?? 0}'});
  }
}

/// 生成客户端幂等键 (每次新建一个 UUID 风格键; 服务端唯一索引保证
/// 同一键重复提交只算一次).
String newIdempotencyKey() {
  final r = math.Random.secure();
  String hex(int n) => List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-${hex(4)}-${hex(4)}-${hex(12)}';
}

/// 战术校验 / 编辑器错误码 -> i18n key (2.0.8).
/// TacticsPageData.validate() 与 TacticsEditorState 的 addPlayer /
/// toggleSpike / addAbility 返回错误码, 调用方用
/// state.t(tacticsErrorKey(code)) 显示本地化文案.
const Map<String, String> tacticsValidationErrorKeys = {
  'tooManyPlayers': 'tacticsErrTooManyPlayers',
  'tooManySpikes': 'tacticsErrTooManySpikes',
  'duplicatePlayerId': 'tacticsErrDuplicatePlayerId',
  'playerMissingAgent': 'tacticsErrPlayerMissingAgent',
  'playerOutOfBounds': 'tacticsErrPlayerOutOfBounds',
  'routeTooShort': 'tacticsErrRouteTooShort',
  'routeUnknownPlayer': 'tacticsErrRouteUnknownPlayer',
  'routePointOutOfBounds': 'tacticsErrRoutePointOutOfBounds',
  'abilityAgentNotPlaced': 'tacticsErrAbilityAgentNotPlaced',
  'abilitySlotInvalid': 'tacticsErrAbilitySlotInvalid',
  'abilityOutOfBounds': 'tacticsErrAbilityOutOfBounds',
  'textEmpty': 'tacticsErrTextEmpty',
  'playerNotFound': 'tacticsErrPlayerNotFound',
};

String tacticsErrorKey(String code) =>
    tacticsValidationErrorKeys[code] ?? 'tacticsErrUnknown';
