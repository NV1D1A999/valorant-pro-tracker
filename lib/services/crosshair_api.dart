// 职业选手准星与设置库 — 数据层 (2.1.2 新功能).
//
// 两部分:
// 1) CrosshairSettings: Valorant 准星代码解析 / 生成. 代码格式为
//    分号分隔的 key;value 串, 只有与默认值不同的项才会写出, 所以短
//    代码不是不完整的代码. 键表与默认值按 livecounts.nl 的
//    "Valorant Crosshair Generator and Code Importer" (其键表来自
//    开源 valapi 准星库与 ProSettings.net 准星生成器两个独立解析器
//    的交叉核对) — Riot 未公开官方格式, 社区解析器是唯一依据.
//    预览只画主准星 (P 段); A (开镜) / S (狙击镜) 段不影响主准星
//    外观, 解析时跳过. 移动/开火误差只在移动/开火时扩散线条,
//    静态预览不画扩散, 界面会注明.
// 2) CrosshairApi: 后端 GET /api/v1/crosshairs (分页 + 本地缓存)
//    与收藏 POST/DELETE /api/v1/crosshairs/:id/favorite. 后端接口
//    未上线时 (404 / 未实现) 回退到内置种子数据, 收藏只存本机,
//    绝不崩溃 — 接口缺口见 seedProSettings 注释与最终报告.
// 种子规则: 每条必须有可公开追溯的来源 + 核实日期; 核实不了的
// 标待核实或不收录, 绝不编造准星代码 / DPI / 灵敏度.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart' show Color;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_client.dart';

/// Valorant 准星颜色 (P 段 c 键; 0-8, 见 livecounts.nl 键表).
/// 游戏内实际色值未公开, 这里用最接近的常见值近似, 仅用于预览渲染.
const Map<int, int> crosshairColorValues = {
  0: 0xFFFFFFFF, // 白
  1: 0xFF00FF00, // 绿
  2: 0xFF9ACD32, // 黄绿
  3: 0xFFCCFF00, // 绿黄
  4: 0xFFFFFF00, // 黄
  5: 0xFF00FFFF, // 青
  6: 0xFFFF69B4, // 粉
  7: 0xFFFF0000, // 红
};

/// 准星主准星 (P 段) 的解析结果. 未在代码里出现的键取游戏默认值.
class CrosshairSettings {
  /// 颜色 id (0-8; 8 = 自定义, 看 [customColorHex]).
  final int colorId;

  /// 自定义颜色 (c;8 时 u 键的 8 位 RGBA hex, 如 00DD00FF).
  final String? customColorHex;

  /// 描边开关 (h 键, 默认开).
  final bool outlines;

  /// 描边粗细 (t 键, 1-6, 默认 1).
  final int outlineThickness;

  /// 描边不透明度 (o 键, 0-1, 默认 0.5).
  final double outlineOpacity;

  /// 准星点开关 (d 键, 默认关).
  final bool centerDot;

  /// 准星点粗细 (z 键, 1-6, 默认 2).
  final int dotThickness;

  /// 准星点不透明度 (a 键, 0-1, 默认 1).
  final double dotOpacity;

  /// 内线开关 (0b, 默认开).
  final bool innerShow;

  /// 内线不透明度 (0a, 默认 0.8).
  final double innerOpacity;

  /// 内线长度 (0l, 0-20, 默认 6).
  final int innerLength;

  /// 内线上下长度是否与左右分开 (0g, 默认否).
  final bool innerSeparateVertical;

  /// 内线上下长度 (0v, 默认 6).
  final int innerVerticalLength;

  /// 内线粗细 (0t, 0-10, 默认 2).
  final int innerThickness;

  /// 内线间距 (0o, 0-20, 默认 3).
  final int innerOffset;

  /// 外线开关 (1b, 默认开).
  final bool outerShow;

  /// 外线不透明度 (1a, 默认 0.35).
  final double outerOpacity;

  /// 外线长度 (1l, 0-10, 默认 2).
  final int outerLength;

  /// 外线上下长度是否与左右分开 (1g, 默认否).
  final bool outerSeparateVertical;

  /// 外线上下长度 (1v, 默认 2).
  final int outerVerticalLength;

  /// 外线粗细 (1t, 0-10, 默认 2).
  final int outerThickness;

  /// 外线间距 (1o, 0-40, 默认 10).
  final int outerOffset;

