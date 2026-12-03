# VALORANT PRO TRACKER

专业电竞数据平台 — VALORANT 玩家战绩查询 (Flutter 单一代码库: 网页 + Android APK).

- **数据来源**: HenrikDev API v4.6.0 (`https://api.henrikdev.xyz`)
- **无后端服务器**: 数据层直调 Henrik, 查询历史仅存本机, 无账号、无云端数据库.
- **语言**: 11 种 (简体中文、香港繁体、台湾繁体、英文、日文、韩文、西班牙语、葡萄牙语、法语、德语、俄语), 三种中文各独立维护.
- **对局颜色**: 红 = 进攻方, 绿 = 防守方 (用户确认).

## 硬性红线

- **API Key 绝不硬编码**: 用户在设置页自己填入 Henrik Standard Key, 仅存本机.
- **不造假数据**: 不支持的字段显示「暂无数据」, 绝不用模拟战绩冒充真实数据.
- **不伪造在线状态**: 实时状态恒为「未知」; 最近活跃 = 最近一场比赛时间.
- **不提供真实 IP**: 只显示公开的服务器地区, 界面明确说明.
- **免费开源组件优先**, 不产生付费云费用.

## 本地开发

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d chrome        # 网页版
flutter build apk --release  # APK
flutter build web --release --base-href /valorant-pro-tracker/
```

## 云端构建 (GitHub Actions)

每次 push 到 `main` 自动构建:

- `app-release.apk` (Actions Artifacts 下载)
- 网页版构建产物 (Actions Artifacts 下载)

GitHub Pages 部署: 私有仓库的 Pages 需要 GitHub Pro; 若要公开访问网页版,
将仓库转为公开后启用 Pages (Settings → Pages → Deploy from branch `gh-pages`),
或直接下载网页构建产物自行托管.

## v1.1 网络修复版 (2026-12-03)
只改网络层, 其他功能、UI、红攻绿守、11 种语言、Key 存储均未动:
- 超时 20 秒 → 60 秒, 网络/5xx 失败自动重试一次 (401/403/404/429 不重试).
- 报错按原因区分: 超时、DNS 解析失败、连接被拒/TLS 失败、401、403、429 (含 Retry-After)、404、其他 HTTP 错误; 不再只有一句“网络连接失败”.
- 设置页新增“网络诊断”: 显示最后一次请求的错误类型、耗时和尝试次数, 报错页下方也附同一行小字, 方便截图排查.

## 申请 Henrik API Key (免费)

1. 加入 HenrikDev Discord, 申请免费 Standard Key.
2. 或访问 https://dash.henrikdev.xyz/api-keys 管理 Key.
3. 在 APP 设置页填入 Key (仅存本机).
