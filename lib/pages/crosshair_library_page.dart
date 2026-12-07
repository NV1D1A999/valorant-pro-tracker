// 职业选手准星与设置库 (2.1.2 新功能).
//
// 三栏: 准星库 / 灵敏度库 / 选手资料. 数据走 CrosshairApi:
// 后端 GET /api/v1/crosshairs 未上线时用内置种子 (本地缓存,
// 搜索本地过滤, 不随打开反复请求). 每个准星条目都画出真实预览
// (CrosshairPreview 从代码解析绘制), 绝不用通用图标.
// 收藏走 POST/DELETE /api/v1/crosshairs/:id/favorite, 后端未
// 上线时只存本机. 自定义编辑器改动后实时预览, 生成的代码可一键复制.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/game_terms.dart';
import '../services/crosshair_api.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/crosshair_preview.dart';

class CrosshairLibraryPage extends StatefulWidget {
  final AppState state;

  /// 本机收藏存储. 战术地图页没有 SharedPreferences 注入时传 null,
  /// 收藏只保留在本次打开的内存里 (见 _favorites).
  final SharedPreferences? prefs;
  const CrosshairLibraryPage({super.key, required this.state, this.prefs});

  @override
  State<CrosshairLibraryPage> createState() => _CrosshairLibraryPageState();
}