  const CrosshairSettings({
    this.colorId = 0,
    this.customColorHex,
    this.outlines = true,
    this.outlineThickness = 1,
    this.outlineOpacity = 0.5,
    this.centerDot = false,
    this.dotThickness = 2,
    this.dotOpacity = 1,
    this.innerShow = true,
    this.innerOpacity = 0.8,
    this.innerLength = 6,
    this.innerSeparateVertical = false,
    this.innerVerticalLength = 6,
    this.innerThickness = 2,
    this.innerOffset = 3,
    this.outerShow = true,
    this.outerOpacity = 0.35,
    this.outerLength = 2,
    this.outerSeparateVertical = false,
    this.outerVerticalLength = 2,
    this.outerThickness = 2,
    this.outerOffset = 10,
  });

  /// 游戏默认准星 (代码 `0`).
  static const CrosshairSettings defaults = CrosshairSettings();

  CrosshairSettings copyWith({
    int? colorId,
    String? customColorHex,
    bool? outlines,
    int? outlineThickness,
    double? outlineOpacity,
    bool? centerDot,
    int? dotThickness,
    double? dotOpacity,
    bool? innerShow,
    double? innerOpacity,
    int? innerLength,
    bool? innerSeparateVertical,
    int? innerVerticalLength,
    int? innerThickness,
    int? innerOffset,
    bool? outerShow,
    double? outerOpacity,
    int? outerLength,
    bool? outerSeparateVertical,
    int? outerVerticalLength,
    int? outerThickness,
    int? outerOffset,
  }) =>
      CrosshairSettings(
        colorId: colorId ?? this.colorId,
        customColorHex: customColorHex ?? this.customColorHex,
        outlines: outlines ?? this.outlines,
        outlineThickness: outlineThickness ?? this.outlineThickness,
        outlineOpacity: outlineOpacity ?? this.outlineOpacity,
        centerDot: centerDot ?? this.centerDot,
        dotThickness: dotThickness ?? this.dotThickness,
        dotOpacity: dotOpacity ?? this.dotOpacity,
        innerShow: innerShow ?? this.innerShow,
        innerOpacity: innerOpacity ?? this.innerOpacity,
        innerLength: innerLength ?? this.innerLength,
        innerSeparateVertical:
            innerSeparateVertical ?? this.innerSeparateVertical,
        innerVerticalLength: innerVerticalLength ?? this.innerVerticalLength,
        innerThickness: innerThickness ?? this.innerThickness,
        innerOffset: innerOffset ?? this.innerOffset,
        outerShow: outerShow ?? this.outerShow,
        outerOpacity: outerOpacity ?? this.outerOpacity,
        outerLength: outerLength ?? this.outerLength,
        outerSeparateVertical:
            outerSeparateVertical ?? this.outerSeparateVertical,
        outerVerticalLength: outerVerticalLength ?? this.outerVerticalLength,
        outerThickness: outerThickness ?? this.outerThickness,
        outerOffset: outerOffset ?? this.outerOffset,
      );

  /// 解析后的主准星颜色 (自定义时按 u 键 hex, 否则按色板).
  Color get color {
    if (colorId == 8 && customColorHex != null) {
      final hex = customColorHex!.replaceAll('#', '');
      final v = int.tryParse(hex, radix: 16);
      if (v != null) {
        // 8 位 RGBA -> ARGB.
        if (hex.length == 8) {
          return Color(((v & 0xFF) << 24) | ((v >> 8) & 0xFFFFFF));
        }
        return Color(0xFF000000 | v);
      }
    }
    return Color(crosshairColorValues[colorId] ?? 0xFFFFFFFF);
  }

  /// 描边是否实际可见 (开关开且不透明度 > 0).
  bool get outlinesVisible => outlines && outlineOpacity > 0;

