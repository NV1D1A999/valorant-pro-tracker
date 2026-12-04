# VALORANT 战绩查询 APP — 测试报告

**永久开发标准：** `MASTER_REQUIREMENTS.md`；实施清单见 `IMPLEMENTATION_CHECKLIST.md`；数据来源见 `DATA_SOURCE_MAP.md`。
**本文件版本：** 2026-12-04 首次建立。每次提交新版本后更新：测试项目、测试结果、测试环境、发现的问题、修复情况、尚未解决的问题。
**状态定义（总指令第十三部分）：**

- **已通过**——已经实际测试成功，并且有测试依据。
- **未通过**——测试失败，必须说明具体原因。
- **未验证**——还没有完成真实测试。未经真实测试的功能，绝对不允许标记为完成。

---

## §1 测试环境

- **Tracker 客户端：** Flutter 3.24.0（`~/sdk/flutter/bin/flutter`），Dart 单元测试 + `flutter analyze`；Android APK 由 GitHub Actions CI 构建（本地 VM 无法构建 Android APK，沙箱阻断 JVM/Gradle）。
- **后端：** Node.js + TypeScript + Express 4 + PostgreSQL，`npm test`（Vitest）；部署：Render（免费层，闲置 15 分钟休眠）+ 阿里云香港轻量 VPS（47.82.110.117，Ubuntu 22.04，systemd `tracker-backend`，Caddy 反代）。
- **数据库：** Neon 新加坡 PostgreSQL 18（`neondb`）。注意：Render 存的 DATABASE_URL 仍指向不存在的数据库 "valorant"，重新部署前必须先修正为 neondb，否则线上后端会断。
- **真机：** 用户 OPPO Reno9 Pro，Android 15 / ColorOS 15.0；系统语言繁体中文；VPN 为 Clash Meta（云兔订阅，GLOBAL 模式）；用户需开 VPN 才能与 Muse 通话，但 APP 查询须在无 VPN 下可用。
- **测试账号：** nv1d1a9952@gmail.com（免费档，排行榜实测用）；343322736@qq.com（PRO，自授 30 天）；18324476914@163.com（免费 5/5）。

## §2 单元测试与静态检查

| 范围 | 结果 | 日期 | 备注 |
|---|---|---|---|
| Tracker 阶段 3（含赛季筛选 18 个新测试） | **233/233 通过**（阶段 3 时点） | 2026-12-04 ~05:11 | `flutter test` 233/233，`flutter analyze` 无问题；代码已完成，未打包进 APK |
| Tracker 阶段 4（关注同步 8 个新测试） | **241/241 通过** | 2026-12-04 ~05:24 | `flutter test` 241/241，`flutter analyze` 无问题；代码已完成，未打包进 APK |
| Tracker 排行榜模块 | **250/250 通过** | 2026-12-04 ~05:44 | 排行榜协调员完成时点；代码已完成，未打包进 APK |
| Tracker 阶段 5 + 截图缺陷 D1–D9（新测试文件 `test/phase5_screenshot_fixes_test.dart`，27 个新测试） | **277/277 通过** | 2026-12-04 ~06:00 | `flutter test` 277/277，`flutter analyze` 无问题；收尾协调员重跑；代码已完成，未打包进 APK |
| 后端 1.2.8（阶段 4，含 follows 6 个新测试 + 迁移测试） | **138/138 通过** | 2026-12-04 ~05:24 | `npm test`，11 个测试文件；本地 1.2.8，未推送未部署 |
| 后端 1.2.8（+ 排行榜 5 个新测试 + 配额幂等 6 个新测试，迁移 009/010） | **149/149 通过** | 2026-12-04 ~06:00 | `npm test`，13 个测试文件；收尾协调员重跑；本地 1.2.8，未推送未部署 |
| 后端 1.2.7（部署时） | **131/131 通过** | 2026-12-04 ~04:39 前 | 部署 Render + HK VPS 时的测试基线 |
| 审计时重跑（V2_AUDIT_REPORT.md） | 后端 122/122；客户端 185/185；管理端 109/109 | 2026-12-04 | 审计基线版本：客户端 1.4.5+12、后端 1.2.4、管理端 1.2.4 |

## §3 版本发布记录

### Tracker 1.4.6+13（2026-12-04 03:16）

