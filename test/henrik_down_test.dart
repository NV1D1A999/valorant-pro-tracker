// Henrik 数据服务故障友好提示 (2.1.0, 后端 1.3.5).
//
// 覆盖: 后端错误码 -> HenrikErrorKind.serviceDown 的映射 (附属查询
// _postQueryBody 与完整查询 _lookupCompleteViaBackend 两条路径),
// serviceDown 的 titleKey, 以及 henrikDown 文案在 11 种语言里齐全
// (无回退). MockClient 拦截全部请求, 不发真实请求.
//
// 不覆盖直连模式: 直连下没有后端错误码, 裸 5xx 仍归 server (见
// test/network_test.dart '5xx retries once, then reports server
// error'), 行为不变.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/l10n/localization.dart';
import 'package:valorant_pro_tracker/l10n/strings.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';

const _base = 'https://backend.example.com';

/// 后端模式的 HenrikApi (生产路径: 附属查询与完整查询都走后端).
HenrikApi apiWithBackend(MockClient client) => HenrikApi(
      apiKey: 'unused',
      backendBaseUrl: _base,
      backendToken: 'test-token',
      client: client,
    );

http.Response errBody(int status, String code) => http.Response(
      jsonEncode(
          {'error': code, 'message': 'Henrik API error', 'status': status}),
      status,
      headers: {'content-type': 'application/json'},
    );

Future<HenrikException> accountErr(int status, String code) async {
  final api = apiWithBackend(MockClient((_) async => errBody(status, code)));
  try {
    await api.getAccount('KiasaaToT', 'impig');
    fail('should throw');
  } on HenrikException catch (e) {
    return e;
  }
}

Future<HenrikException> completeErr(int status, String code) async {
  final api = apiWithBackend(MockClient((_) async => errBody(status, code)));
  try {
    await api.lookupComplete('KiasaaToT', 'impig', 'ap');
    fail('should throw');
  } on HenrikException catch (e) {
    return e;
  }
}

void main() {
  group('backend proxy: Henrik-down codes -> serviceDown', () {
    test('502 HENRIK_DOWN (new, backend 1.3.5)', () async {
      final e = await accountErr(502, 'HENRIK_DOWN');
      expect(e.kind, HenrikErrorKind.serviceDown);
      expect(e.statusCode, 502);
      expect(e.message, 'HTTP 502 (HENRIK_DOWN)');
    });

    test('500 HENRIK_ERROR (old backend passthrough)', () async {
      final e = await accountErr(500, 'HENRIK_ERROR');
      expect(e.kind, HenrikErrorKind.serviceDown);
      expect(e.statusCode, 500);
      expect(e.message, 'HTTP 500 (HENRIK_ERROR)');
    });

    test('502 HENRIK_UNREACHABLE (old backend code)', () async {
      final e = await accountErr(502, 'HENRIK_UNREACHABLE');
      expect(e.kind, HenrikErrorKind.serviceDown);
      expect(e.statusCode, 502);
    });

    test('502 UPSTREAM_ERROR (binding path code)', () async {
      final e = await accountErr(502, 'UPSTREAM_ERROR');
      expect(e.kind, HenrikErrorKind.serviceDown);
      expect(e.statusCode, 502);
    });

    test('404 HENRIK_ERROR stays notFound (unchanged)', () async {
      final e = await accountErr(404, 'HENRIK_ERROR');
      expect(e.kind, HenrikErrorKind.notFound);
      expect(e.statusCode, 404);
    });

    test('429 HENRIK_RATE_LIMITED stays rateLimited (unchanged)',
        () async {
      final api = apiWithBackend(MockClient((_) async => http.Response(
            jsonEncode({'error': 'HENRIK_RATE_LIMITED', 'status': 429}),
            429,
            headers: {'retry-after': '30'},
          )));
      try {
        await api.getAccount('KiasaaToT', 'impig');
        fail('should throw');
      } on HenrikException catch (e) {
        expect(e.kind, HenrikErrorKind.rateLimited);
        expect(e.retryAfterSeconds, 30);
      }
    });

    test('500 with an unknown code stays server (unchanged)', () async {
      final e = await accountErr(500, 'SOMETHING_ELSE');
      expect(e.kind, HenrikErrorKind.server);
      expect(e.statusCode, 500);
    });
  });

  group('complete lookup: Henrik-down codes -> serviceDown', () {
    test('502 HENRIK_DOWN (new, backend 1.3.5)', () async {
      final e = await completeErr(502, 'HENRIK_DOWN');
      expect(e.kind, HenrikErrorKind.serviceDown);
      expect(e.statusCode, 502);
      expect(e.message, 'HTTP 502 (HENRIK_DOWN)');
    });

    test('404 PLAYER_NOT_FOUND_IN_REGION stays notFound (unchanged)',
        () async {
      final e = await completeErr(404, 'PLAYER_NOT_FOUND_IN_REGION');
      expect(e.kind, HenrikErrorKind.notFound);
      expect(e.statusCode, 404);
    });

    test('429 HENRIK_RATE_LIMITED stays rateLimited (unchanged)', () async {
      final e = await completeErr(429, 'HENRIK_RATE_LIMITED');
      expect(e.kind, HenrikErrorKind.rateLimited);
      expect(e.statusCode, 429);
    });
  });

  test('serviceDown titleKey is henrikDown', () {
    expect(HenrikErrorKind.serviceDown.titleKey, 'henrikDown');
  });

  test('henrikDown exists in all 11 locales (no fallback)', () {
    for (final code in SupportedLocales.codes) {
      final value = kStrings[code]?['henrikDown'];
      expect(value, isNotNull, reason: 'missing henrikDown in $code');
      expect(value!.trim(), isNotEmpty, reason: 'empty henrikDown in $code');
    }
    expect(kStrings['zh-Hans']!['henrikDown'], '数据服务暂时故障，请稍后再试');
    expect(kStrings['zh-Hant-HK']!['henrikDown'], '數據服務暫時故障，請稍後再試');
    expect(kStrings['zh-TW']!['henrikDown'], '數據服務暫時故障，請稍後再試');
    expect(
        kStrings['en']!['henrikDown'],
        'The data service is temporarily unavailable. '
        'Please try again later.');
  });
}
