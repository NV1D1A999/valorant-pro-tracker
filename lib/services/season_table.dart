// 赛季表 (valorant-api.com /v1/seasons, 免费、无需 Key) + 按比赛时间归属赛季.
// 赛季筛选 (V2.0 audit item #9, Phase 3 遗留项).
//
// 数据口径 (诚实边界, 用户 2026-12-04 定):
// - Henrik 每场比赛没有赛季字段, 但这不等于赛季筛选做不了: 每场比赛
//   自带真实开赛时间 (MatchSummary.startedAt, 即 game_start), 赛季表
//   自带每个赛季的真实起止时间 (startTime/endTime). 把前者落在后者的
//   哪个区间, 就是有依据的归类, 不是编造 — 前提是赛季表本身经过核对.
// - 赛季表已于 2026-12-04 实测核对 (valorant-api.com /v1/seasons,
//   status 200): 从 Closed Beta (2020-04-06) 到当前 V26 ACT VI
//   (2026-10-14 -> 2027-01-06) 全表连续、无断档; 每个 Act 的 endTime
//   等于下一个 Act 的 startTime (单测以程序断言, 防抄录笔误).
// - 内置快照 (kBundledSeasonActs, 39 个 Act) 是上述核对过的表;
//   联网时每 7 天刷新一次 (失败则保留内置表, 绝不因拉不到表就编一个).
// - 边界处理: 赛季交接是精确的 UTC 瞬间, 但补丁日可能推迟上线、
//   两边时钟也可能有偏差, 因此交接前后 24 小时内的比赛一律标为
//   「赛季待定/跨赛季边界」, 不硬塞进任何一边; 赛季筛选启用时这类
//   比赛不计入 (界面会注明另有几场待定未显示).
// - 赛季表覆盖范围外的比赛 (早于首个 Act、晚于表中最后一个 Act 的
//   endTime、或 startedAt 缺失) 归属为「未知」, 同样不硬塞.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_client.dart';

/// 一个竞技赛季 (Act). label 如 "EPISODE 1 ACT I" / "V26 ACT VI".
class SeasonAct {
  final String uuid;
  final String episode;
  final String act;
  final DateTime start;
  final DateTime end;

  SeasonAct({
    required this.uuid,
    required this.episode,
    required this.act,
    required this.start,
    required this.end,
  });

  String get label => '$episode $act';

  @override
  bool operator ==(Object other) =>
      other is SeasonAct && other.uuid == uuid;

  @override
  int get hashCode => uuid.hashCode;
}

/// 归属结果.
enum SeasonAttributionKind {
  /// 明确落在某个 Act 区间内, 且不在交接模糊带内.
  certain,

  /// 在某次赛季交接前后 24 小时内 — 不硬塞, 标待定.
  boundary,

  /// 无法归属: startedAt 缺失, 或落在赛季表覆盖范围之外.
  unknown,
}

class SeasonAttribution {
  final SeasonAttributionKind kind;
  final SeasonAct? act;

  const SeasonAttribution(this.kind, [this.act]);

  bool get isCertain => kind == SeasonAttributionKind.certain;
}

/// 赛季交接模糊带: 交接瞬间前后各 24 小时. 见文件头注释.
const Duration kSeasonBoundaryMargin = Duration(hours: 24);

/// 按比赛开赛时间归属赛季 (纯函数, 可单元测试).
/// [acts] 须按 start 升序; 未排序时内部先排序, 不改原列表.
SeasonAttribution attributeSeason(
  DateTime? startedAt,
  List<SeasonAct> acts, {
  Duration boundaryMargin = kSeasonBoundaryMargin,
}) {
  if (startedAt == null || acts.isEmpty) {
    return const SeasonAttribution(SeasonAttributionKind.unknown);
  }
  final sorted = List<SeasonAct>.from(acts)
    ..sort((a, b) => a.start.compareTo(b.start));
  for (final act in sorted) {
    if (startedAt.isBefore(act.start) || !startedAt.isBefore(act.end)) {
      continue;
    }
    // 落在该 Act 区间内: 靠近任一端边界即判为模糊带.
    final nearStart =
        startedAt.difference(act.start).abs() < boundaryMargin;
    final nearEnd = act.end.difference(startedAt).abs() < boundaryMargin;
    if (nearStart || nearEnd) {
      return SeasonAttribution(SeasonAttributionKind.boundary, act);
    }
    return SeasonAttribution(SeasonAttributionKind.certain, act);
  }
  return const SeasonAttribution(SeasonAttributionKind.unknown);
}

