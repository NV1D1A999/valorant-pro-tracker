// 正在对局中 (Live Match, 2.1.3): 页面状态.
// 职责: 绑定/设备/实时快照/WS 推送/赛后自动保存/玩家详情缓存.
// 数据准确性规则:
// - 实时数据只来自 Companion 快照 (来源 localRealtime);
// - 历史统计只来自 Henrik 附属查询 (来源 henrikHistorical, 不扣完整查询次数);
// - 任何缺失都显示暂无数据, 绝不以 0、估算或上局数据冒充;
// - 新一局到达时旧局玩家数据全部丢弃, 绝不串局;
// - 同一玩家短时间内不重复请求 (5 分钟缓存), 同一局内共享该缓存.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/henrik_api.dart';
import '../services/live_match_api.dart';
import '../services/live_match_models.dart';
import '../services/live_ws.dart';
import '../services/live_ws_channel.dart';
import '../services/models.dart';
import 'app_state.dart';

/// 页面主状态.
enum LiveMatchViewState {
  loading,
  unbound, // 未绑定任何 PC
  noMatch, // 已绑定、PC 在线、当前无对局
  pcOffline, // 已绑定、PC 均离线
  live, // 有实时快照 (选角/对局中/赛后均在此态, 细分看 snapshot.status)
  dataFailed, // 关键数据拉取失败 (明确说明哪项数据不可用)
}

/// 单个数据分区状态.
enum PlayerSectionState { idle, loading, loaded, unavailable, error }

/// 玩家详情里的一个分区 (基础信息 / 段位 / 近期战绩各一).
class PlayerDetailSection<T> {
  final PlayerSectionState state;
  final T? value;
  final LiveDataSource source;
  final DateTime? updatedAt;
  final String? reasonKey; // unavailable/error 时的原因 l10n key
  final String? reasonDetail; // 原因补充 (如后端 error 码)

  const PlayerDetailSection({
    this.state = PlayerSectionState.idle,
    this.value,
    this.source = LiveDataSource.henrikHistorical,
    this.updatedAt,
    this.reasonKey,
    this.reasonDetail,
  });

  PlayerDetailSection<T> copyWith({
    PlayerSectionState? state,
    T? value,
    LiveDataSource? source,
    DateTime? updatedAt,
    String? reasonKey,
    String? reasonDetail,
  }) =>
      PlayerDetailSection<T>(
        state: state ?? this.state,
        value: value ?? this.value,
        source: source ?? this.source,
        updatedAt: updatedAt ?? this.updatedAt,
        reasonKey: reasonKey,
        reasonDetail: reasonDetail,
      );
}

/// 一名玩家的详情数据 (按分区独立加载, 基础信息先出, 再段位、再近期).
class PlayerDetailData {
  final String cacheKey;
  final DateTime fetchedAt;
  final PlayerDetailSection<PlayerProfile> basic;
  final PlayerDetailSection<PlayerProfile> rank;
  final PlayerDetailSection<PlayerRecentStats> recent;
  final int window; // 5 / 10 / 20

  const PlayerDetailData({
    required this.cacheKey,
    required this.fetchedAt,
    this.basic = const PlayerDetailSection<PlayerProfile>(),
    this.rank = const PlayerDetailSection<PlayerProfile>(),
    this.recent = const PlayerDetailSection<PlayerRecentStats>(),
    this.window = 10,
  });

  PlayerDetailData copyWith({
    PlayerDetailSection<PlayerProfile>? basic,
    PlayerDetailSection<PlayerProfile>? rank,
    PlayerDetailSection<PlayerRecentStats>? recent,
    int? window,
  }) =>
      PlayerDetailData(
        cacheKey: cacheKey,
        fetchedAt: fetchedAt,
        basic: basic ?? this.basic,
        rank: rank ?? this.rank,
        recent: recent ?? this.recent,
        window: window ?? this.window,
      );
}

