// 游戏术语本地化 (2.0.6): 特工 / 地图 / 模式 / 武器 / 段位名称.
//
// 数据来源: valorant-api.com (agents / maps / gamemodes / weapons /
// competitivetiers, locale zh-TW), 2026-12-05 拉取, 存档于
// ~/workspace/goals/valorant-pro-tracker-app/files/game-terms-zh-tw.json.
// 2026-12-06 新规则 (2.1.2, 取代旧 2.0.6 规则中地图/武器部分):
// 地图名与武器名跟随 App 语言 —— 简体中文用国服名
// (如 Bind 是源工重镇不是劫境之地, Vandal 是狂徒不是暴徒),
// 繁体中文 (zh-Hant-HK / zh-TW) 用港服名
// (Bind 是劫境之地, Vandal 是暴徒).
// 简体国服名来源: game-terms-zh-cn-crosscheck.json (以港服名为键对照);
// 港服名来源: game-terms-zh-tw.json (valorant-api.com, zh-TW).
// 特工 / 段位 / 模式名不受新规则影响, 仍按旧规则:
// 特工与段位一律以港服名为准 (如 Reyna 是蕾娜不是芮娜,
// Platinum 是白金不是铂金); 简体中文 = 港服名只转简体字,
// 名字选择与编号样式保持港服原样
// (阿拉伯数字: 神话1 / 白金2 / 钻石3, 绝不用神话一/铂金一).
// 繁体中文 (zh-Hant-HK / zh-TW) 直接用港服名.
// 其它语言 (en/ja/ko/…) 目前一律回传英文原名; 以后可按同一
// valorant-api 来源补表, 查表结构已预留 (localize* 按 locale 分表).
//
// 排位列队名 (Unrated / Competitive / Premier / Custom) 不在
// valorant-api 的 gamemodes 表里, 译名以 Riot 官方繁中 patch notes 为准:
// - Unrated 一般對戰 / Competitive 競技對戰 / Custom 自訂對戰:
//   https://playvalorant.com/zh-tw/news/game-updates/te-zhan-ying-hao-1-14-b-nben-gengxin-g-nggao/
//   (「在10場一般對戰中獲勝」) 與
//   https://playvalorant.com/zh-tw/news/game-updates/valorant-patch-notes-12-10/
//   (「競技、一般、超速衝點、Premier、自訂對戰」) 及
//   https://playvalorant.com/zh-tw/news/game-updates/valorant-patch-notes-12-00/
//   (「競技對戰」「自訂對戰」).
// - Premier 在官方繁中文本中保留英文不翻譯 (以上三篇皆寫 Premier;
//   另見官方 IG @valoranttw「Premier第四章即將上場」), 故此處亦不翻譯,
//   切勿自行譯作「超級聯賽」.
//
// 注意: 玩家名字 (Riot ID) 绝不经过本文件查表, 永远原样显示.
// 图片资源 (特工头像/地图缩略图) 的查表 key 也保持英文, 只本地化显示文本.

class GameTerms {
  /// 简体中文 (香港名, 简体字).
  static bool isHans(String locale) => locale == 'zh-Hans';

  /// 繁體中文 (香港 / 台灣名, 繁體字).
  static bool isHant(String locale) =>
      locale == 'zh-Hant-HK' ||
      locale == 'zh-TW' ||
      locale.startsWith('zh-Hant');

  static String _lookup(Map<String, String> table, String en) {
    final v = table[en];
    if (v != null) return v;
    // 防御: 上游偶尔大小写不同 (如 "deathmatch"), 精确匹配失败时
    // 再做一次忽略大小写的匹配; 仍找不到就原样返回英文, 绝不留空.
    final lower = en.toLowerCase();
    for (final e in table.entries) {
      if (e.key.toLowerCase() == lower) return e.value;
    }
    return en;
  }

  static String localizeAgent(String en, String locale) {
    if (isHans(locale)) return _lookup(_agentsHans, en);
    if (isHant(locale)) return _lookup(_agentsHant, en);
    return en;
  }

