import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/localization.dart';
import '../services/henrik_api.dart';
import '../services/models.dart';

/// 全局应用状态: 语言 / 地区 / API Key (仅本机) / 最近查询 (仅本机) / 查询结果.
/// API Key 绝不硬编码、绝不上传; 最近查询仅在用户允许时本地保存.
class AppState extends ChangeNotifier {
  static const String _kLocale = 'locale';
  static const String _kLocaleManual = 'locale_manual';
  static const String _kRegion = 'region';
  static const String _kApiKey = 'henrik_api_key';
  static const String _kRecent = 'recent_searches';
  static const String _kSaveRecent = 'save_recent';

  String locale = 'zh-Hans';
  bool localeManual = false;
  String region = 'ap'; // ap / eu / na / kr / latam / br
  String? apiKey;
  bool saveRecent = true;
  List<String> recentSearches = [];

  // 当前查询结果 (全部来自真实 API; 未查询时为 null -> 空状态/骨架屏).
  PlayerProfile? profile;
  List<MatchSummary> matches = [];
  PlayerStats stats = const PlayerStats();
  bool isLoading = false;
  HenrikException? lastError;
  String? lastQueryRiotId;

  /// 最后一次请求的网络诊断 (成功与失败都记录, 仅存本机, 供报错页/设置页展示).
  NetworkDiag? lastNetDiag;

  /// 网络诊断小字 (本地化): 成功显示耗时, 失败显示错误类型 + 耗时 + 尝试次数.
  String netDiagText() {
    final d = lastNetDiag;
    if (d == null) return t('netDiagNone');
    if (d.kind == null) {
      return t('netDiagOk', params: {'ms': '${d.durationMs}'});
    }
    return t('netDiagLine', params: {
      'detail': t(d.kind!.titleKey),
      'ms': '${d.durationMs}',
      'tries': '${d.attempts}',
    });
  }

  HenrikApi get api => HenrikApi(apiKey: apiKey);

  String t(String key, {Map<String, String>? params}) =>
      tr(locale, key, params: params);

  static const List<String> regions = ['ap', 'eu', 'na', 'kr', 'latam', 'br'];

  Future<void> load(SharedPreferences prefs) async {
    locale = prefs.getString(_kLocale) ?? locale;
    localeManual = prefs.getBool(_kLocaleManual) ?? false;
    region = prefs.getString(_kRegion) ?? region;
    apiKey = prefs.getString(_kApiKey);
    saveRecent = prefs.getBool(_kSaveRecent) ?? true;
    recentSearches =
        prefs.getStringList(_kRecent) ?? <String>[];
    notifyListeners();
  }

  Future<void> _save(SharedPreferences prefs) async {
    await prefs.setString(_kLocale, locale);
    await prefs.setBool(_kLocaleManual, localeManual);
    await prefs.setString(_kRegion, region);
    await prefs.setBool(_kSaveRecent, saveRecent);
    await prefs.setStringList(_kRecent, recentSearches);
    if (apiKey == null) {
      await prefs.remove(_kApiKey);
    } else {
      await prefs.setString(_kApiKey, apiKey!);
    }
  }

  Future<void> setLocale(String code, SharedPreferences prefs) async {
    locale = code;
    localeManual = true;
    await _save(prefs);
    notifyListeners();
  }

  Future<void> autoLocale(String systemCode, SharedPreferences prefs) async {
    if (localeManual) return;
    locale = systemCode;
    await _save(prefs);
    notifyListeners();
  }

  Future<void> setRegion(String r, SharedPreferences prefs) async {
    region = r;
    await _save(prefs);
    notifyListeners();
  }

  Future<void> setApiKey(String? key, SharedPreferences prefs) async {
    apiKey = (key == null || key.trim().isEmpty) ? null : key.trim();
    await _save(prefs);
    notifyListeners();
  }

  Future<void> setSaveRecent(bool v, SharedPreferences prefs) async {
    saveRecent = v;
    if (!v) recentSearches = [];
    await _save(prefs);
    notifyListeners();
  }

  Future<void> clearRecent(SharedPreferences prefs) async {
    recentSearches = [];
    await _save(prefs);
    notifyListeners();
  }

  Future<void> clearCache(SharedPreferences prefs) async {
    // 只清查询缓存 (结果), 保留语言/地区/Key 设置.
    profile = null;
    matches = [];
    stats = const PlayerStats();
    lastError = null;
    lastQueryRiotId = null;
    lastNetDiag = null;
    notifyListeners();
  }

  void _addRecent(String riotId, SharedPreferences prefs) {
    if (!saveRecent) return;
    recentSearches.remove(riotId);
    recentSearches.insert(0, riotId);
    if (recentSearches.length > 10) {
      recentSearches = recentSearches.sublist(0, 10);
    }
    prefs.setStringList(_kRecent, recentSearches);
  }

