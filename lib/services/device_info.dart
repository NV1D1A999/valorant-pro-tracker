// 设备标识 (v1.4, 契约 API_CONTRACT_EMAIL_AUTH.md §1.3).
//
// 登录/注册/刷新时客户端传三个设备头:
//   X-Device-Id   设备端生成的稳定 UUID, 首次生成后存本地 (卸载重装会变, 属正常情况)
//   X-Device-Name 如 "OPPO Reno9 Pro" (取不到型号时只传系统名, 不编造)
//   X-Device-Type android | ios | web | windows | macos | linux
// 设备名只用于设备管理页展示, 不做任何身份判定.

import 'dart:math';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kDeviceIdPrefsKey = 'device_id';

/// 生成 UUID v4 (仅用 crypto 随机数, 不依赖 uuid 包).
String generateDeviceId() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// 设备类型 (与后端 device_type 约定一致).
String deviceTypeForPlatform() {
  if (kIsWeb) return 'web';
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return 'android';
    case TargetPlatform.iOS:
      return 'ios';
    case TargetPlatform.windows:
      return 'windows';
    case TargetPlatform.macOS:
      return 'macos';
    case TargetPlatform.linux:
      return 'linux';
    case TargetPlatform.fuchsia:
      return 'unknown';
  }
}

/// 取设备型号名 (device_info_plus; 取不到时回退到系统名, 不编造具体型号).
Future<String> resolveDeviceName() async {
  try {
    final info = DeviceInfoPlugin();
    if (kIsWeb) {
      final web = await info.webBrowserInfo;
      return web.browserName.name;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        final a = await info.androidInfo;
        final brand = a.brand.trim();
        final model = a.model.trim();
        if (model.isEmpty) return 'Android';
        if (brand.isEmpty) return model;
        // 品牌已含在型号里时不重复 (如 "OPPO Reno9 Pro").
        if (model.toLowerCase().startsWith(brand.toLowerCase())) {
          return model;
        }
        return '$brand $model';
      case TargetPlatform.iOS:
        final i = await info.iosInfo;
        final name = i.name.trim();
        return name.isNotEmpty ? name : 'iPhone';
      case TargetPlatform.windows:
        final w = await info.windowsInfo;
        return w.computerName.trim().isNotEmpty
            ? w.computerName
            : 'Windows';
      case TargetPlatform.macOS:
        final m = await info.macOsInfo;
        return m.computerName.trim().isNotEmpty ? m.computerName : 'Mac';
      case TargetPlatform.linux:
        final l = await info.linuxInfo;
        return l.prettyName.trim().isNotEmpty ? l.prettyName : 'Linux';
      case TargetPlatform.fuchsia:
        return 'Fuchsia';
    }
  } catch (_) {
    // 取不到不阻塞登录: 回退到平台名.
  }
  return defaultTargetPlatform.name;
}

/// 纯函数: 组装设备头 (便于单元测试, 不依赖平台通道).
Map<String, String> deviceHeadersFor({
  required String deviceId,
  required String deviceName,
  required String deviceType,
}) =>
    {
      'X-Device-Id': deviceId,
      'X-Device-Name': deviceName,
      'X-Device-Type': deviceType,
    };

/// 设备标识持有者: 首次生成稳定 UUID 后存本地, 以后一直复用.
class DeviceInfo {
  final SharedPreferences prefs;
  DeviceInfo(this.prefs);

  /// 稳定设备 ID (首次生成后持久化).
  Future<String> ensureDeviceId() async {
    final saved = prefs.getString(kDeviceIdPrefsKey);
    if (saved != null && saved.trim().isNotEmpty) return saved;
    final id = generateDeviceId();
    await prefs.setString(kDeviceIdPrefsKey, id);
    return id;
  }

  /// 登录/注册时随请求带的设备头.
  Future<Map<String, String>> headers() async {
    final id = await ensureDeviceId();
    final name = await resolveDeviceName();
    return deviceHeadersFor(
      deviceId: id,
      deviceName: name,
      deviceType: deviceTypeForPlatform(),
    );
  }

  /// 设备类型 (同步, 不走平台通道).
  String get type => deviceTypeForPlatform();
}

/// 供测试与日志脱敏: 设备 ID 只展示首尾, 不完整打印.
String maskDeviceId(String id) {
  if (id.length <= 8) return '****';
  return '${id.substring(0, 4)}…${id.substring(id.length - 4)}';
}