- **结果：已通过（构建与签名验证）。** CI Run #123 Success；APK 24,580,725 字节；SHA-256 `174b9bf97b5679500be5ac450df28a0e5a3bbd4ae8206835e8f14f11a1baaf12`；证书本地验证通过；Release v1.4.6（https://github.com/NV1D1A999/valorant-pro-tracker/releases/tag/v1.4.6）。
- **内容：** 阶段 2 的 5 项修复（对战详情白屏修复 + 错误页重试、本赛季胜率改真数据、统计标“最近 N 场”+ 平局单计 + 爆头率按命中加权、选错赛区提示、每人 ADR、每回合安包/拆包标记、数据更新时间显示）。

### Tracker 1.4.7+14（2026-12-04 ~05:12）

- **结果：已通过（构建与签名验证）。** CI Run #126 Success（Run #125 在 17a8e49 失败，#126 在最新提交上成功并取代；#126 的 pages 任务失败——GitHub Pages 未启用，不影响 APK）。APK 经父代理本地验证：24,581,212 字节，SHA-256 `893c9b901031d1ba03a53874fe2c0babd5db5f66703d6c79cd771e9883344aa6`，apksigner exit 0，证书与 Tracker 证书 SHA-256 `93:73:F8:12:2A:70:B0:84:C4:A3:17:CD:3B:3F:7A:A7:44:E9:27:4D:AF:30:6A:91:A0:D0:FD:25:98:59:96:F4` 一致；GitHub 资产名/大小/SHA-256 已核对一致。Release v1.4.7（Latest）。
- **内容：** = 1.4.6 + 后端地址改为 HK VPS（http://47.82.110.117；仅允许该地址明文流量的 networkSecurityConfig）。**不含阶段 3、阶段 4、阶段 5、排行榜的任何改动。**

### 后端 1.2.7（2026-12-04 ~04:39）

- **结果：已通过。** Render 与 HK VPS 双部署，`GET /health` 返回 ok、version 1.2.7；含诊断路由 `GET /api/v1/leaderboard/test`（须鉴权、服务端 Key、不写库、不扣配额；真实排行榜接口落地后删除）。
- **后端 1.2.8：未验证。** 本地已完成（关注 + 排行榜迁移 009 + 配额幂等迁移 010），未推送、未部署。

## §4 1.4.7 用户真机验证（2026-12-04 ~05:19–05:27，OPPO Reno9 Pro）

### 已通过

- **无 VPN 登录 + 查询：已通过。** 用户确认 1.4.7 无 VPN 下登录与查询均成功（大陆无 VPN 目标在用户手机上达成；晚高峰测速待验证）。
- **团队对比卡：已通过。** 红队 40 杀/7825 伤害/ACS 170 vs 蓝队 65 杀/10945 伤害/ACS 223。
- **每人 ADR：已通过。** 对战详情内 ADR 正常显示（如 177/149/98/81/17）。
- **武器击杀榜：已通过。** Vandal 60、Phantom 41、Sheriff 24、Operator 16、Classic 10、Bulldog 7、Spectre 6、Outlaw 5。
- **本赛季胜率：已通过。** 43.4%（牌位场次 53），真实赛季数据。
- **最近活跃：已通过。** 2026/11/21 11:41。
- **即时状态未知 + 不提供真实 IP：已通过。**
- **好友页：已通过。** 关注玩家可正常显示。
- **玩家名字跳转（导航）：已通过。** 从对局点开 kyousuke1#0110 成功进入其个人页。
- **历史页更新时间：已通过。** 显示“更新於 2026-12-03 21:17”。

### 未通过 → 已修复（代码完成 + 单元测试通过，待 1.4.8 真机验收）

2026-12-04 ~06:00 收尾协调员修完 D1–D9，单测 `test/phase5_screenshot_fixes_test.dart` 27/27 通过（Tracker 全套 277/277，后端 149/149）。以下 9 项在 1.4.7 真机上未通过，现代码已修，**须在 1.4.8 真机上逐项再验**，验收前不改回“已通过”：

