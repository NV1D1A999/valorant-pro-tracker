# 开源项目审查报告 — VALORANT PRO TRACKER / VALORANT PRO ADMIN

- 日期：2026-12-03（CST）
- 阶段：第一阶段 · 开源项目审查
- 审查方法：2026-12-03 通过 GitHub REST API（仓库元数据、文件树）与 raw.githubusercontent.com（README、LICENSE、package.json / Cargo.toml / pyproject.toml、关键源码文件）逐个核查；**没有 clone 后执行任何代码，没有运行任何项目**。所有日期均为 GitHub API 返回的 UTC 时间换算说明；星数、提交时间为核查当日快照。
- 已知背景（不重查，直接引用前期已验证结论并注明来源）：
  - Henrik API 已验证：Swagger 4.6.0，`https://api.henrikdev.xyz`，每次请求必带 API Key，affinity 只有 `ap/eu/na/kr/latam/br`（无 `cn`），无在线状态端点、无 IP 端点。来源：2026-12-03 浏览器任务验证（GOAL.md）。
  - ValoRecon 是 MIT、Tauri（Rust + Svelte）Windows 桌面应用，实时大厅靠本地 lockfile。来源：前期审查（GOAL.md），本次复核一致。
- 诚实声明：本报告只写核查到的事实；凡标注“待验证”的，均未验证，不得当作已验证。

---

## 总表：9 个项目一眼看

