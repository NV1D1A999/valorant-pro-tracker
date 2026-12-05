// 战术编辑器局部状态 (独立的 ChangeNotifier, 不动全局 AppState).
// 负责: 当前工具 / 选中对象 / 当前步骤 / 撤销重做 (快照式, 上限 50 步) /
// 脏标记 / 步骤播放进度. 动画只反映已保存的战术数据 (标记沿路线插值).
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../l10n/localization.dart';
import '../models/tactics.dart';
import '../services/tactics_assets.dart';

enum TacticsTool { select, pen, arrow, circle, rect, text, ability }

class TacticsEditorState extends ChangeNotifier {
  /// 界面语言 (2.0.8): 默认步骤名 (开局站位 / 第 N 步) 按此本地化;
  /// 编辑器页创建时传入 widget.state.locale.
  String locale;

  TacticsEditorState({this.locale = 'zh-Hans'}) {
    pages = [
      TacticsPage(id: 'page-0', pageIndex: 0, name: tr(locale, 'tacticsFirstStep'), notes: '', data: const TacticsPageData()),
    ];
  }

  String? planId;
  int planVersion = 1;
  String planName = '';
  String mapUuid = '';
  String mapName = '';
  String side = 'attack'; // attack | defense
  String category = 'custom';
  bool isNewPlan = true;

  List<TacticsPage> pages = [];
  int currentPageIndex = 0;

  TacticsTool tool = TacticsTool.select;
  String placeSide = 'ally'; // 放置特工时属于哪一方
  String? selectedPlayerId;
  String? selectedDrawingId;
  String? selectedAbilityId;
  String? selectedRouteId;
  int? selectedAbilitySlot; // 放置技能时选中的技能槽位

  bool dirty = false;
  bool saving = false;
  String? lastError;

  // 步骤播放.
  bool isPlaying = false;
  double playProgress = 0; // 0..1 (当前步内)
  double playSpeed = 1; // 0.5 / 1 / 2
  int stepSeconds = 5;

  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  static const int _maxUndo = 50;

  TacticsPage get currentPage => pages[currentPageIndex.clamp(0, pages.length - 1)];
  TacticsPageData get currentData => currentPage.data;

  int get undoDepth => _undoStack.length;
  int get redoDepth => _redoStack.length;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  String _snapshot() => jsonEncode(pages.map((p) => {'name': p.name, 'notes': p.notes, 'data': p.data.toJson()}).toList());

  void _pushUndo() {
    _undoStack.add(_snapshot());
    if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _restore(String snapshot) {
    final raw = jsonDecode(snapshot) as List<dynamic>;
    pages = raw.asMap().entries.map((e) {
      final m = e.value as Map<String, dynamic>;
      return TacticsPage(
        id: 'page-${e.key}-${DateTime.now().microsecondsSinceEpoch}',
        pageIndex: e.key,
        name: m['name'] as String? ?? '',
        notes: m['notes'] as String? ?? '',
        data: TacticsPageData.fromJson(m['data'] as Map<String, dynamic>? ?? {}),
      );
    }).toList();
    if (currentPageIndex >= pages.length) currentPageIndex = pages.length - 1;
    _clearSelection();
  }

  void undo() {
    if (!canUndo) return;
    _redoStack.add(_snapshot());
    _restore(_undoStack.removeLast());
    dirty = true;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _undoStack.add(_snapshot());
    _restore(_redoStack.removeLast());
    dirty = true;
    notifyListeners();
  }

  void _clearSelection() {
    selectedPlayerId = null;
    selectedDrawingId = null;
    selectedAbilityId = null;
    selectedRouteId = null;
  }

  void setTool(TacticsTool t) {
    tool = t;
    _clearSelection();
    notifyListeners();
  }

  void setPlaceSide(String s) {
    placeSide = s;
    notifyListeners();
  }

  void setPage(int index) {
    if (index < 0 || index >= pages.length) return;
    currentPageIndex = index;
    _clearSelection();
    isPlaying = false;
    playProgress = 0;
    notifyListeners();
  }

  void addPage() {
    if (pages.length >= 20) return;
    _pushUndo();
    final index = pages.length;
    pages = [
      ...pages,
      TacticsPage(
        id: 'page-$index-${DateTime.now().microsecondsSinceEpoch}',
        pageIndex: index,
        name: tr(locale, 'tacticsStepName', params: {'n': '${index + 1}'}),
        notes: '',
        data: currentData, // 新步继承上一步站位, 再按需调整.
      ),
    ];
    currentPageIndex = index;
    _clearSelection();
    dirty = true;
    notifyListeners();
  }

  void removePage(int index) {
    if (pages.length <= 1 || index < 0 || index >= pages.length) return;
    _pushUndo();
    pages = [...pages]..removeAt(index);
    for (var i = 0; i < pages.length; i++) {
      pages[i] = TacticsPage(id: pages[i].id, pageIndex: i, name: pages[i].name, notes: pages[i].notes, data: pages[i].data);
    }
    if (currentPageIndex >= pages.length) currentPageIndex = pages.length - 1;
    dirty = true;
    notifyListeners();
  }

  void renameCurrentPage(String name) {
    _pushUndo();
    _updateCurrent(currentPage.copyWith(name: name.trim().isEmpty ? currentPage.name : name.trim()));
  }

  void setCurrentNotes(String notes) {
    _updateCurrent(currentPage.copyWith(notes: notes));
    dirty = true;
    notifyListeners();
  }

  void _updateCurrent(TacticsPage page) {
    pages = [...pages];
    pages[currentPageIndex] = page;
    dirty = true;
    notifyListeners();
  }

  void _updateCurrentData(TacticsPageData data, {bool pushUndo = true}) {
    if (pushUndo) _pushUndo();
    _updateCurrent(currentPage.copyWith(data: data));
  }

  String _newId(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1000)}';

