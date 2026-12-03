import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valorant_pro_tracker/config.dart';
import 'package:valorant_pro_tracker/services/henrik_api.dart';
import 'package:valorant_pro_tracker/state/app_state.dart';

/// 直连路径的测试辅助: 显式打开开发者测试模式开关, 覆盖直连路径的
/// 网络分类逻辑. 生产代码 (AppState) 从不传该参数, 默认关闭.
HenrikApi apiWith(MockClient client) => HenrikApi(
    apiKey: 'test-key-not-a-real-key',
    directModeEnabled: true,
    client: client);

void main() {
  test('v1.1: timeout is 60s and failed requests retry once', () {
    expect(HenrikApi.requestTimeout, const Duration(seconds: 60));
    expect(HenrikApi.maxAttempts, 2);
  });

  test('v1.2: direct mode is off by default (production build is backend-only)',
      () {
    // 默认编译开关关闭: 正式包里直连路径不可达.
    expect(kDirectModeEnabled, isFalse);
    // AppState 默认构造的客户端同样关闭直连.
    expect(AppState().api.directModeEnabled, isFalse);
  });

  test('v1.2: without backend, lookupComplete is rejected with zero HTTP calls',
      () async {
    var calls = 0;
    final api = HenrikApi(
      apiKey: 'test-key-not-a-real-key',
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      api.lookupComplete('KiasaaToT', 'impig', 'ap'),
      throwsA(isA<HenrikException>()
          .having((e) => e.kind, 'kind', HenrikErrorKind.noKey)),
    );
    expect(calls, 0); // 未配置后端时不发任何请求, 不回落直连
  });

  test('v1.2: without backend, getAccount is rejected with zero HTTP calls',
      () async {
    var calls = 0;
    final api = HenrikApi(
      apiKey: 'test-key-not-a-real-key',
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
    );
    await expectLater(
      api.getAccount('KiasaaToT', 'impig'),
      throwsA(isA<HenrikException>()
          .having((e) => e.kind, 'kind', HenrikErrorKind.noKey)),
    );
    expect(calls, 0);
  });

  test('v1.2: backend complete lookup uses exactly one POST to /query/complete',
      () async {
    var calls = 0;
    final api = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: 'user-jwt-not-a-real-token',
      client: MockClient((req) async {
        calls++;
        expect(req.url.toString(),
            'https://backend.example.com/api/v1/query/complete');
        expect(req.method, 'POST');
        return http.Response(
          jsonEncode({
            'data': {
              'account': {
                'status': 200,
                'data': {
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'puuid': 'test-puuid',
                  'account_level': 523,
                },
              },
              'mmr': null,
              'matches': {'status': 200, 'data': []},
              'mmrUnavailable': true,
            },
            'cached': false,
            'membership': {
              'plan': 'free',
              'queriesUsedToday': 1,
              'queriesRemainingToday': 4,
              'dailyLimit': 5,
            },
          }),
          200,
        );
      }),
    );
    final result = await api.lookupComplete('KiasaaToT', 'impig', 'ap');
    expect(calls, 1); // 一次完整查询只发一次后端请求, 内部调几次 API 由后端定
    expect(result.profile.riotId, 'KiasaaToT#impig');
    expect(result.quota?.remaining, 4);
  });

  test('v1.2: quota 403 on complete lookup maps to rateLimited with FREE_DAILY marker',
      () async {
    final api = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: 't',
      client: MockClient((_) async => http.Response(
          jsonEncode({'error': 'FREE_DAILY_LIMIT_REACHED'}), 403)),
    );
    try {
      await api.lookupComplete('KiasaaToT', 'impig', 'ap');
      fail('should throw');
    } on HenrikException catch (e) {
      expect(e.kind, HenrikErrorKind.rateLimited);
      // 报错信息保留 FREE_DAILY 标记, 供界面区分“次数用完”与普通限流.
      expect(e.message, contains('FREE_DAILY_LIMIT_REACHED'));
    }
  });

  test('v1.2: AppState.searchPlayer refuses without backend (no request sent)',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState();
    await state.load(prefs);
    if (kDefaultBackendUrl.isEmpty) {
      // 未配置后端地址 (且无内置默认): 直接拒绝, lastError 为 noKey.
      final okNoBackend =
          await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
      expect(okNoBackend, isFalse);
      expect(state.lastError?.kind, HenrikErrorKind.noKey);
    } else {
      // 内置了默认后端地址: 后端视为已配置, 未登录时拒绝为未授权.
      final okDefault =
          await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
      expect(okDefault, isFalse);
      expect(state.lastError?.kind, HenrikErrorKind.unauthorized);
    }
    // 配了后端地址但未登录: 拒绝为未授权, 同样不发请求.
    await state.setBackendBaseUrl('https://backend.example.com', prefs);
    final okNoLogin =
        await state.searchPlayer('KiasaaToT#impig', 'ap', prefs);
    expect(okNoLogin, isFalse);
    expect(state.lastError?.kind, HenrikErrorKind.unauthorized);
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

  test('backend proxy mode: account goes through POST /api/v1/query', () async {
    http.Request? seen;
    final api = HenrikApi(
      apiKey: null, // 后端模式不需要本机 Henrik Key
      backendBaseUrl: 'https://backend.example.com/',
      backendToken: 'user-jwt-not-a-real-token',
      client: MockClient((req) async {
        seen = req;
        return http.Response(
          jsonEncode({
            'data': {
              'status': 200,
              'data': {
                'name': 'KiasaaToT',
                'tag': 'impig',
                'puuid': 'test-puuid',
                'account_level': 523,
              }
            }
          }),
          200,
        );
      }),
    );
    expect(api.useBackend, isTrue);
    final p = await api.getAccount('KiasaaToT', 'impig');
    expect(p.riotId, 'KiasaaToT#impig');
    expect(seen?.url.toString(),
        'https://backend.example.com/api/v1/query');
    expect(seen?.method, 'POST');
    final sent = jsonDecode(seen!.body) as Map<String, dynamic>;
    expect(sent['endpoint'], 'account');
    expect(sent['riotName'], 'KiasaaToT');
    expect(seen?.headers['authorization'], 'Bearer user-jwt-not-a-real-token');
    expect(api.lastDiag?.statusCode, 200);
  });

  test('backend proxy mode: quota 403 maps to rateLimited, no token is unauthorized', () async {
    final quota = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: 't',
      client: MockClient((_) async => http.Response(
          jsonEncode({'error': 'FREE_DAILY_QUOTA_EXCEEDED'}), 403)),
    );
    await expectLater(
      quota.getAccount('KiasaaToT', 'impig'),
      throwsA(isA<HenrikException>().having(
          (e) => e.kind, 'kind', HenrikErrorKind.rateLimited)),
    );
    final noToken = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: null,
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    await expectLater(
      noToken.getAccount('KiasaaToT', 'impig'),
      throwsA(isA<HenrikException>().having(
          (e) => e.kind, 'kind', HenrikErrorKind.unauthorized)),
    );
  });

  test('backend complete lookup: one POST returns profile+matches+quota', () async {
    http.Request? seen;
    final api = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: 'user-jwt-not-a-real-token',
      client: MockClient((req) async {
        seen = req;
        return http.Response(
          jsonEncode({
            'data': {
              'account': {
                'status': 200,
                'data': {
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'puuid': 'test-puuid',
                  'account_level': 523,
                },
              },
              'mmr': {
                'status': 200,
                'data': {'currenttier': 21, 'ranking_in_tier': 50},
              },
              'matches': {
                'status': 200,
                'data': [
                  {
                    'metadata': {
                      'matchid': 'm1',
                      'map': 'Ascent',
                      'mode': 'Competitive',
                      'game_start': 1700000000,
                      'game_length': 2400000,
                    },
                    'teams': {
                      'red': {'rounds_won': 13},
                      'blue': {'rounds_won': 9},
                    },
                    'players': {
                      'all_players': [
                        {
                          'name': 'KiasaaToT',
                          'tag': 'impig',
                          'character': 'Jett',
                          'team': 'Red',
                          'stats': {
                            'kills': 20,
                            'deaths': 10,
                            'assists': 5,
                            'score': 5200,
                          },
                        },
                      ],
                    },
                  },
                ],
              },
              'mmrUnavailable': false,
            },
            'cached': false,
            'membership': {
              'plan': 'free',
              'queriesUsedToday': 1,
              'queriesRemainingToday': 4,
              'dailyLimit': 5,
            },
          }),
          200,
        );
      }),
    );
    final result = await api.lookupComplete('KiasaaToT', 'impig', 'ap');
    expect(result.profile.riotId, 'KiasaaToT#impig');
    expect(result.matches.length, 1);
    expect(result.matches.first.matchId, 'm1');
    expect(result.cached, isFalse);
    expect(result.quota?.remaining, 4);
    expect(result.quota?.total, 5);
    expect(seen?.url.toString(),
        'https://backend.example.com/api/v1/query/complete');
    final sent = jsonDecode(seen!.body) as Map<String, dynamic>;
    expect(sent['riotName'], 'KiasaaToT');
    expect(sent['refresh'], isFalse);
  });

  test('backend complete lookup refresh=true asks for the cached result', () async {
    http.Request? seen;
    final api = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: 't',
      client: MockClient((req) async {
        seen = req;
        return http.Response(
          jsonEncode({
            'data': {
              'account': {
                'status': 200,
                'data': {
                  'name': 'KiasaaToT',
                  'tag': 'impig',
                  'puuid': 'test-puuid',
                  'account_level': 523,
                },
              },
              'mmr': null,
              'matches': {'status': 200, 'data': []},
              'mmrUnavailable': true,
            },
            'cached': true,
            'membership': {
              'plan': 'free',
              'queriesUsedToday': 1,
              'queriesRemainingToday': 4,
              'dailyLimit': 5,
            },
          }),
          200,
        );
      }),
    );
    final result =
        await api.lookupComplete('KiasaaToT', 'impig', 'ap', refresh: true);
    expect(result.cached, isTrue);
    expect(result.matches, isEmpty);
    final sent = jsonDecode(seen!.body) as Map<String, dynamic>;
    expect(sent['refresh'], isTrue);
  });

  test('backend complete lookup quota 403 maps to rateLimited', () async {
    final api = HenrikApi(
      apiKey: null,
      backendBaseUrl: 'https://backend.example.com',
      backendToken: 't',
      client: MockClient((_) async => http.Response(
          jsonEncode({'error': 'FREE_DAILY_LIMIT_REACHED'}), 403)),
    );
    await expectLater(
      api.lookupComplete('KiasaaToT', 'impig', 'ap'),
      throwsA(isA<HenrikException>().having(
          (e) => e.kind, 'kind', HenrikErrorKind.rateLimited)),
    );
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