  static String localizeMap(String en, String locale) {
    if (isHans(locale)) return _lookup(_mapsHans, en);
    if (isHant(locale)) return _lookup(_mapsHant, en);
    return en;
  }

  /// 模式名: gamemode 名与排位列队名 (Unrated / Competitive /
  /// Premier / Custom) 合并查表, 两者键名不冲突.
  static String localizeMode(String en, String locale) {
    if (isHans(locale)) return _lookup(_modesHans, en);
    if (isHant(locale)) return _lookup(_modesHant, en);
    return en;
  }

  static String localizeWeapon(String en, String locale) {
    if (isHans(locale)) return _lookup(_weaponsHans, en);
    if (isHant(locale)) return _lookup(_weaponsHant, en);
    return en;
  }

  /// 武器规范 id (2.1.2): 任何写法 (英文 id / 简体国服名 / 繁体港服名 /
  /// valorant-api UUID, 大小写不敏感) 都归一到英文 id (如 "Vandal").
  /// 暴徒 (港服) 与狂徒 (国服) 是同一武器, 都归一到 Vandal,
  /// 绝不能因名字不同变成两把武器. 未知名字原样返回 (不丢数据,
  /// 调用方按英文原名显示).
  static String canonicalWeaponId(String? raw) {
    if (raw == null) return '';
    final t = raw.trim();
    if (t.isEmpty) return '';
    final byUuid = _weaponUuidToId[t.toLowerCase()];
    if (byUuid != null) return byUuid;
    for (final e in _weaponsHant.entries) {
      if (e.key.toLowerCase() == t.toLowerCase()) return e.key;
    }
    for (final e in _weaponsHans.entries) {
      if (e.value == t) return e.key;
    }
    for (final e in _weaponsHant.entries) {
      if (e.value == t) return e.key;
    }
    return t;
  }

  /// valorant-api.com /v1/weapons (2026-12-06 实测) 的武器 UUID
  /// -> 英文 id. Henrik 的 damage_weapon_id 即此 UUID.
  static const Map<String, String> _weaponUuidToId = {
    '63e6c2b6-4a8e-869c-3d4c-e38355226584': 'Odin',
    '55d8a0f4-4274-ca67-fe2c-06ab45efdf58': 'Ares',
    '9c82e19d-4575-0200-1a81-3eacf00cf872': 'Vandal',
    '8db0a1bf-4a50-832a-4566-faaaa6d250ca': 'Warden',
    'ae3de142-4d85-2547-dd26-4e90bed35cf7': 'Bulldog',
    'ee8e8d15-496b-07ac-e5f6-8fae5d4c7b1a': 'Phantom',
    'ec845bf4-4f79-ddda-a3da-0db3774b2794': 'Judge',
    '910be174-449b-c412-ab22-d0873436b21b': 'Bucky',
    '44d4e95c-4157-0037-81b2-17841bf2e8e3': 'Frenzy',
    '29a0cfab-485b-f5d5-779a-b59f85e204a8': 'Classic',
    '410b2e0b-4ceb-1321-1727-20858f7f3477': 'Bandit',
    '1baa85b4-4c70-1284-64bb-6481dfc3bb4e': 'Ghost',
    'e336c6b8-418d-9340-d77f-7a9e4cfe0702': 'Sheriff',
    '42da8ccc-40d5-affc-beec-15aa47b42eda': 'Shorty',
    'a03b24d3-4319-996d-0f8c-94bbfba1dfc7': 'Operator',
    '4ade7faa-4cf1-8376-95ef-39884480959b': 'Guardian',
    '5f0aaf7a-4289-3998-d5ff-eb9a5cf7ef5c': 'Outlaw',
    'c4883e50-4494-202c-3ec3-6b8a9284f00b': 'Marshal',
    '462080d1-4035-2937-7c09-27aa2a5c27a7': 'Spectre',
    'f7e1b454-4ad4-1063-ec0a-159e56b58941': 'Stinger',
    '2f59173c-4bed-b6c3-2191-dea9b58be9c7': 'Melee',
  };

