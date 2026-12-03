// 自动更新检查 (v1.3, 契约 API_CONTRACT_MEMBERSHIP_UPDATE.md §1.3 / §2.4).
//
// 后端接口: GET {base}/api/app-updates/check?appId=tracker&buildNumber=<int>&platform=android|ios|web
// 无新版时 updateAvailable=false, 其余字段为 null.
// 检查失败 (网络错) 时返回 null, 调用方静默跳过, 不弹窗报错.
// 本文件不含 dart:io, 全平台可编译; Android 下载/安装见 update_downloader.dart (条件导入).
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'proxy_client.dart';

/// 更新信息 (服务端返回).
class UpdateInfo {
  final bool updateAvailable;
  final String appId; // 'tracker' | 'admin'
  final String? versionName;
  final int? buildNumber;
  final int? minSupportedBuild;
  final String? latestVersion;
  final bool forceUpdate;
  final String? updateNotes;
  final String? downloadUrl;
  final int? fileSize; // 字节
  final String? sha256; // 64 位 hex
  final String? publishedAt;
  const UpdateInfo({
    required this.updateAvailable,
    required this.appId,
    this.versionName,
    this.buildNumber,
    this.minSupportedBuild,
    this.latestVersion,
    this.forceUpdate = false,
    this.updateNotes,
    this.downloadUrl,
    this.fileSize,
    this.sha256,
    this.publishedAt,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) {
    final available = j['updateAvailable'] == true;
    return UpdateInfo(
      updateAvailable: available,
      appId: (j['appId'] as String?) ?? 'tracker',
      versionName: j['versionName'] as String?,
      buildNumber: (j['buildNumber'] as num?)?.toInt(),
      minSupportedBuild: (j['minSupportedBuild'] as num?)?.toInt(),
      latestVersion: j['latestVersion'] as String?,
      // 服务端规则: forceUpdate = release.force_update || 当前 build < min_supported_build.
      forceUpdate: j['forceUpdate'] == true,
      updateNotes: j['updateNotes'] as String?,
      downloadUrl: j['downloadUrl'] as String?,
      fileSize: (j['fileSize'] as num?)?.toInt(),
      sha256: j['sha256'] as String?,
      publishedAt: j['publishedAt'] as String?,
    );
  }

  /// 文件大小展示, 如 21.6 MB / 7.4 MB / 512 KB.
  String get fileSizeText {
    final size = fileSize;
    if (size == null || size <= 0) return '—';
    return formatFileSize(size);
  }

  /// 有新版且下载地址、校验值齐全, 才能进入下载流程.
  /// downloadUrl 必须是 https 真实地址, sha256 必须是 64 位 hex.
  bool get canDownload =>
      updateAvailable &&
      downloadUrl != null &&
      downloadUrl!.startsWith('https://') &&
      sha256 != null &&
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256!);
}

/// 字节数 -> 人类可读大小 (MB 保留 1 位小数).
String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// 字节的 SHA-256 hex (小写). 用于下载后校验: 与服务端 sha256 比对,
/// 不一致拒绝安装. 测试用已知向量: sha256('abc') =
/// ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad.
String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// 当前平台对应的更新接口 platform 参数.
String currentUpdatePlatform() {
  if (kIsWeb) return 'web';
  switch (defaultTargetPlatform) {
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
      return 'ios';
    case TargetPlatform.android:
    case TargetPlatform.fuchsia:
    case TargetPlatform.linux:
    case TargetPlatform.windows:
      return 'android';
  }
}

/// 更新检查器: 只负责查版本 + 上报下载完成事件.
/// 下载/校验/安装在 Android 上由 update_downloader.dart 实现.
class UpdateChecker {
  final String backendBaseUrl;
  final http.Client _client;

  UpdateChecker({required this.backendBaseUrl, http.Client? client})
      : _client = client ?? ProxyHttpClient();

  /// 查一次新版. 返回 null 表示无新版或检查失败 (调用方静默跳过).
  /// updateAvailable=false 时也返回 null (不打扰用户).
  Future<UpdateInfo?> check({
    required int buildNumber,
    String appId = 'tracker',
    String? platform,
  }) async {
    final base = backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return null;
    final uri = Uri.parse('$base/api/app-updates/check').replace(
      queryParameters: {
        'appId': appId,
        'buildNumber': '$buildNumber',
        'platform': platform ?? currentUpdatePlatform(),
      },
    );
    try {
      final res = await _client
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final info = UpdateInfo.fromJson(decoded);
      if (!info.updateAvailable) return null;
      return info;
    } catch (_) {
      // 检查失败静默跳过, 不弹窗报错.
      return null;
    }
  }

  /// 下载并校验通过后上报 (用于下载统计, 无需登录).
  /// 上报失败不抛错 (统计失败不影响安装流程).
  Future<void> reportDownloadCompleted({
    required UpdateInfo info,
    required int currentBuildNumber,
    String? platform,
  }) async {
    final base = backendBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) return;
    try {
      await _client
          .post(Uri.parse('$base/api/app-updates/event'),
              headers: {
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'appUpdateId': null,
                'appId': info.appId,
                'event': 'download_completed',
                'platform': platform ?? currentUpdatePlatform(),
                'buildNumber': currentBuildNumber,
              }))
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      // 统计上报失败不影响主流程.
    }
  }

  void dispose() => _client.close();
}
