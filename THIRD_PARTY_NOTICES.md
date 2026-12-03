# Third-Party Notices / 第三方声明

VALORANT PRO TRACKER v1.4.0+5 — 生成日期：2026-12-03。

本文件列出本应用直接与间接依赖的第三方组件。版本号以本仓库 `pubspec.lock`
实际解析版本为准（`flutter pub get` 后生成），与 `pubspec.yaml` 中的版本约束
可能不同。完整许可证文本见各组件在 pub.dev 的页面或其源码仓库中的 `LICENSE`
文件；本文件只做归属与许可证类型说明，不替代原文。

> 注意：本应用不包含任何付费组件；以下全部为开源组件或公开品牌素材。

---

## 1. 直接依赖（Direct dependencies）

| 组件 | 版本（pubspec.lock） | 许可证 | 版权方 / 用途 |
|---|---|---|---|
| Flutter SDK（含 flutter_localizations） | 3.24.0（SDK） | BSD-3-Clause | © The Flutter Authors；应用框架与多语言支持 |
| crypto | 3.0.8 | BSD-3-Clause | © 2015 Dart project authors；SHA-256 校验（自动更新下载校验） |
| device_info_plus | 11.3.0 | BSD-3-Clause | © 2017 The Chromium Authors；设备型号读取（X-Device-Name） |
| fl_chart | 0.69.2 | MIT | © fl_chart contributors；玩家页近 10 场 ACS 折线图（v1.4 新增） |
| flutter_svg | 2.1.0 | MIT | © 2018 Dan Field；SVG 图标渲染（Discord / WeChat / QQ 品牌图标） |
| http | 1.6.0 | BSD-3-Clause | © 2014 Dart project authors；后端 API 请求 |
| open_filex | 4.7.0 | BSD-3-Clause | © 2018 crazecoder；打开已下载的 APK 安装包 |
| package_info_plus | 8.3.1 | BSD-3-Clause | © 2017 The Chromium Authors；读取应用版本号（更新检查） |
| path_provider | 2.1.5 | BSD-3-Clause | © 2013 The Flutter Authors；应用文件目录（APK 下载存放） |
| shared_preferences | 2.5.3 | BSD-3-Clause | © 2013 The Flutter Authors；本地持久化（Token / 设备 ID / 设置） |
| url_launcher | 6.3.1 | BSD-3-Clause | © 2013 The Flutter Authors；打开外部链接 |
| flutter_lints | 4.0.0 | BSD-3-Clause | © 2013 The Flutter Authors；仅开发期静态检查，不进入发布产物 |

> fl_chart 版本说明：本项目 Flutter 为 3.24.0，fl_chart 0.71.0 与之不兼容
> （使用了 Flutter 3.27+ 才有的 `Color.a` / `withValues` API），故锁定 0.69.2。
> 升级 Flutter 后可再评估新版。

---

## 2. 品牌图标（Brand icons）