  /// 武器 displayIcon (valorant-api.com, 与上表同源, 2026-12-06 实测).
  /// 按规范英文 id 查; 未命中返回 null (调用方回退占位, 不显示错图).
  static String? weaponIconUrl(String canonicalId) =>
      _weaponIcons[canonicalId];

  static const Map<String, String> _weaponIcons = {
    'Odin': 'https://media.valorant-api.com/weapons/63e6c2b6-4a8e-869c-3d4c-e38355226584/displayicon.png',
    'Ares': 'https://media.valorant-api.com/weapons/55d8a0f4-4274-ca67-fe2c-06ab45efdf58/displayicon.png',
    'Vandal': 'https://media.valorant-api.com/weapons/9c82e19d-4575-0200-1a81-3eacf00cf872/displayicon.png',
    'Warden': 'https://media.valorant-api.com/weapons/8db0a1bf-4a50-832a-4566-faaaa6d250ca/displayicon.png',
    'Bulldog': 'https://media.valorant-api.com/weapons/ae3de142-4d85-2547-dd26-4e90bed35cf7/displayicon.png',
    'Phantom': 'https://media.valorant-api.com/weapons/ee8e8d15-496b-07ac-e5f6-8fae5d4c7b1a/displayicon.png',
    'Judge': 'https://media.valorant-api.com/weapons/ec845bf4-4f79-ddda-a3da-0db3774b2794/displayicon.png',
    'Bucky': 'https://media.valorant-api.com/weapons/910be174-449b-c412-ab22-d0873436b21b/displayicon.png',
    'Frenzy': 'https://media.valorant-api.com/weapons/44d4e95c-4157-0037-81b2-17841bf2e8e3/displayicon.png',
    'Classic': 'https://media.valorant-api.com/weapons/29a0cfab-485b-f5d5-779a-b59f85e204a8/displayicon.png',
    'Bandit': 'https://media.valorant-api.com/weapons/410b2e0b-4ceb-1321-1727-20858f7f3477/displayicon.png',
    'Ghost': 'https://media.valorant-api.com/weapons/1baa85b4-4c70-1284-64bb-6481dfc3bb4e/displayicon.png',
    'Sheriff': 'https://media.valorant-api.com/weapons/e336c6b8-418d-9340-d77f-7a9e4cfe0702/displayicon.png',
    'Shorty': 'https://media.valorant-api.com/weapons/42da8ccc-40d5-affc-beec-15aa47b42eda/displayicon.png',
    'Operator': 'https://media.valorant-api.com/weapons/a03b24d3-4319-996d-0f8c-94bbfba1dfc7/displayicon.png',
    'Guardian': 'https://media.valorant-api.com/weapons/4ade7faa-4cf1-8376-95ef-39884480959b/displayicon.png',
    'Outlaw': 'https://media.valorant-api.com/weapons/5f0aaf7a-4289-3998-d5ff-eb9a5cf7ef5c/displayicon.png',
    'Marshal': 'https://media.valorant-api.com/weapons/c4883e50-4494-202c-3ec3-6b8a9284f00b/displayicon.png',
    'Spectre': 'https://media.valorant-api.com/weapons/462080d1-4035-2937-7c09-27aa2a5c27a7/displayicon.png',
    'Stinger': 'https://media.valorant-api.com/weapons/f7e1b454-4ad4-1063-ec0a-159e56b58941/displayicon.png',
    'Melee': 'https://media.valorant-api.com/weapons/2f59173c-4bed-b6c3-2191-dea9b58be9c7/displayicon.png',
  };

