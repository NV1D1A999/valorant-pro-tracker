// 2.0.9: TacticsApi 的 BAD_RESPONSE 错误文案按 locale 本地化;
// 服务端返回的原始错误信息原样显示、不翻译.
// MockClient 拦截全部请求, 不发真实请求.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/services/tactics_api.dart';

const _base = 'https://backend.example.com';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

TacticsApi _api({
  String Function()? localeProvider,
  required MockClient client,
}) =>
    TacticsApi(
      backendBaseUrl: _base,
      tokenProvider: () => null,
      localeProvider: localeProvider ?? (() => 'en'),
      client: client,
    );

void main() {
  group('2.0.9 BAD_RESPONSE 文案本地化', () {
    test('GET 返回非对象: 默认 localeProvider 为英文', () async {
      final api = TacticsApi(
        backendBaseUrl: _base,
        tokenProvider: () => null,
        client: MockClient((_) async => _json([1, 2, 3])),
      );
      try {
        await api.getLimits();
        fail('应抛 BAD_RESPONSE');
      } on TacticsException catch (e) {
        expect(e.code, 'BAD_RESPONSE');
        expect(e.message, 'Server response format error');
      }
    });

    test('GET 返回非对象: 简体中文', () async {
      final api = _api(
        localeProvider: () => 'zh-Hans',
        client: MockClient((_) async => _json([1, 2, 3])),
      );
      try {
        await api.getLimits();
        fail('应抛 BAD_RESPONSE');
      } on TacticsException catch (e) {
        expect(e.code, 'BAD_RESPONSE');
        expect(e.message, '服务端返回格式错误');
      }
    });

    test('GET 返回非对象: 香港繁体', () async {
      final api = _api(
        localeProvider: () => 'zh-Hant-HK',
        client: MockClient((_) async => _json([1, 2, 3])),
      );
      try {
        await api.getLimits();
        fail('应抛 BAD_RESPONSE');
      } on TacticsException catch (e) {
        expect(e.code, 'BAD_RESPONSE');
        expect(e.message, '伺服器回傳格式錯誤');
      }
    });

    test('GET 返回非对象: 台湾繁体', () async {
      final api = _api(
        localeProvider: () => 'zh-TW',
        client: MockClient((_) async => _json([1, 2, 3])),
      );
      try {
        await api.getLimits();
        fail('应抛 BAD_RESPONSE');
      } on TacticsException catch (e) {
        expect(e.code, 'BAD_RESPONSE');
        expect(e.message, '伺服器回傳格式錯誤');
      }
    });

    test('GET 返回非对象: 日语无此 key, 回退英文', () async {
      final api = _api(
        localeProvider: () => 'ja',
        client: MockClient((_) async => _json([1, 2, 3])),
      );
      try {
        await api.getLimits();
        fail('应抛 BAD_RESPONSE');
      } on TacticsException catch (e) {
        expect(e.code, 'BAD_RESPONSE');
        expect(e.message, 'Server response format error');
      }
    });

    test('POST 返回非对象: 简体中文', () async {
      final api = _api(
        localeProvider: () => 'zh-Hans',
        client: MockClient((_) async => _json(['x'])),
      );
      try {
        await api.createPlan(
          name: 'x',
          mapUuid: 'm',
          mapName: 'n',
          side: 'attack',
        );
        fail('应抛 BAD_RESPONSE');
      } on TacticsException catch (e) {
        expect(e.code, 'BAD_RESPONSE');
        expect(e.message, '服务端返回格式错误');
      }
    });

    test('服务端原始错误信息原样显示、不翻译', () async {
      final api = _api(
        localeProvider: () => 'zh-Hans',
        client: MockClient(
          (_) async => _json({'error': 'SOME_CODE', 'message': '原始服务端消息'}, 400),
        ),
      );
      try {
        await api.getLimits();
        fail('应抛 SOME_CODE');
      } on TacticsException catch (e) {
        expect(e.code, 'SOME_CODE');
        expect(e.message, '原始服务端消息');
      }
    });
  });
}