/// 解析 /v1/seasons 的返回 (data 数组) 为 Act 列表.
/// 只取 type 为 Act 的条目 (Episode 是父级, 不进筛选); parentUuid
/// 对照出 episode 名; 缺字段、时间解析失败的行直接跳过, 不抛错.
List<SeasonAct> parseSeasonActs(dynamic decoded) {
  if (decoded is! Map<String, dynamic>) return [];
  final data = decoded['data'];
  if (data is! List) return [];
  final episodes = <String, String>{};
  for (final raw in data) {
    if (raw is! Map<String, dynamic>) continue;
    final uuid = raw['uuid'] as String?;
    final name = raw['displayName'] as String?;
    final type = raw['type'] as String?;
    if (uuid == null || name == null) continue;
    if (type == null) episodes[uuid] = name; // type 为空的是 Episode 本身
  }
  final acts = <SeasonAct>[];
  for (final raw in data) {
    if (raw is! Map<String, dynamic>) continue;
    if (raw['type'] != 'EAresSeasonType::Act') continue;
    final uuid = raw['uuid'] as String?;
    final actName = raw['displayName'] as String?;
    final startRaw = raw['startTime'] as String?;
    final endRaw = raw['endTime'] as String?;
    final parentUuid = raw['parentUuid'] as String?;
    if (uuid == null || actName == null || startRaw == null || endRaw == null) {
      continue;
    }
    final start = DateTime.tryParse(startRaw);
    final end = DateTime.tryParse(endRaw);
    if (start == null || end == null || !end.isAfter(start)) continue;
    acts.add(SeasonAct(
      uuid: uuid,
      episode: episodes[parentUuid] ?? '',
      act: actName,
      start: start,
      end: end,
    ));
  }
  acts.sort((a, b) => a.start.compareTo(b.start));
  return acts;
}

