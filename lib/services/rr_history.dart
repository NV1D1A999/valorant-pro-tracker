// RR 历史累积 (Phase 3, v1.4.8).
//
// 硬限制 (V2_AUDIT_REPORT.md §4.9): MMR v2 不提供逐场 RR 变化,
// 只有最近一场 mmr_change_to_last_game. 因此 RR 曲线只能从本次
// 查询起累积 — 每次完整查询成功后记一条 (日期 + 当前 RR +
// mmr_change_to_last_game); 过去的 RR 无法补回, 界面必须注明
// 「自本次查询起累积」, 绝不编造历史 RR.
//
// 存储: SharedPreferences JSON 列表 (本机), 上限 200 条 (按时间
// 倒序保留最新); 同一玩家同一天多次查询只保留最新一条.
import 'dart:convert';

class RrHistoryEntry {
  final String puuid;
  final String riotId;
  final DateTime recordedAt;
  final int? rr;
  final int? mmrChange;

  const RrHistoryEntry({
    required this.puuid,
    required this.riotId,
    required this.recordedAt,
    this.rr,
    this.mmrChange,
  });

  Map<String, dynamic> toJson() => {
        'puuid': puuid,
        'riotId': riotId,
        'recordedAt': recordedAt.toIso8601String(),
        'rr': rr,
        'mmrChange': mmrChange,
      };

  factory RrHistoryEntry.fromJson(Map<String, dynamic> j) {
    final at = j['recordedAt'];
    return RrHistoryEntry(
      puuid: (j['puuid'] ?? '').toString(),
      riotId: (j['riotId'] ?? '').toString(),
      recordedAt: at is String
          ? DateTime.tryParse(at) ?? DateTime.fromMillisecondsSinceEpoch(0)
          : DateTime.fromMillisecondsSinceEpoch(0),
      rr: (j['rr'] as num?)?.toInt(),
      mmrChange: (j['mmrChange'] as num?)?.toInt(),
    );
  }

  String get _dayKey =>
      '${recordedAt.year}-${recordedAt.month}-${recordedAt.day}';

  /// 追加一条并做去重/截断: 同一 puuid 同一天只保留最新一条;
  /// 总数超过 [maxEntries] 时只保留最新的.
  static List<RrHistoryEntry> append(
    List<RrHistoryEntry> existing,
    RrHistoryEntry entry, {
    int maxEntries = 200,
  }) {
    final next = existing
        .where((e) =>
            !(e.puuid == entry.puuid && e._dayKey == entry._dayKey))
        .toList()
      ..add(entry);
    next.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    if (next.length > maxEntries) {
      return next.sublist(next.length - maxEntries);
    }
    return next;
  }

  static List<RrHistoryEntry> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final out = <RrHistoryEntry>[];
      for (final item in decoded) {
        if (item is Map) {
          out.add(RrHistoryEntry.fromJson(
              Map<String, dynamic>.from(item)));
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  static String encodeList(List<RrHistoryEntry> entries) =>
      jsonEncode(entries.map((e) => e.toJson()).toList());
}
