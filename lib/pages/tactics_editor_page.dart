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

  TacticsMapInfo get _map {
    final uuid = _editor.mapUuid;
    return widget.assets.mapByUuid(uuid) ?? TacticsMapInfo(uuid: uuid, displayName: _editor.mapName, minimapUrl: '', splashUrl: '');
  }

  @override
  void initState() {
    super.initState();
    _editor = TacticsEditorState();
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
    _playController.dispose();
    _transformationController.dispose();
    _editor.dispose();
    super.dispose();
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
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400))));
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
      _snack(err);
      return;
    }
    setState(() => _editor.saving = true);
    try {
      if (_editor.isNewPlan) {
        final name = _editor.planName.trim().isEmpty ? '未命名战术' : _editor.planName.trim();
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
        _snack('已保存');
      } else {
        final result = await widget.api.savePages(_editor.planId!, _editor.toSavePages(), version: _editor.planVersion);
        _editor.markSaved(newVersion: result.plan.version);
        _snack('已保存');
      }
    } on TacticsException catch (e) {
      if (e.limitReached) {
        _showLimitDialog(e);
      } else if (e.versionConflict) {
        _showConflictDialog();
      } else {
        _snack('保存失败: ${e.message}');
      }
    } catch (e) {
      _snack('保存失败: 网络异常, 未扣次数, 草稿已保留');
    } finally {
      if (mounted) setState(() => _editor.saving = false);
    }
  }

  void _showLimitDialog(TacticsException e) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('今日次数已用完', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: const Text('今日新建战术方案次数已用完, 明日恢复。查看和编辑已有方案不扣次数。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );
  }

  void _showConflictDialog() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('方案已被修改', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: const Text('这份方案在别处被修改过, 请返回列表重新打开, 不要直接覆盖。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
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
        _snack('导出失败: 画布未就绪');
        return;
      }
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        _snack('导出失败: 图片编码失败');
        return;
      }
      final dir = await getTemporaryDirectory();
      final safeName = _editor.planName.trim().isEmpty ? 'tactics' : _editor.planName.trim();
      final file = File('${dir.path}/tactics-$safeName-${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(bytes.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: safeName));
    } catch (e) {
      _snack('导出失败: $e');
    }
  }

  Future<void> _shareLink() async {
    final planId = _editor.planId;
    if (planId == null) {
      _snack('请先保存方案, 再分享链接');
      return;
    }
    try {
      final share = await widget.api.sharePlan(planId);
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(text: '战术方案: ${_editor.planName}\n${share.shareUrl}\n(需登录后查看)'));
    } on TacticsException catch (e) {
      _snack('分享失败: ${e.message}');
    } catch (_) {
      _snack('分享失败: 网络异常');
    }
  }

  Future<void> _askText(TacticsPoint point) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('文字标记', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: TextField(
          controller: controller,
          maxLength: 200,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
          decoration: const InputDecoration(hintText: '输入战术说明'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('确定', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );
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
        title: const Text('战术名称', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: TextField(
          controller: controller,
          maxLength: 100,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
          decoration: const InputDecoration(hintText: '例如 B 点快攻'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('确定', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      setState(() => _editor.planName = name);
      if (!_editor.isNewPlan && _editor.planId != null) {
        try {
          final plan = await widget.api.updatePlan(_editor.planId!, name: name, version: _editor.planVersion);
          _editor.planVersion = plan.version;
        } on TacticsException catch (e) {
          _snack('改名失败: ${e.message}');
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
            Text('${GameTerms.localizeAgent(player.agentName, widget.state.locale)} · ${player.side == 'ally' ? '我方' : '敌方'}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400)),
            const SizedBox(height: 12),
            TextField(
              controller: nameController,
              maxLength: 30,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
              decoration: const InputDecoration(hintText: '玩家名称 (可选)'),
              onChanged: (v) => _editor.renamePlayer(player.id, v),
            ),
            Row(
              children: [
                const Text('携带爆能器', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
                const Spacer(),
                Switch(
                  value: player.hasSpike,
                  onChanged: (_) {
                    final err = _editor.toggleSpike(player.id);
                    if (err != null) _snack(err);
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
                  child: const Text('更换特工', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    _editor.removePlayer(player.id);
                    Navigator.of(context).pop();
                  },
                  child: const Text('删除', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.lossRed)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showReplaceAgent(TacticsPlayer player) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('更换特工', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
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
                  _snack('已更换特工, 该特工的技能标记已清除');
                },
                child: Column(
                  children: [
                    ClipOval(child: Image.network(agent.iconUrl, width: 44, height: 44, fit: BoxFit.cover, errorBuilder: (context, _, __) => const SizedBox.shrink())),
                    Text(GameTerms.localizeAgent(agent.displayName, widget.state.locale), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w400), overflow: TextOverflow.ellipsis),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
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
            Text('${GameTerms.localizeAgent(agent.displayName, widget.state.locale)} 的技能', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400)),
            const SizedBox(height: 8),
            const Text('点一个技能, 再点地图放置 (技能图标与特工匹配)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
            const SizedBox(height: 12),
            for (final ability in agent.abilities)
              ListTile(
                leading: ability.iconUrl.isEmpty
                    ? const SizedBox(width: 32, height: 32)
                    : Image.network(ability.iconUrl, width: 32, height: 32, errorBuilder: (context, _, __) => const SizedBox.shrink()),
                title: Text(ability.displayName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
                subtitle: ability.description.isEmpty
                    ? null
                    : Text(ability.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
                onTap: () {
                  setState(() {
                    _pendingAbilityAgent = agent;
                    _pendingAbilitySlot = ability.slot;
                    _pendingPlaceAgent = null;
                    _editor.setTool(TacticsTool.ability);
                  });
                  Navigator.of(context).pop();
                  _snack('已选 ${ability.displayName}, 点地图放置');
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
                _editor.planName.trim().isEmpty ? '未命名战术' : _editor.planName,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w400),
              ),
            ),
            actions: [
              IconButton(
                tooltip: '导出 PNG',
                onPressed: _exportPng,
                icon: const Icon(Icons.image_outlined),
              ),
              IconButton(
                tooltip: '分享链接',
                onPressed: _shareLink,
                icon: const Icon(Icons.share_outlined),
              ),
              TextButton(
                onPressed: _editor.saving ? null : _save,
                child: Text(
                  _editor.saving ? '保存中' : '保存',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.ctaRed),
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
                    Text('${GameTerms.localizeMap(map.displayName, widget.state.locale)} · ${_editor.side == 'attack' ? '进攻' : '防守'}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
                    const Spacer(),
                    Text(
                      _editor.dirty ? '未保存' : '已保存',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary),
                    ),
                    if (_editor.isNewPlan) ...[
                      const SizedBox(width: 8),
                      Text(_limits.remainingText, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.primaryYellow)),
                    ],
                  ],
                ),
              ),
              // 画布.
              Expanded(
                child: map.minimapUrl.isEmpty
                    ? const Center(child: Text('地图资源暂不可用', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)))
                    : TacticsCanvas(
                        state: _editor,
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
                          child: const Text('+ 添加步骤', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
                        ),
                      );
                    }
                    final page = _editor.pages[i];
                    final selected = i == _editor.currentPageIndex;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: ChoiceChip(
                        label: Text('第 ${i + 1} 步 ${page.name}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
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
                    controller: TextEditingController(text: _editor.currentPage.notes),
                    onChanged: _editor.setCurrentNotes,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
                    decoration: const InputDecoration(hintText: '本步说明 (例如: 控中路, 等烟散)'),
                  ),
                ),
              // 工具条.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    _toolButton(TacticsTool.select, Icons.near_me_outlined, '选择', canEdit),
                    _toolButton(TacticsTool.pen, Icons.edit_outlined, '画笔', canEdit),
                    _toolButton(TacticsTool.arrow, Icons.trending_flat, '箭头', canEdit),
                    _toolButton(TacticsTool.circle, Icons.circle_outlined, '圆形', canEdit),
                    _toolButton(TacticsTool.rect, Icons.crop_square, '矩形', canEdit),
                    _toolButton(TacticsTool.text, Icons.text_fields, '文字', canEdit),
                    IconButton(
                      tooltip: '撤销',
                      onPressed: _editor.canUndo && canEdit ? _editor.undo : null,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: '重做',
                      onPressed: _editor.canRedo && canEdit ? _editor.redo : null,
                      icon: const Icon(Icons.redo),
                    ),
                    IconButton(
                      tooltip: '删除选中',
                      onPressed: canEdit ? _editor.removeSelected : null,
                      icon: const Icon(Icons.delete_outline),
                    ),
                    TextButton(
                      onPressed: canEdit ? _confirmClear : null,
                      child: const Text('清空本步', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
                    ),
                  ],
                ),
              ),
              // 放置方切换 + 特工条.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Row(
                  children: [
                    const Text('放置:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('我方', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
                      selected: _editor.placeSide == 'ally',
                      onSelected: (_) => _editor.setPlaceSide('ally'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('敌方', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
                      selected: _editor.placeSide == 'enemy',
                      onSelected: (_) => _editor.setPlaceSide('enemy'),
                    ),
                    const Spacer(),
                    Text(
                      '我方 ${_editor.currentData.players.where((p) => p.side == 'ally').length}/5 · 敌方 ${_editor.currentData.players.where((p) => p.side == 'enemy').length}/5',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 72,
                child: widget.assets.agents.isEmpty
                    ? const Center(child: Text('特工数据暂不可用', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)))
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
                                    if (!pending) _snack('已选 ${GameTerms.localizeAgent(agent.displayName, widget.state.locale)}, 点地图放置 (长按看技能)');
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
                                  Text(GameTerms.localizeAgent(agent.displayName, widget.state.locale), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w400), overflow: TextOverflow.ellipsis),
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
                      tooltip: _editor.isPlaying ? '暂停' : '播放',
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
                      tooltip: '重播',
                      onPressed: () {
                        _stopPlayback();
                        _startPlayback(fromStart: true);
                      },
                      icon: const Icon(Icons.replay),
                    ),
                    DropdownButton<double>(
                      value: _editor.playSpeed,
                      items: const [
                        DropdownMenuItem(value: 0.5, child: Text('0.5x', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400))),
                        DropdownMenuItem(value: 1.0, child: Text('1.0x', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400))),
                        DropdownMenuItem(value: 2.0, child: Text('2.0x', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400))),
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
                    Text('${_editor.currentPageIndex + 1}/${_editor.pages.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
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
            Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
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
        title: const Text('清空本步', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: const Text('确定清空当前步骤的全部玩家、路线、绘图和技能标记吗? 此操作可撤销。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('清空', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );
    if (ok == true) _editor.clearCurrentPage();
  }
}
