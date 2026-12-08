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
    final resolvedColorId = colorId.clamp(0, 8);
    // 自定义颜色只在 c;8 时有效; 否则 u 键无意义, 丢弃以保证
    // 解析结果规范 (否则 toCode() 不写 u, 再解析结果不一致,
    // 如 yosemite 的代码只有 u 而无 c;8).
    if (resolvedColorId != 8) customColorHex = null;
    return CrosshairSettings(
      colorId: resolvedColorId,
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

  /// 赛区 (Americas / EMEA / Pacific / CN / Streamer; 空 = 未分类).
  final String region;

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
    this.region = '',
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
      region: (j['region'] ?? '').toString(),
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
    region: 'Americas',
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
    region: 'Americas',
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
    team: 'Team Vitality',
    region: 'EMEA',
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
    region: 'EMEA',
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
    region: 'EMEA',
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
    region: 'Pacific',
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
    region: 'Americas',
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
    region: 'EMEA',
    mainAgents: ['Sova'],
    crosshairCode: '0;P;h;0;f;0;0t;1;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-10-28',
  ),  ProPlayerSetting(
    id: 'seed-smoggy',
    playerName: 'Smoggy',
    team: 'Bilibili Gaming',
    region: 'CN',
    mainAgents: ['Jett', 'Omen', 'Raze'],
    crosshairCode: '0;p;0;s;1;P;o;0.3;f;0;0l;3;0o;2;0a;1;0f;0;1b;0;A;o;0.3;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.31,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-chichoo',
    playerName: 'CHICHOO',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: ['Viper', 'Killjoy', 'Cypher'],
    crosshairCode: '0;s;1;P;c;5;h;0;f;0;s;0;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-haodong',
    playerName: 'Haodong',
    team: 'Free Agent',
    region: 'CN',
    mainAgents: ['Omen', 'Cypher', 'Brimstone'],
    crosshairCode: '0;s;1;P;c;1;o;1;m;1;0t;1;0l;2;0v;3;0g;1;0a;1;0f;0;1b;0;S;c;5;o;1',
    dpi: 400,
    sensitivity: 0.69,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-whzy',
    playerName: 'whzy',
    team: 'Bilibili Gaming',
    region: 'CN',
    mainAgents: ['Raze', 'Waylay', 'Neon'],
    crosshairCode: '0;P;h;0;d;1;z;1;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.971,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-nobody',
    playerName: 'nobody',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: ['Sova', 'Fade', 'Skye'],
    crosshairCode: '0;s;1;P;o;1;m;1;0t;1;0l;2;0v;2;0g;1;0o;2;0a;1;0f;0;1b;0;S;c;5;o;1',
    dpi: 800,
    sensitivity: 0.26,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-levius',
    playerName: 'Levius',
    team: 'Invictus Gaming',
    region: 'CN',
    mainAgents: ['Killjoy', 'Cypher', 'Vyse'],
    crosshairCode: '0;p;0;P;h;0;f;0;m;1;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-knight',
    playerName: 'Knight',
    team: 'Bilibili Gaming',
    region: 'CN',
    mainAgents: ['Fade', 'Sova', 'Tejo'],
    crosshairCode: '0;P;o;1;d;1;z;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.17,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-aaaay',
    playerName: 'AAAAY',
    team: 'Free Agent',
    region: 'CN',
    mainAgents: ['Gekko', 'Sova', 'Fade'],
    crosshairCode: '0;s;1;P;h;0;f;0;0l;3;0o;2;0a;1;0f;0;1b;0;S;o;1',
    dpi: 800,
    sensitivity: 0.214,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-berlin',
    playerName: 'BerLIN',
    team: 'JD Gaming',
    region: 'CN',
    mainAgents: ['Omen', 'Astra', 'Sova'],
    crosshairCode: '0;P;c;1;h;0;0t;1;0l;1;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.41,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-yosemite',
    playerName: 'yosemite',
    team: 'Wolves Esports',
    region: 'CN',
    mainAgents: ['Viper', 'Killjoy', 'Cypher'],
    crosshairCode: '0;s;1;P;u;000000FF;o;0.6;f;0;0t;1;0l;2;0v;0;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.3,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-luok1ng',
    playerName: 'LuoK1ng',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: ['Omen', 'Brimstone', 'Astra'],
    crosshairCode: '0;s;1;P;c;5;h;0;m;1;0l;3;0o;0;0a;1;0f;0;1b;0;S;c;5;o;1',
    dpi: 400,
    sensitivity: 0.6,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-tarik',
    playerName: 'tarik',
    team: 'Sentinels',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;d;0',
    dpi: 800,
    sensitivity: 0.471,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-shroud',
    playerName: 'Shroud',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;s;1;P;o;0;f;0;0b;0;1l;10;1o;6;1a;1;1m;0;1f;0',
    dpi: 800,
    sensitivity: 0.3,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-iitztimmy',
    playerName: 'iiTzTimmy',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;c;5;h;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 1800,
    sensitivity: 0.19,
    source: 'ValorantCrosshair.cc',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-sinatraa',
    playerName: 'Sinatraa',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Raze'],
    crosshairCode: '0;s;1;P;c;5;o;1;0t;1;0l;3;0a;1;0f;0;1t;0;1l;1;1o;1;1a;1;1m;0;1f;0',
    dpi: 800,
    sensitivity: 0.387,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-hiko',
    playerName: 'Hiko',
    team: '100 Thieves',
    region: 'Streamer',
    mainAgents: ['Sova'],
    crosshairCode: '0;P;c;5;h;0;0l;4;0o;2;0a;1;1b;0',
    dpi: 1600,
    sensitivity: 0.36,
    source: 'Setup.gg',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-dapr',
    playerName: 'dapr',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Cypher'],
    crosshairCode: '0;s;1;P;c;1;h;0;0l;4;0o;0;0a;1;0f;0;1b;0;S;s;0.5',
    dpi: 800,
    sensitivity: 0.357,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-babybay',
    playerName: 'Babybay',
    team: 'G2 Esports',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;c;5;h;0;0t;1;0l;3;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;1m;0;1f;0',
    dpi: 1600,
    sensitivity: 0.11,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-ethos',
    playerName: 'Ethos',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;c;5;h;0;0t;6;0l;1;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-curry',
    playerName: 'Curry',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Sage'],
    crosshairCode: '0;c;1;P;c;8;u;000000FF;o;1;b;1;f;0;m;1;0t;1;0l;4;0o;0;1b;0',
    dpi: 1600,
    sensitivity: 0.12,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-kyedae',
    playerName: 'Kyedae',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Sage'],
    crosshairCode: '0;s;1;P;u;0000FFFF;o;1;d;1;f;0;0l;2;0v;4;0o;0;0a;1;0f;0;1b;0;S;b;1;c;8;t;000000FF;s;0.713;o;1',
    dpi: 1600,
    sensitivity: 0.23,
    source: 'ProsBind',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-subroza',
    playerName: 'Subroza',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;c;5;o;0.715;0t;1;0l;3;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.28,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-wardell',
    playerName: 'Wardell',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.127,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-fns',
    playerName: 'FNS',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Killjoy'],
    crosshairCode: '0;P;c;1;h;0;0l;3;0v;3;0g;1;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.55,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-eggwick',
    playerName: 'Eggwick',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;c;5;o;0.902;d;1;0l;1;0o;1;0a;0;0f;0;1b;0',
    dpi: 500,
    sensitivity: 0.82,
    source: 'YouTube',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-pokimane',
    playerName: 'Pokimane',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Sage'],
    crosshairCode: '0;P;c;5;o;1;0l;2;0a;1;0f;0;1t;1;1l;0;1o;8;1a;0.172',
    dpi: 1200,
    sensitivity: 0.4,
    source: 'StreamElements',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-f0rsaken',
    playerName: 'f0rsakeN',
    team: 'Paper Rex',
    region: 'Pacific',
    mainAgents: ['Yoru', 'Raze'],
    crosshairCode: '0;p;0;c;1;s;1;P;h;0;f;0;s;0;0l;3;0v;3;0g;1;0o;0;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0;S;d;0',
    dpi: 800,
    sensitivity: 0.55,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-t3xture',
    playerName: 't3xture',
    team: 'Gen.G',
    region: 'Pacific',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;s;1;P;o;0;f;0;0l;3;0o;2;0a;1;0f;0;1b;0;S;o;0',
    dpi: 800,
    sensitivity: 0.45,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-meteor',
    playerName: 'Meteor',
    team: 'QT DIG∞',
    region: 'Pacific',
    mainAgents: ['Jett', 'Vyse'],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;o;1',
    dpi: 800,
    sensitivity: 0.35,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-mindfreak',
    playerName: 'mindfreak',
    team: 'Free Agent',
    region: 'Pacific',
    mainAgents: ['Omen', 'Viper', 'Brimstone'],
    crosshairCode: '0;P;c;1;o;1;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.42,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-something',
    playerName: 'something',
    team: 'Paper Rex',
    region: 'Pacific',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;s;1;P;h;0;0l;2;0o;1;0a;1;0f;0;1b;0;S;c;0;s;0.713;o;1',
    dpi: 800,
    sensitivity: 0.5,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-d4v41',
    playerName: 'd4v41',
    team: 'XLG Esports',
    region: 'CN',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;P;c;8;o;1;d;1;b;1;z;1;0t;1;0l;1;0o;0;0a;1;0f;0;1b;0',
    dpi: 900,
    sensitivity: 0.23,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-mako',
    playerName: 'MaKo',
    team: 'Gen.G',
    region: 'Pacific',
    mainAgents: ['Omen', 'Viper'],
    crosshairCode: '0;P;o;1;d;1;f;0;0b;0;1b;0',
    dpi: 400,
    sensitivity: 0.45,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-stax',
    playerName: 'stax',
    team: 'T1',
    region: 'Pacific',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;p;0;P;h;0;f;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.215,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-buzz',
    playerName: 'BuZz',
    team: 'T1',
    region: 'Pacific',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;p;0;s;1;P;h;0;f;0;0l;2;0o;2;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0',
    dpi: 400,
    sensitivity: 0.57,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-karon',
    playerName: 'Karon',
    team: 'Gen.G',
    region: 'Pacific',
    mainAgents: ['Sova', 'Fade'],
    crosshairCode: '0;s;1;P;o;1;d;1;0b;0;1b;0;S;d;0',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-munchkin',
    playerName: 'Munchkin',
    team: 'T1',
    region: 'Pacific',
    mainAgents: ['Sova', 'Omen'],
    crosshairCode: '0;P;c;5;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-lakia',
    playerName: 'Lakia',
    team: 'DetonatioN FocusMe',
    region: 'Pacific',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;P;h;0;0t;5;0l;1;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.3,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-dambi',
    playerName: 'Dambi',
    team: 'Gen.G',
    region: 'Pacific',
    mainAgents: ['Neon', 'Jett'],
    crosshairCode: '0;p;0;s;1;P;h;0;f;0;0l;3;0o;2;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0;S;c;0;s;0.933;o;1',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-xccurate',
    playerName: 'xccurate',
    team: 'T1',
    region: 'Pacific',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;P;c;5;o;1;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.59,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-primmie',
    playerName: 'Primmie',
    team: 'Paper Rex',
    region: 'Pacific',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;o;1',
    dpi: 800,
    sensitivity: 0.33,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-syouta',
    playerName: 'SyouTa',
    team: 'ZETA DIVISION',
    region: 'Pacific',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.355,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-xdll',
    playerName: 'Xdll',
    team: 'ZETA DIVISION',
    region: 'Pacific',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;P;h;0;0t;1;0l;2;0o;1;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.235,
    source: 'SteamDB (mirrors ProSettings.net)',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-sugarz3ro',
    playerName: 'SugarZ3ro',
    team: 'ZETA DIVISION',
    region: 'Pacific',
    mainAgents: ['Omen', 'Astra'],
    crosshairCode: '0;P;c;1;o;1;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.225,
    source: 'SteamDB (mirrors ProSettings.net)',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-laz',
    playerName: 'Laz',
    team: 'ZETA DIVISION',
    region: 'Pacific',
    mainAgents: ['Cypher', 'Killjoy'],
    crosshairCode: '0;p;0;c;1;s;1;P;o;1;f;0;0t;1;0l;3;0a;1;0f;0;1b;0;A;c;7;h;0;d;1;z;3;m;1;0t;3;0l;2;0o;0;0a;0.5;0f;0;1b;0;S;s;0.5;o;1',
    dpi: 1600,
    sensitivity: 0.136,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-meiy',
    playerName: 'Meiy',
    team: 'DetonatioN FocusMe',
    region: 'Pacific',
    mainAgents: ['Jett'],
    crosshairCode: '0;s;1;P;c;8;u;005AFFFF;o;1;d;1;b;1;0b;0;1b;0;S;d;0',
    dpi: 800,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-neth',
    playerName: 'neth',
    team: 'Crazy Raccoon',
    region: 'Pacific',
    mainAgents: ['Cypher', 'Viper'],
    crosshairCode: '0;P;t;2;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-jremy',
    playerName: 'Jremy',
    team: 'REJECT',
    region: 'Pacific',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;c;1;s;1;P;o;1;d;1;0l;1;0o;1;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-borkum',
    playerName: 'BORKUM',
    team: 'Free Agent',
    region: 'Pacific',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;P;c;8;u;16DB65FF;h;0;b;1;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.29,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-ivy',
    playerName: 'Ivy',
    team: 'Nongshim RedForce',
    region: 'Pacific',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;c;1;s;1;P;c;1;o;1;d;1;f;0;0b;0;1b;0;S;c;1;s;0.619;o;1',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-francis',
    playerName: 'Francis',
    team: 'Nongshim RedForce',
    region: 'Pacific',
    mainAgents: ['Sova', 'Omen'],
    crosshairCode: '0;P;c;1;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-johnqt',
    playerName: 'johnqt',
    team: 'Sentinels',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;p;0;s;1;P;c;5;h;0;0l;4;0o;1;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-s0m',
    playerName: 's0m',
    team: 'NRG',
    region: 'Americas',
    mainAgents: ['Omen'],
    crosshairCode: '0;P;h;0;d;1;z;1;0t;1;0l;1;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.8,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-trent',
    playerName: 'trent',
    team: 'G2 Esports',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;o;1;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-oxy',
    playerName: 'OXY',
    team: 'Sentinels',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;o;1;d;1;0b;0;1b;0;S;o;1',
    dpi: 800,
    sensitivity: 0.23,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-leaf',
    playerName: 'leaf',
    team: 'G2 Esports',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;8;u;FF99FFFF;h;0;b;1;0l;8;0o;1;0a;1;0f;0;1t;4;1l;0;1o;3;1a;1;1m;0;1f;0',
    dpi: 1600,
    sensitivity: 0.08,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-ethan',
    playerName: 'Ethan',
    team: 'NRG',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;o;0.503;0t;1;0g;1;0o;1;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.58,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-zellsis',
    playerName: 'Zellsis',
    team: 'Cloud9',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;5;h;0;0t;5;0l;1;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.215,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-v1c',
    playerName: 'v1c',
    team: 'Cloud9',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.12,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-tex',
    playerName: 'tex',
    team: 'MIBR',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;h;0;d;1;z;1;m;1;0t;1;0l;3;0v;2;0g;1;0o;2;0a;1;0e;0.319;1t;0;1l;0;1o;0;1a;0;1m;0;1e;3;S;s;0.677;o;1',
    dpi: 800,
    sensitivity: 0.22,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-kingg',
    playerName: 'kiNgg',
    team: 'Leviatán',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;8;o;1;d;1;b;1;z;1;0t;1;0l;1;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-less',
    playerName: 'Less',
    team: 'KRÜ Esports',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0l;2;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.32,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-cryocells',
    playerName: 'Cryocells',
    team: '100 Thieves',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;o;1;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.08,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-asuna',
    playerName: 'Asuna',
    team: '100 Thieves',
    region: 'Americas',
    mainAgents: ['Raze'],
    crosshairCode: '0;P;o;1;m;1;0t;1;0l;2;0o;2;0a;1;0f;0;1t;1;1o;3;1a;1;1m;0;1f;0',
    dpi: 1400,
    sensitivity: 0.26,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-bang',
    playerName: 'Bang',
    team: '100 Thieves',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;o;1',
    dpi: 800,
    sensitivity: 0.32,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-keznit',
    playerName: 'keznit',
    team: 'Envy',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;p;0;c;1;P;c;5;h;0;0l;2;0o;1;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.346,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-mazino',
    playerName: 'Mazino',
    team: 'MIBR',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;1;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.17,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-saadhak',
    playerName: 'Saadhak',
    team: 'KRÜ Esports',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;3;h;0;d;1;z;1;a;0.7;0t;1;0l;2;0a;1;0f;0;1t;3;1o;1;1a;0.7;1m;0;1f;0;S;c;5;s;0;o;1',
    dpi: 900,
    sensitivity: 0.255,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-pancada',
    playerName: 'pANcada',
    team: 'LOUD',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;c;1;s;1;P;c;4;h;0;f;0;s;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.23,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-mwzera',
    playerName: 'mwzera',
    team: 'KRÜ Esports',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;4;h;0;f;0;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.24,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-havoc',
    playerName: 'havoc',
    team: 'FURIA',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;p;0;s;1;P;u;000000FF;h;0;f;0;0l;4;0v;3;0o;0;0a;1;0f;0;1b;0;A;o;0;d;1;z;1;0l;2;0o;0;0a;1;0f;0;1b;0;S;c;0;s;1.288',
    dpi: 800,
    sensitivity: 0.33,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-heat',
    playerName: 'heat',
    team: 'KRÜ Esports',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;s;1.4;o;1',
    dpi: 800,
    sensitivity: 0.25,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-artzin',
    playerName: 'artzin',
    team: 'FURIA',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;8;u;000000FF;h;0;b;1;0l;4;0o;0;0a;1;0f;0;1b;0;S;c;5;o;1',
    dpi: 1600,
    sensitivity: 0.23,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-nzr',
    playerName: 'nzr',
    team: 'MIBR',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;5;h;0;0l;3;0o;1;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.45,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-alfajer',
    playerName: 'Alfajer',
    team: 'Gentle Mates',
    region: 'EMEA',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;p;0;s;1;P;h;0;f;0;0l;2;0o;2;0a;1;0f;0;1b;0;A;c;5;o;1;d;1;0b;0;1b;0;S;s;0.628;o;1',
    dpi: 1600,
    sensitivity: 0.112,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-leo',
    playerName: 'Leo',
    team: 'Retired',
    region: 'EMEA',
    mainAgents: ['Sova', 'Fade'],
    crosshairCode: '0;P;h;0;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.41,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-keiko',
    playerName: 'Keiko',
    team: 'Sentinels',
    region: 'EMEA',
    mainAgents: ['Yoru', 'Jett'],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;0b;0;1l;0;1a;0;1m;0;1f;0',
    dpi: 800,
    sensitivity: 0.25,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-patitek',
    playerName: 'paTiTek',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.35,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-sayf',
    playerName: 'Sayf',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Jett', 'Chamber'],
    crosshairCode: '0;P;c;7;h;0;d;1;z;3;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-trexx',
    playerName: 'trexx',
    team: 'Aurora',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;P;h;0;0l;5;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.226,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-kicks',
    playerName: 'Kicks',
    team: 'Mandatory',
    region: 'EMEA',
    mainAgents: ['Killjoy', 'Cypher'],
    crosshairCode: '0;P;o;1;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-runner',
    playerName: 'runneR',
    team: 'Joblife',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;s;1;P;o;1;d;1;0l;0;0o;0;0a;1;0f;0;1b;0;S;c;6;s;0.908',
    dpi: 400,
    sensitivity: 0.44,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-miniboo',
    playerName: 'MiniBoo',
    team: 'Mandatory',
    region: 'EMEA',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;p;0;s;1;P;c;7;o;1;f;0;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0;A;o;1;d;1;z;3;0b;0;1b;0;S;c;1;o;1',
    dpi: 800,
    sensitivity: 0.32,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-wo0t',
    playerName: 'Wo0t',
    team: 'FUT Esports',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;P;c;7;o;1;d;1;0l;0;0o;2;0a;1;0f;0;1b;0',
    dpi: 500,
    sensitivity: 0.5,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-benjyfishy',
    playerName: 'benjyfishy',
    team: 'Team Heretics',
    region: 'EMEA',
    mainAgents: ['Skye', 'KAY/O'],
    crosshairCode: '0;c;1;s;1;P;c;7;h;0;f;0;m;1;0l;2;0o;1;0a;1;0f;0;1b;0;S;s;1.001',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-riens',
    playerName: 'RieNs',
    team: 'Team Heretics',
    region: 'EMEA',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;c;1;s;1;P;o;1;d;1;f;0;0l;2;0v;0;0g;1;0o;0;0a;1;0f;0;1b;0;S;d;0',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-mrfalin',
    playerName: 'MrFaliN',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;P;c;5;h;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.42,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-xeus',
    playerName: 'xeus',
    team: 'Fire Flux Esports',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;s;1;P;c;5;o;1;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-qraxs',
    playerName: 'qRaxs',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Omen', 'Astra'],
    crosshairCode: '0;P;c;1;h;0;0t;1;0l;4;0o;1;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.6,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-yetujey',
    playerName: 'yetujey',
    team: 'FUT Esports',
    region: 'EMEA',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;P;0t;1;0l;3;0o;2;0a;1',
    dpi: 800,
    sensitivity: 0.7,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-atakaptan',
    playerName: 'AtaKaptan',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Omen', 'Viper'],
    crosshairCode: '0;s;1;P;o;1;f;0;0l;4;0o;2;0a;1;0f;0;1b;0;S;c;5;s;1.142;o;0.829',
    dpi: 800,
    sensitivity: 0.28,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-jamppi',
    playerName: 'Jamppi',
    team: 'Team Vitality',
    region: 'EMEA',
    mainAgents: ['Jett', 'Chamber'],
    crosshairCode: '0;s;1;P;h;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.317,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-lewn',
    playerName: 'LewN',
    team: 'Karmine Corp',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;s;1;P;o;1;d;1;0b;0;1b;0;S;c;0;s;1.001;o;1',
    dpi: 800,
    sensitivity: 0.35,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-sociablee',
    playerName: 'sociablEE',
    team: 'Eternal Fire',
    region: 'EMEA',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;f;0;0b;0;1b;0;S;b;1;c;8;o;1',
    dpi: 800,
    sensitivity: 0.3,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-chiwa',
    playerName: 'chiwa',
    team: 'Aurora',
    region: 'EMEA',
    mainAgents: ['Omen', 'Viper'],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.25,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-profek',
    playerName: 'PROFEK',
    team: 'Team Vitality',
    region: 'EMEA',
    mainAgents: ['KAY/O', 'Sova'],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;f;0;0b;0;1b;0;S;b;1;c;8;o;1',
    dpi: 1600,
    sensitivity: 0.125,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-zyppan',
    playerName: 'Zyppan',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Jett', 'Raze'],
    crosshairCode: '0;P;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.24,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-hiro',
    playerName: 'hiro',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;p;0;s;1;P;h;0;f;0;0l;2;0o;1;0a;1;0f;0;1b;0;A;c;5;o;1;d;1;0b;0;1b;0;S;s;0.628;o;1',
    dpi: 1600,
    sensitivity: 0.12,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-koalanoob',
    playerName: 'koalanoob',
    team: 'Any Questions Gaming',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;s;1;P;c;8;u;AD3150FF;h;0;b;1;0l;5;0o;1;0a;1;0f;0;1b;0;S;c;1',
    dpi: 800,
    sensitivity: 0.276,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-filu',
    playerName: 'Filu',
    team: 'UCAM Esports Club',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;P;h;0;0l;4;0o;0;0a;1;0f;0;1t;0;1l;0;1o;0;1a;1;1m;0;1f;0',
    dpi: 1600,
    sensitivity: 0.135,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-sheydos',
    playerName: 'Sheydos',
    team: 'Karmine Corp',
    region: 'EMEA',
    mainAgents: ['Omen', 'Viper'],
    crosshairCode: '0;s;1;P;c;8;u;000000FF;h;0;d;1;b;1;f;0;0l;2;0o;1;0a;1;0f;0;1b;0;S;s;1.007;o;1',
    dpi: 400,
    sensitivity: 0.83,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-starxo',
    playerName: 'starxo',
    team: 'Mandatory',
    region: 'EMEA',
    mainAgents: ['Omen', 'Astra'],
    crosshairCode: '0;P;h;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-soulcas',
    playerName: 'soulcas',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Sova', 'Skye'],
    crosshairCode: '0;P;c;1;o;1;d;1;z;3;0l;3;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;1m;0;1f;0',
    dpi: 1600,
    sensitivity: 0.106,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-logan',
    playerName: 'logaN',
    team: 'YFP Gaming',
    region: 'EMEA',
    mainAgents: ['Omen', 'Astra'],
    crosshairCode: '0;P;c;1;o;1;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-takas',
    playerName: 'TakaS',
    team: 'WIP Esports',
    region: 'EMEA',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;P;o;1;d;1;f;0;0b;0;1b;0',
    dpi: 400,
    sensitivity: 0.48,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-minny',
    playerName: 'Minny',
    team: 'Fnatic',
    region: 'EMEA',
    mainAgents: ['Killjoy', 'Cypher'],
    crosshairCode: '0;s;1;P;c;7;o;1;d;1;f;0;0b;0;1b;0;S;b;1;c;8;s;1.117;o;1',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-wailers',
    playerName: 'Wailers',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Jett'],
    crosshairCode: '0;p;0;s;1;P;c;5;u;000000FF;o;1;0t;1;0l;2;0v;3;0o;2;0a;1;0f;0;1b;0;A;c;7;o;1;d;1;0b;0;1b;0;S;s;0.922;o;1',
    dpi: 1600,
    sensitivity: 0.125,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-xms',
    playerName: 'xms',
    team: 'Retired',
    region: 'EMEA',
    mainAgents: ['Omen', 'Viper'],
    crosshairCode: '0;P;c;1;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.45,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-shin',
    playerName: 'Shin',
    team: 'Enterprise Esports',
    region: 'EMEA',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;s;1;P;c;1;o;0.686;f;0;0t;1;0l;3;0o;1;0a;1;0f;0;1b;0;1t;0;1l;0;1o;1;1a;0;1m;0;1f;0',
    dpi: 400,
    sensitivity: 0.525,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-magnum',
    playerName: 'Magnum',
    team: 'Gentle Mates',
    region: 'EMEA',
    mainAgents: ['Killjoy', 'Cypher'],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;f;0;m;1;0t;1;0l;3;0o;1;0a;1;0f;0;1b;0;S;c;5;s;0.76;o;1',
    dpi: 400,
    sensitivity: 0.242,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-kaajak',
    playerName: 'kaajak',
    team: 'Fnatic',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;s;0.603;o;1',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-avova',
    playerName: 'AvovA',
    team: 'BONK',
    region: 'EMEA',
    mainAgents: ['Omen', 'Astra'],
    crosshairCode: '0;P;c;5;h;0;0l;4;0v;4;0g;1;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.165,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-mistic',
    playerName: 'Mistic',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Sova', 'Skye'],
    crosshairCode: '0;P;o;1;0t;1;0l;2;0o;1;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.24,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-hype',
    playerName: 'hype',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;P;c;5;h;0;0l;5;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-molsi',
    playerName: 'MOLSI',
    team: 'Pixel Lumina',
    region: 'EMEA',
    mainAgents: ['Omen', 'Sova'],
    crosshairCode: '0;p;0;s;1;P;h;0;f;0;s;0;0l;4;0o;0;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0;S;c;0',
    dpi: 1600,
    sensitivity: 0.16,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-cloud',
    playerName: 'Cloud',
    team: 'Fnatic',
    region: 'EMEA',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;P;c;5;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-fit1nho',
    playerName: 'Fit1nho',
    team: 'Barca Esports',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;c;1;s;1;P;h;0;f;0;m;1;0l;4;0o;0;0a;1;0f;0;1b;0;S;c;5;s;0.555;o;1',
    dpi: 800,
    sensitivity: 0.314,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-westside',
    playerName: 'westside',
    team: 'Joblife',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;f;0;0b;0;1b;0;S;s;0.799;o;1',
    dpi: 1600,
    sensitivity: 0.11,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-ara',
    playerName: 'ara',
    team: 'FULL SENSE',
    region: 'EMEA',
    mainAgents: ['Jett', 'Yoru'],
    crosshairCode: '0;p;0;s;1;P;h;0;f;0;0l;2;0o;2;0a;1;0f;0;1l;4;1o;1;1a;0.389;1m;0;1f;0;A;c;7;o;1;d;1;0t;0;0l;0;0o;0;0a;0;1t;0;1l;0;1o;0;1a;0;S;c;4;s;0.811;o;1',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-07',
  ),
  ProPlayerSetting(
    id: 'seed-zmjjkk',
    playerName: 'ZmjjKK',
    team: 'EDward Gaming',
    region: 'CN',
    mainAgents: ['Jett', 'Neon'],
    crosshairCode: '0;P;h;0;d;1;f;0;0l;2;0v;2;0g;1;0o;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.395,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-02',
  ),
  ProPlayerSetting(
    id: 'seed-c0m',
    playerName: 'C0M',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Sova'],
    crosshairCode: '0;p;0;s;1;P;c;5;o;1;f;0;0t;1;0l;3;0o;2;0a;1;0f;0;1b;0;A;c;5;o;1;0t;1;0l;3;0o;2;0a;1;0f;0;1b;0;S;s;0.823;o;1',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-cauanzin',
    playerName: 'cauanzin',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Sova'],
    crosshairCode: '0;s;1;P;h;0;m;1;0l;3;0o;2;0a;1;0f;0;1b;0;S;c;0;o;1',
    dpi: 1600,
    sensitivity: 0.12,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-demon1',
    playerName: 'Demon1',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Jett'],
    crosshairCode: '0;p;0;s;1;P;o;1;f;0;0t;1;0l;3;0o;2;0a;1;0f;0;1b;0;A;o;1;0t;1;0l;3;0o;2;0a;1;0f;0;1b;0;S;c;1;o;1',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-derrek',
    playerName: 'Derrek',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;1;o;1;0t;1;0l;3;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.34,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-dgzin',
    playerName: 'dgzin',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Jett'],
    crosshairCode: '0;p;0;s;1;P;c;4;o;0.05;f;0;0l;3;0v;3;0g;1;0o;1;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0;S;s;1.81;o;1',
    dpi: 400,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-governor',
    playerName: 'governor',
    team: 'Winthrop University',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;1;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 1200,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-icy',
    playerName: 'icy',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Jett'],
    crosshairCode: '0;c;1;s;1;P;o;1;d;1;0b;0;1b;0;S;b;1;c;8;s;0.762',
    dpi: 1600,
    sensitivity: 0.135,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-khalil',
    playerName: 'khalil',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Sova'],
    crosshairCode: '0;P;h;0;f;0;0l;4;0o;0;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;1m;0;1f;0',
    dpi: 1600,
    sensitivity: 0.21,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-mada',
    playerName: 'mada',
    team: 'NRG',
    region: 'Americas',
    mainAgents: ['Jett'],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;m;1;0l;2;0o;0;0a;1;0f;0;1b;0;S;b;1;c;8;t;00FF66FF;o;1',
    dpi: 800,
    sensitivity: 0.37,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-mitch',
    playerName: 'mitch',
    team: 'EG Academy',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;5;o;1;0l;4;0o;4;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.28,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-moose',
    playerName: 'moose',
    team: 'YFP Gaming',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;1;o;1;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.33,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-nature',
    playerName: 'NaturE',
    team: 'Shopify Rebellion Black',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;h;0;0b;0;1t;6;1o;0;1m;0;1f;0',
    dpi: 800,
    sensitivity: 0.508,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-reduxx',
    playerName: 'reduxx',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.15,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-shyy',
    playerName: 'Shyy',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;8;u;000000FF;h;0;b;1;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.32,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-skuba',
    playerName: 'skuba',
    team: 'NRG',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;p;0;c;1;s;1;P;o;0.6;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0;A;h;0;0b;0;1l;3;1o;0;1a;0.93;1m;0;1f;0',
    dpi: 800,
    sensitivity: 0.25,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-supamen',
    playerName: 'supamen',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: [],
    crosshairCode: '0;P;c;7;o;1;d;1;a;0.943;0t;0;0l;1;0o;0;0a;0;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.284,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-timotino',
    playerName: 'timotino',
    team: '100 Thieves',
    region: 'Americas',
    mainAgents: ['Jett'],
    crosshairCode: '0;c;1;s;1;P;o;0.622;d;1;0t;0;0l;0;0o;0;0a;0;1t;0;1l;0;1o;0;S;s;0.75',
    dpi: 1600,
    sensitivity: 0.141,
    source: 'Setup.gg',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-tuyz',
    playerName: 'tuyz',
    team: 'Free Agent',
    region: 'Americas',
    mainAgents: ['Viper'],
    crosshairCode: '0;s;1;P;h;0;f;0;m;1;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-verno',
    playerName: 'Verno',
    team: 'MIBR',
    region: 'Americas',
    mainAgents: ['Sova'],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.105,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-xeppaa',
    playerName: 'Xeppaa',
    team: 'Team Envy',
    region: 'Americas',
    mainAgents: ['Sova'],
    crosshairCode: '0;p;0;s;1;P;h;0;0l;4;0o;2;0a;1;0f;0;1b;0;A;o;0.8;d;1;0b;0;1b;0;S;c;5;o;1',
    dpi: 800,
    sensitivity: 0.345,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-yay',
    playerName: 'yay',
    team: 'Masterclass',
    region: 'Americas',
    mainAgents: ['Jett', 'Chamber'],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;0b;0;1b;0;S;o;1',
    dpi: 1600,
    sensitivity: 0.17,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-ange1',
    playerName: 'ANGE1',
    team: 'Natus Vincere',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;P;c;7;h;0;f;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.5,
    source: 'valorantcrosshairdb.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-avez',
    playerName: 'Avez',
    team: 'Karmine Corp',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-brave',
    playerName: 'Brave',
    team: 'Fire Flux Esports',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;P;o;1;0l;4;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.85,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-cned',
    playerName: 'cNed',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;h;0;0l;5;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.3,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-dos9',
    playerName: 'dos9',
    team: 'Karmine Corp',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;7;h;0;d;1;z;1;f;0;0l;3;0o;0;0a;1;0f;0;1b;0;S;s;0.982;o;1',
    dpi: 1600,
    sensitivity: 0.135,
    source: 'SteamDB (ProSettings.net data)',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-enzo',
    playerName: 'enzo',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;p;0;s;1;P;c;8;u;000000FF;h;0;b;1;f;0;m;1;0t;1;0l;2;0o;0;0a;1;0f;0;1b;0;A;c;8;u;60A2ABFF;o;1;d;1;b;1;m;1;0b;0;1b;0;S;c;5;s;0.7;o;1',
    dpi: 1600,
    sensitivity: 0.13,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-jawgemo',
    playerName: 'jawgemo',
    team: 'Team Vitality',
    region: 'EMEA',
    mainAgents: ['Raze', 'Jett'],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;m;1;0l;2;0v;1;0g;1;0o;0;0a;1;0f;0;1b;0;S;s;0.652;o;1',
    dpi: 1600,
    sensitivity: 0.157,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-kamo',
    playerName: 'kamo',
    team: 'Team Liquid',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;f;0;m;1;0b;0;1b;0;S;c;0;s;0.885;o;1',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-kiles',
    playerName: 'Kiles',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;P;c;1;h;0;f;0;0t;1;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.431,
    source: 'vcrosshair.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-l1nk',
    playerName: 'L1NK',
    team: 'Content Creator',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;P;h;0;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.24,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-lar0k',
    playerName: 'Lar0k',
    team: 'BBL Esports',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-marteen',
    playerName: 'marteen',
    team: 'Fnatic',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;o;1;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.06,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-n4rrate',
    playerName: 'N4RRATE',
    team: 'Karmine Corp',
    region: 'EMEA',
    mainAgents: ['Neon', 'Yoru'],
    crosshairCode: '0;P;c;8;u;000000FF;h;0;b;1;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.16,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-ruxic',
    playerName: 'Ruxic',
    team: 'Natus Vincere',
    region: 'EMEA',
    mainAgents: ['Omen', 'Viper'],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.3,
    source: 'valorantcrosshairdb.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-shao',
    playerName: 'Shao',
    team: 'Natus Vincere',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;P;c;5;h;0;d;1;f;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.35,
    source: 'valorantcrosshairdb.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-tomaszy',
    playerName: 'tomaszy',
    team: 'Free Agent',
    region: 'EMEA',
    mainAgents: [],
    crosshairCode: '0;p;0;s;1;P;c;3;h;0;0l;2;0o;1;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;1m;0;1f;0;A;o;1;d;1;0b;0;1b;0;S;s;0.638;o;1',
    dpi: 400,
    sensitivity: 0.63,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-valyn',
    playerName: 'valyn',
    team: 'Fnatic',
    region: 'EMEA',
    mainAgents: ['Omen', 'Brimstone'],
    crosshairCode: '0;p;0;s;1;P;c;7;o;1;0l;1;0o;0;0a;1;0f;0;1b;0;A;c;7;h;0;0l;4;0o;0;0a;1;0f;0;1b;0;S;s;1.019',
    dpi: 1600,
    sensitivity: 0.15,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-beyn',
    playerName: 'BeYN',
    team: 'DRX',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;c;5;h;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.4,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-clz',
    playerName: 'CLZ',
    team: 'FENNEL',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.32,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-crashies',
    playerName: 'crashies',
    team: 'T1',
    region: 'Pacific',
    mainAgents: ['Sova', 'KAY/O'],
    crosshairCode: '0;P;h;0;0l;3;0v;3;0g;1;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-crazyguy',
    playerName: 'crazyguy',
    team: 'GAM Esports',
    region: 'Pacific',
    mainAgents: ['Sova', 'Fade', 'Sage'],
    crosshairCode: '0;P;h;0;0l;4;0v;4;0g;1;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.25,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-crws',
    playerName: 'Crws',
    team: 'FULL SENSE',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;c;5;h;0;0l;3;0o;1;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.1,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-flashback',
    playerName: 'Flashback',
    team: 'Retired',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;p;0;s;1;P;c;5;o;1;d;1;0l;0;0f;0;1l;0;A;o;0.931;d;1;z;1;0l;0;1l;0;S;s;0.64',
    dpi: 400,
    sensitivity: 0.35,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-freeing',
    playerName: 'Freeing',
    team: 'DRX',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;p;0;P;c;1;o;1;d;1;0b;0;1b;0',
    dpi: 800,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-hyunmin',
    playerName: 'HYUNMIN',
    team: 'DRX',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.05,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-jemkin',
    playerName: 'Jemkin',
    team: 'Rex Regum Qeon',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;3;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.125,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-jitboys',
    playerName: 'JitboyS',
    team: 'FULL SENSE',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.5,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-kellys',
    playerName: 'kellyS',
    team: 'Team Secret',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;h;0;f;0;0l;2;0o;1;0a;1;0f;0;1b;0;S;c;5;s;1.2;o;1',
    dpi: 800,
    sensitivity: 0.3,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-monyet',
    playerName: 'Monyet',
    team: 'Rex Regum Qeon',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;s;1;P;h;0;f;0;s;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.4,
    source: 'ProSettings.gg',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-patmen',
    playerName: 'patmen',
    team: 'Paper Rex',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;s;1;P;h;0;f;0;0l;3;0o;0;0a;1;0f;0;1b;0;S;c;1;s;0.7;o;1',
    dpi: 1600,
    sensitivity: 0.125,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-persia',
    playerName: 'Persia',
    team: 'Nongshim RedForce',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;c;1;s;1;P;c;1;o;1;d;1;f;0;0b;0;1b;0;S;c;1;s;0.619;o;1',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-ptc',
    playerName: 'PTC',
    team: 'Sharper Esports',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;c;5;o;1;f;0;0l;4;0a;0.55;0f;0;1l;0;1a;0',
    dpi: 800,
    sensitivity: 0.25,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-rb',
    playerName: 'Rb',
    team: 'Nongshim RedForce',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;s;1;P;d;1;0b;0;1b;0;S;o;1',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-reita',
    playerName: 'Reita',
    team: 'DetonatioN FocusMe',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;p;0;P;u;000000FF;h;0;d;1;z;1;f;0;m;1;0t;1;0l;2;0o;2;0a;1;0e;0.8;1b;0',
    dpi: 1600,
    sensitivity: 0.15,
    source: 'ProSettings.gg',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-seoldam',
    playerName: 'Seoldam',
    team: 'Riddle Order',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.145,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-sscary',
    playerName: 'sScary',
    team: 'Free Agent',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;c;1;s;1;P;c;5;h;0;f;0;s;0;0l;4;0o;0;0a;1;0f;0;1b;0;S;c;5;o;1',
    dpi: 1600,
    sensitivity: 0.18,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-suggest',
    playerName: 'Suggest',
    team: 'DetonatioN FocusMe',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;1;h;0;f;0;0l;4;0v;5;0o;1;0a;1;0f;0;1t;0;1l;0;1o;0;1a;0;1m;0;1f;0;S;o;1',
    dpi: 1600,
    sensitivity: 0.15,
    source: 'thespike.gg',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-suzu',
    playerName: 'suzu',
    team: 'FENNEL Female',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;o;1;d;1;0l;1;0o;1;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.14,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-udotan',
    playerName: 'UdoTan',
    team: 'Nongshim RedForce',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;c;1;s;1;P;o;1;f;0;m;1;0t;1;0l;2;0a;1;0f;0;1b;0;S;b;1;c;8;t;040510FF;s;0.9;o;1',
    dpi: 1600,
    sensitivity: 0.101,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-xeta',
    playerName: 'xeta',
    team: 'T1',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;c;1;o;1;f;0;0l;3;0o;5;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.58,
    source: 'vcrosshair.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-zest',
    playerName: 'Zest',
    team: 'Retired',
    region: 'Pacific',
    mainAgents: [],
    crosshairCode: '0;P;c;1;h;0;0l;4;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.56,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-abo',
    playerName: 'Abo',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;0b;0;1b;0;S;c;0;s;0.8;o;1',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-delb',
    playerName: 'deLb',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;P;h;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.206,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-fengf',
    playerName: 'FengF',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;z;1;f;0;0b;0;1b;0;S;c;6;s;0.949;o;1',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-juicy',
    playerName: 'Juicy',
    team: 'Any Questions Gaming',
    region: 'CN',
    mainAgents: ['Jett'],
    crosshairCode: '0;p;0;c;1;s;1;P;o;1;f;0;0t;1;0l;3;0a;1;0f;0;1b;0;A;c;7;h;0;d;1;z;3;m;1;0t;3;0l;2;0o;0;0a;0.5;0f;0;1b;0;S;s;0.5;o;1',
    dpi: 800,
    sensitivity: 0.345,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-k1ra',
    playerName: 'K1ra',
    team: 'All Gamers',
    region: 'CN',
    mainAgents: ['Cypher', 'Viper', 'Raze'],
    crosshairCode: '0;P;c;1;h;0;f;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-ninebody',
    playerName: 'Ninebody',
    team: 'Free Agent',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;h;0;f;0;0l;3;0o;1;0a;1;0f;0;1b;0;S;c;5;s;0.6;o;1',
    dpi: 800,
    sensitivity: 0.45,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-rarga',
    playerName: 'Rarga',
    team: 'XLG Esports',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.35,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-s1mon',
    playerName: 'S1Mon',
    team: 'Any Questions Gaming',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;z;3;f;0;0t;6;0l;0;0a;1;0f;0;1b;0;S;c;6;s;0.949;o;1',
    dpi: 800,
    sensitivity: 0.43,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-siufatbb',
    playerName: 'SiuFatBB',
    team: 'TyLoo',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;h;0;d;1;0t;3;0l;1;0o;0;0a;1;0f;0;1t;0;1l;0;1o;0;1a;1;1m;0;1f;0;S;c;0;o;1',
    dpi: 800,
    sensitivity: 0.21,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-spring',
    playerName: 'Spring',
    team: 'All Gamers',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;o;1;d;1;0b;0;1t;0;1l;0;1o;0;1a;1;1m;0;1f;0;S;c;0;o;1',
    dpi: 1600,
    sensitivity: 0.19,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-tvirusluke',
    playerName: 'TvirusLuke',
    team: 'Titan Esports Club',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;h;0;0l;4;0o;1;0a;0.418;0f;0;1o;2;1a;1;1m;0;1f;0',
    dpi: 800,
    sensitivity: 0.485,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-viva',
    playerName: 'Viva',
    team: 'Trace Esports',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;c;1;s;1;P;o;1;d;1;f;0;0b;0;1b;0;S;d;0',
    dpi: 800,
    sensitivity: 0.285,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-yuicaw',
    playerName: 'Yuicaw',
    team: 'JD Gaming',
    region: 'CN',
    mainAgents: [],
    crosshairCode: '0;s;1;P;h;0;f;0;0l;3;0o;2;0a;1;0f;0;1b;0;S;c;0;o;1',
    dpi: 800,
    sensitivity: 0.215,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-aceu',
    playerName: 'aceu',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett'],
    crosshairCode: '0;P;d;1;z;1;0t;1;0l;3;0v;3;0g;1;0o;0;0a;1;0f;0;1b;0',
    dpi: 1600,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-averagejonas',
    playerName: 'AverageJonas',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Sova'],
    crosshairCode: '0;s;1;P;c;5;o;0;d;1;m;1;0t;6;0l;1;0o;1;0a;1;0e;0.25;1b;0;S;s;0.64',
    dpi: 1600,
    sensitivity: 0.08,
    source: 'VeloCrosshairs',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-lowz',
    playerName: 'lowz',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;c;1;s;1;P;c;5;o;1;f;0;0l;3;0o;0;0a;1;0f;0;1b;0;S;c;0;s;1.19;o;1',
    dpi: 1600,
    sensitivity: 0.09,
    source: 'Valodata (ProSettings.net data)',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-marved',
    playerName: 'Marved',
    team: 'NRG',
    region: 'Streamer',
    mainAgents: ['Omen', 'Astra'],
    crosshairCode: '0;P;o;1;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.306,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-nadeshot',
    playerName: 'Nadeshot',
    team: '100 Thieves',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;h;0;f;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.35,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-scream',
    playerName: 'ScreaM',
    team: 'Clutchain',
    region: 'Streamer',
    mainAgents: ['Jett', 'Reyna'],
    crosshairCode: '0;s;1;P;c;5;o;1;d;1;f;0;0t;6;0l;0;0a;1;0f;0;1b;0;S;c;6;s;0.949;o;1',
    dpi: 400,
    sensitivity: 0.785,
    source: 'SteamDB (ProSettings.net data)',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-shahzam',
    playerName: 'ShahZaM',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Jett', 'Sova'],
    crosshairCode: '0;P;c;1;o;1;f;0;0l;5;0a;0.5;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.265,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-steel',
    playerName: 'steel',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Sova', 'Omen'],
    crosshairCode: '0;P;c;4;h;0;f;0;0l;3;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.409,
    source: 'ValorantCrosshair.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-summit1g',
    playerName: 'summit1g',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;c;1;o;1;0l;5;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.47,
    source: 'ProSettings.com',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-victor',
    playerName: 'Victor',
    team: 'Independent',
    region: 'Streamer',
    mainAgents: ['Raze', 'Killjoy'],
    crosshairCode: '0;P;h;0;f;0;0l;4;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.275,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-yasiek',
    playerName: 'yasiek',
    team: 'GIANTX',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;o;1;0t;1;0l;2;0o;2;0a;1;0f;0;1b;0',
    dpi: 800,
    sensitivity: 0.215,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-08',
  ),
  ProPlayerSetting(
    id: 'seed-lupao-reyna',
    playerName: '绿泡泡Reyna',
    team: '哔哩哔哩',
    region: 'Streamer',
    mainAgents: ['Reyna'],
    crosshairCode: '0;s;1;P;u;045DD8FF;o;0.462;d;1;0l;2;0v;0;0g;1;0o;0;0a;1;0f;0;1b;0;S;c;5;s;0.603;o;1',
    dpi: 1600,
    sensitivity: 0.186,
    source: 'Bilibili',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-lothar',
    playerName: 'Lothar',
    team: 'DRX',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;c;3;o;0.616;d;1;z;4;a;0.666;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.2,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-shanks',
    playerName: 'Shanks',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;p;0;c;1;s;1;P;c;5;h;0;f;0;m;1;0l;4;0o;1;0a;0.317;0f;0;1l;3;1o;1;1a;0.616;1m;0;1f;0;A;c;4;o;0.515;m;1;0t;1;0l;3;0o;1;0a;1;0f;0;1b;0;S;c;1;o;1',
    dpi: 800,
    sensitivity: 0.22,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-ardiis',
    playerName: 'ardiis',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;8;o;1;d;1;b;1;f;0;0b;0;1b;0;S;o;1',
    dpi: 800,
    sensitivity: 0.27,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-tck',
    playerName: 'TcK',
    team: 'Cloud9',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;s;1;P;o;1;d;1;z;3;f;0;0b;0;1b;0;S;s;0.762',
    dpi: 800,
    sensitivity: 0.23,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-fivek',
    playerName: 'fiveK',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;c;5;h;0;0l;4;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.485,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-takej',
    playerName: 'takej',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;p;0;s;1;P;c;7;o;1;f;0;m;1;0t;1;0l;1;0o;0;0a;1;0f;0;1b;0;A;o;1;d;1;0b;0;1b;0;S;s;0.826;o;1',
    dpi: 1600,
    sensitivity: 0.15,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-surugamonkey',
    playerName: 'Surugamonkey',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;5;o;1;d;1;z;1;0t;1;0l;1;0o;0;0a;1;0f;0;1b;0;S;c;0',
    dpi: 1600,
    sensitivity: 0.177,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-fyrr',
    playerName: 'Fyrr',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;s;1;P;c;8;u;000000FF;o;0.13;b;1;f;0;m;1;0l;1;0o;1;0a;0.5;0e;0.1;1o;0;1a;1;1m;0;1e;0.23;S;c;0;s;0.5;o;1',
    dpi: 800,
    sensitivity: 0.18,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-florescent',
    playerName: 'florescent',
    team: 'Free Agent',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;o;1;d;1;0b;0;1b;0',
    dpi: 1600,
    sensitivity: 0.175,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-zombs',
    playerName: 'zombs',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;h;0;f;0;0l;4;0o;0;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.54,
    source: 'ProSettings.net',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-brax',
    playerName: 'brax',
    team: 'Streamer',
    region: 'Streamer',
    mainAgents: [],
    crosshairCode: '0;P;h;0;f;0;0l;6;0o;2;0a;1;0f;0;1b;0',
    dpi: 400,
    sensitivity: 0.345,
    source: 'setup.gg',
    verifiedDate: '2026-12-09',
  ),
  ProPlayerSetting(
    id: 'seed-cb',
    playerName: 'cb',
    team: 'NOVA Esports',
    region: 'CN',
    mainAgents: ['Yoru', 'Phoenix', 'Neon'],
    crosshairCode: '0;s;1;P;c;5;h;0;f;0;0l;3;0o;1;0a;1;0f;0;1b;0;S;c;5;s;0.6;o;1',
    dpi: 800,
    sensitivity: 0.355,
    source: 'Gamersky',
    verifiedDate: '2026-12-09',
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

  /// 拉取准星库 (分页). 后端 404 / 未实现 / 网络失败 / 返回空列表
  /// 时回退内置种子; 后端有数据时把后端条目与内置种子合并去重
  /// (按选手名小写去重, 后端优先), 再分页, 绝不抛错拖垮页面.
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
      final backend = items
          .whereType<Map<String, dynamic>>()
          .map(ProPlayerSetting.fromJson)
          .where((e) => e.playerName.isNotEmpty && e.crosshairCode.isNotEmpty)
          .toList();
      if (backend.isEmpty) {
        // 后端 200 但空列表: 不信任空结果, 回退内置种子 (2.1.4
        // 线上 bug: 空列表直接展示, 页面显示"尚无资料").
        lastUsedBackend = false;
        return _seedPage(limit, offset);
      }
      lastUsedBackend = true;
      return _mergePage(backend, limit, offset);
    } catch (_) {
      lastUsedBackend = false;
      return _seedPage(limit, offset);
    }
  }

  /// 后端条目 + 内置种子合并去重 (选手名小写去重, 后端优先),
  /// 再按 limit/offset 分页.
  List<ProPlayerSetting> _mergePage(
      List<ProPlayerSetting> backend, int limit, int offset) {
    final seen = <String>{};
    final merged = <ProPlayerSetting>[];
    for (final e in backend) {
      if (seen.add(e.playerName.toLowerCase())) merged.add(e);
    }
    for (final e in seedProSettings) {
      if (seen.add(e.playerName.toLowerCase())) merged.add(e);
    }
    if (offset >= merged.length) return const [];
    final end = math.min(offset + limit, merged.length);
    return merged.sublist(offset, end);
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
