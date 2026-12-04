import 'package:flutter/material.dart';
import '../services/auth_models.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 查询记录页 (H1 2.0.0, 后端 GET /api/v1/me/query-history).
/// 本人的成功完整查询, 最新在前, 每页 20 条, 点加载更多翻页.
/// 行: Riot ID + 赛区、查询时间 (北京时间)、实时查询标记.
/// 没有记录显示空状态, 不编数据. 失败显示原因 + 重试.
class QueryHistoryPage extends StatefulWidget {
  final AppState state;
  const QueryHistoryPage({super.key, required this.state});

  @override
  State<QueryHistoryPage> createState() => _QueryHistoryPageState();
}

class _QueryHistoryPageState extends State<QueryHistoryPage> {
  static const int _pageSize = 20;
  final List<QueryHistoryItem> _items = [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return '—';
    d = toShanghai(d);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result =
          await widget.state.fetchQueryHistory(limit: _pageSize, offset: 0);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(result.items);
        _total = result.total;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final result = await widget.state.fetchQueryHistory(
          limit: _pageSize, offset: _items.length);
      if (!mounted) return;
      setState(() {
        _items.addAll(result.items);
        _total = result.total;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    final hasMore = _items.length < _total;
    return Scaffold(
      appBar: AppBar(title: Text(st.t('queryHistory'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _items.isEmpty
              ? StateScreen(
                  icon: Icons.history_outlined,
                  title: st.t('queryHistory'),
                  desc: _error!,
                  actionLabel: st.t('retry'),
                  onAction: _load,
                )
              : _items.isEmpty
                  ? StateScreen(
                      icon: Icons.history_outlined,
                      title: st.t('queryHistory'),
                      desc: st.t('queryHistoryEmpty'),
                    )
                  : ListView.builder(
                      padding:
                          const EdgeInsets.all(AppTheme.pagePadding),
                      itemCount: _items.length + (hasMore ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (i >= _items.length) {
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                              children: [
                                if (_error != null)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(_error!,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.lossRed)),
                                  ),
                                ElevatedButton(
                                  onPressed:
                                      _loadingMore ? null : _loadMore,
                                  child: Text(
                                    _loadingMore
                                        ? st.t('loading')
                                        : st.t('loadMore'),
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w400),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        final item = _items[i];
                        return VCard(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                const Icon(Icons.history,
                                    size: 20,
                                    color: AppTheme.primaryYellow),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${item.riotId} · ${item.affinity.toUpperCase()}',
                                        style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w400),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        _fmtDate(item.createdAt),
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: AppTheme.textMuted,
                                            fontWeight: FontWeight.w400),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  item.cached
                                      ? st.t('queryHistoryCached')
                                      : st.t('queryHistoryLive'),
                                  style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textMuted,
                                      fontWeight: FontWeight.w400),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}
