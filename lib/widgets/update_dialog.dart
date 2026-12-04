// 自动更新弹窗与横幅 (v1.3, 契约 §2.4).
//
// Android: 流式下载真实进度 -> SHA-256 校验 -> 系统安装器 (绝不静默安装).
// iOS: 只给「前往更新」(App Store / TestFlight 链接), 不下载 IPA.
// Web: 不弹窗, 用顶部横幅提示刷新 (见 UpdateBanner).
// 强制更新: 弹窗不可关闭, 主界面同时显示横幅.
// 普通更新: 可取消, 下次启动仍提醒 (不持久化"不再提醒").
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/update_checker.dart';
import '../services/update_downloader.dart';
import '../services/web_reload.dart';
import '../theme.dart';

enum _DownloadState { idle, downloading, installing, error, installed }

/// 有新版时弹出 (Android / iOS). Web 不调用本弹窗, 改用 UpdateBanner.
Future<void> showUpdateDialog({
  required BuildContext context,
  required UpdateInfo info,
  required String currentVersion,
  required int currentBuildNumber,
  required UpdateChecker checker,
}) async {
  final isForce = info.forceUpdate;
  await showDialog<void>(
    context: context,
    barrierDismissible: !isForce,
    builder: (ctx) => PopScope(
      canPop: !isForce,
      child: UpdateDialog(
        info: info,
        currentVersion: currentVersion,
        currentBuildNumber: currentBuildNumber,
        checker: checker,
      ),
    ),
  );
}

class UpdateDialog extends StatefulWidget {
  final UpdateInfo info;
  final String currentVersion;
  final int currentBuildNumber;
  final UpdateChecker checker;
  const UpdateDialog({
    super.key,
    required this.info,
    required this.currentVersion,
    required this.currentBuildNumber,
    required this.checker,
  });

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  _DownloadState _state = _DownloadState.idle;
  double _progress = 0;
  String? _error;
  bool _cancelled = false;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIos =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  Future<void> _startDownload() async {
    final info = widget.info;
    if (!info.canDownload || info.downloadUrl == null || info.sha256 == null) {
      setState(() {
        _state = _DownloadState.error;
        _error = '更新地址或校验信息缺失, 请稍后再试';
      });
      return;
    }
    setState(() {
      _state = _DownloadState.downloading;
      _progress = 0;
      _error = null;
      _cancelled = false;
    });
    try {
      final filePath = await downloadAndVerifyApk(
        url: info.downloadUrl!,
        expectedSha256: info.sha256!,
        buildNumber: info.buildNumber ?? widget.currentBuildNumber,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        isCancelled: () => _cancelled,
      );
      // 校验通过后上报下载完成 (统计失败不影响安装).
      unawaited(widget.checker.reportDownloadCompleted(
        info: info,
        currentBuildNumber: widget.currentBuildNumber,
      ));
      if (!mounted) return;
      setState(() => _state = _DownloadState.installing);
      await openApkInstaller(filePath);
      if (!mounted) return;
      setState(() => _state = _DownloadState.installed);
    } on UpdateDownloadException catch (e) {
      if (!mounted) return;
      setState(() {
        _state = _DownloadState.error;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = _DownloadState.error;
        _error = '下载失败: $e';
      });
    }
  }