  /// 查询玩家: 账号 -> MMR -> 历史对局. 任一步失败即按错误种类显示专属界面.
  /// 无 Key 时直接报 noKey, 不发任何请求.
  Future<bool> searchPlayer(
      String riotId, String regionCode, SharedPreferences prefs) async {
    final parts = riotId.split('#');
    if (parts.length != 2 || parts[0].trim().isEmpty || parts[1].trim().isEmpty) {
      lastError = HenrikException(HenrikErrorKind.server, t('invalidRiotId'));
      notifyListeners();
      return false;
    }
    final name = parts[0].trim();
    final tag = parts[1].trim();
    isLoading = true;
    lastError = null;
    lastQueryRiotId = riotId;
    notifyListeners();
    final client = api;
    try {
      var prof = await client.getAccount(name, tag);
      try {
        prof = await client.getMmr(prof, regionCode, name, tag);
      } catch (_) {
        // MMR 失败不阻塞主流程: 段位记为暂无数据, 其余继续.
      }
      final list = await client.getMatches(regionCode, name, tag, size: 20);
      profile = prof;
      matches = list;
      stats = _aggregate(list);
      _addRecent(riotId, prefs);
      return true;
    } on HenrikException catch (e) {
      lastError = e;
      return false;
    } finally {
      isLoading = false;
      lastNetDiag = client.lastDiag;
      client.dispose();
      notifyListeners();
    }
  }

  PlayerStats _aggregate(List<MatchSummary> list) {
    if (list.isEmpty) return const PlayerStats();
    var wins = 0;
    var kills = 0;
    var deaths = 0;
    var acsSum = 0;
    var acsCount = 0;
    final kdTrend = <double>[];
    final acsTrend = <double>[];
    final form = <bool>[];
    final mapWins = <String, int>{};
    final mapTotal = <String, int>{};
    final agentCount = <String, int>{};
    double? hsSum;
    var hsCount = 0;
    for (final m in list) {
      if (m.won == true) wins++;
      if (m.won != null) form.add(m.won!);
      kills += m.kills ?? 0;
      deaths += m.deaths ?? 0;
      if (m.acs != null) {
        acsSum += m.acs!;
        acsCount++;
        acsTrend.add(m.acs!.toDouble());
      }
      if (m.kdRatio != null) kdTrend.add(m.kdRatio!);
      if (m.mapName != null) {
        mapTotal[m.mapName!] = (mapTotal[m.mapName!] ?? 0) + 1;
        if (m.won == true) {
          mapWins[m.mapName!] = (mapWins[m.mapName!] ?? 0) + 1;
        }
      }
      if (m.agentName != null) {
        agentCount[m.agentName!] = (agentCount[m.agentName!] ?? 0) + 1;
      }
      if (m.headshotPct != null) {
        hsSum = (hsSum ?? 0) + m.headshotPct!;
        hsCount++;
      }
    }
    final mapWinRate = <String, double>{};
    mapTotal.forEach((map, total) {
      mapWinRate[map] = (mapWins[map] ?? 0) / total;
    });
    final agentUsage = <String, double>{};
    agentCount.forEach((agent, count) {
      agentUsage[agent] = count / list.length;
    });
    return PlayerStats(
      kdTrend: kdTrend.reversed.toList(),
      acsTrend: acsTrend.reversed.toList(),
      recentForm: form.take(10).toList(),
      mapWinRate: mapWinRate,
      mapMatches: mapTotal,
      agentUsage: agentUsage,
      agentMatches: agentCount,
      winRate: list.isEmpty ? null : wins / list.length,
      totalMatches: list.length,
      wins: wins,
      losses: list.length - wins,
      avgKd: deaths > 0 ? kills / deaths : null,
      avgAcs: acsCount > 0 ? acsSum / acsCount : null,
      headshotPct: hsCount > 0 ? hsSum! / hsCount : null,
      avgKills: list.isEmpty ? null : kills / list.length,
    );
  }

  /// 对局详情 (5v5).
  Future<MatchDetail> fetchMatchDetail(String matchId) async {
    if (profile == null) {
      throw const HenrikException(HenrikErrorKind.noKey, 'No profile loaded');
    }
    final client = api;
    try {
      final detail = await client.getMatchDetail(matchId,
          currentName: profile!.name, currentTag: profile!.tag);
      lastNetDiag = client.lastDiag;
      notifyListeners();
      return detail;
    } catch (e) {
      lastNetDiag = client.lastDiag;
      notifyListeners();
      rethrow;
    } finally {
      client.dispose();
    }
  }

  /// 最近活跃 = 最近一场比赛时间; 实时状态恒为「未知」.
  DateTime? get lastMatchTime =>
      matches.isEmpty ? null : matches.first.startedAt;
}

/// 最近查询记录 (JSON 序列化用).
String recentToJson(List<String> items) => jsonEncode(items);
