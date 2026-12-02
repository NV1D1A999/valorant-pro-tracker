import 'strings.dart';

/// 11 种语言 (三种中文独立, 不共用、不转换).
class SupportedLocales {
  static const List<(String code, String label, String nativeLabel)> all = [
    ('zh-Hans', '简体中文', '简体中文'),
    ('zh-Hant-HK', '繁體中文（香港）', '繁體中文'),
    ('zh-TW', '繁體中文（台灣）', '繁體中文'),
    ('en', 'English', 'English'),
    ('ja', '日本語', '日本語'),
    ('ko', '한국어', '한국어'),
    ('es', 'Español', 'Español'),
    ('pt', 'Português', 'Português'),
    ('fr', 'Français', 'Français'),
    ('de', 'Deutsch', 'Deutsch'),
    ('ru', 'Русский', 'Русский'),
  ];

  static const List<String> codes = [
    'zh-Hans', 'zh-Hant-HK', 'zh-TW', 'en', 'ja', 'ko', 'es', 'pt', 'fr', 'de', 'ru',
  ];

  /// 系统语言 -> 应用语言 (首次启动自动识别; 用户手动选择后优先保留).
  static String fromSystem(String languageCode, String? countryCode) {
    final lc = languageCode.toLowerCase();
    final cc = (countryCode ?? '').toUpperCase();
    if (lc == 'zh') {
      if (cc == 'TW') return 'zh-TW';
      if (cc == 'HK' || cc == 'MO') return 'zh-Hant-HK';
      return 'zh-Hans';
    }
    if (codes.contains(lc)) return lc;
    return 'en';
  }

  /// Henrik content 接口的 locale 参数 (特工/地图/段位名称以官方译名为准).
  static String henrikLocale(String code) {
    switch (code) {
      case 'zh-Hans':
        return 'zh-CN';
      case 'zh-Hant-HK':
        return 'zh-TW'; // Henrik 无 zh-HK, 官方内容以 zh-TW 为准, 界面文案仍用香港繁体
      case 'zh-TW':
        return 'zh-TW';
      case 'ja':
        return 'ja-JP';
      case 'ko':
        return 'ko-KR';
      case 'es':
        return 'es-ES';
      case 'pt':
        return 'pt-BR';
      case 'fr':
        return 'fr-FR';
      case 'de':
        return 'de-DE';
      case 'ru':
        return 'ru-RU';
      default:
        return 'en-US';
    }
  }
}

/// t('search') —— 缺失时回退英文, 再回退 key 本身.
String tr(String locale, String key, {Map<String, String>? params}) {
  final table = kStrings[locale] ?? kStrings['en']!;
  var value = table[key] ?? kStrings['en']![key] ?? key;
  if (params != null) {
    params.forEach((k, v) => value = value.replaceAll('{$k}', v));
  }
  return value;
}
