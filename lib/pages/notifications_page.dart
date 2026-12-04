import 'package:flutter/material.dart';
import '../services/auth_models.dart';
import '../services/henrik_api.dart';
import '../services/time_format.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// 消息通知收件箱 (2.0.0 E).
///
/// - 上: 个人通知 (只来自真实事件: 绑定成功/解绑、战术方案被分享给
///   你). 点一条标记已读 (未读红点消失); 右侧删除按钮删一条.
/// - 下: 系统公告 (管理后台 system_notices 已发布行, 只读展示,
///   无已读状态、不参与未读数).
/// - 没有事件时显示空状态, 绝不造假通知. 拉取失败显示失败态,
///   不把失败当成空收件箱.
class NotificationsPage extends StatefulWidget {
  final AppState state;
  const NotificationsPage({super.key, required this.state});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  List<AppNotification> _items = [];
  List<SystemNotice> _announcements = [];
  bool _loading = true;
  bool _failed = false;
  bool _loadingMore = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final client = widget.state.api;
      final result = await client.fetchNotifications(limit: 20, offset: 0);
      client.dispose();
      if (!mounted) return;
      setState(() {
        _items = result.notifications;
        _announcements = result.announcements;
        _loading = false;
        _hasMore = result.notifications.length < result.total;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final client = widget.state.api;
      final result = await client.fetchNotifications(
          limit: 20, offset: _items.length);
      client.dispose();
      if (!mounted) return;
      setState(() {
        _items = [..._items, ...result.notifications];
        _loadingMore = false;
        _hasMore = _items.length < result.total;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _markRead(AppNotification n) async {
    if (n.isRead) return;
    try {
      final client = widget.state.api;
      final updated = await client.markNotificationRead(n.id);
      client.dispose();
      if (!mounted) return;
      setState(() {
        _items =
            _items.map((e) => e.id == n.id ? updated : e).toList();
      });
    } catch (_) {
      // 标已读失败不阻塞阅读; 下次打开仍显示未读, 不谎报已读.
    }
  }

  Future<void> _delete(AppNotification n) async {
    final st = widget.state;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(st.t('notificationDeleteTitle')),
        content: Text(st.t('notificationDeleteConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(st.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(st.t('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final client = widget.state.api;
      final ok = await client.deleteNotification(n.id);
      client.dispose();
      if (!mounted) return;
      if (ok) {
        setState(() {
          _items = _items.where((e) => e.id != n.id).toList();
        });
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(st.t('notificationDeleteFailed'))),
        );
      }
    }
  }

  String _fmtTime(DateTime? d) {
    if (d == null) return '';
    final s = toShanghai(d);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${s.year}-${two(s.month)}-${two(s.day)} '
        '${two(s.hour)}:${two(s.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final st = widget.state;
    return AnimatedBuilder(
      animation: st,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(title: Text(st.t('notifications'))),
          body: _loading
              ? const Center(child: CircularProgressIndicator())
              : _failed
                  ? StateScreen(
                      icon: Icons.notifications_off_outlined,
                      title: st.t('notificationLoadFailed'),
                      desc: '',
                      actionLabel: st.t('retry'),
                      onAction: _load,
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: _items.isEmpty && _announcements.isEmpty
                          ? ListView(
                              children: [
                                const SizedBox(height: 120),
                                StateScreen(
                                  icon: Icons.notifications_none_outlined,
                                  title: st.t('notificationsEmpty'),
                                  desc: st.t('notificationsEmptyDesc'),
                                ),
                              ],
                            )
                          : ListView(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: AppTheme.pagePadding,
                                  vertical: 12),
                              children: [
                                if (_items.isNotEmpty) ...[
                                  _sectionTitle(st.t('notificationsMine')),
                                  const SizedBox(height: 8),
                                  ..._items.map(_itemTile),
                                  if (_hasMore)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 12),
                                      child: Center(
                                        child: OutlinedButton(
                                          onPressed: _loadingMore
                                              ? null
                                              : _loadMore,
                                          child: Text(
                                              st.t('leaderboardLoadMore')),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 16),
                                ],
                                if (_announcements.isNotEmpty) ...[
                                  _sectionTitle(
                                      st.t('notificationAnnouncement')),
                                  const SizedBox(height: 8),
                                  ..._announcements.map(_announcementTile),
                                ],
                              ],
                            ),
                    ),
        );
      },
    );
  }

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w400),
    );
  }

  Widget _itemTile(AppNotification n) {
    final st = widget.state;
    return VCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: InkWell(
        onTap: () => _markRead(n),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 8),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: n.isRead
                      ? Colors.transparent
                      : AppTheme.primaryYellow,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.title,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w400),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    n.body,
                    style: const TextStyle(
                        fontSize: 14, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _fmtTime(n.createdAt),
                    style: const TextStyle(
                        fontSize: 11, color: AppTheme.textMuted),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              tooltip: st.t('delete'),
              onPressed: () => _delete(n),
            ),
          ],
        ),
      ),
    );
  }

  Widget _announcementTile(SystemNotice a) {
    return VCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.campaign_outlined,
                  size: 16, color: AppTheme.primaryYellow),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  a.title,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w400),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            a.body,
            style: const TextStyle(
                fontSize: 14, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            _fmtTime(a.publishedAt == null
                ? null
                : DateTime.tryParse(a.publishedAt!)),
            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }
}