- **D1 击杀时间线时间全部“尚无资料”：已修复（代码）。** 原因：旧代码只读不存在的 `time_in_round`，真实键名是 `kill_time_in_round`。修：宽容读 `kill_time_in_round` → `time_in_round` → `kill_time_in_match` 等；rounds 里没有时用顶层 kills[] 同条击杀补时间；两处都没有仍为 null。
- **D2 命中分布卡“尚无资料”：已修复（代码）。** 原因：对局详情解析只读嵌套 `stats.shots.head/body/leg`，接口实际给平铺 `headshots/bodyshots/legshots`。修：改用 `_readShots`（平铺优先，嵌套兜底）。
- **D3 爆头率看不到：已修复（代码）。** 原因同 D2（个人页与对局详情各有一处）。修：两处都改用 `_readShots` 平铺优先；总爆头率按总命中数加权。
- **D4 个人页“资料更新于”显示“尚无资料”：已修复（代码）。** 原因：搜索页建 `PlayerPageData` 时漏传 `dataUpdatedAt`。修：传入 `dataUpdatedAt: widget.state.dataUpdatedAt`。
- **D5 对局时长显示 0:01/0:02：已修复（代码）。** 原因：`game_length` 单位是秒，旧代码当毫秒用。修：`_gameLengthToMs` 同时用于列表与对局详情顶时长。
- **D6 场次只能看到 10 场：已修复（代码）。** 原因：加载更多到 50 场只接在共享页，他人玩家页没有入口。修：新增 `AppState.loadMoreMatchesForPlayer`（size 50、去重合并）+ PlayerPage 接线。Henrik 是否真给 50 条须真机验证。
- **D7 击杀时间线名字显示不全：已修复（代码）。** 修：杀者/受害者改为上下两行各占全宽。
- **D8 点开其他玩家几乎全空：已修复（代码）。** 修：(a) `getLightProfileByPuuid` 两路传 puuid 给 `parseMatches`，改名后仍能认出；(b) `_readTeamRounds` 本人找不到时返回 null，不再默认归蓝队（旧行为凭空多一场败仗）；(c) 非队伍模式不再计平局；(d) MMR 404 显示“未定级”；(e) 最近活跃取第一个有时间的场次；(f) 牌阶格数值 `FittedBox(scaleDown)`。
- **D9 赛季 ID 原始显示：已修复（代码）。** 修：`seasonDisplayName` 把 `e11a6` → `V26 ACT VI`（`e{episode}a{act}` 按时间顺序数 Episode 组），映射不上时原样显示。

### 真机验证中发现的其他事实

- App 界面显示繁体中文，用户确认手机系统语言就是繁体中文——跟随系统语言是正确行为，不是缺陷。
- 底导仍是 查询 / 對戰紀錄 / 數據 / 好友 / 設定（阶段 4 与排行榜未进包，属预期，见 §6）。

## §5 接口实测记录

### Henrik v3 排行榜接口（2026-12-04 03:18）

- **结果：已通过。** 经后端 1.2.7 诊断路由（测试账号 token）：返回 200；默认一次 1000 条（够显示前 500，无需分页）；`size` 参数有效；`startIndex` 被忽略。字段：card（UUID）、title、is_banned、is_anonymized、puuid、name、tag、leaderboard_rank、tier、rr、wins、updated_at；无 PlayerCardID 字段、无总人数；tier 27 = Radiant；匿名玩家 puuid 为 null、name/tag 为空，不可点；数据约 4 分钟新。

### 赛季时间表 valorant-api.com /v1/seasons（2026-12-04）

- **结果：已通过。** 返回 200；从 Closed Beta（2020-04-06）到当前 V26 ACT VI（2026-10-14 → 2027-01-06）全表连续、无断档；每个 Act 的 endTime 等于下一个 Act 的 startTime（单测以程序断言）；2026-12-04 落在 V26 ACT VI 内。内置 39 个 Act 快照即为此核对过的表。

### Henrik by-puuid 代理端点（后端 1.2.4+）

- **结果：未验证。** `/v1/by-puuid/account`、`/v3/by-puuid/mmr/{region}/{platform}/{puuid}`、`/v4/by-puuid/matches/{affinity}/{platform}/{puuid}` 已通过 SDK/OpenAPI 核对，未实测；App 仍走 name+tag 回退。

### Henrik 限流

- **结果：未验证。** 免费/Basic Key 标称 30 req/min；未做专项限流测试（429 映射只有单元测试覆盖）。

## §6 未验证清单（逐项，须在对应版本补测后改状态）