  /// 解析准星代码; 格式非法时返回 null (调用方显示占位, 不崩溃).
  /// 只读 P 段 (A 开镜 / S 狙击镜段跳过, 不影响主准星预览).
  static CrosshairSettings? tryParse(String code) {
    final raw = code.trim();
    if (raw.isEmpty) return null;
    final parts = raw.split(';');
    if (parts.isEmpty || parts.first.trim() != '0') return null;
    // key;value 成对出现; 末尾多一个空段也算合法 (容忍尾部分号).
    if (parts.length < 2) return defaults;
    var colorId = 0;
    String? customColorHex;
    var outlines = true;
    var outlineThickness = 1;
    var outlineOpacity = 0.5;
    var centerDot = false;
    var dotThickness = 2;
    var dotOpacity = 1.0;
    var innerShow = true;
    var innerOpacity = 0.8;
    var innerLength = 6;
    var innerSeparateVertical = false;
    var innerVerticalLength = 6;
    var innerThickness = 2;
    var innerOffset = 3;
    var outerShow = true;
    var outerOpacity = 0.35;
    var outerLength = 2;
    var outerSeparateVertical = false;
    var outerVerticalLength = 2;
    var outerThickness = 2;
    var outerOffset = 10;

    int? asInt(String s) => int.tryParse(s);
    double? asDouble(String s) => double.tryParse(s);

    // 只解析 P 段: 遇到 A 或 S 段即停止 (其后的键属于其它段).
    var inPrimary = false;
    var i = 1;
    while (i + 1 < parts.length) {
      final key = parts[i].trim();
      final value = parts[i + 1].trim();
      if (key == 'P') {
        inPrimary = true;
        i += 1;
        continue;
      }
      if (key == 'A' || key == 'S') break;
      if (!inPrimary) {
        // 通用段 (p/c/s): 与主准星外观无关, 跳过.
        i += 2;
        continue;
      }
      switch (key) {
        case 'c':
          colorId = asInt(value) ?? colorId;
        case 'u':
          customColorHex = value;
        case 'h':
          outlines = (asInt(value) ?? 1) != 0;
        case 't':
          outlineThickness = asInt(value) ?? outlineThickness;
        case 'o':
          outlineOpacity = asDouble(value) ?? outlineOpacity;
        case 'd':
          centerDot = (asInt(value) ?? 0) != 0;
        case 'z':
          dotThickness = asInt(value) ?? dotThickness;
        case 'a':
          dotOpacity = asDouble(value) ?? dotOpacity;
        case '0b':
          innerShow = (asInt(value) ?? 1) != 0;
        case '0a':
          innerOpacity = asDouble(value) ?? innerOpacity;
        case '0l':
          innerLength = asInt(value) ?? innerLength;
        case '0g':
          innerSeparateVertical = (asInt(value) ?? 0) != 0;
        case '0v':
          innerVerticalLength = asInt(value) ?? innerVerticalLength;
        case '0t':
          innerThickness = asInt(value) ?? innerThickness;
        case '0o':
          innerOffset = asInt(value) ?? innerOffset;
        case '1b':
          outerShow = (asInt(value) ?? 1) != 0;
        case '1a':
          outerOpacity = asDouble(value) ?? outerOpacity;
        case '1l':
          outerLength = asInt(value) ?? outerLength;
        case '1g':
          outerSeparateVertical = (asInt(value) ?? 0) != 0;
        case '1v':
          outerVerticalLength = asInt(value) ?? outerVerticalLength;
        case '1t':
          outerThickness = asInt(value) ?? outerThickness;
        case '1o':
          outerOffset = asInt(value) ?? outerOffset;
        // 0m/0f/0e/1m/1f/1e (移动/开火误差) 只影响动态扩散,
        // 静态预览不画, 忽略. 其它未知键同样忽略, 向前兼容.
      }
      i += 2;
    }
    return CrosshairSettings(
      colorId: colorId.clamp(0, 8),
      customColorHex: customColorHex,
      outlines: outlines,
      outlineThickness: outlineThickness.clamp(1, 6),
      outlineOpacity: outlineOpacity.clamp(0.0, 1.0).toDouble(),
      centerDot: centerDot,
      dotThickness: dotThickness.clamp(1, 6),
      dotOpacity: dotOpacity.clamp(0.0, 1.0).toDouble(),
      innerShow: innerShow,
      innerOpacity: innerOpacity.clamp(0.0, 1.0).toDouble(),
      innerLength: innerLength.clamp(0, 20),
      innerSeparateVertical: innerSeparateVertical,
      innerVerticalLength: innerVerticalLength.clamp(0, 20),
      innerThickness: innerThickness.clamp(0, 10),
      innerOffset: innerOffset.clamp(0, 20),
      outerShow: outerShow,
      outerOpacity: outerOpacity.clamp(0.0, 1.0).toDouble(),
      outerLength: outerLength.clamp(0, 10),
      outerSeparateVertical: outerSeparateVertical,
      outerVerticalLength: outerVerticalLength.clamp(0, 10),
      outerThickness: outerThickness.clamp(0, 10),
      outerOffset: outerOffset.clamp(0, 40),
    );
  }