class _CrosshairLibraryPageState extends State<CrosshairLibraryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final CrosshairApi _api;
  List<ProPlayerSetting> _items = [];
  Set<String> _favorites = {};
  bool _loading = true;
  bool _usedBackend = false;
  String _search = '';
  bool _onlyFavorites = false;

  /// 赛区筛选 ('' = 全部; 否则为 region 值: Americas / EMEA /
  /// Pacific / CN / Streamer).
  String _region = '';

  /// 赛区筛选按钮: 显示名 -> region 值.
  static const Map<String, String> _regionChips = {
    'Americas': 'Americas',
    'EMEA': 'EMEA',
    'Pacific': 'Pacific',
    'CN': 'CN',
    'Streamers': 'Streamer',
  };
  Timer? _debounce;
  final _searchController = TextEditingController();

  // 灵敏度计算器 (防抖输入).
  final _dpiController = TextEditingController(text: '800');
  final _sensController = TextEditingController(text: '0.3');
  double? _calcEdpi;
  double? _calcCm360;

  // 自定义准星编辑器.
  CrosshairSettings _editorSettings =
      CrosshairSettings.tryParse(seedProSettings.first.crosshairCode) ??
          CrosshairSettings.defaults;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _api = CrosshairApi(
      backendBaseUrl: widget.state.effectiveBackendBaseUrl ?? '',
      tokenProvider: () => widget.state.backendToken,
      prefs: widget.prefs,
    );
    _favorites = _api.localFavoriteIds;
    _recalc();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs.dispose();
    _searchController.dispose();
    _dpiController.dispose();
    _sensController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // 页面没有加载更多: 一次拉取整个库 (种子 128 条 + 后端条目).
    final items = await _api.list(limit: 500);
    if (!mounted) return;
    setState(() {
      _items = items;
      _usedBackend = _api.lastUsedBackend;
      _loading = false;
    });
  }

  void _recalc() {
    final dpi = int.tryParse(_dpiController.text.trim());
    final sens = double.tryParse(_sensController.text.trim());
    setState(() {
      if (dpi != null && sens != null && dpi > 0 && sens > 0) {
        _calcEdpi = edpiOf(dpi, sens);
        _calcCm360 = cm360Of(_calcEdpi!);
      } else {
        _calcEdpi = null;
        _calcCm360 = null;
      }
    });
  }

  void _onCalcInputChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _recalc);
  }

  List<ProPlayerSetting> get _filtered {
    final q = _search.trim().toLowerCase();
    return _items.where((e) {
      if (_onlyFavorites && !_favorites.contains(e.id)) return false;
      if (_region.isNotEmpty && e.region != _region) return false;
      if (q.isEmpty) return true;
      return e.playerName.toLowerCase().contains(q) ||
          e.team.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(widget.state.t('vipCopied'))),
    );
  }

  Future<void> _toggleFavorite(ProPlayerSetting e) async {
    final next = !_favorites.contains(e.id);
    setState(() {
      if (next) {
        _favorites.add(e.id);
      } else {
        _favorites.remove(e.id);
      }
    });
    final synced = await _api.setFavorite(e.id, next);
    if (!mounted) return;
    if (!synced) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.state.t('xhFavoriteLocalOnly'))),
      );
    }
  }

  void _openEditor() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.card,
      builder: (ctx) => _EditorSheet(
        st: widget.state,
        initial: _editorSettings,
        onChanged: (s) => setState(() => _editorSettings = s),
        onCopy: _copyCode,
      ),
    );
  }

  void _openDetail(ProPlayerSetting e) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.card,
      builder: (ctx) => _PlayerDetailSheet(
        st: widget.state,
        entry: e,
        isFavorite: _favorites.contains(e.id),
        onToggleFavorite: () => _toggleFavorite(e),
        onCopy: _copyCode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return Scaffold(
      appBar: AppBar(
        title: Text(st.t('xhTitle'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: AppTheme.ctaRed,
          labelColor: AppTheme.textPrimary,
          unselectedLabelColor: AppTheme.textSecondary,
          labelStyle:
              const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          tabs: [
            Tab(text: st.t('xhTabCrosshairs')),
            Tab(text: st.t('xhTabSensitivity')),
            Tab(text: st.t('xhTabPlayers')),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [
                _crosshairTab(st),
                _sensitivityTab(st),
                _playersTab(st),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openEditor,
        icon: const Icon(Icons.tune),
        label: Text(st.t('xhCustomCrosshair'),
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
      ),
    );
  }

  Widget _dataNote(AppState st) {
    if (_usedBackend) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.bgSecondary,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppTheme.border),
        ),
        child: Text(
          st.t('xhDataNote'),
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      ),
    );
  }

  Widget _crosshairTab(AppState st) {
    final items = _filtered;
    return Column(
      children: [
        _dataNote(st),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _searchController,
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(
                const Duration(milliseconds: 300),
                () => setState(() => _search = v),
              );
            },
            style:
                const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              hintText: st.t('xhSearchHint'),
              prefixIcon: const Icon(Icons.search),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              _filterChip(
                st.t('mapDetailFilterAll'),
                !_onlyFavorites,
                () => setState(() => _onlyFavorites = false),
              ),
              _filterChip(
                st.t('xhMyFavorites'),
                _onlyFavorites,
                () => setState(() => _onlyFavorites = true),
              ),
              const Spacer(),
              Text(
                st.t('xhPreviewNote'),
                style: const TextStyle(
                    fontSize: 11, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _filterChip(
                  st.t('mapDetailFilterAll'),
                  _region.isEmpty,
                  () => setState(() => _region = ''),
                ),
                for (final entry in _regionChips.entries)
                  _filterChip(
                    entry.key,
                    _region == entry.value,
                    () => setState(() => _region = entry.value),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(st.t('noData'),
                      style: const TextStyle(
                          fontSize: 14, color: AppTheme.textSecondary)),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: items.length,
                  itemBuilder: (context, i) =>
                      _crosshairCard(st, items[i]),
                ),
        ),
      ],
    );
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: ChoiceChip(
        label: Text(label,
            style:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
        selected: selected,
        onSelected: (_) => onTap(),
      ),
    );
  }

  Widget _crosshairCard(AppState st, ProPlayerSetting e) {
    final fav = _favorites.contains(e.id);
    return VCard(
      onTap: () => _openDetail(e),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CrosshairPreview(
            code: e.crosshairCode,
            size: 72,
            backgroundColor: AppTheme.bgSecondary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${e.playerName} · ${e.team}',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w500),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (!e.verified)
                      Container(
                        margin: const EdgeInsets.only(left: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.bgSecondary,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(st.t('vipStatusVerifying'),
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: AppTheme.textSecondary)),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  e.crosshairCode,
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textSecondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  st.t('xhSourceVerified', params: {
                    'source': e.source,
                    'date': e.verifiedDate,
                  }),
                  style: const TextStyle(
                      fontSize: 11, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _copyCode(e.crosshairCode),
            icon: const Icon(Icons.copy, size: 18, color: AppTheme.ctaRed),
            tooltip: st.t('xhCopyCode'),
          ),
          IconButton(
            onPressed: () => _toggleFavorite(e),
            icon: Icon(
              fav ? Icons.star : Icons.star_border,
              size: 20,
              color: fav ? AppTheme.ctaRed : AppTheme.textSecondary,
            ),
            tooltip: st.t('favorites'),
          ),
        ],
      ),
    );
  }

  Widget _sensitivityTab(AppState st) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _dataNote(st),
        const SizedBox(height: 12),
        VCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                st.t('xhSensCalc'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _dpiController,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => _onCalcInputChanged(),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        labelText: st.t('xhMouseDpi'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _sensController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => _onCalcInputChanged(),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        labelText: st.t('xhGameSens'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  _calcCell(
                    'eDPI',
                    _calcEdpi == null
                        ? st.t('noData')
                        : _calcEdpi!.toStringAsFixed(0),
                  ),
                  _calcCell(
                    'cm / 360°',
                    _calcCm360 == null
                        ? st.t('noData')
                        : '${_calcCm360!.toStringAsFixed(1)} cm',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                st.t('xhEdpiFormula'),
                style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final e in _filtered) _sensitivityRow(st, e),
      ],
    );
  }

  Widget _calcCell(String label, String value) {
    return Expanded(
      child: Column(
        children: [
          Text(value,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w500)),
          const SizedBox(height: 2),
          Text(label,
              style: const TextStyle(
                  fontSize: 11, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }

  Widget _sensitivityRow(AppState st, ProPlayerSetting e) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: VCard(
        onTap: () => _openDetail(e),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${e.playerName} · ${e.team}',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w500),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    st.t('xhSensRow', params: {
                      'dpi': '${e.dpi}',
                      'sens': '${e.sensitivity}',
                      'date': e.verifiedDate,
                    }),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('eDPI ${e.edpi.toStringAsFixed(0)}',
                    style: AppTheme.num(14, w: FontWeight.w500)),
                const SizedBox(height: 2),
                Text('${e.cm360.toStringAsFixed(1)} cm / 360°',
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _playersTab(AppState st) {
    final items = _filtered;
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final e = items[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: VCard(
            onTap: () => _openDetail(e),
            child: Row(
              children: [
                CrosshairPreview(
                  code: e.crosshairCode,
                  size: 48,
                  backgroundColor: AppTheme.bgSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.playerName,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(
                        e.team,
                        style: const TextStyle(
                            fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                if (e.mainAgents.isNotEmpty)
                  Text(
                    e.mainAgents
                        .map((a) => GameTerms.localizeAgent(a, st.locale))
                        .join(' / '),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.textSecondary),
                  ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right,
                    size: 20, color: AppTheme.textMuted),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 选手详情 (底部弹出): 预览大图 + 全部设置 + 来源 + 更新时间.
class _PlayerDetailSheet extends StatelessWidget {
  final AppState st;
  final ProPlayerSetting entry;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final Future<void> Function(String code) onCopy;
  const _PlayerDetailSheet({
    required this.st,
    required this.entry,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CrosshairPreview(
                  code: entry.crosshairCode,
                  size: 96,
                  backgroundColor: AppTheme.bgSecondary,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(entry.playerName,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 4),
                      Text(entry.team,
                          style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textSecondary)),
                      if (entry.mainAgents.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          st.t('xhMainAgents', params: {
                            'agents': entry.mainAgents.join(' / '),
                          }),
                          style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _detailRow(st.t('xhCrosshairCode'), entry.crosshairCode),
            _detailRow('DPI', '${entry.dpi}'),
            _detailRow(st.t('xhGameSens'), '${entry.sensitivity}'),
            _detailRow('eDPI', entry.edpi.toStringAsFixed(0)),
            _detailRow('cm / 360°', '${entry.cm360.toStringAsFixed(1)} cm'),
            _detailRow(st.t('xhSource'), entry.source),
            _detailRow(st.t('xhLastUpdated'), entry.verifiedDate),
            if (!entry.verified)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(st.t('xhUnverifiedNote'),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.ctaRed)),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => onCopy(entry.crosshairCode),
                    icon: const Icon(Icons.copy, size: 18),
                    label: Text(st.t('xhCopyCode'),
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w500)),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: onToggleFavorite,
                  icon: Icon(isFavorite ? Icons.star : Icons.star_border,
                      size: 18),
                  label: Text(
                      isFavorite ? st.t('xhFavorited') : st.t('favorites'),
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w500)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
          Expanded(
            child: Text(value,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}

/// 自定义准星编辑器 (底部弹出): 滑杆改参数, 实时预览, 生成代码.
class _EditorSheet extends StatefulWidget {
  final AppState st;
  final CrosshairSettings initial;
  final ValueChanged<CrosshairSettings> onChanged;
  final Future<void> Function(String code) onCopy;
  const _EditorSheet({
    required this.st,
    required this.initial,
    required this.onChanged,
    required this.onCopy,
  });

  @override
  State<_EditorSheet> createState() => _EditorSheetState();
}

class _EditorSheetState extends State<_EditorSheet> {
  late CrosshairSettings _s;

  @override
  void initState() {
    super.initState();
    _s = widget.initial;
  }

  void _update(CrosshairSettings next) {
    setState(() => _s = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.st;
    final code = _s.toCode();
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CrosshairPreview.fromSettings(
                  settings: _s,
                  size: 96,
                  backgroundColor: AppTheme.bgSecondary,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        st.t('xhCustomCrosshair'),
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        code,
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _colorRow(),
            _sliderRow(
              st.t('xhInnerLength'),
              _s.innerLength.toDouble(),
              0,
              20,
              20,
              (v) => _update(_s.copyWith(innerLength: v.round())),
            ),
            _sliderRow(
              st.t('xhInnerThickness'),
              _s.innerThickness.toDouble(),
              0,
              10,
              10,
              (v) => _update(_s.copyWith(innerThickness: v.round())),
            ),
            _sliderRow(
              st.t('xhInnerOffset'),
              _s.innerOffset.toDouble(),
              0,
              20,
              20,
              (v) => _update(_s.copyWith(innerOffset: v.round())),
            ),
            _sliderRow(
              st.t('xhInnerOpacity'),
              _s.innerOpacity,
              0,
              1,
              20,
              (v) => _update(_s.copyWith(innerOpacity: v)),
            ),
            _switchRow(
              st.t('xhCenterDot'),
              _s.centerDot,
              (v) => _update(_s.copyWith(centerDot: v)),
            ),
            if (_s.centerDot)
              _sliderRow(
                st.t('xhDotThickness'),
                _s.dotThickness.toDouble(),
                1,
                6,
                5,
                (v) => _update(_s.copyWith(dotThickness: v.round())),
              ),
            _switchRow(
              st.t('xhOutline'),
              _s.outlines,
              (v) => _update(_s.copyWith(outlines: v)),
            ),
            if (_s.outlines) ...[
              _sliderRow(
                st.t('xhOutlineThickness'),
                _s.outlineThickness.toDouble(),
                1,
                6,
                5,
                (v) => _update(_s.copyWith(outlineThickness: v.round())),
              ),
              _sliderRow(
                st.t('xhOutlineOpacity'),
                _s.outlineOpacity,
                0,
                1,
                20,
                (v) => _update(_s.copyWith(outlineOpacity: v)),
              ),
            ],
            _switchRow(
              st.t('xhOuterLines'),
              _s.outerShow,
              (v) => _update(_s.copyWith(outerShow: v)),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () => widget.onCopy(code),
              icon: const Icon(Icons.copy, size: 18),
              label: Text(st.t('xhCopyCode'),
                  style:
                      const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _colorRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(widget.st.t('xhColor'),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
          Expanded(
            child: Wrap(
              spacing: 8,
              children: [
                for (final entry in crosshairColorValues.entries)
                  GestureDetector(
                    onTap: () => _update(_s.copyWith(colorId: entry.key)),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Color(entry.value),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _s.colorId == entry.key
                              ? AppTheme.ctaRed
                              : AppTheme.border,
                          width: _s.colorId == entry.key ? 2 : 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min,
              max: max,
              divisions: divisions,
              activeColor: AppTheme.ctaRed,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              value == value.truncateToDouble()
                  ? '${value.truncate()}'
                  : value.toStringAsFixed(2),
              textAlign: TextAlign.right,
              style: AppTheme.num(13, w: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
          Switch(
            value: value,
            activeColor: AppTheme.ctaRed,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