- **iOS：未验证。** 无构建、无 Apple Developer 账号、无 TestFlight、无 App Store 配置。
- **网页正式部署：未验证。** Flutter Web 有配置，无正式部署；线上是静态 HTML 页。
- **晚上高峰三网测速：未验证。** 晚 20:00–22:00 大陆三网拨测 47.82.110.117，用户已延期；白天用户真机无 VPN 查询已通过。
- **管理员密码重置后登录：未验证。** 用户尚未确认在 Neon 执行密码重置；TOTP 密钥疑似丢失，邮箱验证码 2FA 为后备；重置后须实测管理员网页登录 + 重新绑定 TOTP。
- **Neon 数据库密码重置：未验证。** 待用户执行。
- **备份恢复测试：未验证。** 备份工作流程未启用（缺 repo secrets）；还原测试从未跑。
- **自动更新真机测试：未验证。** 未通过管理员发布版本实测下载 + SHA-256 校验 + 系统安装。
- **by-puuid 接口实测：未验证。** 见 §5。
- **邮件验收：未验证。** Outlook 验证码投递未证实（QQ、163、Gmail 已证实）；忘记密码、改邮箱、双设备等验收未做。
- **26 项真机逐项验收：未验证。** 无逐项验收记录（审计 #38）；须按总指令第十三部分逐项实测并记录。
- **阶段 3/阶段 4/阶段 5/排行榜真机验证：未验证。** 代码已完成，尚未打包进任何 APK；1.4.8 待用户逐项验收（无 VPN 登录/查询、每回合事件流含安包/拆包时间、点开全部 10 个名字、关注同步、赛季筛选、排行榜、底导、D1–D9：击杀时间、命中分布、爆头率、资料更新于、对局时长、加载更多到 50 场、名字全显、跨玩家个人页、赛季名显示、配额卡片与手动刷新）。
- **API 失败恢复：未验证。** 只有单元测试中的 429/500 映射，无真机失败恢复测试。
- **DB 备份还原、会员购买、到期提醒、反馈模块：未验证。** 购买已撤销（手动审核），到期提醒未实现；反馈模块 H2 已在本地实现（后端 + 管理端 + App 表单，见 §9），但截图上传/回复流程仍待真机验证；备份恢复脚本已写，完整恢复本地未测（见 §9）。

## §7 遗留问题汇总（截至 2026-12-04 首次建档）

1. 8 项真机缺陷 D1–D8 + D9（§4），阶段 5 协调员优先处理中。
2. 阶段 3、阶段 4 代码已完成未进包；阶段 5、排行榜进行中；三者须一起打进 1.4.8。
3. 后端 1.2.8（关注 + 排行榜迁移 009）本地已完成，未推送、未部署；部署前先修正 Render DATABASE_URL（valorant → neondb）。
4. Henrik 许可（ticket-01342）用户是否已发出未确认；Riot 产品注册未开始。
5. 管理员密码重置、Neon 数据库密码重置、备份启用、晚高峰测速、Outlook 投递、自动更新真机测试均待用户侧操作或待排期。
6. 赛季筛选已定夺保留（8 条规则，见 MASTER_REQUIREMENTS.md 修订记录与 IMPLEMENTATION_CHECKLIST.md §5）；代码已按规则核对通过，待 1.4.8 真机验证。

## §8 1.4.9 改版（2026-12-04，用户 1.4.8 真机反馈后）

| 内容 | 结果 | 时间 | 说明 |
| 1.4.9 代码（对局详情四页签改版 + A–F） | **312/312 通过** | 2026-12-04 ~07:49 | `flutter test` 312/312（之前 277，新增 35：改版 28 + 武器/MVP 7），`flutter analyze` 无问题；主 agent 复核通过 |

