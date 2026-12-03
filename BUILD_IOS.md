# VALORANT PRO TRACKER — iOS 构建说明（BUILD_IOS）

> **状态声明（必读）**
> - 本项目**未上架 App Store**，也**未用任何他人账号签名**。
> - 本机（Linux）**无 Xcode**，因此**未真正编译出 ipa**；以下步骤需在 macOS + Xcode 上执行。
> - Bundle ID 为占位值：`com.valorantpro.tracker`（未在 App Store Connect 注册过）。
> - 签名留空：`ios/Runner.xcodeproj/project.pbxproj` 中无 `DEVELOPMENT_TEAM`，未填任何 Apple ID / 证书。

## 1. 项目信息

| 项目 | 值 |
|---|---|
| Flutter SDK | 3.24.0（`~/sdk/flutter`） |
| Dart | 3.5.0 |
| 应用版本 | 1.2.0+3（`pubspec.yaml`，`CFBundleShortVersionString` / `CFBundleVersion` 由构建号驱动） |
| 后端要求 | v1.2 起 APP 为后端-only：装好后须在设置页填入后端地址并登录后端账号才能查询；未配置后端时查询直接拒绝。iOS 端不保存、不使用 Henrik Key。 |
| Bundle ID | `com.valorantpro.tracker` |
| 最低 iOS 部署目标 | 13.0（`IPHONEOS_DEPLOYMENT_TARGET = 13.0`） |
| iOS 工程 | `ios/Runner.xcodeproj` / `ios/Runner.xcworkspace` / `ios/Runner/Info.plist`（均已补齐，见 §5） |

## 2. 环境要求（以 Flutter 3.24 为准）

- **macOS**：需一台 Mac（或 macOS 虚拟机/云 Mac），Linux/Windows 无法编译 iOS。
- **Xcode 15+**：Flutter 3.24 要求 Xcode 15 或更高版本；建议用 App Store 里的最新稳定版 Xcode（Xcode 15.x/16.x 均可，16.x 需确认 Flutter 3.24 兼容性，见常见报错）。
- **iOS 部署目标**：Flutter 3.24 最低支持 iOS 12.0；本项目设为 **iOS 13.0**，即要求用户设备 iOS 13 及以上。
- **CocoaPods**（本项目暂无第三方 iOS 插件依赖；若后续加插件需 `sudo gem install cocoapods`，再在 `ios/` 下跑 `pod install`）。
- 命令行检查（在 Mac 上）：
  ```bash
  flutter doctor -v   # 确认 Xcode / CocoaPods / iOS toolchain 均为 ✓
  ```

## 3. 用自己的 Apple ID 在 Xcode 里签名（个人账号即可，不用付费开发者账号也能真机调试）

以下步骤**只用用户自己 iPhone 上的那个 Apple ID**，不要用别人的账号：

1. 在 Mac 上打开 `ios/Runner.xcworkspace`（**不要**只打开 `.xcodeproj`）。
2. 左侧选 `Runner` target → `Signing & Capabilities`。
3. 勾选 `Automatically manage signing`。
4. `Team` 下拉 → `Add an Account…` → 登录**用户自己的 Apple ID**（与 iPhone 上登录的同一个）。
5. Bundle Identifier 保持 `com.valorantpro.tracker` 不变。
   - 若提示已被占用：说明该 Bundle ID 已被别人注册，改成自己独有的，如 `com.<你的名字>.tracker`，改完同步改 `project.pbxproj` 里的 `PRODUCT_BUNDLE_IDENTIFIER`。
6. 把 iPhone 用数据线连上 Mac，手机上点“信任此电脑”。
7. Xcode 顶部设备栏选自己的 iPhone → 点 ▶ 运行。
8. 首次真机运行若提示“不受信任的开发者”：iPhone 上 `设置 → 通用 → VPN 与设备管理 → 开发者 App → 信任`。
9. 个人免费账号签名的 App 有效期约 7 天，到期后重新插线运行一次即可续签；如需长期免插线，用 TestFlight（见 §4）。

> 注意：不要把 Apple ID 密码、证书私钥发给任何人，也不要把 `DEVELOPMENT_TEAM` 写进公开仓库。