  /// 段位本地化: 優先用 tier id (0-27); 沒有 id 時用英文段位名
  /// 反查 (如 Henrik currenttierpatched 給的 "Immortal 3");
  /// 都沒有時返回 null, 調用方按原有邏輯顯示「暫無數據」/「未定級」.
  /// 英文環境與其它語言目前一律回傳英文段位名 (首字母大寫的
  /// "Immortal 1" 形式, 與 models.dart 舊表一致, 不是 API 原始
  /// 全大寫 "IMMORTAL 1"). tier 27 輻能戰魂沒有數字,
  /// tier 0 為牌階未定.
  static String? localizeRank({
    int? tier,
    String? englishName,
    required String locale,
  }) {
    var id = tier;
    if (id == null && englishName != null) {
      id = _tierIdByEnglishName(englishName);
    }
    if (id == null || id < 0 || id >= _tiersEn.length) return null;
    if (isHans(locale)) return _tiersHans[id];
    if (isHant(locale)) return _tiersHant[id];
    return _titleCase(_tiersEn[id]);
  }

  /// "IMMORTAL 1" -> "Immortal 1"; "RADIANT" -> "Radiant".
  static String _titleCase(String s) {
    return s.split(' ').map((w) {
      if (w.isEmpty) return w;
      final lower = w.toLowerCase();
      return lower[0].toUpperCase() + lower.substring(1);
    }).join(' ');
  }

  static int? _tierIdByEnglishName(String name) {
    final lower = name.trim().toLowerCase();
    for (var i = 0; i < _tiersEn.length; i++) {
      if (_tiersEn[i].toLowerCase() == lower) return i;
    }
    return null;
  }

  static const Map<String, String> _agentsHant =
  {
    'Astra': '亞星卓',
    'Breach': '叛奇',
    'Brimstone': '布史東',
    'Chamber': '錢博爾',
    'Clove': '珂樂芙',
    'Cypher': '瑟符',
    'Deadlock': '蒂羅',
    'Fade': '菲德',
    'Gekko': '蓋克',
    'Harbor': '哈泊',
    'Hush': '靜',
    'Iso': '離索',
    'Jett': '婕提',
    'KAY/O': 'KAY/O',
    'Killjoy': '愷宙',
    'Miks': '米克什',
    'Neon': '妮虹',
    'Omen': '歐門',
    'Phoenix': '菲尼克斯',
    'Raze': '芮茲',
    'Reyna': '蕾娜',
    'Sage': '聖祈',
    'Skye': '絲凱',
    'Sova': '蘇法',
    'Tejo': '戴侯',
    'Veto': '維托',
    'Viper': '薇蝮',
    'Vyse': '薇絲',
    'Waylay': '維蕾',
    'Yoru': '夜戮',
  };

  static const Map<String, String> _agentsHans =
  {
    'Astra': '亚星卓',
    'Breach': '叛奇',
    'Brimstone': '布史东',
    'Chamber': '钱博尔',
    'Clove': '珂乐芙',
    'Cypher': '瑟符',
    'Deadlock': '蒂罗',
    'Fade': '菲德',
    'Gekko': '盖克',
    'Harbor': '哈泊',
    'Hush': '静',
    'Iso': '离索',
    'Jett': '婕提',
    'KAY/O': 'KAY/O',
    'Killjoy': '恺宙',
    'Miks': '米克什',
    'Neon': '妮虹',
    'Omen': '欧门',
    'Phoenix': '菲尼克斯',
    'Raze': '芮兹',
    'Reyna': '蕾娜',
    'Sage': '圣祈',
    'Skye': '丝凯',
    'Sova': '苏法',
    'Tejo': '戴侯',
    'Veto': '维托',
    'Viper': '薇蝮',
    'Vyse': '薇丝',
    'Waylay': '维蕾',
    'Yoru': '夜戮',
  };

