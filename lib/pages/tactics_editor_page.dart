// 战术编辑器页 (2.0.0 D 阶段 MVP).
// 地图全屏 + 顶部栏 + 步骤 chips + 底部工具条/特工条 + 播放器行.
// 保存: 新建走 POST /tactics (扣 1 次, 仅服务器确认成功才扣);
// 编辑走 PUT pages (不扣). 保存失败明确提示, 本地草稿不丢.
// PNG 导出: RepaintBoundary 截图 -> 系统分享 (share_plus).
// 分享链接: 登录后可见 (用户未确认免登录查看); 只读 token.
// MP4 不在 MVP 内 (ffmpeg_kit 已停更).
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../l10n/game_terms.dart';
import '../models/tactics.dart';
import '../services/tactics_api.dart';
import '../services/tactics_assets.dart';
import '../state/app_state.dart';
import '../state/tactics_editor_state.dart';
import '../theme.dart';
import '../widgets/tactics_canvas.dart';

class TacticsEditorPage extends StatefulWidget {
  final AppState state;
  final TacticsAssets assets;
  final TacticsApi api;
  final TacticsLimits limits;
  final TacticsPlanDetailResult? existing;
  final TacticsMapInfo? newMap;
  final String newSide;

  const TacticsEditorPage({
    super.key,
    required this.state,
    required this.assets,
    required this.api,
    required this.limits,
    this.existing,
    this.newMap,
    this.newSide = 'attack',
  });

  @override
  State<TacticsEditorPage> createState() => _TacticsEditorPageState();
}

class _TacticsEditorPageState extends State<TacticsEditorPage> with SingleTickerProviderStateMixin {
  late final TacticsEditorState _editor;
  late final AnimationController _playController;
  final GlobalKey _boundaryKey = GlobalKey();
  final TransformationController _transformationController = TransformationController();

  TacticsAgentInfo? _pendingPlaceAgent;
  TacticsAgentInfo? _pendingAbilityAgent;
  int? _pendingAbilitySlot;
  TacticsLimits _limits = TacticsLimits.empty();
  bool _loadingLimits = false;

  // 说明框控制器: State 持有, 不随 build 重建 (旧 bug: build 里新建导致光标回 0、焦点丢失).
  late final TextEditingController _notesController;
  int _notesPageIndex = 0;

  TacticsMapInfo get _map {
    final uuid = _editor.mapUuid;
    return widget.assets.mapByUuid(uuid) ?? TacticsMapInfo(uuid: uuid, displayName: _editor.mapName, minimapUrl: '', splashUrl: '');
  }

