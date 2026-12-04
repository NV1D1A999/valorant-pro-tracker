// v2.0.1: 云端头像 — MIME 识别 / data URL 解析 / 上传 / 拉取 / 删除 /
// 本机缓存 (离线显示 + 重启恢复).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

const _base = 'https://backend.example.com';

final _jpeg = <int>[0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(100, 0x11)];
final _png = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(100, 0x22),
];

/// Mock /api/v1/me 正在返回的头像 (各用例可改); null = 无头像.
String? _mockAvatarUrl;

int _postCount = 0;

Future<http.Response> _handler(http.Request req) async {
  if (req.url.path == '/api/v1/me/avatar' && req.method == 'POST') {
    _postCount++;
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    final mime = body['mimeType'] as String?;
    if (mime != 'image/jpeg' && mime != 'image/png') {
      return http.Response(
          jsonEncode({
            'code': 'AVATAR_INVALID_TYPE',
            'message': 'Only JPEG/PNG allowed',
          }),
          400,
          headers: {'content-type': 'application/json'});
    }
    return http.Response(
        jsonEncode({
          'avatarDataUrl':
              'data:$mime;base64,${body['imageBase64'] as String}',
        }),
        200,
        headers: {'content-type': 'application/json'});
  }
  if (req.url.path == '/api/v1/me' && req.method == 'GET') {
    return http.Response(
        jsonEncode({'avatarDataUrl': _mockAvatarUrl}),
        200,
        headers: {'content-type': 'application/json'});
  }
  if (req.url.path == '/api/v1/me/avatar' && req.method == 'DELETE') {
    _mockAvatarUrl = null;
    return http.Response(jsonEncode({'avatarDataUrl': null}), 200,
        headers: {'content-type': 'application/json'});
  }
  return http.Response('{}', 404);
}

Future<AppState> _loggedInState(Directory dir) async {
  SharedPreferences.setMockInitialValues({
    'backend_base_url': _base,
    'backend_user_token': 'tok-1',
    'backend_refresh_token': 'ref-1',
    'backend_user_email': 'a@qq.com',
  });
  final prefs = await SharedPreferences.getInstance();
  final state = AppState(avatarCacheDirOverride: dir);
  state.testHttpClient = MockClient(_handler);
  await state.load(prefs);
  return state;
}

