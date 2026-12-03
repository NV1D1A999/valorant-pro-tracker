import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

HenrikApi apiWith(MockClient client) =>
    HenrikApi(apiKey: 'test-key-not-a-real-key', client: client);

void main() {
  test('v1.1: timeout is 60s and failed requests retry once', () {
    expect(HenrikApi.requestTimeout, const Duration(seconds: 60));
    expect(HenrikApi.maxAttempts, 2);
  });

  test('timeout is classified and retried once', () async {
    var calls = 0;
    final api = apiWith(MockClient((_) async {
      calls++;
      throw TimeoutException('timed out', const Duration(seconds: 60));
    }));
    await expectLater(
      api.getAccount('KiasaaToT', 'impig'),
      throwsA(isA<HenrikException>().having(
          (e) => e.kind, 'kind', HenrikErrorKind.timeout)),
    );
    expect(calls, 2); // 首次 + 自动重试一次
    expect(api.lastDiag?.kind, HenrikErrorKind.timeout);
    expect(api.lastDiag?.attempts, 2);
    expect(api.lastDiag?.durationMs, isNotNull);
  });

  test('DNS failure is classified as dns (not generic network)', () async {
    final api = apiWith(MockClient((_) async {
      throw http.ClientException(
          "Failed host lookup: 'api.henrikdev.xyz'");
    }));
    try {
      await api.getAccount('KiasaaToT', 'impig');
      fail('should throw');
    } on HenrikException catch (e) {
      expect(e.kind, HenrikErrorKind.dns);
      expect(e.attempts, 2);
    }
    expect(api.lastDiag?.kind, HenrikErrorKind.dns);
  });

  test('connection refused / TLS failure is classified as tls', () async {
    for (final msg in [
      'Connection refused',
      'Handshake error in client (OS Error: CERTIFICATE_VERIFY_FAILED)',
    ]) {
      final api = apiWith(MockClient((_) async {
        throw http.ClientException(msg);
      }));
      try {
        await api.getAccount('KiasaaToT', 'impig');
        fail('should throw');
      } on HenrikException catch (e) {
        expect(e.kind, HenrikErrorKind.tls, reason: msg);
      }
    }
  });

  test('HTTP statuses are distinguished: 401 / 403 / 404 / 429', () async {
    Future<HenrikException> errFor(int status,
        {Map<String, String>? headers}) async {
      final api = apiWith(MockClient(
          (_) async => http.Response('', status, headers: headers ?? {})));
      try {
        await api.getAccount('KiasaaToT', 'impig');
        fail('should throw');
      } on HenrikException catch (e) {
        return e;
      }
    }

    expect((await errFor(401)).kind, HenrikErrorKind.unauthorized);
    final forbidden = await errFor(403);
    expect(forbidden.kind, HenrikErrorKind.forbidden);
    expect(forbidden.statusCode, 403);
    expect((await errFor(404)).kind, HenrikErrorKind.notFound);
    final limited = await errFor(429, headers: {'retry-after': '42'});
    expect(limited.kind, HenrikErrorKind.rateLimited);
    expect(limited.retryAfterSeconds, 42);
    // 401/403/404/429 不重试: 各只发一次请求 (用调用计数验证 403).
    var calls = 0;
    final api = apiWith(MockClient((_) async {
      calls++;
      return http.Response('', 403);
    }));
    try {
      await api.getAccount('KiasaaToT', 'impig');
    } on HenrikException {
      // expected
    }
    expect(calls, 1);
  });

  test('5xx retries once, then reports server error', () async {
    var calls = 0;
    final api = apiWith(MockClient((_) async {
      calls++;
      return http.Response('', 502);
    }));
    try {
      await api.getAccount('KiasaaToT', 'impig');
      fail('should throw');
    } on HenrikException catch (e) {
      expect(e.kind, HenrikErrorKind.server);
      expect(e.statusCode, 502);
    }
    expect(calls, 2);
  });

  test('success records a diagnostic with duration and attempts', () async {
    final api = apiWith(MockClient((_) async => http.Response(
          jsonEncode({
            'status': 200,
            'data': {
              'name': 'KiasaaToT',
              'tag': 'impig',
              'puuid': 'test-puuid',
              'account_level': 523,
            }
          }),
          200,
        )));
    final p = await api.getAccount('KiasaaToT', 'impig');
    expect(p.riotId, 'KiasaaToT#impig');
    expect(api.lastDiag?.kind, isNull);
    expect(api.lastDiag?.statusCode, 200);
    expect(api.lastDiag?.attempts, 1);
    expect(api.lastDiag?.durationMs, greaterThanOrEqualTo(0));
  });

  test('netDiagText shows kind, duration and attempts', () {
    final state = AppState();
    expect(state.netDiagText(), isNotEmpty); // 无记录时显示“暂无请求记录”
    state.lastNetDiag = const NetworkDiag(
      endpoint: 'GET /v1/account',
      durationMs: 60123,
      attempts: 2,
      kind: HenrikErrorKind.timeout,
    );
    final text = state.netDiagText();
    expect(text, contains('请求超时'));
    expect(text, contains('60123'));
    expect(text, contains('2'));
    state.lastNetDiag = const NetworkDiag(
      endpoint: 'GET /v1/account',
      durationMs: 1234,
      attempts: 1,
      statusCode: 200,
    );
    expect(state.netDiagText(), contains('1234'));
  });
}
