// 2.1.6 字体决定测试 (用户 2026-12-08 按 DailyVal 截图决定, 覆盖
// 2026-12-07 的全 w500 决定).
// DailyVal 字体: 标题/数字/按钮粗体 w700, 正文 w600, 次级文字 w500;
// 全仓不许出现 FontWeight.w400 / FontWeight.normal (太细) 与
// FontWeight.w800 / w900 (过重); 字体为系统默认无衬线, 不引入新字体文件.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('2.1.6 字体决定 (DailyVal): 标题/数字/按钮 w700, 正文 w600, 次级 w500', () {
    test('lib/ 源码里不含 FontWeight.w400 / normal / w800 / w900', () {
      const forbidden = <String>{
        'FontWeight.w400',
        'FontWeight.normal',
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
          reason: '以下位置用了过细或过重的字重, 须改成 w500/w600/w700:\n${offenders.join('\n')}');
    });

    test('lib/ 源码里使用 FontWeight.w700 (标题/数字/按钮粗体)', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue, reason: '须在项目根目录运行 flutter test');
      var w700 = 0;
      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final src = entity.readAsStringSync();
        w700 += 'FontWeight.w700'.allMatches(src).length;
      }
      expect(w700, greaterThan(0), reason: '标题/数字/按钮应使用 FontWeight.w700');
    });

    test('主题默认字重: 正文 w600, 标题/按钮 w700', () {
      final theme = File('lib/theme.dart').readAsStringSync();
      expect(theme.contains('FontWeight.w600'), isTrue);
      expect(theme.contains('FontWeight.w700'), isTrue);
    });
  });
}