void main() {
  setUp(() {
    _mockAvatarUrl = null;
    _postCount = 0;
  });

  group('detectAvatarMime: 只认 JPEG/PNG 魔数', () {
    test('JPEG 头 -> image/jpeg, PNG 头 -> image/png', () {
      expect(detectAvatarMime(_jpeg), 'image/jpeg');
      expect(detectAvatarMime(_png), 'image/png');
    });
    test('GIF / 随机字节 / 太短 -> null (不信扩展名)', () {
      expect(detectAvatarMime([0x47, 0x49, 0x46, 0x38]), isNull);
      expect(detectAvatarMime([1, 2, 3, 4, 5, 6, 7, 8]), isNull);
      expect(detectAvatarMime([0xFF, 0xD8]), isNull);
      expect(detectAvatarMime([]), isNull);
    });
  });

  group('bytesFromAvatarDataUrl: 只接受 data:image/...;base64', () {
    test('有效 JPEG data URL -> 字节', () {
      final url = 'data:image/jpeg;base64,${base64Encode(_jpeg)}';
      expect(bytesFromAvatarDataUrl(url), _jpeg);
    });
    test('普通 URL / GIF / 坏 base64 -> null', () {
      expect(bytesFromAvatarDataUrl('https://x/y.jpg'), isNull);
      expect(
          bytesFromAvatarDataUrl('data:image/gif;base64,AAAA'), isNull);
      expect(bytesFromAvatarDataUrl('data:image/jpeg;base64,!!!'), isNull);
    });
  });

  group('uploadAvatarBytes', () {
    test('成功上传: 云端 + 本机缓存都更新', () async {
      final dir = await Directory.systemTemp.createTemp('avatar-');
      final state = await _loggedInState(dir);
      final ok = await state.uploadAvatarBytes(_jpeg);
      expect(ok, isTrue);
      expect(state.avatarError, isNull);
      expect(state.avatarDataUrl,
          'data:image/jpeg;base64,${base64Encode(_jpeg)}');
      expect(state.avatarFile, isNotNull);
      expect(await state.avatarFile!.readAsBytes(), _jpeg);
      expect(_postCount, 1);
    });

    test('非图片拒绝, 不发请求', () async {
      final dir = await Directory.systemTemp.createTemp('avatar-');
      final state = await _loggedInState(dir);
      final ok = await state.uploadAvatarBytes([1, 2, 3, 4]);
      expect(ok, isFalse);
      expect(state.avatarError, 'avatarPickFailed');
      expect(state.avatarDataUrl, isNull);
      expect(_postCount, 0);
    });

    test('超 300KB 拒绝, 不发请求', () async {
      final dir = await Directory.systemTemp.createTemp('avatar-');
      final state = await _loggedInState(dir);
      final big = <int>[0xFF, 0xD8, 0xFF, ...List.filled(400000, 0x11)];
      expect(big.length, greaterThan(AppState.avatarMaxBytes));
      final ok = await state.uploadAvatarBytes(big);
      expect(ok, isFalse);
      expect(state.avatarError, 'avatarTooLarge');
      expect(_postCount, 0);
    });

    test('未登录拒绝, 不发请求', () async {
      final dir = await Directory.systemTemp.createTemp('avatar-');
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final state = AppState(avatarCacheDirOverride: dir);
      state.testHttpClient = MockClient(_handler);
      await state.load(prefs);
      final ok = await state.uploadAvatarBytes(_jpeg);
      expect(ok, isFalse);
      expect(state.avatarError, 'avatarUploadFailed');
      expect(_postCount, 0);
    });
  });

  group('fetchMyAvatar / deleteAvatar', () {
    test('服务端有头像 -> 更新 + 写缓存; 服务端无头像 -> 清空', () async {
      final dir = await Directory.systemTemp.createTemp('avatar-');
      // 先定好服务端头像再 load: load 里后台也会拉一次头像,
      // 两次拉取共用同一 in-flight 请求, 不会互相覆盖.
      _mockAvatarUrl = 'data:image/png;base64,${base64Encode(_png)}';
      final state = await _loggedInState(dir);
      await state.fetchMyAvatar();
      expect(state.avatarDataUrl, _mockAvatarUrl);
      expect(state.avatarFile, isNotNull);
      expect(await state.avatarFile!.readAsBytes(), _png);

      _mockAvatarUrl = null;
      await state.fetchMyAvatar();
      expect(state.avatarDataUrl, isNull);
      expect(state.avatarFile, isNull);
      expect(await File('${dir.path}/avatar_cache.bin').exists(), isFalse);
    });

    test('deleteAvatar: 成功清云端 + 本机缓存', () async {
      final dir = await Directory.systemTemp.createTemp('avatar-');
      final state = await _loggedInState(dir);
      await state.uploadAvatarBytes(_jpeg);
      expect(state.avatarFile, isNotNull);
      final ok = await state.deleteAvatar();
      expect(ok, isTrue);
      expect(state.avatarDataUrl, isNull);
      expect(state.avatarFile, isNull);
      expect(await File('${dir.path}/avatar_cache.bin').exists(), isFalse);
    });
  });

  test('重启恢复: 上传后新建 AppState, load 恢复本机缓存头像', () async {
    final dir = await Directory.systemTemp.createTemp('avatar-');
    final state1 = await _loggedInState(dir);
    await state1.uploadAvatarBytes(_jpeg);
    expect(state1.avatarFile, isNotNull);

    // 换一个 AppState 实例 (模拟重启), 服务端这次取不到 (500),
    // 只能靠本机缓存恢复.
    final state2 = AppState(avatarCacheDirOverride: dir);
    state2.testHttpClient = MockClient(
        (req) async => http.Response('{}', 500));
    final prefs = await SharedPreferences.getInstance();
    await state2.load(prefs);
    // _restoreAvatarCacheFile 在 load 里后台跑, 等它完成.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(state2.avatarFile, isNotNull);
    expect(await state2.avatarFile!.readAsBytes(), _jpeg);
  });
}