应用内 `assets/icons/` 下的 Discord / WeChat / QQ 图标来自
[Simple Icons](https://simpleicons.org/)（simpleicons.org），图标本身以
**CC0 1.0 Universal** 许可发布，可自由复制、修改与商用，无需署名。

**商标归属声明（重要）：CC0 只覆盖图标作品本身，不转让任何商标权。**
Discord、WeChat（微信）、QQ 的名称与标识均为其各自权利人的注册商标，
归属如下：

- Discord 商标归 Discord Inc. 所有；图标颜色为官方 Blurple `#5865F2`，图标未做修改。
- WeChat（微信）商标归腾讯控股有限公司（Tencent Holdings Ltd.）所有。
- QQ 商标归腾讯控股有限公司（Tencent Holdings Ltd.）所有。

本应用仅在「联系管理员」页以提及式（nominative use）方式展示上述图标与
联系方式，用于标识联系渠道，不暗示与上述品牌存在赞助、背书或关联关系。
如权利人要求，本应用将立即移除相应图标并改用纯文字展示。

---

## 3. 数据来源：HenrikDev API（非代码依赖）

本应用通过后端服务调用 [HenrikDev](https://henrikdev.xyz/) 提供的
VALORANT 公开数据 API（`api.henrikdev.xyz`）查询玩家战绩。
HenrikDev API 本身**没有 LICENSE 文件**，其使用受其网站服务条款约束：

- 免费层仅供个人/小型项目使用；大型分析项目或付费增值功能需要其
  Patreon 4/5 级商业许可（commercial licence）。
- **商业许可尚未确认。** 应用内付费销售（VIP_SALES_ENABLED）保持关闭，
  直至获得 HenrikDev / Riot Games 的明确商业许可。
- API Key 仅保存在后端服务器，永不进入客户端、APK、仓库或聊天记录。
- VALORANT、Riot Games 及相关名称、标识均为 Riot Games, Inc. 的商标；
  本应用为非官方第三方工具，与 Riot Games 无隶属或背书关系。

---

## 4. 全部依赖清单（含间接依赖，共 77 个包）

以下版本全部取自 `pubspec.lock`（2026-12-03 解析结果）。间接依赖的许可证
以其各自 pub.dev 页面 / 源码仓库 `LICENSE` 为准；Dart/Flutter 官方系包
一般为 BSD-3-Clause，其余多为 MIT / Apache-2.0。

| 包名 | 版本 | 依赖类型 | 来源 |
|---|---|---|---|
| args | 2.7.0 | transitive | hosted |
| async | 2.11.0 | transitive | hosted |
| boolean_selector | 2.1.1 | transitive | hosted |
| characters | 1.3.0 | transitive | hosted |
| clock | 1.1.1 | transitive | hosted |
| collection | 1.18.0 | transitive | hosted |
| crypto | 3.0.8 | direct main | hosted |
| device_info_plus | 11.3.0 | direct main | hosted |
| device_info_plus_platform_interface | 7.0.2 | transitive | hosted |
| equatable | 2.1.0 | transitive | hosted |
| fake_async | 1.3.1 | transitive | hosted |
| ffi | 2.1.3 | transitive | hosted |
| file | 7.0.1 | transitive | hosted |
| fl_chart | 0.69.2 | direct main | hosted |
| flutter | 0.0.0 | direct main | sdk |
| flutter_lints | 4.0.0 | direct dev | hosted |
| flutter_localizations | 0.0.0 | direct main | sdk |
| flutter_svg | 2.1.0 | direct main | hosted |
| flutter_test | 0.0.0 | direct dev | sdk |
| flutter_web_plugins | 0.0.0 | transitive | sdk |
| http | 1.6.0 | direct main | hosted |
| http_parser | 4.0.2 | transitive | hosted |
| intl | 0.19.0 | transitive | hosted |
| leak_tracker | 10.0.5 | transitive | hosted |
| leak_tracker_flutter_testing | 3.0.5 | transitive | hosted |
| leak_tracker_testing | 3.0.1 | transitive | hosted |
| lints | 4.0.0 | transitive | hosted |
| matcher | 0.12.16+1 | transitive | hosted |
| material_color_utilities | 0.11.1 | transitive | hosted |
| meta | 1.15.0 | transitive | hosted |
| open_filex | 4.7.0 | direct main | hosted |
| package_info_plus | 8.3.1 | direct main | hosted |
| package_info_plus_platform_interface | 3.2.1 | transitive | hosted |
| path | 1.9.0 | transitive | hosted |
| path_parsing | 1.1.0 | transitive | hosted |
| path_provider | 2.1.5 | direct main | hosted |
| path_provider_android | 2.2.15 | transitive | hosted |
| path_provider_foundation | 2.4.1 | transitive | hosted |
| path_provider_linux | 2.2.1 | transitive | hosted |
| path_provider_platform_interface | 2.1.2 | transitive | hosted |
| path_provider_windows | 2.3.0 | transitive | hosted |
| petitparser | 6.0.2 | transitive | hosted |
| platform | 3.1.6 | transitive | hosted |
| plugin_platform_interface | 2.1.8 | transitive | hosted |
| shared_preferences | 2.5.3 | direct main | hosted |
| shared_preferences_android | 2.4.7 | transitive | hosted |
| shared_preferences_foundation | 2.5.4 | transitive | hosted |
| shared_preferences_linux | 2.4.1 | transitive | hosted |
| shared_preferences_platform_interface | 2.4.1 | transitive | hosted |
| shared_preferences_web | 2.4.3 | transitive | hosted |
| shared_preferences_windows | 2.4.1 | transitive | hosted |
| sky_engine | 0.0.99 | transitive | sdk |
| source_span | 1.10.0 | transitive | hosted |
| stack_trace | 1.11.1 | transitive | hosted |
| stream_channel | 2.1.2 | transitive | hosted |
| string_scanner | 1.2.0 | transitive | hosted |
| term_glyph | 1.2.1 | transitive | hosted |
| test_api | 0.7.2 | transitive | hosted |
| typed_data | 1.4.0 | transitive | hosted |
| url_launcher | 6.3.1 | direct main | hosted |
| url_launcher_android | 6.3.14 | transitive | hosted |
| url_launcher_ios | 6.3.3 | transitive | hosted |
| url_launcher_linux | 3.2.1 | transitive | hosted |
| url_launcher_macos | 3.2.2 | transitive | hosted |
| url_launcher_platform_interface | 2.3.2 | transitive | hosted |
| url_launcher_web | 2.3.3 | transitive | hosted |
| url_launcher_windows | 3.1.4 | transitive | hosted |
| vector_graphics | 1.1.18 | transitive | hosted |
| vector_graphics_codec | 1.1.13 | transitive | hosted |
| vector_graphics_compiler | 1.1.16 | transitive | hosted |
| vector_math | 2.1.4 | transitive | hosted |
| vm_service | 14.2.4 | transitive | hosted |
| web | 1.1.1 | transitive | hosted |
| win32 | 5.10.1 | transitive | hosted |
| win32_registry | 1.1.5 | transitive | hosted |
| xdg_directories | 1.1.0 | transitive | hosted |
| xml | 6.5.0 | transitive | hosted |

---

## 5. 许可证原文获取方式

- Dart/Flutter 官方包：https://pub.dev/packages/<包名> → LICENSE
- fl_chart：https://github.com/imaNNeo/fl_chart/blob/master/LICENSE
- flutter_svg：https://github.com/dnfield/flutter_svg/blob/master/LICENSE
- Simple Icons：https://github.com/simple-icons/simple-icons/blob/develop/LICENSE.md（CC0 1.0）
- HenrikDev：https://henrikdev.xyz/（服务条款；无 LICENSE）

本文件随每次依赖升级更新；版本号以 `pubspec.lock` 为准。