  /// 生成准星代码 (编辑器用): 只写出与默认值不同的键, 按游戏内
  /// 导出顺序排列. round-trip 不保证字符串相同, 但解析结果相同.
  String toCode() {
    final b = StringBuffer('0;s;1;P');
    void kv(String k, Object v) => b.write(';$k;$v');
    String fmt(double v) =>
        v == v.truncateToDouble() ? '${v.truncate()}' : '$v';
    if (colorId != 0) kv('c', colorId);
    if (colorId == 8 && customColorHex != null) {
      kv('u', customColorHex!);
      kv('b', 1);
    }
    if (!outlines) kv('h', 0);
    if (outlineThickness != 1) kv('t', outlineThickness);
    if (outlineOpacity != 0.5) kv('o', fmt(outlineOpacity));
    if (centerDot) kv('d', 1);
    if (dotThickness != 2) kv('z', dotThickness);
    if (dotOpacity != 1) kv('a', fmt(dotOpacity));
    if (!innerShow) kv('0b', 0);
    if (innerOpacity != 0.8) kv('0a', fmt(innerOpacity));
    if (innerLength != 6) kv('0l', innerLength);
    if (innerSeparateVertical) kv('0g', 1);
    if (innerVerticalLength != 6) kv('0v', innerVerticalLength);
    if (innerThickness != 2) kv('0t', innerThickness);
    if (innerOffset != 3) kv('0o', innerOffset);
    if (!outerShow) kv('1b', 0);
    if (outerOpacity != 0.35) kv('1a', fmt(outerOpacity));
    if (outerLength != 2) kv('1l', outerLength);
    if (outerSeparateVertical) kv('1g', 1);
    if (outerVerticalLength != 2) kv('1v', outerVerticalLength);
    if (outerThickness != 2) kv('1t', outerThickness);
    if (outerOffset != 10) kv('1o', outerOffset);
    return b.toString();
  }

  @override
  bool operator ==(Object other) =>
      other is CrosshairSettings &&
      colorId == other.colorId &&
      customColorHex == other.customColorHex &&
      outlines == other.outlines &&
      outlineThickness == other.outlineThickness &&
      outlineOpacity == other.outlineOpacity &&
      centerDot == other.centerDot &&
      dotThickness == other.dotThickness &&
      dotOpacity == other.dotOpacity &&
      innerShow == other.innerShow &&
      innerOpacity == other.innerOpacity &&
      innerLength == other.innerLength &&
      innerSeparateVertical == other.innerSeparateVertical &&
      innerVerticalLength == other.innerVerticalLength &&
      innerThickness == other.innerThickness &&
      innerOffset == other.innerOffset &&
      outerShow == other.outerShow &&
      outerOpacity == other.outerOpacity &&
      outerLength == other.outerLength &&
      outerSeparateVertical == other.outerSeparateVertical &&
      outerVerticalLength == other.outerVerticalLength &&
      outerThickness == other.outerThickness &&
      outerOffset == other.outerOffset;

  @override
  int get hashCode => Object.hashAll([
        colorId,
        customColorHex,
        outlines,
        outlineThickness,
        outlineOpacity,
        centerDot,
        dotThickness,
        dotOpacity,
        innerShow,
        innerOpacity,
        innerLength,
        innerSeparateVertical,
        innerVerticalLength,
        innerThickness,
        innerOffset,
        outerShow,
        outerOpacity,
        outerLength,
        outerSeparateVertical,
        outerVerticalLength,
        outerThickness,
        outerOffset,
      ]);
}

/// eDPI = DPI × 游戏内灵敏度.
double edpiOf(int dpi, double sensitivity) => dpi * sensitivity;

/// cm/360: Valorant 每鼠标计数转 0.07° (mouse-sensitivity.com /
/// DCPROSENS 公开的 yaw 常数), 一圈需 360/0.07 = 5142.857 计数;
/// 厘米 = 5142.857 / eDPI × 2.54. 校验: eDPI 240 -> 54.43 cm
/// (与 DCPROSENS 的 TenZ 240 eDPI = 54.43 cm 一致).
double cm360Of(double edpi) {
  if (edpi <= 0) return double.nan;
  return 360 / 0.07 / edpi * 2.54;
}

