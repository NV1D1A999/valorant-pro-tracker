// 2.0.0 字体决定测试 (用户 2026-12-04 13:34, 优先级最高).
// 全 App 所有文字一律 FontWeight.w400, 不许出现 bold / w500 / w600 /
// w700 / w800 / w900; 字体为系统默认无衬线, 不引入新字体文件.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('2.0.0 字体决定: 全仓无 bold 字重', () {
    test('lib/ 源码里不含 FontWeight.bold / w500 / w600 / w700 / w800 / w900', () {
      const forbidden = <String>{
        'FontWeight.bold',
        'FontWeight.w500',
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
          reason: '以下位置仍有加粗字重, 须改成 FontWeight.w400:\n${offenders.join('\n')}');
    });
  });
}