/// 内置赛季快照 — 2026-12-04 从 valorant-api.com /v1/seasons 实测核对
/// (status 200, 从 Closed Beta 到 V26 ACT VI 全表连续、无断档).
/// 仅含 Act (39 个); Closed Beta 不是竞技赛季, 不在内.
final List<SeasonAct> kBundledSeasonActs = [
  SeasonAct(uuid: '3f61c772-4560-cd3f-5d3f-a7ab5abda6b3', episode: 'EPISODE 1', act: 'ACT I', start: DateTime.utc(2020, 6, 1, 7), end: DateTime.utc(2020, 8, 4)),
  SeasonAct(uuid: '0530b9c4-4980-f2ee-df5d-09864cd00542', episode: 'EPISODE 1', act: 'ACT II', start: DateTime.utc(2020, 8, 4), end: DateTime.utc(2020, 10, 13)),
  SeasonAct(uuid: '46ea6166-4573-1128-9cea-60a15640059b', episode: 'EPISODE 1', act: 'ACT III', start: DateTime.utc(2020, 10, 13), end: DateTime.utc(2021, 1, 12)),
  SeasonAct(uuid: '97b6e739-44cc-ffa7-49ad-398ba502ceb0', episode: 'EPISODE 2', act: 'ACT I', start: DateTime.utc(2021, 1, 12), end: DateTime.utc(2021, 3, 2)),
  SeasonAct(uuid: 'ab57ef51-4e59-da91-cc8d-51a5a2b9b8ff', episode: 'EPISODE 2', act: 'ACT II', start: DateTime.utc(2021, 3, 2), end: DateTime.utc(2021, 4, 27)),
  SeasonAct(uuid: '52e9749a-429b-7060-99fe-4595426a0cf7', episode: 'EPISODE 2', act: 'ACT III', start: DateTime.utc(2021, 4, 27), end: DateTime.utc(2021, 6, 22)),
  SeasonAct(uuid: '2a27e5d2-4d30-c9e2-b15a-93b8909a442c', episode: 'EPISODE 3', act: 'ACT I', start: DateTime.utc(2021, 6, 22), end: DateTime.utc(2021, 9, 8)),
  SeasonAct(uuid: '4cb622e1-4244-6da3-7276-8daaf1c01be2', episode: 'EPISODE 3', act: 'ACT II', start: DateTime.utc(2021, 9, 8), end: DateTime.utc(2021, 11, 2)),
  SeasonAct(uuid: 'a16955a5-4ad0-f761-5e9e-389df1c892fb', episode: 'EPISODE 3', act: 'ACT III', start: DateTime.utc(2021, 11, 2), end: DateTime.utc(2022, 1, 11)),
  SeasonAct(uuid: '573f53ac-41a5-3a7d-d9ce-d6a6298e5704', episode: 'EPISODE 4', act: 'ACT I', start: DateTime.utc(2022, 1, 11), end: DateTime.utc(2022, 3, 1)),
  SeasonAct(uuid: 'd929bc38-4ab6-7da4-94f0-ee84f8ac141e', episode: 'EPISODE 4', act: 'ACT II', start: DateTime.utc(2022, 3, 1), end: DateTime.utc(2022, 4, 26)),
  SeasonAct(uuid: '3e47230a-463c-a301-eb7d-67bb60357d4f', episode: 'EPISODE 4', act: 'ACT III', start: DateTime.utc(2022, 4, 26), end: DateTime.utc(2022, 6, 21)),
  SeasonAct(uuid: '67e373c7-48f7-b422-641b-079ace30b427', episode: 'EPISODE 5', act: 'ACT I', start: DateTime.utc(2022, 6, 21), end: DateTime.utc(2022, 8, 23)),
  SeasonAct(uuid: '7a85de9a-4032-61a9-61d8-f4aa2b4a84b6', episode: 'EPISODE 5', act: 'ACT II', start: DateTime.utc(2022, 8, 23), end: DateTime.utc(2022, 10, 18)),
  SeasonAct(uuid: 'aca29595-40e4-01f5-3f35-b1b3d304c96e', episode: 'EPISODE 5', act: 'ACT III', start: DateTime.utc(2022, 10, 18), end: DateTime.utc(2023, 1, 10)),
  SeasonAct(uuid: '9c91a445-4f78-1baa-a3ea-8f8aadf4914d', episode: 'EPISODE 6', act: 'ACT I', start: DateTime.utc(2023, 1, 10), end: DateTime.utc(2023, 3, 7)),
  SeasonAct(uuid: '34093c29-4306-43de-452f-3f944bde22be', episode: 'EPISODE 6', act: 'ACT II', start: DateTime.utc(2023, 3, 7), end: DateTime.utc(2023, 4, 25)),
  SeasonAct(uuid: '2de5423b-4aad-02ad-8d9b-c0a931958861', episode: 'EPISODE 6', act: 'ACT III', start: DateTime.utc(2023, 4, 25), end: DateTime.utc(2023, 6, 27)),
  SeasonAct(uuid: '0981a882-4e7d-371a-70c4-c3b4f46c504a', episode: 'EPISODE 7', act: 'ACT I', start: DateTime.utc(2023, 6, 27), end: DateTime.utc(2023, 8, 29)),
  SeasonAct(uuid: '03dfd004-45d4-ebfd-ab0a-948ce780dac4', episode: 'EPISODE 7', act: 'ACT II', start: DateTime.utc(2023, 8, 29), end: DateTime.utc(2023, 10, 31)),
  SeasonAct(uuid: '4401f9fd-4170-2e4c-4bc3-f3b4d7d150d1', episode: 'EPISODE 7', act: 'ACT III', start: DateTime.utc(2023, 10, 31), end: DateTime.utc(2024, 1, 9)),
  SeasonAct(uuid: 'ec876e6c-43e8-fa63-ffc1-2e8d4db25525', episode: 'EPISODE 8', act: 'ACT I', start: DateTime.utc(2024, 1, 9), end: DateTime.utc(2024, 3, 5)),
  SeasonAct(uuid: '22d10d66-4d2a-a340-6c54-408c7bd53807', episode: 'EPISODE 8', act: 'ACT II', start: DateTime.utc(2024, 3, 5), end: DateTime.utc(2024, 4, 30)),
  SeasonAct(uuid: '4539cac3-47ae-90e5-3d01-b3812ca3274e', episode: 'EPISODE 8', act: 'ACT III', start: DateTime.utc(2024, 4, 30), end: DateTime.utc(2024, 6, 26)),
  SeasonAct(uuid: '52ca6698-41c1-e7de-4008-8994d2221209', episode: 'EPISODE 9', act: 'ACT I', start: DateTime.utc(2024, 6, 26), end: DateTime.utc(2024, 8, 28)),
  SeasonAct(uuid: '292f58db-4c17-89a7-b1c0-ba988f0e9d98', episode: 'EPISODE 9', act: 'ACT II', start: DateTime.utc(2024, 8, 28), end: DateTime.utc(2024, 10, 23)),
  SeasonAct(uuid: 'dcde7346-4085-de4f-c463-2489ed47983b', episode: 'EPISODE 9', act: 'ACT III', start: DateTime.utc(2024, 10, 23), end: DateTime.utc(2025, 1, 8)),
  SeasonAct(uuid: '476b0893-4c2e-abd6-c5fe-708facff0772', episode: 'V25', act: 'ACT I', start: DateTime.utc(2025, 1, 8), end: DateTime.utc(2025, 3, 5)),
  SeasonAct(uuid: '16118998-4705-5813-86dd-0292a2439d90', episode: 'V25', act: 'ACT II', start: DateTime.utc(2025, 3, 5), end: DateTime.utc(2025, 4, 30)),
  SeasonAct(uuid: 'aef237a0-494d-3a14-a1c8-ec8de84e309c', episode: 'V25', act: 'ACT III', start: DateTime.utc(2025, 4, 30), end: DateTime.utc(2025, 6, 25)),
  SeasonAct(uuid: 'ac12e9b3-47e6-9599-8fa1-0bb473e5efc7', episode: 'V25', act: 'ACT IV', start: DateTime.utc(2025, 6, 25), end: DateTime.utc(2025, 8, 20)),
  SeasonAct(uuid: '5adc33fa-4f30-2899-f131-6fba64c5dd3a', episode: 'V25', act: 'ACT V', start: DateTime.utc(2025, 8, 20), end: DateTime.utc(2025, 10, 15)),
  SeasonAct(uuid: '4c4b8cff-43eb-13d3-8f14-96b783c90cd2', episode: 'V25', act: 'ACT VI', start: DateTime.utc(2025, 10, 15), end: DateTime.utc(2026, 1, 7)),
  SeasonAct(uuid: '3ea2b318-423b-cf86-25da-7cbb0eefbe2d', episode: 'V26', act: 'ACT I', start: DateTime.utc(2026, 1, 7), end: DateTime.utc(2026, 3, 18)),
  SeasonAct(uuid: '9d85c932-4820-c060-09c3-668636d4df1b', episode: 'V26', act: 'ACT II', start: DateTime.utc(2026, 3, 18), end: DateTime.utc(2026, 4, 29)),
  SeasonAct(uuid: 'ce2783e8-44fc-dd48-3da3-33b5ba6c4a22', episode: 'V26', act: 'ACT III', start: DateTime.utc(2026, 4, 29), end: DateTime.utc(2026, 6, 24)),
  SeasonAct(uuid: '4f0864e2-40af-28a4-de2c-0e9e64e75f23', episode: 'V26', act: 'ACT IV', start: DateTime.utc(2026, 6, 24), end: DateTime.utc(2026, 8, 19)),
  SeasonAct(uuid: '8102cd81-43a0-d0d7-bd59-47b8fe9bed1b', episode: 'V26', act: 'ACT V', start: DateTime.utc(2026, 8, 19), end: DateTime.utc(2026, 10, 14)),
  SeasonAct(uuid: 'd816f426-48ea-f052-117f-9697a155b319', episode: 'V26', act: 'ACT VI', start: DateTime.utc(2026, 10, 14), end: DateTime.utc(2027, 1, 6)),
];