/// 一名职业选手的准星 + 灵敏度设置 (一条种子 / 一条后端记录).
class ProPlayerSetting {
  final String id;
  final String playerName;
  final String team;
  final List<String> mainAgents;
  final String crosshairCode;
  final int dpi;
  final double sensitivity;

  /// 来源 (如 ProSettings.net) — 每条必须可公开追溯.
  final String source;

  /// 来源最后核实日期 (yyyy-MM-dd). 选手随时会改设置, 本字段
  /// 即快照日期, 界面原样展示, 不冒充"当前正在用".
  final String verifiedDate;

  /// 该条是否已核实 (false = 待核实, 界面打标记).
  final bool verified;

  const ProPlayerSetting({
    required this.id,
    required this.playerName,
    required this.team,
    this.mainAgents = const [],
    required this.crosshairCode,
    required this.dpi,
    required this.sensitivity,
    required this.source,
    required this.verifiedDate,
    this.verified = true,
  });

  double get edpi => edpiOf(dpi, sensitivity);
  double get cm360 => cm360Of(edpi);

  factory ProPlayerSetting.fromJson(Map<String, dynamic> j) {
    int asInt(dynamic v, [int d = 0]) =>
        v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? d;
    double asDouble(dynamic v, [double d = 0]) =>
        v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? d;
    return ProPlayerSetting(
      id: (j['id'] ?? j['playerName'] ?? '').toString(),
      playerName: (j['playerName'] ?? '').toString(),
      team: (j['team'] ?? '').toString(),
      mainAgents: (j['mainAgents'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      crosshairCode: (j['crosshairCode'] ?? '').toString(),
      dpi: asInt(j['dpi']),
      sensitivity: asDouble(j['sensitivity']),
      source: (j['source'] ?? '').toString(),
      verifiedDate: (j['verifiedDate'] ?? '').toString(),
      verified: j['verified'] != false,
    );
  }
}

/// 内置种子数据 — 后端 GET /api/v1/crosshairs 未上线时的回退.
///
/// 来源: ProSettings.net 2026-10-28 快照, 经
/// game.antewise.com《VALORANT Crosshair Codes: Pro Codes and How
/// to Import》整理并与 ESBlitz 532 条解码职业准星数据集交叉核对
/// (该文原话). 准星代码 / DPI / 灵敏度逐字照录, 未改动.
/// 战队与主玩特工为同一时期公开信息, 选手转会/换特工后可能变化,
/// 界面以"快照"口径展示, 不宣称实时.
/// 注意: 各公开库对同一选手的数值常有出入 (如 TenZ 在不同日期
/// 的快照里 eDPI 有 128 / 160 / 224 / 240 / 312 / 326 等多个
/// 版本), 种子只认这一个带日期的快照, 不混用多家数据.
const List<ProPlayerSetting> seedProSettings = [
  ProPlayerSetting(
    id: 'seed-tenz',
    playerName: 'TenZ',
    team: 'Sentinels',
    mainAgents: ['Jett'],
    crosshairCode:
        '0;s;1;P;c;5;o;0;f;0;0l;2;0v;2;0g;1;0o;1;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.14,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-aspas',
    playerName: 'aspas',
    team: 'MIBR',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;h;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.40,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-derke',
    playerName: 'Derke',
    team: 'Fnatic',
    mainAgents: ['Jett'],
    crosshairCode:
        '0;P;o;1;0t;1;0l;4;0o;2;0a;1;0f;0;1t;0;1l;1;1o;0;1a;1;1m;0;1f;0',
    dpi: 400,
    sensitivity: 0.74,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-boaster',
    playerName: 'Boaster',
    team: 'Fnatic',
    mainAgents: ['Sova'],
    crosshairCode:
        '0;s;1;P;c;1;o;1;d;1;0l;0;0o;2;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;S;c;1;o;1',
    dpi: 800,
    sensitivity: 0.20,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-nats',
    playerName: 'nAts',
    team: 'Team Liquid',
    mainAgents: ['Viper'],
    crosshairCode: '0;P;c;1;o;1;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.49,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-jinggg',
    playerName: 'Jinggg',
    team: 'Paper Rex',
    mainAgents: ['Raze'],
    crosshairCode:
        '0;s;1;P;c;5;o;1;f;0;m;1;0t;3;0l;0;0v;1;0g;1;0o;0;0a;1;0f;0;1t;1;1l;4;1g;1;1o;0;1a;1;1m;0;1f;0;S;c;5;o;1',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-zekken',
    playerName: 'Zekken',
    team: 'Sentinels',
    mainAgents: ['Jett'],
    crosshairCode:
        '0;s;1;P;c;1;t;2;o;1;d;1;0b;0;1b;0;S;b;1;c;8;s;0.823',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
  ProPlayerSetting(
    id: 'seed-chronicle',
    playerName: 'Chronicle',
    team: 'Fnatic',
    mainAgents: ['Sova'],
    crosshairCode: '0;P;h;0;f;0;0t;1;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),
];

class CrosshairApiException implements Exception {
  final String code;
  final String message;
  final int? statusCode;
  const CrosshairApiException(this.code, this.message, {this.statusCode});
}

/// 准星库后端客户端 (与 TacticsApi 同款写法: Bearer + 401 不自动
/// 刷新 — 调用方不持有 AppState 的私有刷新回调, 401 即按未登录
/// 处理, 由页面提示重新登录).
class CrosshairApi {
  final String backendBaseUrl;
  final String? Function() tokenProvider;
  final http.Client _client;
  final SharedPreferences? prefs;

  /// true = 最近一次 list() 走了后端; false = 用的内置种子
  /// (后端接口未上线 / 请求失败). 页面据此显示数据口径.
  bool lastUsedBackend = false;

  static const Duration requestTimeout = Duration(seconds: 30);
  static const String _favKeyPrefix = 'crosshair_fav_';

  CrosshairApi({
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

  /// 收藏 id 集合 (本机; 后端未上线时唯一收藏存储).
  Set<String> get localFavoriteIds {
    final p = prefs;
    if (p == null) return {};
    return p
        .getKeys()
        .where((k) => k.startsWith(_favKeyPrefix))
        .map((k) => k.substring(_favKeyPrefix.length))
        .toSet();
  }

  Future<void> _setLocalFavorite(String id, bool fav) async {
    final p = prefs;
    if (p == null) return;
    if (fav) {
      await p.setBool('$_favKeyPrefix$id', true);
    } else {
      await p.remove('$_favKeyPrefix$id');
    }
  }

  /// 拉取准星库 (分页). 后端 404 / 未实现 / 网络失败时回退内置
  /// 种子并置 lastUsedBackend=false, 绝不抛错拖垮页面.
  Future<List<ProPlayerSetting>> list({int limit = 50, int offset = 0}) async {
    if (_base.isEmpty) {
      lastUsedBackend = false;
      return _seedPage(limit, offset);
    }
    try {
      final uri = Uri.parse('$_base/api/v1/crosshairs').replace(
        queryParameters: {'limit': '$limit', 'offset': '$offset'},
      );
      final token = tokenProvider();
      final res = await _client
          .get(uri, headers: _headers(token))
          .timeout(requestTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        lastUsedBackend = false;
        return _seedPage(limit, offset);
      }
      final body = jsonDecode(res.body);
      final items = body is Map<String, dynamic>
          ? (body['items'] ?? body['data'])
          : null;
      if (items is! List) {
        lastUsedBackend = false;
        return _seedPage(limit, offset);
      }
      lastUsedBackend = true;
      return items
          .whereType<Map<String, dynamic>>()
          .map(ProPlayerSetting.fromJson)
          .where((e) => e.playerName.isNotEmpty && e.crosshairCode.isNotEmpty)
          .toList();
    } catch (_) {
      lastUsedBackend = false;
      return _seedPage(limit, offset);
    }
  }

  List<ProPlayerSetting> _seedPage(int limit, int offset) {
    if (offset >= seedProSettings.length) return const [];
    final end = math.min(offset + limit, seedProSettings.length);
    return seedProSettings.sublist(offset, end);
  }

  /// 收藏 / 取消收藏. 后端未上线时只存本机, 返回 false
  /// (未同步到服务端); 后端成功时返回 true.
  Future<bool> setFavorite(String id, bool favorite) async {
    await _setLocalFavorite(id, favorite);
    if (_base.isEmpty) return false;
    try {
      final uri = Uri.parse('$_base/api/v1/crosshairs/$id/favorite');
      final token = tokenProvider();
      final res = favorite
          ? await _client
              .post(uri, headers: _headers(token))
              .timeout(requestTimeout)
          : await _client
              .delete(uri, headers: _headers(token))
              .timeout(requestTimeout);
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