- **A 玩家页场均 ADR**：根因是 Henrik 真实响应里 `damage_made` 在玩家对象顶层，旧代码只读 `stats.damage_made`（旧测试夹具错写进 stats，所以测试过、真机挂）。已修回退链（顶层优先），待 1.4.9 真机确认。
- **B 排行榜头像**：用 Henrik v3 leaderboard 的 card UUID 拼 `media.valorant-api.com/playercards/{uuid}/displayicon.png`；匿名玩家占位图、不可点。
- **C**：对局详情删整场总经济/装备总价值；回合级经济列保留。
- **D 击杀时间轴**：选定玩家时每行标击杀（红）/阵亡（灰）徽章，上方显示“击杀 n · 阵亡 m”。
- **E 对局详情四页签**：记分板 / 选手 / 回合 / 时刻（按用户给的国服 App 参考图结构，数字为主）。表现评分 = ACS，保留。砍掉 6 项：KAST、王牌小队、王牌精锐、高效火力、完美团灭、力克千钧。武器表（选手页）只有武器 | 击杀两列——Henrik 不给每武器爆头/伤害，爆头/伤害列直接不画。MVP 徽章（ACS 最高者）已补回。击杀距离未做（Henrik 只有 x,y 坐标，无米换算）。
- **F 排行榜懒同步核查（只读后端代码）**：无快照时首次读取会触发后台同步并返回同步中 + 空列表（用户需刷新/重进）；“资料更新于”是快照 fetched_at。用户 07:21 截图 AP 已有数据，说明懒同步已跑出过快照。
- **更正**：管理员密码用户已想起并于 2026-12-04 07:10:38 登录成功（超级管理员），Neon 重置不再需要；后端 1.2.8 已推送（HEAD c089e5d）并部署到香港 VPS 与 Render，/health 均为 1.2.8。
- **待 1.4.9 真机验收**：他人玩家页场均 ADR、排行榜头像、四页签对局详情、击杀/阵亡徽章、武器表、MVP 徽章。

## §9 2.0.0 最终版（A–H 各阶段，2026-12-04，本地测试，未真机/真库验证）

| 阶段 | 结果 | 时间 | 说明 |
| A–G（此前阶段累计） | 后端 233 / App 407 / 管理端 109 | 2026-12-04 H2 开始前 | 基线：后端 npm test 233 全过、App flutter test 407 全过、管理端 flutter test 109 全过 |
| H2 反馈/额度/监控/排行榜页/缓存过期/生涯累积/async bug 修 + 备份脚本 | 后端 **250/250** / App **413/413** / 管理端 **111/111** | 2026-12-04 | 后端 `npm test` 250 全过（21 文件，314 秒；新增 H2 16 + 迁移 016 1，基线 233）；`npx tsc --noEmit` 干净；App `flutter test` 413 全过（新增 H2 6），`flutter analyze` 无问题；管理端 `flutter test` 111 全过（新增 H2 2），`flutter analyze` 无问题；openapi.yaml 123 paths，13 条 H2 新路由已补文档 |

- **H2 后端测试**（`tests/h2.test.ts`，16 个）：反馈提交 + PNG 上传 + 管理员回复/解决 + 截图下载；隔离（他人反馈 404、列表为空）；非图片 400 / 超大 413 / 坏状态 400 / 不存在 404；support 只能改状态、回复 403；额度读取/调整 +2 → 剩余 7、审计行；第 6 次完整查询被拦、+2 后放行；战术额度同接口调整 + 审计；监控计数（含 429 桶、最近 500）与落库（avgMs 5）；排行榜管理接口（6 赛区 `never`、同步 202、坏赛区 400、日志结构）；`cacheFreshness` 纯函数；7 小时旧缓存刷新返回 `cacheStale:true`；生涯累积去重（再查仍 1 场）；async 抛错路由返回 500 不挂起。
- **H2 App 测试**（`test/h2_feedback_stale_lifetime_test.dart`，6 个）：`LifetimeSummary.fromJson` 完整/空；`submitFeedback` 走 POST `/me/feedback`、截图走 raw image POST；`getLifetime` 走 GET `/me/lifetime/{puuid}`；反馈表单空标题不提交、填好提交成功并提示；玩家页过期显示“数据可能过期”+ 生涯卡片写累积口径（不出现“最近 50 场”）；新鲜数据无过期标记、无累积时显示暂无数据。另 `test/widget_test.dart` 11 语言 key 校验已扩到 22 个 H2 新 key；`test/v200_font_weight_test.dart` 仍全过（新代码一律 w400）。
- **H2 管理端测试**（`test/h2_admin_test.dart`，2 个）：4 语言 53 个新 key 齐全；反馈/额度/监控/排行榜 12 个管理端方法命中正确路径与方法、PATCH/调整 body 正确。`test/widget_test.dart` 4 语言 key 校验已扩到 H2 新 key。
- **修过的一个回归**：H2 初版全量跑出 App 412/413——`v200_profile_binding_test.dart`“帮助与反馈页点复制”失败，原因是表单把联系方式顶出首屏，测试点的那行没命中；修法是测试里 `ensureVisible` 后再点（断言本身不变），现 413/413。
- **备份恢复**：`scripts/backup-restore-test.sh` 前置检查与 openssl 解密往返本地实测通过；**完整恢复（建库 → 导入 → 核对）本地未测**——本机无真实 postgres 客户端/服务端，且备份 workflow secrets 未配置、无真实备份文件。详见后端 `docs/BACKUP.md`“本地验证状态”。
- **仍未验证（留待真机/真库）**：反馈截图真机上传、额度调整真库生效、接口监控落库后管理端展示、排行榜手动同步真触发、生涯跨多次查询累积、备份完整恢复；H2 全部内容未推送、未部署。

