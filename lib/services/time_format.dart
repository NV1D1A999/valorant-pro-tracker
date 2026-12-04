// 时间显示 (v1.4.10): 后端返回的 ISO 时间带 'Z' (UTC), 直接取
// hour/minute 会显示 UTC 时间, 比北京时间晚 8 小时 (用户看到的
// 「资料更新于 02:02」实际是 10:02 CST). 上海无夏令时, 固定 +8.
// 本地时间 (如 game_start 的 unix 秒转本地) 原样返回, 不重复加.
DateTime toShanghai(DateTime d) =>
    d.isUtc ? d.toUtc().add(const Duration(hours: 8)) : d;
