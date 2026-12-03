// 非 io 平台 (Web / iOS) 的下载器桩: 不提供 APK 下载.
class UpdateDownloadException implements Exception {
  final String message;
  const UpdateDownloadException(this.message);
  @override
  String toString() => message;
}

/// Web / iOS 不支持 APK 下载安装.
Future<String> downloadAndVerifyApk({
  required String url,
  required String expectedSha256,
  required int buildNumber,
  required void Function(double progress) onProgress,
  required bool Function() isCancelled,
  dynamic client,
}) async {
  throw const UpdateDownloadException('当前平台不支持 APK 下载安装');
}

Future<void> openApkInstaller(String filePath) async {
  throw const UpdateDownloadException('当前平台不支持 APK 安装');
}
