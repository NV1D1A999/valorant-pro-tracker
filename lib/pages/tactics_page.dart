// 战术地图首页 (2.0.0 D 阶段 MVP, Playbook 列表).
// 我的方案 + 分享给我的 + 收藏筛选 + 地图/进攻防守/分类筛选 + 搜索 +
// 重命名 / 复制 / 收藏 / 删除 / 分享. 没有方案就显示空状态, 不编假方案.
// 未登录显示登录提示 (战术方案绑定软件账号, 存服务器).
// 新建: 选真实地图 (valorant-api.com 小地图) -> 选边 -> 进编辑器;
// 首次保存扣 1 次 (服务端), 页面顶部显示「今日还可创建 N 次」.
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../l10n/game_terms.dart';
import '../models/tactics.dart';
import '../services/tactics_api.dart';
import '../services/tactics_assets.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'tactics_editor_page.dart';

class TacticsPage extends StatefulWidget {
  final AppState state;
  final TacticsApi? tacticsApi;
  final TacticsAssets? tacticsAssets;
  const TacticsPage({super.key, required this.state, this.tacticsApi, this.tacticsAssets});

  @override
  State<TacticsPage> createState() => _TacticsPageState();
}

class _TacticsPageState extends State<TacticsPage> {
  late final TacticsApi _api;
  late final TacticsAssets _assets;
  List<TacticsPlan> _plans = [];
  List<Map<String, dynamic>> _folders = [];
  TacticsLimits _limits = TacticsLimits.empty();
  bool _loading = false;
  bool _assetsLoading = true;
  String? _error;
  String? _filterMapUuid;
  String? _filterSide;
  String? _filterCategory;
  String? _filterFolderId;
  bool _filterFavorite = false;
  bool _filterShared = false;
  String _search = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _api = widget.tacticsApi ?? widget.state.tacticsApi;
    _assets = widget.tacticsAssets ?? widget.state.tacticsAssets;
    _warmUp();
    if (widget.state.backendLoggedIn) _reload();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _warmUp() async {
    await _assets.warmUp();
    if (mounted) setState(() => _assetsLoading = false);
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400))));
  }

  Future<void> _reload() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _api.listPlans(
        mapUuid: _filterMapUuid,
        side: _filterSide,
        category: _filterCategory,
        folderId: _filterFolderId,
        favorite: _filterFavorite ? true : null,
        search: _search.isEmpty ? null : _search,
        sharedWithMe: _filterShared ? true : null,
      );
      final limits = await _api.getLimits();
      final folders = await _api.listFolders();
      if (!mounted) return;
      setState(() {
        _plans = result.plans;
        _limits = limits;
        _folders = folders;
      });
    } on TacticsException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '网络异常, 请稍后重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setFilter(void Function() change) {
    setState(change);
    _reload();
  }

  Future<void> _openEditor({TacticsPlanDetailResult? existing, TacticsMapInfo? newMap, String newSide = 'attack'}) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => TacticsEditorPage(
        state: widget.state,
        assets: _assets,
        api: _api,
        limits: _limits,
        existing: existing,
        newMap: newMap,
        newSide: newSide,
      ),
    ));
    _reload();
  }

  Future<void> _openPlan(TacticsPlan plan) async {
    try {
      final detail = await _api.getPlan(plan.id);
      if (!mounted) return;
      _openEditor(existing: detail);
    } on TacticsException catch (e) {
      _snack('打开失败: ${e.message}');
    } catch (_) {
      _snack('打开失败: 网络异常');
    }
  }

  Future<void> _createFlow() async {
    if (_assets.maps.isEmpty) {
      _snack('地图资源暂不可用, 请检查网络后重试');
      return;
    }
    final map = await showDialog<TacticsMapInfo>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择地图', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: GridView.builder(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 1.4),
            itemCount: _assets.maps.length,
            itemBuilder: (context, i) {
              final m = _assets.maps[i];
              return GestureDetector(
                onTap: () => Navigator.of(context).pop(m),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: AppTheme.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                          child: _MapThumb(map: m),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(GameTerms.localizeMap(m.displayName, widget.state.locale), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
                      ),
                    ],
                  ),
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
    if (map == null || !mounted) return;
    final side = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${GameTerms.localizeMap(map.displayName, widget.state.locale)} · 选择阵营', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: const Text('进攻方与防守方的站位颜色不同, 保存后仍可在编辑器里改。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop('attack'),
            child: const Text('进攻', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('defense'),
            child: const Text('防守', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );
    if (side == null || !mounted) return;
    _openEditor(newMap: map, newSide: side);
  }

  Future<void> _renamePlan(TacticsPlan plan) async {
    final controller = TextEditingController(text: plan.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: TextField(controller: controller, maxLength: 100, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
          TextButton(onPressed: () => Navigator.of(context).pop(controller.text.trim()), child: const Text('确定', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == plan.name) return;
    try {
      await _api.updatePlan(plan.id, name: name, version: plan.version);
      _snack('已重命名');
      _reload();
    } on TacticsException catch (e) {
      _snack(e.versionConflict ? '方案已被修改, 请重新加载后再试' : '重命名失败: ${e.message}');
    } catch (_) {
      _snack('重命名失败: 网络异常');
    }
  }

  Future<void> _duplicatePlan(TacticsPlan plan) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('复制方案', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: const Text('复制会产生一个新方案, 扣 1 次今日新建次数。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('复制', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.duplicatePlan(plan.id);
      _snack('已复制');
      _reload();
    } on TacticsException catch (e) {
      _snack(e.limitReached ? '今日次数已用完, 明日恢复' : '复制失败: ${e.message}');
    } catch (_) {
      _snack('复制失败: 网络异常, 未扣次数');
    }
  }

  Future<void> _deletePlan(TacticsPlan plan) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除方案', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: Text('确定删除「${plan.name}」吗?', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('删除', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.lossRed))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api.deletePlan(plan.id);
      _snack('已删除');
      _reload();
    } on TacticsException catch (e) {
      _snack('删除失败: ${e.message}');
    } catch (_) {
      _snack('删除失败: 网络异常');
    }
  }

  Future<void> _sharePlan(TacticsPlan plan) async {
    try {
      final share = await _api.sharePlan(plan.id);
      if (!mounted) return;
      await SharePlus.instance.share(ShareParams(text: '战术方案: ${plan.name}\n${share.shareUrl}\n(需登录后查看)'));
    } on TacticsException catch (e) {
      _snack('分享失败: ${e.message}');
    } catch (_) {
      _snack('分享失败: 网络异常');
    }
  }

  Future<void> _toggleFavorite(TacticsPlan plan) async {
    try {
      await _api.updatePlan(plan.id, isFavorite: !plan.isFavorite, version: plan.version);
      _reload();
    } on TacticsException catch (e) {
      _snack('操作失败: ${e.message}');
    } catch (_) {
      _snack('操作失败: 网络异常');
    }
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建文件夹', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
        content: TextField(controller: controller, maxLength: 50, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
          TextButton(onPressed: () => Navigator.of(context).pop(controller.text.trim()), child: const Text('确定', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _api.createFolder(name);
      _reload();
    } on TacticsException catch (e) {
      _snack('新建失败: ${e.message}');
    } catch (_) {
      _snack('新建失败: 网络异常');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: Text(widget.state.t('tactics'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w400)),
            actions: [
              IconButton(tooltip: '新建文件夹', onPressed: widget.state.backendLoggedIn ? _createFolder : null, icon: const Icon(Icons.create_new_folder_outlined)),
              IconButton(tooltip: '刷新', onPressed: widget.state.backendLoggedIn ? _reload : null, icon: const Icon(Icons.refresh)),
            ],
          ),
          body: !widget.state.backendLoggedIn
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('请先登录后端账号', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w400)),
                        SizedBox(height: 8),
                        Text('战术方案绑定软件账号, 登录后才能创建和查看。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.textSecondary), textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    // 限额条.
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      color: AppTheme.card,
                      child: Text(_limits.remainingText, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.primaryYellow)),
                    ),
                    // 搜索.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) {
                          _search = v.trim();
                          _reload();
                        },
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400),
                        decoration: const InputDecoration(hintText: '搜索方案', prefixIcon: Icon(Icons.search)),
                      ),
                    ),
                    // 筛选 chips.
                    SizedBox(
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        children: [
                          _filterChip('全部', _filterMapUuid == null && _filterSide == null && _filterCategory == null && !_filterFavorite && !_filterShared, () {
                            _setFilter(() {
                              _filterMapUuid = null;
                              _filterSide = null;
                              _filterCategory = null;
                              _filterFavorite = false;
                              _filterShared = false;
                            });
                          }),
                          _filterChip('收藏', _filterFavorite, () => _setFilter(() => _filterFavorite = !_filterFavorite)),
                          _filterChip('分享给我的', _filterShared, () => _setFilter(() => _filterShared = !_filterShared)),
                          _filterChip('进攻', _filterSide == 'attack', () => _setFilter(() => _filterSide = _filterSide == 'attack' ? null : 'attack')),
                          _filterChip('防守', _filterSide == 'defense', () => _setFilter(() => _filterSide = _filterSide == 'defense' ? null : 'defense')),
                          for (final entry in TacticsPlan.categoryNames.entries)
                            _filterChip(entry.value, _filterCategory == entry.key, () => _setFilter(() => _filterCategory = _filterCategory == entry.key ? null : entry.key)),
                          for (final folder in _folders)
                            _filterChip('${folder['name']}', _filterFolderId == folder['id'], () => _setFilter(() => _filterFolderId = _filterFolderId == folder['id'] ? null : folder['id'] as String?)),
                        ],
                      ),
                    ),
                    // 地图筛选.
                    if (!_assetsLoading && _assets.maps.isNotEmpty)
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          children: [
                            for (final m in _assets.maps)
                              _filterChip(GameTerms.localizeMap(m.displayName, widget.state.locale), _filterMapUuid == m.uuid, () => _setFilter(() => _filterMapUuid = _filterMapUuid == m.uuid ? null : m.uuid)),
                          ],
                        ),
                      ),
                    Expanded(
                      child: _loading && _plans.isEmpty
                          ? const Center(child: CircularProgressIndicator())
                          : _error != null && _plans.isEmpty
                              ? Center(child: Text(_error!, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)))
                              : _plans.isEmpty
                                  ? Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Text('暂无战术方案', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w400)),
                                          const SizedBox(height: 8),
                                          const Text('新建一个战术方案, 开始布置站位和路线。', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
                                          const SizedBox(height: 16),
                                          ElevatedButton(
                                            onPressed: _createFlow,
                                            child: const Text('新建战术方案', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
                                          ),
                                        ],
                                      ),
                                    )
                                  : RefreshIndicator(
                                      onRefresh: _reload,
                                      child: ListView.builder(
                                        padding: const EdgeInsets.all(16),
                                        itemCount: _plans.length,
                                        itemBuilder: (context, i) => _planCard(_plans[i]),
                                      ),
                                    ),
                    ),
                  ],
                ),
          floatingActionButton: widget.state.backendLoggedIn
              ? FloatingActionButton(
                  onPressed: _createFlow,
                  tooltip: '新建战术方案',
                  child: const Icon(Icons.add),
                )
              : null,
        );
      },
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400)),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _planCard(TacticsPlan plan) {
    final map = _assets.mapByUuid(plan.mapUuid);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () => _openPlan(plan),
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: map == null || map.minimapUrl.isEmpty
                    ? Container(width: 64, height: 64, color: AppTheme.bgSecondary, alignment: Alignment.center, child: Text(GameTerms.localizeMap(plan.mapName, widget.state.locale), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400)))
                    : Image.network(map.minimapUrl, width: 64, height: 64, fit: BoxFit.cover, errorBuilder: (context, _, __) => const SizedBox(width: 64, height: 64)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(plan.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w400), overflow: TextOverflow.ellipsis)),
                        if (plan.isFavorite) const Icon(Icons.star, size: 16, color: AppTheme.primaryYellow),
                        if (plan.sharedWithMe)
                          Container(
                            margin: const EdgeInsets.only(left: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: AppTheme.bgSecondary, borderRadius: BorderRadius.circular(4)),
                            child: const Text('分享给我', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('${GameTerms.localizeMap(plan.mapName, widget.state.locale)} · ${plan.sideName} · ${plan.categoryName} · ${plan.pageCount} 步', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (value) {
                  switch (value) {
                    case 'rename':
                      _renamePlan(plan);
                    case 'duplicate':
                      _duplicatePlan(plan);
                    case 'favorite':
                      _toggleFavorite(plan);
                    case 'share':
                      _sharePlan(plan);
                    case 'delete':
                      _deletePlan(plan);
                  }
                },
                itemBuilder: (context) => [
                  if (plan.canEdit) const PopupMenuItem(value: 'rename', child: Text('重命名', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
                  const PopupMenuItem(value: 'duplicate', child: Text('复制', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
                  if (plan.access == 'owner') const PopupMenuItem(value: 'favorite', child: Text('收藏 / 取消收藏', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
                  if (plan.access == 'owner') const PopupMenuItem(value: 'share', child: Text('分享链接', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
                  if (plan.access == 'owner') const PopupMenuItem(value: 'delete', child: Text('删除', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 战术地图选择缩略图 (v2.0.1): 主图用小地图 (displayIcon, 约 27KB,
//  打开快; 之前主图是 2.3MB 的 splash 大图, 8 张同时加载卡死,
//  失败时直接空白). 失败时回退 splash 大图, 再失败显示地图图标,
//  绝不留空白/破图. 加载中有转圈占位. 图片走 Image.network 内存缓存.
class _MapThumb extends StatefulWidget {
  const _MapThumb({required this.map});
  final TacticsMapInfo map;

  @override
  State<_MapThumb> createState() => _MapThumbState();
}

class _MapThumbState extends State<_MapThumb> {
  // 0: 小地图, 1: splash 大图, 2: 图标回退.
  var _stage = 0;

  void _nextStage() {
    if (mounted) setState(() => _stage++);
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.map.thumbUrlForAttempt(_stage);
    if (url == null) {
      return Container(
        color: AppTheme.bgSecondary,
        child: const Center(
          child: Icon(Icons.map, size: 28, color: AppTheme.textMuted),
        ),
      );
    }
    return Image.network(
      url,
      fit: BoxFit.cover,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : const _ThumbLoading(),
      errorBuilder: (context, _, __) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _nextStage());
        return const _ThumbLoading();
      },
    );
  }
}

class _ThumbLoading extends StatelessWidget {
  const _ThumbLoading();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTheme.bgSecondary,
      child: const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }
}