/// 赛季表持有者: 内置快照打底, 联网时定期刷新 (与 ValorantAssets
/// 同款缓存策略: SharedPreferences 缓存 7 天, 失败静默保留旧表).
class SeasonTable {
  static const String _base = 'https://valorant-api.com/v1';
  static const String _kCache = 'valorant_seasons_v1';
  static const String _kCacheAt = 'valorant_seasons_cached_at_v1';
  static const Duration cacheTtl = Duration(days: 7);

  final http.Client _client;
  List<SeasonAct> _acts = kBundledSeasonActs;
  bool _loaded = false;
  Future<void>? _loading;

  SeasonTable({http.Client? client}) : _client = client ?? ProxyHttpClient();

  void dispose() => _client.close();

  /// 当前赛季表 (未刷新时为内置快照, 永远非空).
  List<SeasonAct> get acts => _acts;

  /// 按开赛时间归属赛季 (用当前表).
  SeasonAttribution seasonOf(DateTime? startedAt) =>
      attributeSeason(startedAt, _acts);

  /// 预热: 读本地缓存 (快), 过期/缺失时联网刷新, 失败保留内置表.
  Future<void> warmUp([SharedPreferences? prefs]) async {
    if (_loaded) return;
    if (_loading != null) return _loading!;
    _loading = _load(prefs);
    await _loading;
  }