  static const Map<String, String> _mapsHant =
  {
    'Abyss': '深窟幽境',
    'Ascent': '義境空島',
    'Basic Training': '基礎訓練',
    'Bind': '劫境之地',
    'Breeze': '熱帶樂園',
    'Corrode': '晶蝕之地',
    'District': '鐵蹄特區',
    'Drift': '浮木港灣',
    'Fracture': '天漠之峽',
    'Gauntlet': '大亂鬥',
    'Glitch': '詭滅之地',
    'Haven': '遺落境地',
    'Icebox': '極地寒港',
    'Kasbah': '阿拉伯堡壘',
    'Lotus': '蓮華古城',
    'Pearl': '深海遺珠',
    'Piazza': '義式廣場',
    'Skirmish A': '火線交鋒A',
    'Skirmish B': '火線交鋒B',
    'Skirmish C': '火線交鋒C',
    'Skirmish D': '火線交鋒D',
    'Skirmish E': '火線交鋒E',
    'Split': '雙塔迷城',
    'Summit': '頂峰亭閣',
    'Sunset': '日落之城',
    'The Range': '訓練場',
  };

  static const Map<String, String> _mapsHans =
  {
    'Abyss': '幽邃地窟',
    'Ascent': '亚海悬城',
    'Basic Training': '基础训练',
    'Bind': '源工重镇',
    'Breeze': '微风岛屿',
    'Corrode': '盐海矿镇',
    'District': '商街',
    'Drift': '渔市',
    'Fracture': '裂变峡谷',
    'Gauntlet': '异变轮战',
    'Glitch': '乱次元',
    'Haven': '隐世修所',
    'Icebox': '森寒冬港',
    'Kasbah': '古城',
    'Lotus': '莲华古城',
    'Pearl': '深海明珠',
    'Piazza': '小镇',
    'Skirmish A': '斗牛 1',
    'Skirmish B': '斗牛 2',
    'Skirmish C': '斗牛 3',
    'Skirmish D': '斗牛 4',
    'Skirmish E': '斗牛 5',
    'Split': '霓虹町',
    'Summit': '天枢云阙',
    'Sunset': '日落之城',
    'The Range': '靶场',
  };

  static const Map<String, String> _modesHant =
  {
    'All Random One Site': '隨機單點',
    'All Random One Site: Replication': '隨機單點：複製亂戰',
    'Basic Training': '基礎訓練',
    'Bot Match': '機器人對戰',
    'Competitive': '競技對戰',
    'Custom': '自訂對戰',
    'Custom Game': '自訂對戰',
    'Death Match': '死鬥模式',
    'Deathmatch': '死鬥模式',
    'Escalation': '超激進戰',
    'Gauntlet: Glitched': '大亂鬥：異常',
    'Knockout': '殲滅戰',
    'Onboarding': '新手教學',
    'Premier': 'Premier',
    'Replication': '複製亂戰',
    'Retake': '奪還作戰',
    'Skirmish': '火線交鋒',
    'Skirmish: Ascension': '火線交鋒：晉級賽',
    'Snowball Fight': '打雪仗',
    'Spike Rush': '輻能搶攻戰',
    'Standard': '標準模式',
    'Swift Play': '超速衝點',
    'Swiftplay': '超速衝點',
    'Team Deathmatch': '團隊死鬥模式',
    'The Range': '訓練場',
    'Unrated': '一般對戰',
  };

  static const Map<String, String> _modesHans =
  {
    'All Random One Site': '随机单点',
    'All Random One Site: Replication': '随机单点：复制乱战',
    'Basic Training': '基础训练',
    'Bot Match': '机器人对战',
    'Competitive': '竞技对战',
    'Custom': '自订对战',
    'Custom Game': '自订对战',
    'Death Match': '死斗模式',
    'Deathmatch': '死斗模式',
    'Escalation': '超激进战',
    'Gauntlet: Glitched': '大乱斗：异常',
    'Knockout': '歼灭战',
    'Onboarding': '新手教学',
    'Premier': 'Premier',
    'Replication': '复制乱战',
    'Retake': '夺还作战',
    'Skirmish': '火线交锋',
    'Skirmish: Ascension': '火线交锋：晋级赛',
    'Snowball Fight': '打雪仗',
    'Spike Rush': '辐能抢攻战',
    'Standard': '标准模式',
    'Swift Play': '超速冲点',
    'Swiftplay': '超速冲点',
    'Team Deathmatch': '团队死斗模式',
    'The Range': '训练场',
    'Unrated': '一般对战',
  };