  Future<void> _openStore() async {
    final url = widget.info.downloadUrl;
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final isForce = info.forceUpdate;
    return AlertDialog(
      backgroundColor: AppTheme.card,
      title: Row(
        children: [
          const Icon(Icons.system_update, color: AppTheme.primaryYellow),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('发现新版本', style: TextStyle(fontSize: 17)),
          ),
          if (isForce)
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.primaryYellow.withOpacity(0.15),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: AppTheme.primaryYellow),
              ),
              child: const Text(
                '必须更新',
                style: TextStyle(
                  color: AppTheme.primaryYellow,
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row('当前版本', widget.currentVersion),
            _row('最新版本',
                info.latestVersion ?? info.versionName ?? '—'),
            _row('更新大小', info.fileSizeText),
            if (info.updateNotes != null &&
                info.updateNotes!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('更新内容',
                  style: TextStyle(fontWeight: FontWeight.w400)),
              const SizedBox(height: 4),
              Text(
                info.updateNotes!,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            if (_state == _DownloadState.downloading) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _progress >= 0 ? _progress : null,
                backgroundColor: AppTheme.border,
                valueColor: const AlwaysStoppedAnimation<Color>(
                    AppTheme.primaryYellow),
              ),
              const SizedBox(height: 8),
              Text(
                _progress >= 0
                    ? '正在下载… ${(_progress * 100).toStringAsFixed(0)}%'
                    : '正在下载…',
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary),
              ),
            ],
            if (_state == _DownloadState.installing) ...[
              const SizedBox(height: 16),
              const Text('已调起系统安装器, 请按系统提示确认安装',
                  style:
                      TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            ],
            if (_state == _DownloadState.installed) ...[
              const SizedBox(height: 16),
              const Text('安装器已打开, 请按系统提示完成安装; 安装后登录状态与会员信息保留',
                  style:
                      TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
            ],
            if (_state == _DownloadState.error && _error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.primaryYellow, height: 1.5),
              ),
            ],
          ],
        ),
      ),
      actions: _actions(context, isForce),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(label,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textSecondary)),
          ),
          Expanded(
            child: Text(value,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w400)),
          ),
        ],
      ),
    );
  }

  List<Widget> _actions(BuildContext context, bool isForce) {
    switch (_state) {
      case _DownloadState.downloading:
        return [
          TextButton(
            onPressed: () {
              // 取消下载 (可重试, 下次启动仍提醒).
              setState(() {
                _cancelled = true;
                _state = _DownloadState.error;
                _error = '已取消下载, 可重新下载';
              });
            },
            child: const Text('取消下载'),
          ),
        ];
      case _DownloadState.error:
        return [
          if (!isForce)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('稍后再说'),
            ),
          if (_isAndroid)
            ElevatedButton(
              onPressed: _startDownload,
              child: const Text('重新下载'),
            ),
        ];
      case _DownloadState.installing:
      case _DownloadState.installed:
        // 安装器已在系统层打开 (外部 Activity), 弹窗必须能关闭回到应用;
        // 强制更新的横幅仍留在主界面, 旧版依然不可继续用, 下次启动仍会检查.
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ];
      case _DownloadState.idle:
        if (_isAndroid) {
          return [
            if (!isForce)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('稍后再说'),
              ),
            ElevatedButton(
              onPressed:
                  widget.info.canDownload ? _startDownload : null,
              child: const Text('立即更新'),
            ),
          ];
        }
        if (_isIos) {
          return [
            if (!isForce)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('稍后再说'),
              ),
            ElevatedButton(
              onPressed: _openStore,
              child: const Text('前往更新'),
            ),
          ];
        }
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ];
    }
  }
}

/// 顶部更新横幅.
/// - Web: 「发现新版本, 点击刷新」-> reloadPage() (用户主动点, 不打断正在填的表单).
/// - 强制更新 (Android/iOS): 持续显示, 点按重新打开更新弹窗.
class UpdateBanner extends StatelessWidget {
  final UpdateInfo info;
  final VoidCallback? onTap;
  const UpdateBanner({super.key, required this.info, this.onTap});

  @override
  Widget build(BuildContext context) {
    const isWeb = kIsWeb;
    return Container(
      width: double.infinity,
      color: AppTheme.primaryYellow,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.system_update, size: 18, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isWeb
                  ? '发现新版本 ${info.latestVersion ?? info.versionName ?? ''}, 点击刷新'
                  : '发现必须更新的版本 ${info.latestVersion ?? info.versionName ?? ''}, 请立即更新',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
          TextButton(
            onPressed: isWeb
                ? reloadPage
                : onTap,
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            ),
            child: const Text(isWeb ? '刷新' : '去更新'),
          ),
        ],
      ),
    );
  }
}