/// 近期战绩聚合 (窗口内场次; 全部按 AppState.aggregateMatches 同一口径,
//  K/D 在 0 死亡时为 null, 不以 0 或无穷大冒充).
class PlayerRecentStats {
  final List<MatchSummary> matches; // 已拉到的全部场次 (最多 20)
  final PlayerStats aggregate; // 全量窗口的聚合 (窗口变化时重算)
  final int fetchedCount; // 实际拉到的场次数
  final DateTime updatedAt;

  const PlayerRecentStats({
    required this.matches,
    required this.aggregate,
    required this.fetchedCount,
    required this.updatedAt,
  });

  /// 窗口内场次 (5/10/20).
  List<MatchSummary> windowMatches(int window) =>
      matches.take(window).toList();

  /// 窗口内聚合 (按窗口重算, 不拿 10 场平均冒充 20 场).
  PlayerStats windowAggregate(int window) =>
      AppState().aggregateMatches(windowMatches(window));
}

class LiveMatchState extends ChangeNotifier {
  static const String _kHistoryKey = 'live_match_history';
  static const int historyCap = 20;

  /// 同一玩家短时间内不重复请求 (5 分钟缓存窗口).
  static const Duration playerCacheTtl = Duration(minutes: 5);

  /// WS 断开重连退避 (秒).
  static const List<int> reconnectBackoffSeconds = [1, 2, 5, 10, 30];

  /// WS 断开时 GET 轮询间隔.
  static const Duration pollInterval = Duration(seconds: 30);

  final LiveMatchApi api;
  final HenrikApi Function() henrikFactory;
  final SharedPreferences prefs;
  final Future<LiveWsChannel> Function(Uri uri, {String? token}) wsConnect;

  /// WS 推送总开关 (默认开; Widget 测试里可关掉, 避免真实建连与
  /// 重连定时器; 关掉后仍可用 GET + 下拉刷新).
  final bool enableWs;

  LiveMatchState({
    required this.api,
    required this.henrikFactory,
    required this.prefs,
    Future<LiveWsChannel> Function(Uri uri, {String? token})? wsConnect,
    this.enableWs = true,
  }) : wsConnect = wsConnect ?? connectLiveWs;

  LiveMatchViewState viewState = LiveMatchViewState.loading;
  LiveMatchSnapshot? snapshot;
  List<CompanionDevice> devices = [];
  GameBinding? binding;
  PairingInfo? pairing;
  bool pairingLoading = false;
  String? pairingError;
  String? errorCode;
  String? errorDetail;
  bool wsConnected = false;
  bool wsReconnecting = false;
  bool viewingHistory = false;
  List<LiveMatchHistoryEntry> history = [];
  bool historyLoaded = false;

  /// 玩家详情 (key = matchKey|riotId 小写).
  final Map<String, PlayerDetailData> details = {};

  String? _currentMatchKey;
  String? _savedPostGameKey;
  LiveWsChannel? _channel;
  StreamSubscription<String>? _wsSub;
  Timer? _reconnectTimer;
  Timer? _pollTimer;
  int _reconnectAttempt = 0;
  bool _active = false;
  bool _disposed = false;

  String _detailKey(String matchKey, LiveMatchPlayer player) =>
      '$matchKey|${player.displayName.toLowerCase()}';

  bool get isBound => devices.isNotEmpty;
  bool get anyDeviceOnline => devices.any((d) => d.isOnline);

  /// 初始化: 绑定 (本人标记用, 失败不阻塞) → 设备 → 当前对局 → WS.
  Future<void> initialize() async {
    _active = true;
    _loadHistory();
    viewState = LiveMatchViewState.loading;
    notifyListeners();
    try {
      binding = await _fetchBindingBestEffort();
    } catch (_) {
      binding = null;
    }
    await refresh();
    if (_disposed || !_active) return;
    if (enableWs) unawaited(_connectWs());
  }

  Future<GameBinding?> _fetchBindingBestEffort() async {
    final client = henrikFactory();
    try {
      return await client.fetchGameBinding();
    } catch (_) {
      return null;
    } finally {
      client.dispose();
    }
  }

