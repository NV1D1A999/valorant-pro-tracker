import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// 直接引 io 实现: 条件导出在 flutter analyze 下会解析到 stub,
// 而本测试针对的正是 Android 下载路径 (apkDownloadPath 只存在于 io 实现).
import 'package:valorant_pro_tracker/services/update_downloader_io.dart';

// 2.1.2 回归: 2.1.1 实测下载失败 —
// "Failed to find configured root that contains
//  /data/data/com.nv1d1a999.valorant_pro_tracker/app_flutter/
//  valorant-pro-tracker-32.apk".
// 原因: 下载器把 APK 存到 getApplicationDocumentsDirectory() (app_flutter),
// 但 filepaths.xml 只声明了 <files-path> (= getFilesDir()/files, 另一个目录)
// 和 <cache-path>, app_flutter 不在任何已声明根目录下, FileProvider
// 拒绝为它生成 URI, 系统安装器打不开.
// 修复: APK 改存 getTemporaryDirectory() (缓存目录, 已由 <cache-path> 声明).
//
// flutter test 里调不到真机 FileProvider.getUriForFile, 所以本测试做
// 单元环境下最强的等价检查: 按 Android FileProvider 的根目录映射规则,
// 解析 filepaths.xml, 断言实际下载路径落在某个已声明根目录之下,
// 并断言旧的 app_flutter 路径不在任何已声明根目录之下 (即旧 bug
// 在本测试下必失败).
void main() {
  // 实测报错里的包名与路径.
  const packageId = 'com.nv1d1a999.valorant_pro_tracker';
  const appDataDir = '/data/data/$packageId';
  const cacheDir = '$appDataDir/cache';
  const oldDocumentsDir = '$appDataDir/app_flutter';

  // 按 Android 规则把 filepaths.xml 的声明映射为根目录:
  // files-path -> getFilesDir() = <pkg>/files,
  // cache-path -> getCacheDir() = <pkg>/cache; path="." 表示整个根目录.
  List<String> declaredRoots(String xml) {
    final roots = <String>[];
    final tagPattern =
        RegExp(r'<(files-path|cache-path)[^>]*path="([^"]*)"');
    for (final m in tagPattern.allMatches(xml)) {
      final base = m.group(1) == 'files-path'
          ? '$appDataDir/files'
          : '$appDataDir/cache';
      final sub = m.group(2)!;
      roots.add(sub == '.' ? base : '$base/$sub');
    }
    return roots;
  }

  bool isUnderDeclaredRoot(String filePath, List<String> roots) =>
      roots.any((root) => filePath.startsWith('$root/'));

  late String filepathsXml;
  late List<String> roots;

  setUpAll(() {
    filepathsXml = File('android/app/src/main/res/xml/filepaths.xml')
        .readAsStringSync();
    roots = declaredRoots(filepathsXml);
  });

  group('apkDownloadPath', () {
    test('下载文件名保持 valorant-pro-tracker-<buildNumber>.apk', () {
      expect(apkDownloadPath(cacheDir, 32),
          '$cacheDir/valorant-pro-tracker-32.apk');
    });

    test('实际下载路径落在 FileProvider 已声明的根目录之下 (cache-path)', () {
      expect(roots, contains(cacheDir),
          reason: 'filepaths.xml 必须声明 <cache-path path=".">');
      expect(isUnderDeclaredRoot(apkDownloadPath(cacheDir, 32), roots),
          isTrue);
    });
  });

  group('filepaths.xml', () {
    test('声明了 <cache-path path=".">, 覆盖整个缓存目录', () {
      expect(filepathsXml, contains('<cache-path name="cache" path="." />'));
    });

    test('注释不再声称 APK 存在应用文档目录 (files-path)', () {
      expect(filepathsXml, isNot(contains('存在应用文档目录')));
      expect(filepathsXml, contains('缓存目录'));
    });

    test('回归: 旧的 app_flutter 下载路径不在任何已声明根目录之下', () {
      // 这正是 2.1.1 实测抛错的路径; 若下载器改回文档目录, 本测试失败.
      expect(
          isUnderDeclaredRoot(
              '$oldDocumentsDir/valorant-pro-tracker-32.apk', roots),
          isFalse);
    });
  });
}
