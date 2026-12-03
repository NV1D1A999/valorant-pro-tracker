# VALORANT PRO TRACKER

专业电竞数据平台 — VALORANT 玩家战绩查询 (Flutter 单一代码库: 网页 + Android APK + iOS).

- **数据来源**: 云端后端 (`../valorant-pro-tracker-backend`, Node.js + PostgreSQL,
  与管理端 VALORANT PRO ADMIN 共用同一后端、同一数据库、同一会员/订单数据),
  后端再调 HenrikDev API v4.6.0 (`https://api.henrikdev.xyz`).
- **语言**: 11 种 (简体中文、香港繁体、台湾繁体、英文、日文、韩文、西班牙语、葡萄牙语、法语、德语、俄语), 三种中文各独立维护.
- **对局颜色**: 红 = 进攻方, 绿 = 防守方 (用户确认).

## v1.2 后端-only (2026-12-03, 当前版本 1.2.0+3)

v1.2 起所有查询统一走云端后端, 正式版里没有任何绕过服务器的查询路径:

- 查询前必须在设置页填写后端地址并登录后端账号; 未配置/未登录时
  查询直接拒绝并提示“请先配置后端并登录”, 不发任何请求, 不回落直连.
- 所有查询走 `POST {后端地址}/api/v1/query/complete` (一次完整查询),
  Henrik Key 只存在服务器环境变量 `HENRIK_API_KEY`, 不再进客户端;
  旧版 v1.1 保存在本机的 Henrik Key 在 v1.2 里不再被使用.
- 会员次数由服务器统一计算: 免费每天 5 次完整查询 (北京时间 00:00
  重置), 一次完整查询无论后端内部调几次 API 只扣 1 次; 失败不扣次,
  刷新已完成结果不扣次; PRO 不限次 (仍受防刷限流). 查询页显示后端
  返回的剩余次数「今日还可查询 X/5 次」, 客户端不自己算.
- 次数用完时后端返回 403 `FREE_DAILY_LIMIT_REACHED`, 客户端显示
  「今日免费查询次数已用完」中文提示.
- 本地直连 Henrik 只保留为开发者测试模式, 默认关闭, 需显式用编译
  开关打开 (`--dart-define=VALORANT_DIRECT_MODE=true`), 正式发布包
  里必须关掉; 正式版 UI 不提供直连入口. 见 `lib/config.dart`.
- 从 v1.1 升级见 [UPGRADE.md](UPGRADE.md).

## 硬性红线

- **API Key 绝不硬编码**: Henrik Key 只存在服务器环境变量, 绝不进
  APK / 网页前端 / 代码仓库; 客户端不保存、不使用 Henrik Key.
- **不造假数据**: 不支持的字段显示「暂无数据」, 绝不用模拟战绩冒充真实数据.
- **不伪造在线状态**: 实时状态恒为「未知」; 最近活跃 = 最近一场比赛时间.
- **不提供真实 IP**: 只显示公开的服务器地区, 界面明确说明.
- **免费开源组件优先**, 不产生付费云费用 (服务器/域名需用户提供后部署).

## 本地开发

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d chrome        # 网页版 (需先配置后端地址并登录)
flutter build apk --release  # APK
flutter build web --release --base-href /valorant-pro-tracker/
```

开发者测试模式 (仅调试, 正式包禁用):

```bash
flutter run --dart-define=VALORANT_DIRECT_MODE=true
```

## 后端配置

1. 部署后端 (`../valorant-pro-tracker-backend`, 见其 `docs/DEPLOYMENT.md`):
   配置 `DATABASE_URL`、`HENRIK_API_KEY`、`JWT_ACCESS_SECRET` 等环境变量,
   执行数据库迁移, 启动服务并记下 HTTPS 地址.
2. 在 APP 设置页 → 后端服务: 填后端地址 (如 `https://api.example.com`),
   再用后端账号邮箱 + 密码登录 (只保存返回的 JWT, 密码不保存).
3. 查询页即显示剩余次数, 之后所有查询走后端.

未部署后端时 APP 无法查询 (会明确提示配置后端), 这是 v1.2 的设计,
不是故障. 旧版 v1.1 (直连模式) 可暂时保留使用, 正式上线时必须换新版,
见 [UPGRADE.md](UPGRADE.md).

## 云端构建 (GitHub Actions)

每次 push 到 `main` 自动构建:

- `app-release.apk` (Actions Artifacts 下载)
- 网页版构建产物 (Actions Artifacts 下载)

GitHub Pages 部署: 私有仓库的 Pages 需要 GitHub Pro; 若要公开访问网页版,
将仓库转为公开后启用 Pages (Settings → Pages → Deploy from branch `gh-pages`),
或直接下载网页构建产物自行托管.

## 版本历史

- **v1.2.0 (2026-12-03)**: 后端-only. 去掉正式版直连 Henrik 的旁路;
  查询统一走 `POST /api/v1/query/complete`, 次数由服务器按完整查询计
  (免费每天 5 次); 设置页去掉本机 Key 入口; 配额用完给中文提示;
  补 iOS 完整构建项目, 见 [BUILD_IOS.md](BUILD_IOS.md).
- **v1.1 网络修复版 (2026-12-03)**: 超时 20 秒 → 60 秒, 网络/5xx 失败
  自动重试一次 (401/403/404/429 不重试); 报错按原因区分; 设置页新增
  “网络诊断”. 该版为最后一版直连客户端, 正式上线后由 v1.2 取代.

## iOS / Web 构建

- iOS 构建见 [BUILD_IOS.md](BUILD_IOS.md), Web 部署见
  [BUILD_WEB.md](BUILD_WEB.md); 均未上架、未部署, 需用户提供
  服务器/域名与 Apple Developer 账号后才能启用.