  Future<void> _load(SharedPreferences? prefs) async {
    if (prefs != null) {
      final at = prefs.getInt(_kCacheAt);
      final fresh = at != null &&
          DateTime.now().millisecondsSinceEpoch - at <
              cacheTtl.inMilliseconds;
      if (fresh) {
        final cached = _decode(prefs.getString(_kCache));
        if (cached != null && cached.isNotEmpty) {
          _acts = cached;
          _loaded = true;
          return;
        }
      }
    }
    try {
      final res = await _client
          .get(Uri.parse('$_base/seasons'),
              headers: {'Accept': 'application/json'}).timeout(
              const Duration(seconds: 30));
      if (res.statusCode == 200) {
        final parsed = parseSeasonActs(jsonDecode(res.body));
        // 只接受不比内置表旧的表: 解析出 Act 且末尾不早于内置表末尾
        // 才覆盖 (旧表/空表/截断表不覆盖, 防止接口回退数据把表拉旧).
        if (parsed.isNotEmpty &&
            !parsed.last.end.isBefore(kBundledSeasonActs.last.end)) {
          _acts = parsed;
          if (prefs != null) {
            await prefs.setString(_kCache, res.body);
            await prefs.setInt(
                _kCacheAt, DateTime.now().millisecondsSinceEpoch);
          }
        }
      }
    } catch (_) {
      // 拉不到就用内置表, 不阻塞、不抛错.
    } finally {
      _loaded = true;
    }
  }

  static List<SeasonAct>? _decode(String? raw) {
    if (raw == null) return null;
    try {
      final parsed = parseSeasonActs(jsonDecode(raw));
      return parsed.isEmpty ? null : parsed;
    } catch (_) {
      return null;
    }
  }

  /// 测试用: 直接注入赛季表, 不发请求.
  void injectForTest(List<SeasonAct> acts) {
    _acts = acts;
    _loaded = true;
  }
}