  @override
  void initState() {
    super.initState();
    _editor = TacticsEditorState(locale: widget.state.locale);
    _limits = widget.limits;
    final existing = widget.existing;
    if (existing != null) {
      _editor.loadExisting(
        id: existing.plan.id,
        version: existing.plan.version,
        name: existing.plan.name,
        mapUuid: existing.plan.mapUuid,
        mapName: existing.plan.mapName,
        side: existing.plan.side,
        category: existing.plan.category,
        loadedPages: existing.pages,
      );
    } else {
      _editor.loadNew(
        mapUuid: widget.newMap?.uuid ?? '',
        mapName: widget.newMap?.displayName ?? '',
        side: widget.newSide,
      );
    }
    _notesController = TextEditingController(text: _editor.currentPage.notes);
    _notesPageIndex = _editor.currentPageIndex;
    _editor.addListener(_syncNotesController);
    _playController = AnimationController(vsync: this);
    _playController.addListener(() => _editor.setPlayProgress(_playController.value));
    _playController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (_editor.currentPageIndex < _editor.pages.length - 1) {
          _editor.setPage(_editor.currentPageIndex + 1);
          _startPlayback(fromStart: true);
        } else {
          _stopPlayback();
        }
      }
    });
    _refreshLimits();
  }

  @override
  void dispose() {
    _editor.removeListener(_syncNotesController);
    _notesController.dispose();
    _playController.dispose();
    _transformationController.dispose();
    _editor.dispose();
    super.dispose();
  }

  // 步骤切换/撤销/重做可能改变当前步骤: 只有步骤变了才同步说明框文本.
  // 打字时只改文字不改步骤, 控制器不动, 光标和焦点保持.
  void _syncNotesController() {
    if (_notesPageIndex == _editor.currentPageIndex) return;
    _notesPageIndex = _editor.currentPageIndex;
    final notes = _editor.currentPage.notes;
    _notesController.value = TextEditingValue(
      text: notes,
      selection: TextSelection.collapsed(offset: notes.length),
    );
  }

  Future<void> _refreshLimits() async {
    if (_loadingLimits) return;
    setState(() => _loadingLimits = true);
    try {
      final limits = await widget.api.getLimits();
      if (mounted) setState(() => _limits = limits);
    } catch (_) {
      // 限额拉取失败不阻塞编辑; 保存时服务端仍会校验.
    } finally {
      if (mounted) setState(() => _loadingLimits = false);
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500))));
  }

  void _startPlayback({bool fromStart = false}) {
    _playController.duration = Duration(milliseconds: (_editor.stepSeconds * 1000 / _editor.playSpeed).round());
    _editor.isPlaying = true;
    _playController.forward(from: fromStart ? 0 : _playController.value);
  }

  void _pausePlayback() {
    _playController.stop();
    _editor.isPlaying = false;
    _editor.setPlayProgress(_playController.value);
  }

  void _stopPlayback() {
    _playController.stop();
    _playController.reset();
    _editor.setPlaying(false);
  }

  Future<void> _save() async {
    if (_editor.saving) return;
    final err = _editor.currentData.validate();
    if (err != null) {
      _snack(widget.state.t(tacticsErrorKey(err)));
      return;
    }
    setState(() => _editor.saving = true);
    try {
      if (_editor.isNewPlan) {
        final name = _editor.planName.trim().isEmpty ? widget.state.t('tacticsUnnamed') : _editor.planName.trim();
        final result = await widget.api.createPlan(
          name: name,
          mapUuid: _editor.mapUuid,
          mapName: _editor.mapName,
          mapAssetVersion: widget.assets.gameVersion,
          side: _editor.side,
          category: _editor.category,
          pages: _editor.toSavePages(),
        );
        _editor.planId = result.plan.id;
        _editor.planName = result.plan.name;
        _editor.markSaved(newVersion: result.plan.version);
        await _refreshLimits();
        _snack(widget.state.t('tacticsSaved'));
      } else {
        final result = await widget.api.savePages(_editor.planId!, _editor.toSavePages(), version: _editor.planVersion);
        _editor.markSaved(newVersion: result.plan.version);
        _snack(widget.state.t('tacticsSaved'));
      }
    } on TacticsException catch (e) {
      if (e.limitReached) {
        _showLimitDialog(e);
      } else if (e.versionConflict) {
        _showConflictDialog();
      } else {
        _snack(widget.state.t('tacticsSaveFailed', params: {'msg': e.message}));
      }
    } catch (e) {
      _snack(widget.state.t('tacticsSaveFailedNetwork'));
    } finally {
      if (mounted) setState(() => _editor.saving = false);
    }
  }

  void _showLimitDialog(TacticsException e) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.state.t('tacticsLimitTitle'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: Text(widget.state.t('tacticsLimitDesc'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.state.t('tacticsGotIt'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  void _showConflictDialog() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.state.t('tacticsConflictTitle'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: Text(widget.state.t('tacticsConflictDesc'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.state.t('tacticsGotIt'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Future<void> _exportPng() async {
    try {
      _transformationController.value = Matrix4.identity();
      await Future.delayed(const Duration(milliseconds: 120));
      final boundary = _boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        _snack(widget.state.t('tacticsExportFailedCanvas'));
        return;
      }
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        _snack(widget.state.t('tacticsExportFailedEncode'));
        return;
      }
      final dir = await getTemporaryDirectory();
      final safeName = _editor.planName.trim().isEmpty ? 'tactics' : _editor.planName.trim();
      final file = File('${dir.path}/tactics-$safeName-${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: safeName));
    } catch (e) {
      _snack(widget.state.t('tacticsExportFailed', params: {'msg': '$e'}));
    }
  }

  Future<void> _shareLink() async {
    final planId = _editor.planId;
    if (planId == null) {
      _snack(widget.state.t('tacticsSaveFirstShare'));
      return;
    }
    try {
      final share = await widget.api.sharePlan(planId);
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(text: widget.state.t('tacticsShareText', params: {'name': _editor.planName, 'url': share.shareUrl})));
    } on TacticsException catch (e) {
      _snack(widget.state.t('tacticsShareFailed', params: {'msg': e.message}));
    } catch (_) {
      _snack(widget.state.t('tacticsShareFailedNetwork'));
    }
  }

  Future<void> _askText(TacticsPoint point) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.state.t('tacticsTextMark'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: TextField(
          controller: controller,
          maxLength: 200,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          decoration: InputDecoration(hintText: widget.state.t('tacticsTextHint')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.state.t('cancel'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text(widget.state.t('confirm'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text != null && text.isNotEmpty) {
      _editor.addDrawing(TacticsDrawing(
        id: 'd-${DateTime.now().microsecondsSinceEpoch}',
        kind: 'text',
        x: point.x,
        y: point.y,
        text: text,
        color: '#FFFFFF',
      ));
    }
  }

  Future<void> _askPlanName() async {
    final controller = TextEditingController(text: _editor.planName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.state.t('tacticsPlanName'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: TextField(
          controller: controller,
          maxLength: 100,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          decoration: InputDecoration(hintText: widget.state.t('tacticsPlanNameHint')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.state.t('cancel'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text(widget.state.t('confirm'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.isNotEmpty) {
      setState(() => _editor.planName = name);
      if (!_editor.isNewPlan && _editor.planId != null) {
        try {
          final plan = await widget.api.updatePlan(_editor.planId!, name: name, version: _editor.planVersion);
          _editor.planVersion = plan.version;
        } on TacticsException catch (e) {
          _snack(widget.state.t('tacticsRenamePlanFailed', params: {'msg': e.message}));
        }
      }
    }
  }

  void _showPlayerSheet(TacticsPlayer player) {
    final nameController = TextEditingController(text: player.label);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${GameTerms.localizeAgent(player.agentName, widget.state.locale)} · ${player.side == 'ally' ? widget.state.t('tacticsAlly') : widget.state.t('tacticsEnemy')}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              maxLength: 30,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              decoration: InputDecoration(hintText: widget.state.t('tacticsPlayerNameHint')),
              onChanged: (v) => _editor.renamePlayer(player.id, v),
            ),
            Row(
              children: [
                Text(widget.state.t('tacticsCarrySpike'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                const Spacer(),
                Switch(
                  value: player.hasSpike,
                  onChanged: (_) {
                    final err = _editor.toggleSpike(player.id);
                    if (err != null) _snack(widget.state.t(tacticsErrorKey(err)));
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
            Row(
              children: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    _showReplaceAgent(player);
                  },
                  child: Text(widget.state.t('tacticsChangeAgent'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    _editor.removePlayer(player.id);
                    Navigator.of(context).pop();
                  },
                  child: Text(widget.state.t('delete'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppTheme.lossRed)),
                ),
              ],
            ),
          ],
        ),
      ),
    ).whenComplete(nameController.dispose);
  }

  void _showReplaceAgent(TacticsPlayer player) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.state.t('tacticsChangeAgent'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: SizedBox(
          width: double.maxFinite,
          height: 320,
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 8, crossAxisSpacing: 8),
            itemCount: widget.assets.agents.length,
            itemBuilder: (context, i) {
              final agent = widget.assets.agents[i];
              return GestureDetector(
                onTap: () {
                  _editor.replacePlayerAgent(player.id, agent);
                  Navigator.of(context).pop();
                  _snack(widget.state.t('tacticsAgentChanged'));
                },
                child: Column(
                  children: [
                    ClipOval(child: Image.network(agent.iconUrl, width: 44, height: 44, fit: BoxFit.cover, errorBuilder: (context, _, __) => const SizedBox.shrink())),
                    Text(GameTerms.localizeAgent(agent.displayName, widget.state.locale), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.state.t('cancel'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  void _showAgentSkills(TacticsAgentInfo agent) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (context) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.state.t('tacticsSkillsOf', params: {'name': GameTerms.localizeAgent(agent.displayName, widget.state.locale)}), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            Text(widget.state.t('tacticsSkillsHint'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary)),
            const SizedBox(height: 12),
            for (final ability in agent.abilities)
              ListTile(
                leading: ability.iconUrl.isEmpty
                    ? const SizedBox(width: 32, height: 32)
                    : Image.network(ability.iconUrl, width: 32, height: 32, errorBuilder: (context, _, __) => const SizedBox.shrink()),
                title: Text(ability.displayName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                subtitle: ability.description.isEmpty
                    ? null
                    : Text(ability.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary)),
                onTap: () {
                  setState(() {
                    _pendingAbilityAgent = agent;
                    _pendingAbilitySlot = ability.slot;
                    _pendingPlaceAgent = null;
                    _editor.setTool(TacticsTool.ability);
                  });
                  Navigator.of(context).pop();
                  _snack(widget.state.t('tacticsAbilityPicked', params: {'name': ability.displayName}));
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _editor,
      builder: (context, _) {
        final canEdit = widget.existing == null || widget.existing!.plan.canEdit;
        final map = _map;
        return Scaffold(
          appBar: AppBar(
            title: GestureDetector(
              onTap: canEdit ? _askPlanName : null,
              child: Text(
                _editor.planName.trim().isEmpty ? widget.state.t('tacticsUnnamed') : _editor.planName,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
              ),
            ),
            actions: [
              IconButton(
                tooltip: widget.state.t('tacticsExportPng'),
                onPressed: _exportPng,
                icon: const Icon(Icons.image_outlined),
              ),
              IconButton(
                tooltip: widget.state.t('tacticsShareLink'),
                onPressed: _shareLink,
                icon: const Icon(Icons.share_outlined),
              ),
              TextButton(
                onPressed: _editor.saving ? null : _save,
                child: Text(
                  _editor.saving ? widget.state.t('tacticsSaving') : widget.state.t('save'),
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppTheme.ctaRed),
                ),
              ),
            ],
          ),
          body: Column(
            children: [
              // 顶栏信息 + 限额.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    Text('${GameTerms.localizeMap(map.displayName, widget.state.locale)} · ${_editor.side == 'attack' ? widget.state.t('tacticsAttack') : widget.state.t('tacticsDefense')}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                    const Spacer(),
                    Text(
                      _editor.dirty ? widget.state.t('tacticsUnsaved') : widget.state.t('tacticsSaved'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary),
                    ),
                    if (_editor.isNewPlan) ...[
                      const SizedBox(width: 8),
                      Text(_limits.remainingText(widget.state.locale), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.primaryYellow)),
                    ],
                  ],
                ),
              ),
              // 画布.
              Expanded(
                child: map.minimapUrl.isEmpty
                    ? Center(child: Text(widget.state.t('tacticsMapUnavailable'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppTheme.textSecondary)))
                    : TacticsCanvas(
                        state: _editor,
                        locale: widget.state.locale,
                        assets: widget.assets,
                        map: map,
                        boundaryKey: _boundaryKey,
                        transformationController: _transformationController,
                        pendingPlaceAgent: _pendingPlaceAgent,
                        pendingAbilityAgent: _pendingAbilityAgent,
                        pendingAbilitySlot: _pendingAbilitySlot,
                        onPlayerLongPress: canEdit ? _showPlayerSheet : (_) {},
                        onRequestText: _askText,
                        onPlaced: () {
                          setState(() {
                            _pendingPlaceAgent = null;
                            _pendingAbilityAgent = null;
                            _pendingAbilitySlot = null;
                            _editor.setTool(TacticsTool.select);
                          });
                        },
                      ),
              ),
              // 步骤 chips.
              SizedBox(
                height: 44,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  itemCount: _editor.pages.length + 1,
                  itemBuilder: (context, i) {
                    if (i == _editor.pages.length) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: OutlinedButton(
                          onPressed: canEdit ? () => _editor.addPage() : null,
                          child: Text(widget.state.t('tacticsAddStep'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                        ),
                      );
                    }
                    final page = _editor.pages[i];
                    final selected = i == _editor.currentPageIndex;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: ChoiceChip(
                        label: Text(widget.state.t('tacticsStepLabel', params: {'n': '${i + 1}', 'name': page.name}), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                        selected: selected,
                        onSelected: (_) => _editor.setPage(i),
                      ),
                    );
                  },
                ),
              ),
              // 当前步骤说明.
              if (canEdit)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: TextField(
                    key: ValueKey('notes-${_editor.currentPageIndex}'),
                    controller: _notesController,
                    onChanged: _editor.setCurrentNotes,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                    decoration: InputDecoration(hintText: widget.state.t('tacticsStepNotesHint')),
                  ),
                ),
              // 工具条.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    _toolButton(TacticsTool.select, Icons.near_me_outlined, widget.state.t('tacticsToolSelect'), canEdit),
                    _toolButton(TacticsTool.pen, Icons.edit_outlined, widget.state.t('tacticsToolPen'), canEdit),
                    _toolButton(TacticsTool.arrow, Icons.trending_flat, widget.state.t('tacticsToolArrow'), canEdit),
                    _toolButton(TacticsTool.circle, Icons.circle_outlined, widget.state.t('tacticsToolCircle'), canEdit),
                    _toolButton(TacticsTool.rect, Icons.crop_square, widget.state.t('tacticsToolRect'), canEdit),
                    _toolButton(TacticsTool.text, Icons.text_fields, widget.state.t('tacticsToolText'), canEdit),
                    IconButton(
                      tooltip: widget.state.t('tacticsUndo'),
                      onPressed: _editor.canUndo && canEdit ? _editor.undo : null,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: widget.state.t('tacticsRedo'),
                      onPressed: _editor.canRedo && canEdit ? _editor.redo : null,
                      icon: const Icon(Icons.redo),
                    ),
                    IconButton(
                      tooltip: widget.state.t('tacticsDeleteSelected'),
                      onPressed: canEdit ? _editor.removeSelected : null,
                      icon: const Icon(Icons.delete_outline),
                    ),
                    TextButton(
                      onPressed: canEdit ? _confirmClear : null,
                      child: Text(widget.state.t('tacticsClearStep'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                    ),
                  ],
                ),
              ),
              // 放置方切换 + 特工条.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    Text(widget.state.t('tacticsPlace'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary)),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text(widget.state.t('tacticsAlly'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                      selected: _editor.placeSide == 'ally',
                      onSelected: (_) => _editor.setPlaceSide('ally'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text(widget.state.t('tacticsEnemy'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
                      selected: _editor.placeSide == 'enemy',
                      onSelected: (_) => _editor.setPlaceSide('enemy'),
                    ),
                    const Spacer(),
                    Text(
                      widget.state.t('tacticsTeamCount', params: {'a': '${_editor.currentData.players.where((p) => p.side == 'ally').length}', 'e': '${_editor.currentData.players.where((p) => p.side == 'enemy').length}'}),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 72,
                child: widget.assets.agents.isEmpty
                    ? Center(child: Text(widget.state.t('tacticsAgentsUnavailable'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary)))
                    : ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: widget.assets.agents.length,
                        itemBuilder: (context, i) {
                          final agent = widget.assets.agents[i];
                          final pending = _pendingPlaceAgent?.uuid == agent.uuid;
                          return GestureDetector(
                            onTap: canEdit
                                ? () {
                                    setState(() {
                                      _pendingPlaceAgent = pending ? null : agent;
                                      _pendingAbilityAgent = null;
                                      _pendingAbilitySlot = null;
                                      _editor.setTool(TacticsTool.select);
                                    });
                                    if (!pending) _snack(widget.state.t('tacticsAgentPicked', params: {'name': GameTerms.localizeAgent(agent.displayName, widget.state.locale)}));
                                  }
                                : null,
                            onLongPress: canEdit ? () => _showAgentSkills(agent) : null,
                            child: Container(
                              width: 56,
                              margin: const EdgeInsets.symmetric(horizontal: 2),
                              child: Column(
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(color: pending ? AppTheme.ctaRed : Colors.transparent, width: 2),
                                    ),
                                    child: ClipOval(child: Image.network(agent.iconUrl, fit: BoxFit.cover, errorBuilder: (context, _, __) => const SizedBox.shrink())),
                                  ),
                                  Text(GameTerms.localizeAgent(agent.displayName, widget.state.locale), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
              // 播放器行.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: _editor.isPlaying ? widget.state.t('tacticsPause') : widget.state.t('tacticsPlay'),
                      onPressed: () {
                        if (_editor.isPlaying) {
                          _pausePlayback();
                        } else {
                          _startPlayback();
                        }
                      },
                      icon: Icon(_editor.isPlaying ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton(
                      tooltip: widget.state.t('tacticsReplay'),
                      onPressed: () {
                        _stopPlayback();
                        _startPlayback(fromStart: true);
                      },
                      icon: const Icon(Icons.replay),
                    ),
                    DropdownButton<double>(
                      value: _editor.playSpeed,
                      items: const [
                        DropdownMenuItem(value: 0.5, child: Text('0.5x', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500))),
                        DropdownMenuItem(value: 1.0, child: Text('1.0x', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500))),
                        DropdownMenuItem(value: 2.0, child: Text('2.0x', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500))),
                      ],
                      onChanged: (v) {
                        if (v == null) return;
                        _editor.setPlaySpeed(v);
                        if (_editor.isPlaying) _startPlayback();
                      },
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: LinearProgressIndicator(value: _editor.isPlaying ? _editor.playProgress : 0),
                    ),
                    const SizedBox(width: 8),
                    Text('${_editor.currentPageIndex + 1}/${_editor.pages.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolButton(TacticsTool tool, IconData icon, String label, bool canEdit) {
    final selected = _editor.tool == tool;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: ChoiceChip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
          ],
        ),
        selected: selected,
        onSelected: canEdit
            ? (_) {
                setState(() {
                  _pendingPlaceAgent = null;
                  _pendingAbilityAgent = null;
                  _pendingAbilitySlot = null;
                });
                _editor.setTool(tool);
              }
            : null,
      ),
    );
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(widget.state.t('tacticsClearStep'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        content: Text(widget.state.t('tacticsClearStepConfirm'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(widget.state.t('cancel'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(widget.state.t('tacticsClear'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
    if (ok == true) _editor.clearCurrentPage();
  }
}
