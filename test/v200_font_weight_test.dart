// 2.1.3 字体决定测试 (用户 2026-12-07 直接决定, 2026-12-07 细化: w600 再降一档).
// 全部文字 FontWeight.w500, 不分正文/标题; w500 是全仓最大字重,
// 全仓不许出现 FontWeight.bold / w600 / w700 / w800 / w900;
// 字体为系统默认无衬线, 不引入新字体文件.
// 注意: w400 也不用 (用户原话 w400 太细), 全仓一律 w500.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('2.1.3 字体决定: 全部文字 w500, w500 为最大字重', () {
    test('lib/ 源码里不含 FontWeight.bold / w600 / w700 / w800 / w900', () {
      const forbidden = <String>{
        'FontWeight.bold',
        'FontWeight.w600',
        'FontWeight.w700',
        'FontWeight.w800',
        'FontWeight.w900',
      };
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue, reason: '须在项目根目录运行 flutter test');
      final offenders = <String>[];
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final lines = entity.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          for (final bad in forbidden) {
            if (lines[i].contains(bad)) {
              offenders.add('${entity.path}:${i + 1}: $bad');
            }
          }
        }
      }
      expect(offenders, isEmpty,
          reason: '以下位置仍有超过 w500 的字重, 须改成 FontWeight.w500:\n${offenders.join('\n')}');
    });

    test('lib/ 源码里使用 FontWeight.w500 (全部文字一律 w500)', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue, reason: '须在项目根目录运行 flutter test');
      var w500 = 0;
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final src = entity.readAsStringSync();
        w500 += 'FontWeight.w500'.allMatches(src).length;
      }
      expect(w500, greaterThan(0), reason: '全部文字应使用 FontWeight.w500');
    });
  });
}