## §10 2.0.2（用户 2.0.1 真机反馈修复，2026-12-05，本地测试，未真机验证）

| 内容 | 结果 | 时间 | 说明 |
| 2.0.2 六项修复（分析胜率口径 / 对局详情 403 / 最近活跃时间 / 赛季空行与原始 id / 自动补全加固） | App **466/466** | 2026-12-05 | `flutter test` 466 全过（基线 444，新增 22：`v202_winrate_test.dart` 7 + `v202_startedat_season_test.dart` 11 + `v202_player_page_test.dart` 4），`flutter analyze` 无问题；后端未改动（仍为 1.3.1，`npm test` 262/262 + `tsc` 干净，基线复核 2026-12-05 04:12 前已跑出，本地代码 + 测试层面完成，未推送、未部署、未真机验证 |

- **分析胜率 bug（真 bug，已修）**：`_aggregate` 地图胜率旧口径是 胜场 / 总场次，未知结果读成 0%（用户截图：Bind 0% · 2 场等全是 0%）；`AgentWinRate.winRate` 同款问题（胜 / 总场次）。已修为 胜 / 有胜负场次，无有胜负场次时缺失（界面显示暂无数据）。`HorizontalBars` 改为按 counts 与 values 的并集画条，胜率未知的地图也出现（空条 + 暂无数据），不再直接消失；地图/特工明细表本来就按缺失显示暂无数据，修聚合后即正确。测试：未知-only → null；混合 → 胜/有胜负；全已知 → 不变；非队伍模式的负不计入有胜负。
- **对局详情 403（真 bug，已修）**：点对局直接进详情页撞守卫，页面只显示原始 `HTTP 403 (COMPLETED_LOOKUP_REQUIRED)`。已修：点对局前先保证完整查询——补全在跑就等它跑完，没补全就现在补一次，成功才进详情页；补全失败显示真实原因 + 重试 SnackBar，不进详情页。详情页本身也加了兜底：守卫 403 显示“需要先完整查询一次”，不再显示原始报错。测试（widget 测试，MockClient + 幂等键计数）：一次打开只自动补全一次；失败留可重试错误态（点重试再跑一次）；自动补全失败后点对局先补全再进详情页且全程无原始 403；补全一直失败时点对局只显示 SnackBar、不进详情页。
- **最近活跃 暂无比赛纪录（未在本地复现，解析已加固）**：链路逐层核对——后端存/取/切片均原样保留 `metadata.game_start`（`recordCompleteLookup` 存完整原始体，`slicedMatchesBody` 只按条数切，不剥字段）；App `parseMatches` 本来就读 `meta['game_start']`，Henrik 官方发布说明与 v4 文档确认该字段存在（秒级时间戳）。04:07 那 10 场的原始响应本地无法拿到（无 Henrik Key 直调、无库直查），丢点的确切位置未能复现。已做的加固：`_parseGameStart` 接受数字字符串；`parseMatches`/`parseMatchDetail` 增加键名兜底（`started_at`/`start_time`/顶层 `game_start`）；历史行本来就按 `startedAt` 显示日期，时间一到即显示。测试：v4 `meta` 形态秒/毫秒/数字字符串/顶层/别名均解析出时间；无时间字段仍为 null（不编造）。**若 2.0.2 真机仍显示暂无比赛纪录，下一步是抓一次该玩家的原始轻量响应再定位。**
- **赛季 e12aV27（真 bug，已修）**：`by_season` 键 `e12aV27` 的 act 部分不是数字，不符合 `e{ep}a{act}` 形态，旧代码原样返回原始 id，且该行全空（场次 —、段位/胜率暂无数据）。已修：`seasonDisplayName` 映射不上时返回“未知赛季”（新增 11 语言 `unknownSeason` key）；历史赛季卡片只显示有真实数据的行（`visibleSeasonRows`：场次 > 0 或有最终段位或胜场 > 0），全空行与 0 场 0 胜行直接隐藏，全空时整卡隐藏。测试：`e12aV27` → 未知赛季；已知赛季映射不变；空行过滤。
- **自动补全加固（已做）**：补全/刷新状态横幅钉在页面顶部（移出滚动区，往下翻也能看到失败原因和重试）；`_maybeComplete` 返回本次补全的 Future 供点对局等待；点对局时补全在跑则等待（item 3 同款逻辑）。测试：一次打开只自动补全一次（幂等键计数），失败后横幅重试可再触发。
- **后端未改动**：本轮 6 项全部是 App 侧修复，后端保持 1.3.1（无 1.3.2）。基线复核：后端 `npm test` 262/262（22 文件）+ `npx tsc --noEmit` 干净（2026-12-05 04:12 前跑出）。
- **仍未验证（留待真机）**：分析页胜率未知显示暂无数据、点对局先补全再进详情页的完整真机链路、补全失败横幅常驻顶部可见、最近活跃在真机恢复显示日期、赛季空行消失、2.0.1 未验证项仍未验证（头像上传/显示/跨手机、地图缩略图、关注超时重试、慢网刷新、红色主题真机效果、W/L/D 计数、RR 卡已去掉）。