  static const Map<String, String> _weaponsHant =
  {
    'Ares': '戰神',
    'Bandit': '盜賊',
    'Bucky': '重砲',
    'Bulldog': '鬥牛犬',
    'Classic': '制式手槍',
    'Frenzy': '狂弒',
    'Ghost': '鬼魅',
    'Guardian': '捍衛者',
    'Judge': '判官',
    'Marshal': '警長',
    'Melee': '近戰武器',
    'Odin': '奧丁',
    'Operator': '間諜',
    'Outlaw': '逃犯',
    'Phantom': '幻象',
    'Sheriff': '神射',
    'Shorty': '短管',
    'Spectre': '惡靈',
    'Stinger': '刺針',
    'Vandal': '暴徒',
    'Warden': '守望者',
  };

  static const Map<String, String> _weaponsHans =
  {
    'Ares': '战神',
    'Bandit': '追猎',
    'Bucky': '雄鹿',
    'Bulldog': '獠犬',
    'Classic': '标配',
    'Frenzy': '狂怒',
    'Ghost': '鬼魅',
    'Guardian': '戍卫',
    'Judge': '判官',
    'Marshal': '飞将',
    'Melee': '近战武器',
    'Odin': '奥丁',
    'Operator': '冥驹',
    'Outlaw': '莽侠',
    'Phantom': '幻影',
    'Sheriff': '正义',
    'Shorty': '短炮',
    'Spectre': '骇灵',
    'Stinger': '蜂刺',
    'Vandal': '狂徒',
    'Warden': '悍狼',
  };

  /// 段位表 (下标 = tier id 0-27).
  static const List<String> _tiersEn =
  [
    'UNRANKED',
    'Unused1',
    'Unused2',
    'IRON 1',
    'IRON 2',
    'IRON 3',
    'BRONZE 1',
    'BRONZE 2',
    'BRONZE 3',
    'SILVER 1',
    'SILVER 2',
    'SILVER 3',
    'GOLD 1',
    'GOLD 2',
    'GOLD 3',
    'PLATINUM 1',
    'PLATINUM 2',
    'PLATINUM 3',
    'DIAMOND 1',
    'DIAMOND 2',
    'DIAMOND 3',
    'ASCENDANT 1',
    'ASCENDANT 2',
    'ASCENDANT 3',
    'IMMORTAL 1',
    'IMMORTAL 2',
    'IMMORTAL 3',
    'RADIANT',
  ];

  static const List<String> _tiersHant =
  [
    '牌階未定',
    '未使用1',
    '未使用2',
    '鐵牌1',
    '鐵牌2',
    '鐵牌3',
    '銅牌1',
    '銅牌2',
    '銅牌3',
    '銀牌1',
    '銀牌2',
    '銀牌3',
    '金牌1',
    '金牌2',
    '金牌3',
    '白金1',
    '白金2',
    '白金3',
    '鑽石1',
    '鑽石2',
    '鑽石3',
    '超凡入聖1',
    '超凡入聖2',
    '超凡入聖3',
    '神話1',
    '神話2',
    '神話3',
    '輻能戰魂',
  ];

  static const List<String> _tiersHans =
  [
    '牌阶未定',
    '未使用1',
    '未使用2',
    '铁牌1',
    '铁牌2',
    '铁牌3',
    '铜牌1',
    '铜牌2',
    '铜牌3',
    '银牌1',
    '银牌2',
    '银牌3',
    '金牌1',
    '金牌2',
    '金牌3',
    '白金1',
    '白金2',
    '白金3',
    '钻石1',
    '钻石2',
    '钻石3',
    '超凡入圣1',
    '超凡入圣2',
    '超凡入圣3',
    '神话1',
    '神话2',
    '神话3',
    '辐能战魂',
  ];
}
