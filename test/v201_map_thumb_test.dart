// v2.0.1: 地图选择器缩略图取图顺序 — 小地图优先 (约 27KB, 打开快),
// 失败回退 splash 大图, 再失败返回 null (界面显示地图图标, 绝不空白).
// 之前主图是 2.3MB 的 splash, 8 张同时加载卡死, 失败直接空白.
import 'package:flutter_test/flutter_test.dart';
import 'package:valorant_pro_tracker/services/tactics_assets.dart';

void main() {
  const ascent = TacticsMapInfo(
    uuid: 'ascent-uuid',
    displayName: 'Ascent',
    minimapUrl: 'https://example.com/ascent-minimap.png',
    splashUrl: 'https://example.com/ascent-splash.png',
  );

  test('小地图优先, 失败回退 splash, 再失败回 null', () {
    expect(ascent.thumbUrlForAttempt(0), ascent.minimapUrl);
    expect(ascent.thumbUrlForAttempt(1), ascent.splashUrl);
    expect(ascent.thumbUrlForAttempt(2), isNull);
    expect(ascent.thumbUrlForAttempt(3), isNull);
  });

  test('小地图为空时第 0 次直接取 splash', () {
    const m = TacticsMapInfo(
      uuid: 'x',
      displayName: 'X',
      minimapUrl: '',
      splashUrl: 'https://example.com/splash.png',
    );
    expect(m.thumbUrlForAttempt(0), m.splashUrl);
    expect(m.thumbUrlForAttempt(1), m.splashUrl);
    expect(m.thumbUrlForAttempt(2), isNull);
  });

  test('两个 URL 都为空时直接回 null (图标回退)', () {
    const m = TacticsMapInfo(
      uuid: 'x',
      displayName: 'X',
      minimapUrl: '',
      splashUrl: '',
    );
    expect(m.thumbUrlForAttempt(0), isNull);
    expect(m.thumbUrlForAttempt(1), isNull);
  });
}
