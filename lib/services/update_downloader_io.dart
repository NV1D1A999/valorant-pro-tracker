// Android APK 下载 / 校验 / 安装 (条件导入的 io 实现).
// Web / iOS 不编译本文件, 见 update_downloader_stub.dart.
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'proxy_client.dart';

class UpdateDownloadException implements Exception {
  final String message;
  const UpdateDownloadException(this.message);
  @override
  String toString() => message;
}

/// 下载 APK 的目标路径: 必须落在 FileProvider 已声明的根目录下.
/// 用缓存目录 (getTemporaryDirectory = Android 的 getCacheDir(), 对应
/// filepaths.xml 的 <cache-path path=".">), 绝不用应用文档目录:
/// getApplicationDocumentsDirectory() 是 app_flutter, 不在任何已声明根目录下,
/// 交给系统安装器时会抛 "Failed to find configured root" (2.1.1 实测).
String apkDownloadPath(String cacheDirPath, int buildNumber) =>
    '$cacheDirPath/valorant-pro-tracker-$buildNumber.apk';

/// 流式下载 APK 到缓存目录, 显示真实进度.
/// 完成后算 SHA-256 与服务端期望值比对, 不一致抛错并删除文件、拒绝安装.
/// [onProgress] 参数为 0.0~1.0 (总大小未知时为 -1).
/// [isCancelled] 返回 true 时中止下载并删除未完成文件 (可重试).
/// 成功返回 APK 文件路径.
Future<String> downloadAndVerifyApk({
  required String url,
  required String expectedSha256,
  required int buildNumber,
  required void Function(double progress) onProgress,
  required bool Function() isCancelled,
  http.Client? client,
}) async {
  final httpClient = client ?? ProxyHttpClient();
  final dir = await getTemporaryDirectory();
  final file = File(apkDownloadPath(dir.path, buildNumber));
  if (await file.exists()) await file.delete();
  try {
    final request = http.Request('GET', Uri.parse(url));
    final streamed = await httpClient.send(request);
    if (streamed.statusCode != 200) {
      throw UpdateDownloadException('下载失败: HTTP ${streamed.statusCode}');
    }
    final total = streamed.contentLength ?? -1;
    var received = 0;
    final sink = file.openWrite();
    try {
      await for (final chunk in streamed.stream) {
        if (isCancelled()) {
          throw const UpdateDownloadException('已取消下载');
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress(total > 0 ? received / total : -1);
      }
    } finally {
      await sink.close();
    }
    // SHA-256 校验 (crypto 包): 不一致拒绝安装.
    final bytes = await file.readAsBytes();
    final actual = sha256.convert(bytes).toString();
    if (actual.toLowerCase() != expectedSha256.trim().toLowerCase()) {
      await file.delete();
      throw const UpdateDownloadException(
          '校验失败: 文件可能不完整或被篡改, 已拒绝安装');
    }
    return file.path;
  } catch (e) {
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
    if (e is UpdateDownloadException) rethrow;
    throw UpdateDownloadException('下载失败: $e');
  } finally {
    httpClient.close();
  }
}

/// 调 Android 系统安装器 (必须走系统安装确认, 绝不静默安装).
/// 需要 AndroidManifest 的 REQUEST_INSTALL_PACKAGES 权限 + FileProvider.
Future<void> openApkInstaller(String filePath) async {
  final result = await OpenFilex.open(
    filePath,
    type: 'application/vnd.android.package-archive',
  );
  if (result.type != ResultType.done) {
    throw UpdateDownloadException('无法打开系统安装器: ${result.message}');
  }
}
