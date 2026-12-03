// 本機代理端口自動探測 (v1.4.4, v1.4.5 啟動並行探測) —— 僅作備援,
// 絕非首選.
//
// 背景 (已驗證, 勿再誤判): Clash VPN (TUN) 模式本身並不會設定
// Android 系統 HTTP 代理, 它在 IP 層攔截流量; 但系統代理仍可能
// 由 OS / Wi-Fi 設定或代理 App 提供, 實測本機上 ProxySelector
// 確實回了可用的代理 (TRACKER 1.4.3 在該手機上能查), 所以系統
// 代理做法本身沒有壞, 仍是 auto 模式的首選. 只有 ProxySelector
// 回空 (本機沒有系統代理) 時, 才探測本機常用代理端口: 直連
// onrender.com 會因本地 DNS 污染失敗, 經本機代理才能通.
// Chrome 能通是因為它的流量走 TUN 介面, 不是因為有系統代理.
// v1.4.5: 系統代理也可能「讀得到、連不上」(如 127.84.9.12:41825
// EPERM), 所以啟動時也並行探測本機端口先快取起來 (見 detectAndApply
// 的 probeEvenWithSystemProxy), 供代理失敗時的備援鏈用.
//
// 驗證標準: HTTP 200 且 body 同時含 '"ok":true' 與
// 'valorant-pro-tracker-backend' (後端健康 JSON 的特徵), 隨便一個
// 本機服務回 200 其它內容不算數. 探測全程 best-effort, 絕不拋錯.
//
// 持久化: 探到的端口只存 probedPort (SharedPreferences,
// key 見 ProxyConfig.keyProbedPort), 下次啟動直接復用 (fast path),
// 背景再重驗一次; 重驗失敗就清除, 再全量探測.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'proxy_client.dart';
import 'proxy_probe_platform.dart' as platform;

/// 單一端口探測函數: 經 PROXY 127.0.0.1:port GET healthUrl,
// 成功回傳 port, 否則 null. 測試可注入假實作.
typedef ProxyProbeAttempt = Future<int?> Function(int port, Uri healthUrl);

class ProxyProbe {
  /// 候選端口 (按常見程度排序): Clash/Mihomo 預設 7890,
  /// Clash Verge / 其它客戶端常用端口, 以及通用 1080/8080/8888.
  static const List<int> candidatePorts = [
    7890,
    7891,
    7897,
    10809,
    1080,
    8080,
    8888,
    7893,
  ];

  /// 單次嘗試超時 (連接 + 讀 body 各不超過此值, 見 io 實作).
  static const Duration perAttemptTimeout = Duration(seconds: 2);

  /// 全量探測總預算: 候選並行跑, 正常 2 秒內收斂; 超過預算直接放棄.
  static const Duration overallBudget = Duration(seconds: 10);

  /// 後端健康回應的認證特徵: 必須同時出現, 缺一不可.
  static bool isHealthBody(String body) =>
      body.contains('"ok":true') &&
      body.contains('valorant-pro-tracker-backend');

  /// 並行探測全部候選端口, 按候選順序取第一個成功者; 全部失敗回 null.
  /// 絕不拋錯 (嘗試函數拋錯也視為該端口失敗); 超過 overallBudget
  /// 直接回 null, 不等未完成的嘗試.
  static Future<int?> probe(
    Uri healthUrl, {
    List<int>? ports,
    ProxyProbeAttempt? attempt,
  }) async {
    if (kIsWeb) return null;
    final fn = attempt ?? platform.tryPortViaProxy;
    final list = ports ?? candidatePorts;
    List<int?> results;
    try {
      results = await Future.wait(
        list.map((port) => fn(port, healthUrl)),
      ).timeout(overallBudget, onTimeout: () => <int?>[]);
    } catch (_) {
      return null;
    }
    for (var i = 0; i < list.length; i++) {
      if (i < results.length && results[i] != null) return results[i];
    }
    return null;
  }

  /// 探測並寫入 config + 持久化 (啟動與設定頁「重新探測」共用):
  /// - 僅 auto 模式、已啟用時才探測; 否則不動.
  /// - 預設 (probeEvenWithSystemProxy=false): 有系統代理時不探測
  ///   (系統代理就是首選, 探測只是無系統代理時的備援).
  /// - v1.4.5: probeEvenWithSystemProxy=true 時, 有系統代理也探測
  ///   —— 系統代理可能讀得到、連不上 (如 127.84.9.12:41825 EPERM),
  ///   備援鏈需要已探測端口先快取好; 啟動時與系統代理讀取並行跑.
  /// - 已有持久化端口時先單獨重驗: 成功就保留 (fast path);
  ///   失敗則清除已存端口, 再全量探測.
  /// - 全量探測成功寫入 config.probedPort 並持久化; 失敗則保持無端口.
  /// 全程絕不拋錯. 成功時回傳端口, 否則回 null.
  static Future<int?> detectAndApply(
    ProxyConfig config,
    Uri healthUrl,
    SharedPreferences prefs, {
    ProxyProbeAttempt? attempt,
    bool probeEvenWithSystemProxy = false,
  }) async {
    try {
      if (kIsWeb) return null;
      if (!config.enabled || config.mode != ProxyMode.auto) return null;
      if (!probeEvenWithSystemProxy &&
          config.systemHost != null &&
          config.systemPort != null) {
        return null;
      }
      final stored = config.probedPort;
      if (stored != null) {
        final ok = await _tryOne(stored, healthUrl, attempt);
        if (ok != null) return stored;
        // 已存端口失效: 清除 (記憶體 + 持久化), 再全量探測.
        config.probedPort = null;
        await prefs.remove(ProxyConfig.keyProbedPort);
      }
      final found = await probe(healthUrl, attempt: attempt);
      if (found != null) {
        config.probedPort = found;
        await prefs.setInt(ProxyConfig.keyProbedPort, found);
        return found;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 單一端口重驗 (內部用): 不用 .timeout(..., onTimeout: () => null),
  /// 因為 onTimeout 回 null 會在 Future 的具體化型別參數為 int
  /// (如測試注入的閉包回 Future<int>) 時拋型別錯; 改用無 onTimeout
  /// 的 .timeout, 超時拋 TimeoutException, 在此接住回 null.
  static Future<int?> _tryOne(
    int port,
    Uri healthUrl,
    ProxyProbeAttempt? attempt,
  ) async {
    try {
      final fn = attempt ?? platform.tryPortViaProxy;
      return await fn(port, healthUrl).timeout(perAttemptTimeout);
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