| # | 项目 | 许可证（文件位置） | 商业可用 | 语言 / 框架 | 最近推送 | 还在维护 | 需 Windows | 需 Riot 客户端运行 | 可云部署 | 可复用程度 |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | [Henrik-3/unofficial-valorant-api](https://github.com/Henrik-3/unofficial-valorant-api) | **无 LICENSE 文件**（仓库根目录无；`package/package.json` 声明 ISC，仅指 JS wrapper） | ⚠️ 受限（见 1.2） | JavaScript（wrapper）+ 托管 API 服务 | 2026-05-01 | 放缓（7 个月无推送） | 否 | 否 | 是（调托管 API） | 高（调用 API，不复用其代码） |
| 2 | [Rxwrzer/valorecon](https://github.com/Rxwrzer/valorecon) | MIT（`LICENSE`） | 是（须保留 MIT 声明） | Rust + Tauri v2 + Svelte | 2026-12-01 | 是 | 是 | 是（实时大厅） | 否（桌面应用） | 中（思路 + 统计口径，代码难直用） |
| 3 | [valentinps/valorant-companion](https://github.com/valentinps/valorant-companion) | **无 LICENSE 文件**（`package.json` 且 `"private": true`） | ❌ 否（无许可 = 保留所有权利，不可复制/分发） | TypeScript + Electron + React 19 | 2026-10-03 | 未知（仅 3 天提交史） | 是 | 是 | 否 | 低（仅可参考端点设计，不可抄代码） |
| 4 | [talhakoek/ValorantWebReplayer](https://github.com/talhakoek/ValorantWebReplayer) | MIT（`LICENSE`） | 是（须保留 MIT 声明） | HTML/JS + Node 脚本 + PowerShell | 2026-06-19 | 否（创建日后无提交） | 是 | 否（只需 .vrf 文件） | 否（本地解析 + 本地浏览） | 中（2D 回放查看器脚本可参考） |
| 5 | [axsddlr/vlrggapi](https://github.com/axsddlr/vlrggapi) | MIT（`LICENSE`） | 代码是；**数据是**（见 5.2，抓取 vlr.gg 有合规风险） | Python + FastAPI + httpx + selectolax | 2026-12-02 | 是（活跃） | 否 | 否 | 是（Docker） | 中（职业数据模块 + 工程模式可参考） |
| 6 | [dhinakar-v/ValoReview](https://github.com/dhinakar-v/ValoReview) | Apache-2.0（`LICENSE`） | 是（须保留声明 + 注明修改） | Python 3.11 + FastAPI + React 19 + three.js + C# .NET 10 解码器 | 2026-08-28 | 放缓（3 个月无推送） | 是 | 否（只需 .vrf 文件） | 否（本地 loopback 服务） | 中高（诚实标注体系 + 推断模型值得学；代码栈不同，难直搬） |
| 7 | [ZeonGames/unitick](https://github.com/ZeonGames/unitick) | MIT（`LICENSE`；内置解析器各保留自有 MIT） | 是（须保留 MIT 声明） | Python 3.11+ + React/TS（web/） | 2026-11-13 | ⚠️ 极早期（仅约 1 天提交史） | 否（解析需 Windows 二进制；macOS/Linux 也可跑） | 否（只需回放文件） | 否（本地应用） | 中（七表标准模式值得参考；整项目不建议依赖） |
| 8 | [michel-giehl/ValorantReplayParser](https://github.com/michel-giehl/ValorantReplayParser) | MIT（`LICENSE`） | 是（须保留 MIT 声明） | C# + .NET 10 | 2026-12-02 | 是（活跃） | 解析运行不限（.NET 10；示例为 Windows） | 否（只需 .vrf 文件） | 部分（可作解析服务/Worker，需 .NET 10） | **高（VRF 解析的技术基础）** |
| 9 | [ccjakje/vantage](https://github.com/ccjakje/vantage) | **无 LICENSE 文件**（`Cargo.toml` 自称 `license = "MIT"`、README 有 MIT 徽章，但仓库无 LICENSE 文件，GitHub API 识别为无许可证） | ❌ 暂否（补 LICENSE 文件前不可抄代码） | Rust + Tauri v2 + React/TS + Tailwind v4 | 2026-02-24 | 否（9 个月无推送） | 是 | 是 | 否 | 低（仅可参考 lockfile 读取思路，不可抄代码） |

说明：

- “最近推送”取 GitHub API `pushed_at`；“还在维护”据此 + 提交历史跨度综合判断，不是精确结论。
- “商业可用”只判断代码许可证；**所有项目都不代表 Riot 官方授权**，且 Henrik 与 Riot 官方 API 的使用条款另有约束（见各节）。
- “可云部署”指能否部署到服务器上为任意用户提供服务；本地客户端/本地回放类项目天生不能。

---

## 1. Henrik-3/unofficial-valorant-api

- 仓库：<https://github.com/Henrik-3/unofficial-valorant-api>
- 描述：Unofficial VALORANT API using the VALORANT Ingame API。563 stars，21 forks，4 个 open issues（核查当日）。
- 注意：**这个仓库本身不是 API 服务器**。仓库只有 13 个文件，核心是 `README.md` + `package/` 里的 JS wrapper（`package/package.json`，版本 2.3.0-stable.0）；真正的 API 是托管服务 `https://api.henrikdev.xyz`。我们复用的是“调用托管 API”，不是部署这份代码。

### 1.1 许可证

- **仓库根目录无 LICENSE 文件**（GitHub API `license: null`；raw 取 `LICENSE` / `LICENSE.md` 均 404）。`package/package.json` 声明 `"license": "ISC"`，仅指 JS wrapper 的许可证。
- README 的 API 使用条款（不是开源许可证，是服务方规则）：
  - 必须取得用户同意才能使用其数据；未经同意的分析服务会被封禁；
  - **不允许大型分析项目**（"Big analytic projects"），原因是数据隐私与 RSO 要求；
  - 不允许公开商店查询器；
  - 不允许违反 Riot ToS 的用途（隐藏名、账号买卖查询等）。
  - 付费档（Production/Custom Key）与“项目有付费 tier”需订阅 Patreon level 4/5。
- 结论：**不能把 Henrik 当成可自由商用的开源代码**。我们能做的是按其条款调用托管 API，且我们的产品形态（带 ¥29.90 付费 VIP 的大型分析平台）正好踩在“大型分析项目 + 付费 tier”这条线上——**这是本项目最大的合规风险点**，必须在后续阶段与 Henrik 方确认（或准备替代数据源），不能默认没问题。

### 1.2 语言、框架、依赖

- JS wrapper：`axios ^0.27.2`（2022 年的版本，**已陈旧**；但我们不直接用这个 wrapper，我们用自己的 Dart/Node HTTP 客户端直调 API，所以这条不影响我们）。
- README 自认各语言 wrapper 均已过期（JS v2.3.0、Python v3.0.2 等，表格中标 ❌ Up To Date?）。

### 1.3 维护状态

- 创建 2021-01-10；最近推送 2026-05-01T14:21:42Z（核查当日已 7 个月无推送）；仓库 `updated_at` 2026-12-01（有 issues / 元数据活动，不等于代码更新）。API 服务本身仍在运行（Swagger 4.6.0，前期已验证）。
- 依赖失效：wrapper 依赖 axios 0.27.2 可安装但陈旧；服务侧无从核查。

### 1.4 运行条件与整合

- 不需要 Windows、不需要 Riot 客户端；云端 Node 后端直接 HTTPS 调用，Key 放服务器环境变量（符合我们架构要求）。
- 地区：affinity 只有 `ap/eu/na/kr/latam/br`，**无 `cn`**；国服不在 Henrik 支持范围。
- 端点（前期 Swagger 4.6.0 已验证）：account v1/v2、MMR v1/v2/v3、MMR history、matches v3/v4、match 详情 v2/v4、stored-matches、leaderboard、content（唯一内容端点）、agent-mastery、Premier、esports、store 等。**无在线状态端点，无 IP 端点。**

### 1.5 数据能力（逐回合 / 经济 / 坐标 / VRF）

- 逐回合击杀顺序：**待验证**（match 详情 v2/v4 的字段级验证尚未做；前期结论明确写着“字段级验证仍待一次真实带 Key 调用”——本报告不替它验证）。
- 每回合经济 / 购买：**待验证**，同上。
- 坐标 / 移动轨迹：**不支持**（Henrik 不提供玩家坐标；无任何回放/位置端点）。
- VRF 回放解析：**不支持**（与 .vrf 文件无关）。
- 爆头率 / ACS / 经济是否在 match 详情里返回：**待验证**，不得默认有。

---

## 2. Rxwrzer/valorecon（ValoRecon）

- 仓库：<https://github.com/Rxwrzer/valorecon>
- 描述：轻量原生 Windows 应用，实时追踪 VALORANT 大厅：段位、近期数据、组队情况。Tauri（Rust + Svelte）。0 stars，0 forks（核查当日；2026-07-24 才创建的新项目）。

### 2.1 许可证

- MIT，`LICENSE` 文件存在。允许商业使用、修改、二次开发、收费分发，须保留版权与许可声明。

### 2.2 语言、框架、依赖

- Rust（`src-tauri/Cargo.toml`，valorecon 0.4.6，tauri 2、tokio、reqwest、serde）+ Svelte 前端（`package.json`）。构建要求 Rust + Node.js 18+ + Tauri v2 依赖。
- 依赖未见失效（均为当前主流版本）。

### 2.3 维护状态

- 创建 2026-07-24；最近推送 2026-12-01T20:25:11Z；**在维护**。

### 2.4 运行条件与整合

- **Windows 桌面应用，必须 Windows。实时大厅必须本机运行着 VALORANT**，通过读取游戏写在磁盘上的 lockfile 接本地客户端 API（只读，不注入进程、不读内存、不改文件）。
- 任意玩家查询走 HenrikDev API（可选，需用户自己填免费 Key）。
- **不能云部署**：实时大厅部分离不开玩家自己的电脑；我们的 Flutter 用户端 + Node 后端**不能复用其 Rust/Tauri 代码本身**。

### 2.5 可实际复用的

- Henrik 查询模式、共享限流预算（Riot 本地 API 约 45 请求/60 秒，滑动窗口）、缓存策略、用户自填 Key 的模式；
- 统计口径：KDA / ACS / ADR / HS% / 胜率、组队识别思路（同队玩家在缓存对局中同组过）。
- 不能复用：实时大厅、段位展示的桌面端代码；无逐回合、无经济、无坐标、无 VRF。

### 2.6 数据能力

- 逐回合击杀顺序：**不支持**。每回合经济 / 购买：**不支持**。坐标 / 移动轨迹：**不支持**。VRF 回放解析：**不支持**。

---

## 3. valentinps/valorant-companion（Valorant Companion）

- 仓库：<https://github.com/valentinps/valorant-companion>
- 描述：Windows 桌面 companion，基于本地 Riot Client API：个人资料与段位、近期对局与 RR 变化、组队、选角、大厅、每日商店、好友实时状态、任意已结束对局的对局视图。

### 3.1 许可证 ⚠️

- **仓库无 LICENSE 文件**（GitHub API `license: null`；raw 取 `LICENSE` 404），且 `package.json` 声明 `"private": true`。
- 结论：**无许可证 = 保留所有权利。不可复制、不可分发、不可整合进收费产品**。只能阅读、参考设计思路。README 明确写着“Unofficial，这些端点不受 Riot 支持，随时可能随补丁变化”。

### 3.2 语言、框架、依赖

- TypeScript + Electron（`electron ^44.5.1`）+ React 19 + Vite（electron-vite 5）。`src/main/endpoints/` 下每个 Riot 端点一个声明式、带类型的定义（local / player / store / pre-game / core-game / party）；`src/main/services/` 把原始响应转成展示用视图模型；前后端用 `src/shared/ipc.ts` 的类型化 IPC 契约通信。

### 3.3 维护状态

- 创建 2026-09-30，推送 2026-10-03T22:23:08Z，0 stars。**只有约 3 天的提交历史**，维护状态未知，不能当作稳定依赖。

### 3.4 运行条件与整合

- **Windows + 必须本机运行着 Riot 客户端**：借用本机 Riot Client 的会话（lockfile → token），连本地 API + WebSocket，再调 `pd / glz / shared.a.pvp.net`。
- **只能查登录本机客户端的那个账号自己的数据**，不能在云服务器上查任意玩家。**不能云部署，不能整合进我们的后端。**
- 另有产品红线：README 明确写 Riot 会封禁自动锁人工具，锁人只能由用户自己点 Lock in。

### 3.5 数据能力（本清单中唯一有逐回合经济的）

- 逐回合分析：**支持（仅限本机登录账号自己的对局）**——README 明确写对局视图有“scoreboard with first kills, multi-kills and premades, round-by-round timeline with kill feed, spike events and economy”（逐回合时间线 + 击杀信息 + 下包事件 + 经济）。
- 坐标 / 移动轨迹：**不支持**（本地客户端 API 不给坐标）。
- VRF 回放解析：**不支持**。
- 可复用：**仅思路**——端点声明式定义、服务层转视图模型、IPC 契约分层。**代码一行都不能抄**（无许可证）。

---

## 4. talhakoek/ValorantWebReplayer

- 仓库：<https://github.com/talhakoek/ValorantWebReplayer>
- 描述：把本地 `.vrf` 文件变成浏览器里可拖动的 2D 小地图回放查看器。**Windows-only。** 35 stars，2 forks。

### 4.1 许可证

- MIT，`LICENSE` 文件存在。允许商业使用、修改、二次开发、收费分发，须保留声明。`CREDITS.md` 明确致谢上游。

### 4.2 语言、框架、依赖

- 浏览器查看器（`viewer/index.html`）+ Node 脚本（`scripts/extract-stream.mjs`、`build-abilities.mjs`、`serve.mjs`）+ PowerShell 编排（`process.ps1`）+ `install-prereqs.ps1`（winget 装 Node.js 20 LTS）。
- **解析器本身不在本仓库**：用的是 `michel-giehl/ValorantReplayParserPlayground` 的打补丁分支（约 120 行补丁，暴露 channel-open 事件以提取技能位置）编译出的 `ValorantReplayParser.exe`（.NET 10 自包含），从本仓库 Release 下载。注意：**Playground 是另一个仓库，不是第 8 项的 `michel-giehl/ValorantReplayParser`**，不要混淆。
- 依赖：Node 20、.NET 10（解析器二进制已自包含）；地图/特工元数据在浏览器里调 `valorant-api.com` 公共 CDN（无鉴权）。

### 4.3 维护状态

- 创建 2026-06-19，**最近推送就是创建日 2026-06-19T19:17:39Z，此后无提交**（`updated_at` 2026-11-21 只是仓库元数据活动）。**不在积极维护。**

### 4.4 运行条件与整合

- Windows-only；输入是玩家自己电脑上 `%LOCALAPPDATA%\VALORANT\Saved\Demos\` 里的 `.vrf`；不读 lockfile、不调 `pvp.net`、不需要 API Key；解析产物是本地文件夹，用本机 Node 静态服务器在 `http://127.0.0.1:8123/` 看。
- **不能云部署**：.vrf 文件只在玩家自己的 Windows 电脑上；服务器拿不到别人的回放文件。我们的后端不能直接复用，但“用户上传自己的 .vrf → 服务端/本地解析 → 浏览器看 2D 回放”这个产品形态可以参考。

### 4.5 数据能力（README 自带对照表，最诚实的一家）

- 支持：玩家在小地图上的位置、回合时间线 + 拖动、技能（烟、墙等）、下包/拆包时间点、`ProfileName` + 段位。
- **不支持**（README 明确列出）：排位赛里的真实玩家名（RiotID，匿名化）、每名玩家的特工图标、KDA + 比分、**击杀者/受害者归属**、击杀瞬间真实瞄准方向。
- 每回合经济 / 购买：**不支持**（未提供）。
- 坐标 / 移动轨迹：**支持（仅限用户自己提供的 .vrf）**。
- VRF 回放解析：**支持（通过上游 Playground 解析器二进制）**。
- 可复用：`scripts/` 的三段式管线（decode → extract positions/events → build abilities）与 `viewer/index.html` 的 2D 回放思路（MIT）。

---

## 5. axsddlr/vlrggapi

- 仓库：<https://github.com/axsddlr/vlrggapi>
- 描述：vlr.gg（VALORANT 职业赛事网站）的非官方 REST API，把赛事结果、实时比分、数据、新闻变成干净 JSON。229 stars，91 forks。

### 5.1 许可证

- MIT，`LICENSE` 文件存在。代码允许商业使用、修改、二次开发、收费分发，须保留声明。

### 5.2 许可证之外的合规注意

- 代码是 MIT，但**数据是抓取 vlr.gg 网站得来的**。README 明确写托管实例 `https://vlrggapi.vercel.app` **目前已下线**（超出免费额度），现阶段只能自托管。把抓来的职业数据放进收费产品前，需评估 vlr.gg 的使用条款与抓取合规性；本报告不替它背书。
- **职业赛事数据绝不能冒充普通玩家排位数据**（用户已明确要求；本报告重申）。

### 5.3 语言、框架、依赖

- Python 3.11+（CI 测 3.11–3.15；Docker 镜像用 Python 3.14）+ FastAPI + httpx + selectolax + cachetools + uvicorn；`uv.lock` 锁定版本；`pyproject.toml` 依赖均有精确版本（httpx==0.28.1、fastapi==0.164.0 等），**依赖未失效**；自带 pytest 测试套件（`tests/`，含端点、抓取器、限流、缓存测试）。

### 5.4 维护状态

- 创建 2021-05-20；最近推送 2026-12-02T14:21:24Z；**活跃维护**（9 个项目里维护状态最好的一档）。

### 5.5 运行条件与整合

- 不需要 Windows、不需要 Riot 客户端；`docker compose up --build` 或 `uv run python main.py`（本地 `http://127.0.0.1:3001`），可部署到云服务器。v2 路由（`/v2/match/{id}/details`、`/v2/match/{id}/logs` 等）+ 交互式文档在 `/`。
- 整合方式：作为独立的“职业赛事数据”微服务放在我们后端旁边，**与普通玩家查询完全隔离**，前端明确标注“职业赛事”。

### 5.6 数据能力（仅限职业比赛）

- 逐回合：**支持（职业比赛）**——每图玩家数据（K/D/A、ACS、评分）、逐回合数据、击杀矩阵、经济分解、地图 BP；`/v2/match/logs` 有逐回合 2D 回放（每次击杀、下包、拆包的位置、血量、装备）。
- 每回合经济：**支持（职业比赛）**——economy / economy_by_map 字段。
- 坐标 / 移动轨迹：**职业比赛的逐回合 2D 回放位置支持**；普通玩家**不支持**。
- VRF 回放解析：**不支持**（与 .vrf 无关）。
- 普通玩家查询：**不支持**（vlr.gg 只有职业选手/队伍/赛事）。

---

## 6. dhinakar-v/ValoReview

- 仓库：<https://github.com/dhinakar-v/ValoReview>
- 描述：桌面回放查看器，读本地 `.vrf`：解码位置、在 2D/3D 地图上画回合。5 stars。README 约 44 KB，是 9 个项目里文档最严谨的一家。

### 6.1 许可证

- **Apache-2.0**，`LICENSE` 文件存在。允许商业使用、修改、二次开发、收费分发；须保留版权与许可声明、**注明修改**，且 Apache 对专利有明确授权与终止条款（比 MIT 多一层专利保护/约束）。

### 6.2 语言、框架、依赖

- Python 3.11（uv 管理）+ FastAPI（`libraries/vrfserve/`，10 个路由，只做转发不决策）+ React 19 + three.js（`web/`）+ C# .NET 10 位置解码器（`csharp/VrfPositions/`，源码在仓库、二进制不入库）+ Tauri 桌面壳（`desktop/`）。
- 分层严格：容器（stdlib）→ 构建门禁（payload transform）→ 解码器（C#）→ 模型（`libraries/vrfview/`：loader / tracks / infer / names / state）→ 列表 → 服务 → 浏览器；`tests/test_layering.py` 会检查分层不被破坏。
- 依赖未见失效；但前置条件多：Windows、Python 3.11、Node、.NET 10 SDK（要位置需编译解码器）、可选 Oodle 运行时（`oo2core_*_win64.dll`）。

### 6.3 维护状态

- 创建 2026-08-21；最近推送 2026-08-28T07:58:52Z（**3 个月无推送**）；`updated_at` 2026-11-02。**维护放缓**，且项目自认处于研究性质。

### 6.4 运行条件与整合

- **Windows-only**（启动器全是 `.bat`）；本地 loopback 服务 `http://127.0.0.1:8000`；只读本地 `.vrf`，不联网（除了下载美术资源）、不登录、不需要 Key。
- **不能云部署**：.vrf 在玩家自己电脑上；我们的 Flutter/Node 后端不能直接跑它（Python + C# + Windows 栈不同），**只能移植思路与模型**。

### 6.5 数据能力（最关键的一节）

- 位置 / 轨迹：**支持（仅限用户自己的 .vrf）**——真实地图坐标上的十名玩家、2D 雷达 + 3D 场景、回合时间线、技能落点（能力是 actor，位置可解码）。
- 击杀：**支持**——回合与击杀在文件明文里；队伍用“击杀图的二部图二染色”推断（103 个样本中 103 次把重复特工分到不同半场）。
- 每回合经济：**不支持（真实值）**——README 明确写：玩家名、段位、**每回合经济**在 Riot 的 `val-match-v1` 里，而该接口在个人开发 Key 上**全部 403**（每个端点，包括 `/matches/{matchId}`，在解析对局 ID 之前就 403）。因此 ValoReview 里显示的血量、护甲、**经济、持有武器、攻防方**都是**模拟值**（SIMULATED 标记 + 文字说明），按真实事件驱动（经济按真实回合胜者发放、换边在真实换边点），但**不是真实数据**。这是一个必须抄作业的诚实做法：模拟值必须打 SIMULATED 标记，绝不能当真实经济展示。
- 版本门槛：**只有 23/103 个参考录像可播放**——payload transform 按游戏构建版本注册，不支持的构建直接拒绝（明确不做“最接近版本” fallback）；`12.10`、`12.11`、`13.00`–`13.02` 的 transform 移植自第 8 项，`13.04` 是作者自己从录像里推导的。
- 可复用：诚实标注体系（read / decoded / looked up / inferred / simulated 四档标签）、`infer.py` 的队伍推断、`tracks`/`state_at` 回放模型、视线近似做法（对雷达图 alpha 通道做射线检测，并注明是近似、无碰撞/导航网格/高度数据）。

---

## 7. ZeonGames/unitick

- 仓库：<https://github.com/ZeonGames/unitick>
- 描述：读完赛回放（`.dem` / `.vrf` / `.rec`），解释每一次死亡、给出换种打法的生存概率；CS2 还能评分。Python + React/TS。0 stars，0 forks。

### 7.1 许可证

- MIT，`LICENSE` 文件存在；内置解析器各保留自有 MIT 许可（`tools/` 下有 `LICENSE.vrfkit`、`LICENSE.r6-dissect`、`NOTICE.vrfkit.md`、`SOURCES.txt` 写明工具来源与提交）。允许商业使用、修改、二次开发、收费分发，须保留声明。

### 7.2 语言、框架、依赖

- Python 3.11+（polars、numpy；`[cs2]` 可选 awpy≥3.1；`[all]` 含测试）+ `web/` React + TypeScript（Vite）。VALORANT 解析靠内置的 `tools/vrfkit`（Rust 实现的 vrfkit，MIT，作者 wbxs2077，含从第 8 项移植的补丁）+ `tools/vrfkit.exe`（Windows 二进制）。
- 依赖未见失效；但 VALORANT 部分依赖 Windows 二进制 `vrfkit.exe`，跨平台部署受限。

### 7.3 维护状态 ⚠️

- 创建 2026-11-12，**最近推送 2026-11-13T21:28:20Z——整个仓库只有约 1 天的提交历史**，0 stars。**9 个项目里最早期、风险最高**，不能作为整项目依赖。

### 7.4 运行条件与整合

- 只读完赛回放文件，不碰运行中的游戏（README 明确写对 Vanguard / VAC / BattlEye 安全）；本地应用与报告服务只绑 `127.0.0.1`，不上传任何数据。`unitick watch` 可监听本地 `Demos` 文件夹。
- **不能云部署**：回放文件在玩家自己电脑上；我们的后端不能直接用它，但它的**七表标准模式**（见 7.5）值得参考。

### 7.5 数据能力（VALORANT 部分）

- 位置 / 轨迹：**支持（仅限用户自己的 .vrf）**——128 Hz 位置、yaw、pitch，十名玩家；击杀（击杀者/受害者/武器/爆头）、伤害、开火、技能/烟/墙 actor 位置、下包/拆包/爆炸、回合开始与换边。
- 名字：**不支持真实名**——回放里没有显示名，玩家按特工标注；队伍靠开局出生点分组推断。
- 每回合经济 / 购买：**不支持**——七表标准模式（`rounds` / `frames` / `kills` / `damages` / `shots` / `utility` / `objectives`）里**根本没有经济表**；`src/unitick/adapters/valorant.py` 全文无 "economy" 字样。
- “换种打法生存概率”（what-if）：**仅限 CS2**（82 个职业 demo 建的职业情境库）；VALORANT 适配器里无 what-if。**不得把 CS2 的 what-if 能力说成 VALORANT 也有。**
- 样本：自带 6 场真实 VALORANT 对局（1 场排位、5 场极速），含 `.vrf` 原文件与解析后的 parquet，可用于离线测试解析管线。
- 可复用：七表标准模式（所有游戏统一写同一套表，分析层与 UI 只看这七张表）是**最值得抄的设计**；vrfkit 的捆绑方式（`tools/` + SOURCES.txt）是合规捆绑第三方解析器的范本。

---

## 8. michel-giehl/ValorantReplayParser

- 仓库：<https://github.com/michel-giehl/ValorantReplayParser>
- 描述：读 VALORANT 回放文件（`.vrf`），输出原生解码事件与回放元数据。明确写着“窄而专的 VALORANT 解析器，不是通用虚幻回放解析器”。42 stars，13 forks。

### 8.1 许可证

- MIT，`LICENSE` 文件存在；另有 `THIRD-PARTY-NOTICES.md`。允许商业使用、修改、二次开发、收费分发，须保留声明。

### 8.2 语言、框架、依赖

- C# + .NET 10（`global.json`、`.sln`，797 个文件）；NuGet 包 `ValorantReplayParser`，当前 `0.1.0-alpha.3`，**实验性质**（README 明确写回放格式与公开 API 都可能变）。含 CI（build.yml、integration.yml）与 SonarCloud 质量门禁、NUnit 测试项目。
- 依赖：Oodle 解压（`Replay.Encoding`）；无其他重型依赖。

### 8.3 维护状态

- 创建 2026-06-16；最近推送 2026-12-02T10:55:48Z；**活跃维护**。CHANGELOG 完整（0.1.0-alpha.3 的迁移指南在列）。

### 8.4 运行条件与整合

- 只需要 `.vrf` 文件，不需要 Windows（.NET 10 跨平台；示例命令为 Windows PowerShell，但库本身不限 Windows）、不需要 Riot 客户端。CLI 可导出 JSON（`export` 命令，JSON schema v9）。
- **整合方式**：作为我们 VRF 解析的**技术基础**——在后端旁边跑一个 .NET 10 解析 Worker/ sidecar（或调其 CLI 导出 JSON 再入库），而不是把 C# 代码塞进 Flutter/Node。
- **硬限制：版本门禁**。完整解析只支持明确注册的分支：`++Ares-Core+release-11.06` 至 `13.11`（含中国 `13.05` / `13.09`）；未注册分支直接早期失败，**不猜兼容**。新版本 VALORANT 发布后，解析会断，直到有人移植新 transform。

### 8.5 数据能力（README 自带进度表）

| 领域 | 状态 |
|---|---|
| 玩家移动（Movement） | ✔ |
| 特工（Agents） | ✔ |
| 技能（Abilities） | 🚧 进行中 |
| 枪法（Gunplay，含开火事件 `ValorantShotReceived`） | ✔ |
| 游戏状态（Game State） | ❌ |
| 世界状态（World State） | ❌ |
| 稳定公开 API | ❌ |

- 经济：**半支持**——线上有原始描述符（`MoneyManagementComponentDescriptor` 的 credits、`OwnerExclusivePlayerInfoDescriptor.RoundInfos` 的每回合经济/配装更新、`PurchasedItemComponentDescriptor` 的购买来源），但 README 明确写“身份合并、经济快照合并、武器名解析、经济差值、每回合购买分类**属于分析器，不属于解析器**”。即：**解析器只给原始 wire 数据，经济分析要我们自己写**。
- 逐回合击杀顺序：**部分支持**——移动/开火/击杀类派生事件在 `Replay.Valorant.Events` 项目里（需包一层 `ValorantEventEnricher` 并在读完后调 `Complete()`）；核心解析器本身只发 `ActorSpawned` / `ActorClosed` / `ExportGroupReceived` / `RpcReceived` / `NetGuidExported` 五类原生事件。
- 坐标 / 移动轨迹：**支持（仅限用户自己的 .vrf）**。
- VRF 回放解析：**支持——这就是它的本职**，是 9 个项目里最底层的解析基础。

---

## 9. ccjakje/vantage（Vantage）

- 仓库：<https://github.com/ccjakje/vantage>
- 描述：极简 VALORANT 对局追踪器：实时玩家数据。Rust + Tauri v2 + React + TypeScript + Tailwind v4。0 stars，0 forks。

### 9.1 许可证 ⚠️

- **仓库根目录无 LICENSE 文件**（GitHub API `license: null`；raw 取 `LICENSE` / `LICENSE.md` 均 404）。但 `Cargo.toml` 写 `license = "MIT"`，README 有 MIT 徽章与页脚 “Built with Rust + Tauri · MIT License”。
- 结论：**自称 MIT，但无 LICENSE 文件 = 许可证不成立**。在作者补 LICENSE 文件（或书面确认）之前，**一行代码都不能抄进收费产品**。只能参考思路。

### 9.2 语言、框架、依赖

- Rust（`Cargo.toml`，vantage 0.1.0，tokio、reqwest、serde）+ Tauri v2 + React/TS。依赖均为常规版本，未见失效。

### 9.3 维护状态

- 创建 2026-02-22；最近推送 2026-02-24T18:08:52Z（**9 个月无推送**）；**不在积极维护**。

### 9.4 运行条件与整合

- **Windows-only，必须本机运行着 VALORANT**：读 `%LOCALAPPDATA%\Riot Games\Riot Client\Config\lockfile` 认证本地 API。README 自认“读本地 API 是灰色地带”，不改内存、不注入进程。
- **不能云部署**，不能查任意玩家；`config.toml` 默认 region/shard 为 `eu`。

### 9.5 数据能力

- 支持：实时对局（选角看 5 名队友段位/胜率/爆头率/最高段位/等级/疑似小号标记；局内加敌队；赛后 ACS/KDA/爆头率/首杀）、最近 20 场历史（直接从本地 API 取，即使 Vantage 没开着也能取）。
- 逐回合击杀顺序：**不支持**。每回合经济 / 购买：**不支持**。坐标 / 移动轨迹：**不支持**。VRF 回放解析：**不支持**。
- 可复用：**仅思路**——`src/lockfile.rs` / `src/local_api.rs` 的 lockfile 读取方式、`src/analysis.rs` 的小号判定思路。代码须等许可证补齐后才能谈复用。

---

## 数据能力对照表（哪些字段谁有）

“✔”= 该来源可提供；“✘”= 不提供；“待验证”= 尚未做真实调用验证，不得默认有；“仅自己”= 只限登录本机客户端 / 自己电脑上的 .vrf 的那个玩家。

| 数据 / 能力 | Henrik 托管 API | 本地客户端 API（Companion / Vantage / ValoRecon 大厅） | VRF 回放（Parser / WebReplayer / ValoReview / unitick） | vlr.gg（vlrggapi，职业） |
|---|---|---|---|---|
| Riot ID 查询、资料、段位、RR、等级 | ✔ | ✔（仅自己） | ✘（排位赛匿名） | ✘（职业选手档案，非 Riot ID 查询） |
| 历史对局、胜率、K/D、KDA | ✔ | ✔（仅自己，最近 20 场） | ✘（无段位/历史） | ✘ |
| ACS / ADR / 爆头率 | **待验证**（match 详情字段未验证） | ✔（仅自己） | 部分（unitick 有 ADR/KAST/HS% 的记分板；WebReplayer ✘ KDA） | ✔（职业） |
| KAST、首杀/首死、多杀 | **待验证** | ✔（Companion 记分板有首杀/多杀） | 部分（unitick kills 表可算；ValoReview 击杀图可算） | ✔（职业） |
| 单场 10 名玩家比分板 | ✔（match 详情） | ✔（仅自己） | 部分（ValoReview 有十名特工；名字匿名） | ✔（职业） |
| 逐回合击杀顺序、击杀武器 | **待验证** | ✔（Companion 逐回合时间线 + 击杀信息） | 部分（ValoReview/unitick 有击杀事件；WebReplayer ✘ 击杀归属） | ✔（职业，logs） |
| 下包 / 拆包事件 | **待验证** | ✔（Companion 有 spike 事件） | ✔（VRF 有 TimedBomb / spike 事件） | ✔（职业） |
| 每回合经济、购买 | **待验证** | ✔（Companion 有 economy；**仅自己**） | ✘ 真实值（ValoReview 明确写是模拟值；Parser 只有原始 wire 描述符，需自写分析器） | ✔（职业） |
| 玩家坐标 / 移动轨迹 | ✘ | ✘ | ✔（**仅限用户自己上传的 .vrf**；128 Hz） | ✔（职业逐回合 2D 回放） |
| 2D / 3D 地图回放 | ✘ | ✘ | ✔（WebReplayer 2D；ValoReview 2D+3D；unitick 2D+3D） | ✔（职业 2D） |
| 技能使用位置 | ✘ | ✘ | ✔（VRF ability actor 位置） | 部分（职业 logs） |
| 实时在线状态 | ✘（无端点） | 部分（Companion 好友实时状态，**仅自己的好友**） | ✘ | ✘ |
| 玩家 IP / 属地 | ✘（无端点） | ✘ | ✘ | ✘ |

---

## 不能实现 / 暂不支持清单（诚实上限）

以下每一条都是本次审查确认的上限，不是待办遗漏：

1. **任意玩家的逐回合经济 / 购买——暂不支持。** 唯一确认可行的来源是本机登录账号的本地客户端 API（Companion 的逐回合时间线 + economy）；Henrik 是否返回该字段**待验证**；VRF 里没有真实经济（ValoReview 明确写是模拟值，且 `val-match-v1` 在个人开发 Key 上全部 403）。在验证通过前，对局详情里的经济字段必须显示“暂无数据”，不得用模拟值冒充。
2. **任意玩家的移动轨迹 / 坐标——不支持。** 只有玩家自己电脑上的 `.vrf` 文件里有 128 Hz 位置；服务器拿不到别人的回放文件，也不能假装能读。产品形态只能是“用户自己上传 .vrf → 解析 → 看自己的回放”。
3. **任意玩家的实时在线状态 / IP 属地——不支持。** 9 个项目里没有任何一家提供；Henrik 无相关端点；本地客户端只能看到自己的好友状态。
4. **职业数据冒充排位数据——禁止。** vlrggapi 只有职业比赛数据（且托管实例已下线，只能自托管），必须与普通玩家查询完全隔离并明确标注。
5. **iOS / Android 直接读本地客户端或 .vrf——不支持。** lockfile 与 `.vrf` 只存在于 Windows PC；手机端只能查 Henrik（任意玩家）或看已解析好的回放。
6. **VRF 解析会被游戏版本打断——已知限制。** 解析器按构建分支注册 transform（Parser 支持到 13.11；ValoReview 参考库 103 个录像只有 23 个可播放）；VALORANT 每次大版本更新都可能让解析失效，直到 transform 被移植。必须在产品里对不支持的版本明确报错，而不是静默失败或编数据。
7. **Henrik 的合规上限——最大风险。** Henrik 仓库无 LICENSE 文件，服务条款明确禁止大型分析项目与公开商店查询器，且有付费 tier 需订阅 Patreon level 4/5；我们的产品（带付费 VIP 的分析平台）正好落在该条款的边界上。**上线前必须取得 Henrik 方的明确许可或准备替代数据源**，不能默认合规。
8. **无许可证的两个项目（Companion、Vantage）代码不可复用。** 只能参考思路；Vantage 须等作者补 LICENSE 文件后才能谈。
9. **unitick 不能作为整体依赖。** 仅约 1 天提交史、0 stars、v0.1.0；可参考其七表标准模式与 vrfkit 捆绑方式，不可把整项目接进产品。
10. **ValorantWebReplayer 已停止维护**（创建日后无提交），且其解析器来自另一个仓库的打补丁分支（Playground，非第 8 项）；复用其查看器脚本时须自行承担维护。
11. **ValoReview 的经济、血量、护甲、持有武器是模拟值**——复用其模型时，模拟值必须保留 SIMULATED 标记，不得去掉标记当真实数据展示。
12. **vlrggapi 托管实例已下线**——职业数据模块必须自托管（Docker），且抓取合规性需另行评估。

---

## 复用结论：哪些代码/思路实际复用，哪些只能参考

### 建议实际复用的

| 复用对象 | 复用内容 | 方式 | 许可证义务 |
|---|---|---|---|
| Henrik 托管 API | 任意玩家查询（account / MMR / matches / match 详情 / leaderboard / content） | Node 后端直调 `api.henrikdev.xyz`，Key 放服务器环境变量 | 遵守服务条款（用户同意、禁大型分析项目条款待确认）；不是代码复用，无 LICENSE 义务，但有服务方规则义务 |
| michel-giehl/ValorantReplayParser（MIT） | VRF 解析的技术基础：.NET 10 解析器 + CLI JSON 导出 | 后端旁跑 .NET 10 解析 Worker / 调 CLI 导出 JSON 再入库 | 保留 MIT 声明 |
| talhakoek/ValorantWebReplayer（MIT） | 2D 回放查看器管线（decode → positions/events → abilities）与 `viewer/index.html` | 参考/移植脚本到我们的回放查看器 | 保留 MIT 声明 |
| ZeonGames/unitick（MIT） | 七表标准模式（rounds / frames / kills / damages / shots / utility / objectives） | 作为我们回放数据入库的 schema 设计参考 | 保留 MIT 声明（若抄 schema 定义） |
| dhinakar-v/ValoReview（Apache-2.0） | 诚实标注体系（read / decoded / looked up / inferred / simulated）、队伍推断、回放模型 | 移植思路；直接抄代码须遵守 Apache-2.0 | 保留声明 + 注明修改 |
| axsddlr/vlrggapi（MIT） | 职业赛事数据模块、FastAPI 工程模式（分级限流、缓存、ETag） | 独立微服务，自托管 Docker | 保留 MIT 声明；数据合规另评估 |

### 只能参考、不可直接复用的

- **Companion（无许可证）**：端点声明式定义、服务层转视图模型、逐回合时间线设计——只看思路，一行代码不抄。
- **Vantage（无 LICENSE 文件）**：lockfile 读取、小号判定思路——只看思路，等许可证补齐后再谈。
- **ValoRecon（MIT 但栈不同）**：Henrik 查询模式、共享限流预算、缓存策略——Rust/Tauri 代码进不了 Flutter/Node，只复用模式。
- **ValoReview / unitick 的整项目**：栈（Python + C# + Windows）与我们的 Flutter + Node + PostgreSQL 不同，且 ValoReview 维护放缓、unitick 极早期——只移植模型与标注体系。

### 自行开发的

- Flutter 用户端、Node.js/TypeScript 后端、PostgreSQL 数据层、会员/订单/人工核账、VALORANT PRO ADMIN、i18n（11 种用户端语言）、PRO 综合评分公式、经济分析器（在 Parser 的原始 wire 描述符之上自己写购买分类与经济快照）、VRF 上传与解析编排。

---

## 验收报告对应关系（第十一节）

本报告覆盖验收项第 1 项（许可证审查）与第 11 项（VRF 解析测试结果——**本次为文献审查，未做真实 .vrf 解析测试**）、部分第 10 项（地图轨迹实际支持程度：仅限自有 .vrf / 职业数据）。其余验收项（真实接口清单、亚服/其他地区测试、真实截图、会员/管理员测试、安全检查）**不在本次审查范围内**，须在第二、三、六、九阶段分别验证，本报告不替它们背书。

## 资料来源（核查当日）

- GitHub API：9 个仓库的元数据（license / language / pushed_at / stars / forks / archived / default_branch）。
- raw.githubusercontent.com：9 份 README；LICENSE 文件存在性逐个验证（Henrik、Companion、Vantage 返回 404，其余 200）；`package.json` / `Cargo.toml` / `pyproject.toml`；`src/unitick/adapters/valorant.py`（确认无 economy）；ValoReview README 第 726 行附近（`val-match-v1` 全部 403）与第 178–183 行（模拟值说明）。
- 前期已验证结论（GOAL.md）：Henrik Swagger 4.6.0、affinity、无在线/IP 端点、ValoRecon MIT/Tauri/lockfile。
- 注意：审查期间 GitHub API 曾返回一次 403 rate limit（ValoReview 文件树），该仓库的文件树改由 README 内“Repository layout”章节核对，未影响结论。