  /// 在地图上放置一名特工 (每队上限 5 人, 超了返回错误码).
  String? addPlayer(TacticsAgentInfo agent, double x, double y) {
    final count = currentData.players.where((p) => p.side == placeSide).length;
    if (count >= 5) return 'tooManyPlayers';
    _pushUndo();
    final player = TacticsPlayer(
      id: _newId('p'),
      side: placeSide,
      agentUuid: agent.uuid,
      agentName: agent.displayName,
      x: x.clamp(0, 1),
      y: y.clamp(0, 1),
    );
    _updateCurrentData(currentData.copyWith(players: [...currentData.players, player]), pushUndo: false);
    selectedPlayerId = player.id;
    return null;
  }

  void movePlayer(String playerId, double x, double y) {
    final players = currentData.players.map((p) => p.id == playerId ? p.copyWith(x: x.clamp(0, 1), y: y.clamp(0, 1)) : p).toList();
    // 拖动中不压撤销栈 (松手时由调用方 pushUndo 一次); 这里只更新位置.
    pages = [...pages];
    pages[currentPageIndex] = currentPage.copyWith(data: currentData.copyWith(players: players));
    dirty = true;
    notifyListeners();
  }

  /// 拖动结束时调用: 把拖动前快照压入撤销栈 (调用方在拖动开始前保存).
  void commitDrag(String beforeSnapshot) {
    _undoStack.add(beforeSnapshot);
    if (_undoStack.length > _maxUndo) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  String dragSnapshot() => _snapshot();

  void removePlayer(String playerId) {
    _pushUndo();
    final players = currentData.players.where((p) => p.id != playerId).toList();
    final routes = currentData.routes.where((r) => r.playerId != playerId).toList();
    final abilities = currentData.abilities.where((a) {
      final agent = currentData.players.where((p) => p.id == playerId).toList();
      if (agent.isEmpty) return true;
      return a.agentUuid != agent.first.agentUuid;
    }).toList();
    _updateCurrentData(currentData.copyWith(players: players, routes: routes, abilities: abilities), pushUndo: false);
    _clearSelection();
  }

  /// 爆能器开关 (同一步最多 1 人).
  String? toggleSpike(String playerId) {
    final player = currentData.players.where((p) => p.id == playerId).toList();
    if (player.isEmpty) return 'playerNotFound';
    if (!player.first.hasSpike && currentData.players.any((p) => p.hasSpike)) return 'tooManySpikes';
    _pushUndo();
    final players = currentData.players.map((p) => p.id == playerId ? p.copyWith(hasSpike: !p.hasSpike) : p).toList();
    _updateCurrentData(currentData.copyWith(players: players), pushUndo: false);
    return null;
  }

  void renamePlayer(String playerId, String label) {
    final players = currentData.players.map((p) => p.id == playerId ? p.copyWith(label: label.trim()) : p).toList();
    _updateCurrentData(currentData.copyWith(players: players));
  }

  /// 替换特工: 该特工的技能标记一并失效 (不静默保留错图).
  void replacePlayerAgent(String playerId, TacticsAgentInfo agent) {
    _pushUndo();
    final old = currentData.players.where((p) => p.id == playerId).toList();
    final players = currentData.players
        .map((p) => p.id == playerId ? p.copyWith(agentUuid: agent.uuid, agentName: agent.displayName) : p)
        .toList();
    var abilities = currentData.abilities;
    if (old.isNotEmpty) {
      abilities = abilities.where((a) => a.agentUuid != old.first.agentUuid).toList();
    }
    _updateCurrentData(currentData.copyWith(players: players, abilities: abilities), pushUndo: false);
  }

  void addRoute(List<TacticsPoint> points, {String? playerId}) {
    if (points.length < 2) return;
    _pushUndo();
    final route = TacticsRoute(id: _newId('r'), playerId: playerId, points: points);
    _updateCurrentData(currentData.copyWith(routes: [...currentData.routes, route]), pushUndo: false);
  }

  void addDrawing(TacticsDrawing drawing) {
    _pushUndo();
    _updateCurrentData(currentData.copyWith(drawings: [...currentData.drawings, drawing]), pushUndo: false);
  }

  /// 放置技能标记 (技能图标只从该特工的 abilities[slot] 取).
  String? addAbility(TacticsAgentInfo agent, int slot, double x, double y) {
    if (!currentData.players.any((p) => p.agentUuid == agent.uuid)) return 'abilityAgentNotPlaced';
    _pushUndo();
    final ability = TacticsAbility(
      id: _newId('a'),
      agentUuid: agent.uuid,
      abilitySlot: slot,
      x: x.clamp(0, 1),
      y: y.clamp(0, 1),
    );
    _updateCurrentData(currentData.copyWith(abilities: [...currentData.abilities, ability]), pushUndo: false);
    selectedAbilityId = ability.id;
    return null;
  }

  void removeSelected() {
    if (selectedPlayerId != null) {
      removePlayer(selectedPlayerId!);
      return;
    }
    if (selectedDrawingId != null) {
      _pushUndo();
      final drawings = currentData.drawings.where((d) => d.id != selectedDrawingId).toList();
      _updateCurrentData(currentData.copyWith(drawings: drawings), pushUndo: false);
      _clearSelection();
      return;
    }
    if (selectedAbilityId != null) {
      _pushUndo();
      final abilities = currentData.abilities.where((a) => a.id != selectedAbilityId).toList();
      _updateCurrentData(currentData.copyWith(abilities: abilities), pushUndo: false);
      _clearSelection();
      return;
    }
    if (selectedRouteId != null) {
      _pushUndo();
      final routes = currentData.routes.where((r) => r.id != selectedRouteId).toList();
      _updateCurrentData(currentData.copyWith(routes: routes), pushUndo: false);
      _clearSelection();
    }
  }

  void clearCurrentPage() {
    _pushUndo();
    _updateCurrentData(const TacticsPageData(), pushUndo: false);
    _clearSelection();
  }

  void selectPlayer(String? id) {
    selectedPlayerId = id;
    selectedDrawingId = null;
    selectedAbilityId = null;
    selectedRouteId = null;
    notifyListeners();
  }

  void selectDrawing(String? id) {
    selectedDrawingId = id;
    selectedPlayerId = null;
    selectedAbilityId = null;
    selectedRouteId = null;
    notifyListeners();
  }

  void selectAbility(String? id) {
    selectedAbilityId = id;
    selectedPlayerId = null;
    selectedDrawingId = null;
    selectedRouteId = null;
    notifyListeners();
  }

  void selectRoute(String? id) {
    selectedRouteId = id;
    selectedPlayerId = null;
    selectedDrawingId = null;
    selectedAbilityId = null;
    notifyListeners();
  }

  void setPlaying(bool playing) {
    isPlaying = playing;
    if (!playing) playProgress = 0;
    notifyListeners();
  }

  void setPlayProgress(double progress) {
    playProgress = progress.clamp(0, 1);
    notifyListeners();
  }

  void setPlaySpeed(double speed) {
    playSpeed = speed;
    notifyListeners();
  }

  void setStepSeconds(int seconds) {
    stepSeconds = seconds.clamp(2, 30);
    notifyListeners();
  }

  /// 从服务端详情载入 (编辑已有方案).
  void loadExisting({
    required String id,
    required int version,
    required String name,
    required String mapUuid,
    required String mapName,
    required String side,
    required String category,
    required List<TacticsPage> loadedPages,
  }) {
    planId = id;
    planVersion = version;
    planName = name;
    this.mapUuid = mapUuid;
    this.mapName = mapName;
    this.side = side;
    this.category = category;
    isNewPlan = false;
    pages = loadedPages.isEmpty
        ? [TacticsPage(id: 'page-0', pageIndex: 0, name: tr(locale, 'tacticsFirstStep'), notes: '', data: const TacticsPageData())]
        : loadedPages;
    currentPageIndex = 0;
    dirty = false;
    _undoStack.clear();
    _redoStack.clear();
    _clearSelection();
    notifyListeners();
  }

  /// 新建方案的初始状态.
  void loadNew({required String mapUuid, required String mapName, required String side}) {
    planId = null;
    planVersion = 1;
    planName = '';
    this.mapUuid = mapUuid;
    this.mapName = mapName;
    this.side = side;
    category = 'custom';
    isNewPlan = true;
    pages = [TacticsPage(id: 'page-0', pageIndex: 0, name: tr(locale, 'tacticsFirstStep'), notes: '', data: const TacticsPageData())];
    currentPageIndex = 0;
    dirty = false;
    _undoStack.clear();
    _redoStack.clear();
    _clearSelection();
    notifyListeners();
  }

  List<TacticsPage> toSavePages() => pages;

  void markSaved({int? newVersion}) {
    if (newVersion != null) planVersion = newVersion;
    dirty = false;
    saving = false;
    notifyListeners();
  }
}