  /// 下拉刷新 / 重试: 设备 + 当前对局 (不重建 WS).
  Future<void> refresh() async {
    if (_disposed) return;
    try {
      devices = await api.listDevices();
    } on LiveMatchException catch (e) {
      _fail('lmErrDevices', e);
      return;
    } catch (e) {
      _fail('lmErrDevices', null, detail: '$e');
      return;
    }
    if (!isBound) {
      snapshot = null;
      viewState = LiveMatchViewState.unbound;
      notifyListeners();
      return;
    }
    LiveMatchSnapshot? current;
    try {
      current = await api.fetchCurrent();
    } on LiveMatchException catch (e) {
      _fail('lmErrCurrent', e);
      return;
    } catch (e) {
      _fail('lmErrCurrent', null, detail: '$e');
      return;
    }
    errorCode = null;
    errorDetail = null;
    if (current == null) {
      snapshot = null;
      viewState =
          anyDeviceOnline ? LiveMatchViewState.noMatch : LiveMatchViewState.pcOffline;
      notifyListeners();
      return;
    }
    viewingHistory = false;
    _applySnapshot(current);
  }

  void _fail(String code, LiveMatchException? e, {String? detail}) {
    errorCode = code;
    errorDetail = detail ?? e?.message;
    viewState = LiveMatchViewState.dataFailed;
    notifyListeners();
  }

  /// 应用一条新快照 (GET 或 WS 推送共用).
  /// 新一局到达时丢弃旧局全部玩家详情缓存, 绝不串局;
  /// 进入 post_game 时自动保存到本地历史 (每局只存一次).
  void _applySnapshot(LiveMatchSnapshot next) {
    final key = next.matchKey;
    if (_currentMatchKey != null && _currentMatchKey != key) {
      details.clear();
      _savedPostGameKey = null;
    }
    _currentMatchKey = key;
    snapshot = _markSelf(next);
    viewState = LiveMatchViewState.live;
    if (next.isPostGame && _savedPostGameKey != key) {
      _savedPostGameKey = key;
      _saveHistory(next);
    }
    notifyListeners();
  }

  /// 本人标记: 快照自带 isSelf 优先; 否则按绑定游戏 ID 匹配
  /// (puuid 优先, 其次 Riot ID 忽略大小写). 匹配不上就不标记, 不猜.
  LiveMatchSnapshot _markSelf(LiveMatchSnapshot snap) {
    if (snap.players.any((p) => p.isSelf)) return snap;
    final b = binding;
    if (b == null) return snap;
    final boundId = b.riotId.toLowerCase();
    final boundPuuid = b.puuid;
    var changed = false;
    final players = snap.players.map((p) {
      final isSelf = (boundPuuid != null &&
              boundPuuid.isNotEmpty &&
              p.puuid != null &&
              p.puuid == boundPuuid) ||
          (!p.nameHidden && p.displayName.toLowerCase() == boundId);
      if (isSelf && !p.isSelf) changed = true;
      if (!isSelf) return p;
      return LiveMatchPlayer(
        team: p.team,
        riotId: p.riotId,
        agent: p.agent,
        rank: p.rank,
        rr: p.rr,
        kd: p.kd,
        winRate: p.winRate,
        puuid: p.puuid,
        isSelf: true,
      );
    }).toList();
    if (!changed) return snap;
    return LiveMatchSnapshot(
      region: snap.region,
      status: snap.status,
      statusRaw: snap.statusRaw,
      map: snap.map,
      mode: snap.mode,
      players: players,
      updatedAt: snap.updatedAt,
      matchId: snap.matchId,
    );
  }

  // ---- WS 推送 ----