## §11 2.0.3 / 后端 1.3.2（v4 形状根因修复，2026-12-05，本地测试，未真机/未部署验证）

| 内容 | 结果 | 时间 | 说明 |
| 2.0.3 五项修复（v4 胜负解析 / 后端索引提取 + 修复 / 刷新可重试失败补全 / started_at 验证 / 已存查询直接出胜负） | App **472/472**，后端 **270/270** | 2026-12-05 | `flutter test` 472 全过（基线 466，新增 6：`v203_v4_teams_test.dart` 5 + `v203_refresh_retry_test.dart` 1），`flutter analyze` 无问题；后端 `npm test` 270/270（23 文件，基线 262，新增 8：`tests/query-v4-index-repair.test.ts`），`npx tsc --noEmit` 干净。本地代码 + 测试层面完成，未推送、未部署、未真机验证 |

- **根因（真 bug，已修，生产库只读核查 2026-12-05 04:52–04:58）**：v3→v4 迁移（后端 1.2.12）改了已存对局形状，但三处提取仍读 v3 键名。已存 v4 对局（`抖音Ruthlessness#1012` 第一场实测结构）：`teams` 是数组，元素含 `rounds:{won:13,lost:11}` + `won` 布尔（Red 13-11 胜，Blue 11-13 负，Ruthlessness 在 Blue 队输了 11-13）；`metadata` 是 `match_id` / `game_length_in_ms` / `started_at`；`players` 是裸数组，队伍来自 `team_id`（无 `team` 字段）。10 场中 0 场含 `rounds_won`。后果：后端索引表里两个 v4 查询只有 0 条对局行 + 1 条玩家行（仅账号本人 puuid），守卫只读索引表 → `/query` 永远 403；App 读 `rounds_won` → 胜负全空、ACS 算不出；旧回填只在用户索引行数为 0 时才跑，该用户有 30 行旧 v3 索引 → 永不自愈。
- **后端 1.3.2（真 bug，已修）**：`extractMatchIds` 先读 `match_id`、再兜底 `matchid`；`extractPuuids` 先接受裸 `players` 数组、再兜底 `all_players`；`extractLifetimeMatches` 同款 v4 修复（原 `teams` map + `has_won` + `matchid` 导致 v4 终身对局全跳过、终身卡全空，第三个 v4 bug）；删除旧 `backfillLookupIndex`/`hasIndexedLookups`/`BACKFILL_ROW_LIMIT`，新增 `reindexStoredLookup` + `repairLookupsMissingIndex` + `repairAllMissingIndexRows(limit=50)`，守卫未命中时针对该用户缺失索引的查询重建索引（幂等 `ON CONFLICT DO NOTHING`）再复查；`src/index.ts` 启动时尽力跑一次全量修复（不阻塞启动）。`package.json` + `openapi.yaml` + `src/index.ts` 同步升 1.3.2。测试（8 个，Henrik 全部 stub，无真 key、无真网）：v4/v3 提取器双向；HTTP 完整查询写对索引 + 终身行（对局 2 条、玩家 2 条、终身胜负 [负, 胜]）；守卫未命中修复破损 v4 行（已有健康 v3 行时仍修复，修复后 `/query` 200、终身行出现、确实不存在的值仍未命中）；修复幂等（第二遍返回 0、行不变）；启动路径 `repairAllMissingIndexRows` 跨用户修复且第二遍为 0。
- **App 2.0.3 胜负解析（真 bug，已修）**：`_readTeamRounds` 先读 `rounds.won`/`rounds.lost`、再兜底 `rounds_won`（map/list 双分支）；新增 `_readTeamWon` 布尔兜底；`parseMatches` 胜负在回合数未知时退到本队 `won` 布尔；时长用 `game_length_in_ms ?? game_length`；`startedAt` 增加顶层 `m['started_at']`；`parseMatchDetail` 时长同款修复。核查结论：`_readMatchId` 本来就读 `metadata.match_id`（`_readMapOrNull` 同款，`matchid` 只是兜底）；伤害键本来就读 `stats.damage.dealt` / `stats.damage` / `damage.dealt`（v4 的 `stats.damage.dealt` 命中第一条），无需改。测试（5 个，夹具逐字段复刻生产第一场）：Blue 11-13 负 → `won=false`、`myRounds=11`、`otherRounds=13`、`matchId` 来自 `match_id`、`startedAt` 来自 `started_at`、时长来自 `game_length_in_ms`、ACS 208；一胜一负聚合胜率 0.5、胜 1 负 1、ACS 208 / ADR ~133.33；回合数缺失退到 `won` 布尔且不编造比分；v3 形状回归通过；已存查询端到端（`needsCompletion=false`，解析即出胜负/ACS，不触发补全）。
- **刷新可重试失败补全（真 bug，已修，2.0.2 仍存在）**：`_completeAttempted` 只在 `_load`/`_retryComplete` 重置，`_refresh` 从不重置 → 一次自动补全失败后，同页右上角刷新永远不再补全。已修：`_refresh` 在 `!_completing` 时重置 `_completeAttempted`（补全进行中不重置，避免并发第二次补全让免费用户多扣一次）。测试（1 个 widget 测试，MockClient）：自动补全失败一次 → 点右上角刷新 → 再跑一次完整查询并成功，页面出现 100.0%。
- **started_at 验证（确认无 bug）**：v4 的 `metadata.started_at` 是 ISO 字符串，`_parseGameStart` 的 `DateTime.tryParse` 路径直接解析；v4 夹具测试断言最近活跃出日期（`2026-12-04T12:43:32.000Z`）。2.0.2 的“最近活跃暂无比赛纪录”未在本地复现问题，现已确认：v4 形状下时间字段可解析，问题出在胜负/索引侧而非时间解析。
- **已存查询直接出胜负（已验证，无需新查询）**：后端 1.3.2 重建索引后，`refresh:true` 原样返回已存 JSON（不调 Henrik、不扣配额），App 2.0.3 解析该 JSON 即出胜负/ACS。验证方式：App 测试用后端 `refresh:true` 返回的已存 v4 JSON 形状（`{account, mmr, matches:{status,data:[…v4…]}, …}`）走 `parseMatches` + `_aggregate`，胜负/ACS 齐全且 `needsCompletion=false`；后端测试用同一形状走 HTTP `/query/complete` + 守卫，索引行与终身行齐全、`/query` 200。用户不需要为 Ruthlessness 重新查询。
- **仍未验证（留待真机/部署后）**：2.0.3 全部内容只在本地代码 + 测试层面完成：未推送、未部署、未真机验证；真机上 Ruthlessness 历史胜负/ACS/终身卡是否恢复、刷新重试是否生效、`/query` 守卫是否放行，均须 1.3.2 部署 + 2.0.3 安装后真机验证。2.0.2 未验证项（分析页胜率、点对局先补全链路、横幅常驻、最近活跃、赛季空行、2.0.1 未验证项）仍未验证。