## 4. TestFlight 步骤（需要付费 Apple Developer Program，99 美元/年）

1. 在 Mac 上确认已用付费开发者账号的 Team 签名（免费个人账号**不能**上 TestFlight）。
2. App Store Connect（https://appstoreconnect.apple.com）新建 App：
   - Bundle ID 选 `com.valorantpro.tracker`（需先在 Apple Developer 后台注册该 Bundle ID）。
   - SKU、名称、语言按提示填写。
3. 打包上传（二选一）：
   ```bash
   # 命令行方式
   flutter build ipa --release
   # 产物在 build/ios/ipa/*.ipa，用 Transporter 或 Xcode 上传
   ```
   或在 Xcode 里 `Product → Archive → Distribute App → App Store Connect → Upload`。
4. 上传后在 App Store Connect → `TestFlight` 等待处理完成（通常几分钟到一小时）。
5. `TestFlight → 内部测试`：添加测试员（最多 100 人，需先在 App Store Connect 加为团队成员）；`外部测试`：需先通过 Beta 版 App 审核。
6. 测试员在 iPhone 上安装 TestFlight App，接受邀请后安装测试版。

## 5. 本次补齐的 ios/ 内容（2026-12-03）

用 `flutter create --platforms=ios --org com.valorantpro --project-name valorant_pro_tracker .` 生成，
`pubspec.yaml` 已备份比对、内容未变，版本仍为 `1.1.0+2`；`lib/`、`android/`、`web/` 未被覆盖。
生成后把 Bundle ID 由模板默认的 `com.valorantpro.valorantProTracker` 改为占位 `com.valorantpro.tracker`，
并把部署目标由模板默认 12.0 提高到 13.0。文件清单（39 个）：

- `ios/Runner.xcodeproj/project.pbxproj`（Bundle ID、部署目标、签名方式）
- `ios/Runner.xcworkspace/contents.xcworkspacedata`
- `ios/Runner/AppDelegate.swift`、`ios/Runner/Info.plist`、`ios/Runner/Runner-Bridging-Header.h`
- `ios/Runner/GeneratedPluginRegistrant.h` / `.m`
- `ios/Runner/Assets.xcassets/`（AppIcon 全尺寸占位图标、LaunchImage）
- `ios/Runner/Base.lproj/LaunchScreen.storyboard`、`Main.storyboard`
- `ios/RunnerTests/RunnerTests.swift`
- `ios/Flutter/AppFrameworkInfo.plist`、`Debug.xcconfig`、`Release.xcconfig`、`Generated.xcconfig`、`flutter_export_environment.sh`
- `ios/.gitignore`

## 6. 常见报错

| 报错 | 原因 / 解法 |
|---|---|
| `No profiles for 'com.valorantpro.tracker' were found` | 未登录 Apple ID 或 Bundle ID 已被他人注册；按 §3 登录自己的账号，或换一个独有的 Bundle ID |
| `Signing for "Runner" requires a development team` | 未选 Team；`Signing & Capabilities` 里选自己的 Team |
| `Xcode version is too old / requires Xcode 15` | 升级 Xcode 到 15+（App Store 更新） |
| `CocoaPods not installed / pod install 失败` | `sudo gem install cocoapods` 后在 `ios/` 下 `pod install`；网络问题可换国内源 |
| `MinimumOSVersion / deployment target` 相关报错 | 检查 `IPHONEOS_DEPLOYMENT_TARGET`，本项目为 13.0；老设备 iOS 12 无法安装 |
| `Command PhaseScriptExecution failed`（`flutter build ios` 时） | 先 `flutter clean && flutter pub get`，再重试；仍失败看日志里具体哪一步 |
| `The app could not be verified / 不受信任的开发者` | iPhone `设置 → 通用 → VPN 与设备管理` 里信任开发者证书 |
| `flutter build ipa` 提示 ` codesign` 失败 | 钥匙串里证书过期/冲突：Xcode → `Settings → Accounts` 重新下载证书，或 `Keychain Access` 删旧证书重试 |
| 在 Linux/Windows 上跑 `flutter build ios` | **不支持**，必须在 macOS + Xcode 上构建 |

## 7. 相关文档

- Web 构建说明：`BUILD_WEB.md`
- 项目说明：`README.md`