  Future<void> _connectWs() async {
    if (!_active || _disposed) return;
    if (api.token == null || api.token!.isEmpty) return;
    wsReconnecting = _reconnectAttempt > 0;
    try {
      final channel =
          await wsConnect(api.streamUri(), token: api.token).timeout(
                const Duration(seconds: 15),
              );
      if (!_active || _disposed) {
        await channel.close();
        return;
      }
      _channel = channel;
      wsConnected = true;
      wsReconnecting = false;
      _reconnectAttempt = 0;
      _stopPolling();
      notifyListeners();
      _wsSub = channel.messages.listen(
        (raw) {
          final snap = LiveMatchSnapshot.tryParseString(raw);
          if (snap != null && _active && !_disposed) {
            viewingHistory = false;
            _applySnapshot(snap);
          }
        },
        onError: (_) => _scheduleReconnect(),
        onDone: () => _scheduleReconnect(),
      );
      unawaited(channel.done.then((_) {
        if (_active && !_disposed) _scheduleReconnect();
      }));
    } catch (_) {
      if (_active && !_disposed) _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (!_active || _disposed) return;
    if (wsConnected) {
      wsConnected = false;
      wsReconnecting = true;
      notifyListeners();
    }
    _closeChannel();
    _startPolling();
    final delay = reconnectBackoffSeconds[
        _reconnectAttempt.clamp(0, reconnectBackoffSeconds.length - 1)];
    _reconnectAttempt++;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delay), () {
      if (_active && !_disposed) unawaited(_connectWs());
    });
  }

  void _startPolling() {
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(pollInterval, (_) {
      if (_active && !_disposed && !wsConnected) unawaited(refresh());
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _closeChannel() async {
    await _wsSub?.cancel();
    _wsSub = null;
    final c = _channel;
    _channel = null;
    if (c != null) await c.close();
  }

  // ---- 配对与设备 ----

  Future<void> startPairing() async {
    pairingLoading = true;
    pairingError = null;
    notifyListeners();
    try {
      pairing = await api.pairCompanion();
    } on LiveMatchException catch (e) {
      pairingError = e.message;
    } catch (e) {
      pairingError = '$e';
    } finally {
      pairingLoading = false;
      notifyListeners();
    }
  }

  void clearPairing() {
    pairing = null;
    pairingError = null;
    notifyListeners();
  }

  /// 配对码过期后重新取码 (旧码作废, 以新码为准).
  Future<void> refreshPairing() async {
    pairing = null;
    await startPairing();
  }

  Future<bool> revokeDevice(String deviceId) async {
    try {
      await api.revokeDevice(deviceId);
    } catch (_) {
      return false;
    }
    devices = devices.where((d) => d.id != deviceId).toList();
    if (devices.isEmpty) {
      snapshot = null;
      viewState = LiveMatchViewState.unbound;
    }
    notifyListeners();
    return true;
  }

  // ---- 赛后历史 (本地保存) ----

  void _loadHistory() {
    history = loadHistory(prefs);
    historyLoaded = true;
  }

  /// 读本地赛后历史 (供我的页直接读, 不建实时连接).
  static List<LiveMatchHistoryEntry> loadHistory(
      SharedPreferences prefs) {
    final raw = prefs.getString(_kHistoryKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map(LiveMatchHistoryEntry.tryParse)
            .whereType<LiveMatchHistoryEntry>()
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> _saveHistory(LiveMatchSnapshot snap) async {
    final entry =
        LiveMatchHistoryEntry(snapshot: snap, savedAt: DateTime.now());
    history = [
      entry,
      ...history.where((e) => e.matchKey != entry.matchKey),
    ];
    if (history.length > historyCap) {
      history = history.sublist(0, historyCap);
    }
    await prefs.setString(_kHistoryKey,
        jsonEncode(history.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  /// 打开一条历史记录 (只读查看该局快照, 不触发实时连接).
  void openHistory(LiveMatchHistoryEntry entry) {
    snapshot = entry.snapshot;
    viewingHistory = true;
    viewState = LiveMatchViewState.live;
    _currentMatchKey = entry.matchKey;
    notifyListeners();
  }

  void exitHistory() {
    viewingHistory = false;
    unawaited(refresh());
  }

  // ---- 玩家详情 (分批加载 + 缓存) ----

  String detailKeyFor(LiveMatchPlayer player) {
    final key = _currentMatchKey ?? snapshot?.matchKey ?? 'no-match';
    return _detailKey(key, player);
  }

  PlayerDetailData? detailFor(LiveMatchPlayer player) =>
      details[detailKeyFor(player)];

  /// 载入一名玩家的详情: 基础信息先出, 再段位、再近期战绩.
  /// 5 分钟内同一玩家不重复请求 (直接复用缓存); 隐藏名字或无完整
  /// Riot ID 时不发任何请求, 各分区直接标不可用.
  Future<void> loadPlayerDetail(LiveMatchPlayer player) async {
    final key = detailKeyFor(player);
    final cached = details[key];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) < playerCacheTtl) {
      return;
    }
    if (!player.canLookupHenrik) {
      details[key] = PlayerDetailData(
        cacheKey: key,
        fetchedAt: DateTime.now(),
        basic: const PlayerDetailSection<PlayerProfile>(
          state: PlayerSectionState.unavailable,
          reasonKey: 'lmHiddenName',
        ),
        rank: const PlayerDetailSection<PlayerProfile>(
          state: PlayerSectionState.unavailable,
          reasonKey: 'lmHiddenName',
        ),
        recent: const PlayerDetailSection<PlayerRecentStats>(
          state: PlayerSectionState.unavailable,
          reasonKey: 'lmHiddenName',
        ),
      );
      notifyListeners();
      return;
    }
    final now = DateTime.now();
    var data = PlayerDetailData(
      cacheKey: key,
      fetchedAt: now,
      basic: const PlayerDetailSection<PlayerProfile>(
          state: PlayerSectionState.loading),
    );
    details[key] = data;
    notifyListeners();

    final client = henrikFactory();
    final name = player.riotName!;
    final tag = player.riotTag!;
    final affinity = snapshot?.region ?? 'ap';
    PlayerProfile? prof;
    try {
      // 第 1 批: 基础信息 (账号等级/卡面).
      try {
        prof = await client.getAccount(name, tag);
        data = data.copyWith(
          basic: PlayerDetailSection<PlayerProfile>(
            state: PlayerSectionState.loaded,
            value: prof,
            source: LiveDataSource.henrikHistorical,
            updatedAt: DateTime.now(),
          ),
        );
        details[key] = data;
        notifyListeners();
      } on HenrikException catch (e) {
        data = data.copyWith(
          basic: _sectionFromError<PlayerProfile>(e),
          rank: _sectionFromError<PlayerProfile>(e),
          recent: _sectionFromError<PlayerRecentStats>(e),
        );
        details[key] = data;
        notifyListeners();
        return;
      } catch (e) {
        data = data.copyWith(
          basic: PlayerDetailSection<PlayerProfile>(
            state: PlayerSectionState.error,
            reasonKey: 'lmErrHenrik',
            reasonDetail: '$e',
          ),
        );
        details[key] = data;
        notifyListeners();
        return;
      }
      // 第 2 批: 段位 (当前段位/RR/历史最高).
      try {
        prof = await client.getMmr(prof, affinity, name, tag);
        data = data.copyWith(
          rank: PlayerDetailSection<PlayerProfile>(
            state: PlayerSectionState.loaded,
            value: prof,
            source: LiveDataSource.henrikHistorical,
            updatedAt: DateTime.now(),
          ),
        );
      } on HenrikException catch (e) {
        if (e.statusCode == 404) {
          // MMR 404 = 无段位记录, 显示「未定级」, 不是拉取失败.
          data = data.copyWith(
            rank: PlayerDetailSection<PlayerProfile>(
              state: PlayerSectionState.loaded,
              value: prof!.withMmrUnranked(),
              source: LiveDataSource.henrikHistorical,
              updatedAt: DateTime.now(),
            ),
          );
        } else {
          data = data.copyWith(rank: _sectionFromError<PlayerProfile>(e));
        }
      } catch (e) {
        data = data.copyWith(
          rank: PlayerDetailSection<PlayerProfile>(
            state: PlayerSectionState.error,
            reasonKey: 'lmErrHenrik',
            reasonDetail: '$e',
          ),
        );
      }
      details[key] = data;
      notifyListeners();
      // 第 3 批: 近期战绩 (先拉 10 场; 20 场窗口需要时再拉第 2 页).
      try {
        final matches = await client.getMatches(affinity, name, tag,
            size: 10, puuid: prof!.puuid.isEmpty ? null : prof.puuid);
        data = data.copyWith(
          recent: PlayerDetailSection<PlayerRecentStats>(
            state: PlayerSectionState.loaded,
            value: PlayerRecentStats(
              matches: matches,
              aggregate: AppState().aggregateMatches(matches),
              fetchedCount: matches.length,
              updatedAt: DateTime.now(),
            ),
            source: LiveDataSource.henrikHistorical,
            updatedAt: DateTime.now(),
          ),
        );
      } on HenrikException catch (e) {
        data = data.copyWith(recent: _sectionFromError<PlayerRecentStats>(e));
      } catch (e) {
        data = data.copyWith(
          recent: PlayerDetailSection<PlayerRecentStats>(
            state: PlayerSectionState.error,
            reasonKey: 'lmErrHenrik',
            reasonDetail: '$e',
          ),
        );
      }
      details[key] = data;
      notifyListeners();
    } finally {
      client.dispose();
    }
  }

  /// 20 场窗口: 已有 10 场时再拉第 2 页 (start=10), 追加后重算聚合.
  Future<void> ensureDetailWindow(
      LiveMatchPlayer player, int window) async {
    final key = detailKeyFor(player);
    final data = details[key];
    if (data == null || window != 20) return;
    final recent = data.recent.value;
    if (recent == null || recent.matches.length >= 20) return;
    if (data.recent.state != PlayerSectionState.loaded) return;
    final name = player.riotName;
    final tag = player.riotTag;
    if (name == null || tag == null) return;
    final client = henrikFactory();
    try {
      final prof = data.basic.value;
      final more = await client.getMatches(snapshot?.region ?? 'ap', name,
          tag,
          size: 10,
          start: 10,
          puuid: (prof != null && prof.puuid.isNotEmpty) ? prof.puuid : null);
      final merged = [...recent.matches];
      for (final m in more) {
        if (!merged.any((e) => e.matchId == m.matchId)) merged.add(m);
      }
      final updated = PlayerRecentStats(
        matches: merged,
        aggregate: AppState().aggregateMatches(merged),
        fetchedCount: merged.length,
        updatedAt: DateTime.now(),
      );
      details[key] = data.copyWith(
        recent: data.recent.copyWith(value: updated),
        window: 20,
      );
      notifyListeners();
    } catch (_) {
      // 第 2 页拉不到不毁掉已有的 10 场, 窗口仍显示 10 场数据并注明.
    } finally {
      client.dispose();
    }
  }

  void setDetailWindow(LiveMatchPlayer player, int window) {
    final key = detailKeyFor(player);
    final data = details[key];
    if (data == null) return;
    details[key] = data.copyWith(window: window);
    notifyListeners();
    if (window == 20) unawaited(ensureDetailWindow(player, window));
  }

  PlayerDetailSection<T> _sectionFromError<T>(HenrikException e) {
    if (e.statusCode == 404) {
      return PlayerDetailSection<T>(
        state: PlayerSectionState.unavailable,
        reasonKey: 'lmUnresolvable',
      );
    }
    if (e.statusCode == 403 &&
        e.message.contains('COMPLETED_LOOKUP_REQUIRED')) {
      return PlayerDetailSection<T>(
        state: PlayerSectionState.unavailable,
        reasonKey: 'lmNeedCompleteLookup',
      );
    }
    return PlayerDetailSection<T>(
      state: PlayerSectionState.error,
      reasonKey: 'lmErrHenrik',
      reasonDetail: e.message,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _active = false;
    _reconnectTimer?.cancel();
    _stopPolling();
    unawaited(_closeChannel());
    super.dispose();
  }
}
