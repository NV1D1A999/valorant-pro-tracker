// v1.2 构建配置: 生产构建默认后端-only.
//
// 正式版 (默认) 所有查询统一走云端后端 (POST /api/v1/query/complete),
// 会员次数由服务器控制; 客户端不再直连 Henrik, 不再使用本机 Henrik Key.
//
// 本地直连 Henrik 只保留为开发者测试模式, 默认关闭. 只有显式用编译开关
// 打开才能用, 且正式发布包里必须关掉:
//
//   flutter run --dart-define=VALORANT_DIRECT_MODE=true
//
// 注意: AppState 永远不传 directModeEnabled (默认走本开关), 生产代码中
// 没有任何路径会把该开关打开; 只有单元测试会显式传入 true 来覆盖
// 直连路径的网络分类逻辑. 不要在正式版 UI 里给直连留入口.
const bool kDirectModeEnabled =
    bool.fromEnvironment('VALORANT_DIRECT_MODE', defaultValue: false);

/// 正式版内置默认后端地址 (编译期注入, GitHub Actions 用
/// --dart-define=BACKEND_URL=<Render 地址> 传入; 为空表示未内置,
/// 仍需用户在设置页填写).
/// 正式发布包必须内置: 用户装好即用, 不再显示"请设定后端",
/// 后端地址不对普通用户可见、也无需他们填写. 设置页的后端地址
/// 栏只保留为手动覆盖 (测试用); 清空覆盖后自动回落到本默认值.
const String kDefaultBackendUrl =
    String.fromEnvironment('BACKEND_URL', defaultValue: '');
