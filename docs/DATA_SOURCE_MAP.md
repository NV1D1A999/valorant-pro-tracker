# VALORANT 战绩查询 APP — 数据来源说明

**永久开发标准：** `MASTER_REQUIREMENTS.md`；实施清单见 `IMPLEMENTATION_CHECKLIST.md`；测试证据见 `TEST_REPORT.md`。
**本文件版本：** 2026-12-04 首次建立。每个指标一行：来源接口、字段、计算公式、是否真实数据、是否缺失、历史限制。
**铁律：** 绝不编造数据；绝不把最近 50 场写成终身数据；绝不把击杀数当成使用次数；没有就是没有，标“尚无资料”。

**三个数据概念（总指令第三部分，必须区分）：**

- **账号真实完整生涯数据**——从开始玩游戏以来的全部历史；目前**无法**从任何接口一次性取回。
- **当前接口实际能够获取的历史数据**——Henrik 每次返回的最近场次（目前最多 50 场）；Lifetime Matches 只返回该 API 过去已获取过的比赛，**不保证完整**。
- **本 APP 从开始记录以来累计的数据**——自有数据库从首次查询起累计；**尚未实现**，目前统计全部基于“接口实际能够获取的历史数据”。

---

## 一、玩家主页指标

| 指标 | 来源接口 | 字段 | 计算公式 | 真实数据？ | 缺失 / 历史限制 |
|---|---|---|---|---|---|
| 玩家头像 / 玩家卡片 / 称号 | Henrik v1 account | card.small、card.wide、title_id（经 valorant-api.com 对照） | 直接展示 | 是 | 无 |
| Riot ID / TAG / 账号等级 | Henrik v1 account | name、tag、account_level | 直接展示 | 是 | 无 |
| 当前段位 / RR | Henrik v3 MMR（by_season current） | currenttier、elo、ranking_in_tier、mmr_change_to_last_game | 直接展示；RR 为当前段位内分数 | 是 | 赛季 ID 原始显示（如 e11a6），未对照赛季名（缺陷 D9） |
| 历史最高段位 | Henrik MMR v2 by_season | highest_rank（tier + division） | 直接展示 | 是 | 无 |
| 本赛季胜率 | Henrik MMR v2 by_season | 当前赛季 number_of_games、wins | wins / games | 是 | 真实赛季字段来自 MMR v2，非按日期猜测 |
| 最近活跃 | Henrik v3 matches | matches[0].game_start | 直接展示（最近一场比赛时间） | 是 | 无 |
| 资料更新于 | 后端 /query/complete | completed_lookups.updated_at | 直接展示 | 是 | 个人页真机显示“尚无资料”（缺陷 D4，正在排查）；历史页正常 |
| 总场次 / 胜 / 败 / 平局 | Henrik v3 matches | 每场 players[].team、teams[].won / rounds won | 胜 = 本人所在队获胜的场数；平局 = 无胜负结果的场数，单计 | 是 | 窗口 = 最近 N 场（真机只取到 10 场，缺陷 D6）；非终身数据。点开其他玩家时 10 场全算平局（缺陷 D8，正在修） |
| 胜率 | Henrik v3 matches | 同上 | wins / (wins + losses)，平局不计入分母 | 是 | 同上 |
| K/D | Henrik v3 matches | players[].stats.kills / deaths | Σkills / Σdeaths | 是 | 窗口 = 最近 N 场；非终身数据 |
| 平均击杀 / 平均死亡 / 平均助攻 | Henrik v3 matches | players[].stats.kills / deaths / assists | Σ / 场数 | 是 | 均死亡、均助攻阶段 3 代码已完成，未进包 |
| ACS | Henrik v3 matches | players[].stats.score、rounds_played | score / rounds | 是 | 窗口 = 最近 N 场 |
| ADR | Henrik v3 matches | players[].stats.damage_made、rounds_played | damage_made / rounds | 是 | 对战详情内每人 ADR 真机可见；个人页汇总未逐项确认 |
| 爆头率 | Henrik v3 matches + 对战详情 | players[].stats.shots（head / body / leg） | Σhead / Σ(head+body+leg)，按命中数加权 | 是（接口有） | **目前取不到：真机个人页“尚无资料”，对战详情每人“—”（缺陷 D3，正在排查）。绝不编造。** |
| KAST | 无可靠来源 | — | 需回合级生存/交易数据 | 否 | 未实现；交易需击杀时间，击杀时间正在排查 |
| DDΔ/R | Henrik 对战详情 rounds | rounds[].damage_events | (己方伤害 − 对方伤害) / 回合 | 可算 | 未实现 |
| 总击杀 / 总死亡 / 总助攻 | Henrik v3 matches | players[].stats | Σ | 是 | 窗口 = 最近 N 场；非终身数据 |
| KAD | Henrik v3 matches | kills、assists、deaths | (Σkills + Σassists) / Σdeaths | 可算 | 未实现 |
| 平均每回合击杀 | Henrik v3 matches | kills、rounds_played | Σkills / Σrounds | 可算 | 未实现 |
| 首杀次数 | Henrik 对战详情 | 每回合第一条 kill_event | 计数（本人为 killer 的首杀） | 是 | 对战详情有推导；个人页未汇总 |
| MVP 次数 | Henrik 对战详情 | 最高 ACS 玩家 | 计数（本人为 MVP 的场次） | 是 | 对战详情有；个人页未汇总 |
| 最近 20 场表现 | Henrik v3 matches | 同上 | 最近 20 场逐场展示 | 是 | 真机只取到 10 场（缺陷 D6） |
| RR 历史曲线 | Henrik MMR v2 + 自有累积 | mmr_change_to_last_game（仅最近一场） | 从本次查询起累计（阶段 3，rr_history.dart，最多 200 条、每人每天 1 条） | 是（累积部分） | 过去 RR 无法恢复；代码已完成，未进包 |
| 段位历史 | Henrik MMR v2 by_season | 全表 seasons | 按赛季展示段位/RR | 是 | 阶段 3 代码已完成，未进包 |

## 二、对战详情指标

| 指标 | 来源接口 | 字段 | 计算公式 | 真实数据？ | 缺失 / 历史限制 |
|---|---|---|---|---|---|
| 地图 / 模式 / 时间 / 时长 / 比分 | Henrik v2/v4 match detail | map、mode、game_start、game_length、rounds won | 直接展示 | 是 | 对局时长真机显示 0:01/0:02（缺陷 D5，疑似单位换算错误，正在查） |
| 双方 10 名玩家 | Henrik match detail | players[]（10 人） | 直接展示 | 是 | 无 |
| 每人 K/D/A、ACS、ADR、经济 | Henrik match detail | stats、economySpent、loadoutValue | 同上 | 是 | 对战内每人段位未显示（Henrik 有 currenttier 字段，未接） |
| 击杀时间线 | Henrik rounds kill_events + 顶层 kills[] | killer/victim puuid、weapon、time_in_round / kill_time_in_round | 按回合内时间排序；仅比赛相对时间，绝无真实时钟时间 | 是（接口有） | **目前取不到：真机时间全部“尚无资料”（缺陷 D1，正在排查键名与取数路径）。绝不编造时间。** |
| 安包 / 拆包事件 | Henrik rounds | plant_events / defuse_events（player、location、time-in-round）+ booleans | 按回合内时间与击杀合并为事件流（阶段 3） | 是 | 代码已完成，未进包；真机未验证 |
| 每回合数据 | Henrik rounds | round_num、winning_team、plant/defuse、player_stats | 直接展示 | 是 | 阶段 3 事件流代码已完成，未进包 |
| 命中分布 | Henrik match detail | players[].stats.shots（head / body / leg） | head / (head+body+leg)，分头/身/腿 | 是（接口有） | **目前取不到：真机命中分布卡“尚无资料”（缺陷 D2，正在排查）。绝不编造。** |
| 武器击杀统计 | Henrik match detail | kills[].weapon | 按武器计数 | 是 | 仅击杀数；**击杀数 ≠ 使用次数**，不得冒充；武器级爆头率/ADR/KD 暂无可靠来源 |

## 三、武器 / 特工 / 地图统计

| 指标 | 来源接口 | 字段 | 计算公式 | 真实数据？ | 缺失 / 历史限制 |
|---|---|---|---|---|---|
| 全部武器列表（击杀数、排序、详情页） | Henrik match detail（kills[].weapon）聚合 | weapon、kills | 按武器汇总击杀 | 是 | 仅对战内武器击杀榜（前 8 名）；全部武器列表、排序、详情页未实现；**无使用次数**（接口不提供武器使用次数） |
| 武器爆头率 / ADR / KD / 使用率 | 无可靠武器级来源 | — | — | 否 | 未实现；仅有可靠武器级计算依据时才展示 |
| 全部特工统计 | Henrik v3 matches | players[].character + stats | 按特工汇总场次/胜负/K/D/ACS | 是 | 仅前 5 特工场次 + 胜率；无每特工 K/D、均杀、分赛季、排名、详情页；窗口 = 最近 N 场 |
| 地图统计 | Henrik v3 matches | map + 比赛结果 | 按地图汇总场次/胜率 | 是 | 仅地图胜率图；无每地图 K/D、均 ACS、分地图攻守、排名；窗口 = 最近 N 场 |
| 地图攻守表现 | Henrik rounds | 每回合 winning_team 与攻守方 | 按真实回合数据分组计算 | 可算 | 单场攻守分段已有（match_stats.dart），未汇总到每张地图 |
| 特工详情页 / 武器详情页 | — | — | — | 否 | 未实现 |

## 四、赛季归属与 RR

| 指标 | 来源接口 | 字段 | 计算公式 | 真实数据？ | 缺失 / 历史限制 |
|---|---|---|---|---|---|
| 赛季归属（每场比赛属于哪个赛季） | **来源标记（按用户 8 条规则第 7 条）：目前为“根据官方赛季时间表计算”；接口暂不提供赛季字段。** Henrik 每场比赛无赛季字段；valorant-api.com /v1/seasons 提供官方赛季时间表 | 比赛 game_start（MatchSummary.startedAt，真实开赛时间）；赛季表 startTime / endTime（官方） | 比赛真实时间落在哪个 Act 的 [startTime, endTime) 区间，即归属该赛季 | 是（有依据的归属，非编造） | 8 条规则（用户 2026-12-04 定夺）：①未来接口提供赛季字段时优先采用接口数据；②无字段时用比赛真实时间对照官方赛季时间表；③必须用可靠的官方起止时间，不猜测；④注意比赛时间、时区、赛季交界判断（全部 UTC，交接前后 24 小时判模糊带）；⑤时间缺失或无法归属时显示未知，不强行分类；⑥前端正常提供赛季筛选；⑦本行即来源标记；⑧官方时间表更新时允许重新计算历史归属（归属在读取时实时计算、不落库，表刷新后自动重算）。赛季表已于 2026-12-04 实测核对（200，Closed Beta → V26 ACT VI 全表连续，单测程序断言）。交接模糊带比赛标 season-undetermined，筛选时排除并注明待定场次。 |
| 赛季筛选 | 同上 | 同上 | 历史页赛季下拉框（仅列实际出现过的赛季），可与胜负/日期筛选组合 | 是 | 代码已完成（season_table.dart），未进包，待 1.4.8 真机验证 |
| 段位赛季记录 | Henrik MMR v2 by_season | season_id + tier | 按真实赛季字段展示 | 是 | 无缺失；赛季名对照待补（原始赛季 ID 显示问题，缺陷 D9） |
| RR 历史 | Henrik MMR v2 | mmr_change_to_last_game（仅最近一场） | 从本次查询起累计 | 是 | 过去 RR 无法恢复 |

## 五、排行榜 / 关注 / 配额 / 会员 / 联系

| 指标 | 来源接口 | 字段 | 计算公式 | 真实数据？ | 缺失 / 历史限制 |
|---|---|---|---|---|---|
| 排行榜（每赛区前 500） | Henrik v3 leaderboard | leaderboard_rank、name、tag、tier、rr、wins、puuid、is_anonymized | 直接展示前 500；接口一次返回 1000 条 | 是 | 实现中；名次变化只能由最近两次快照按 puuid 对比得出，绝不编造；匿名行不可点 |
| 关注列表 | 后端 /me/follows（PostgreSQL follows 表，008 迁移） | puuid、name、tag、affinity | 直接展示 | 是 | 代码已完成，未进包；关注动态提醒未实现（无推送基础设施） |
| 免费配额 | 后端 query_usage / memberships | charged、beijing day | 仅 POST /query/complete 成功时扣 1 次；每日 5 次，北京 00:00 重置 | 是 | 防重扣（幂等键 + 交易）阶段 5 进行中 |
| 会员价格 | 后端 membership_plans | monthly 2990 分/30 天、yearly 26990 分/365 天 | 直接展示，¥ 在金额前 | 是 | VIP Pro 年费价格正式上线前待用户确认；真实支付已撤销，手动审核 |
| 联系方式 | 后端 /api/v1/contact-methods | Discord NV1D1A999、WeChat 343322736、QQ 343322736 | 直接展示 | 是 | 无 |

---

## 数据缺失总表（目前取不到，正在排查；绝不编造）

| 指标 | 表现 | 状态 |
|---|---|---|
| 爆头率（个人页 + 对战详情） | 个人页“尚无资料”，对战详情每人“—” | 缺陷 D3，阶段 5 协调员排查中 |
| 命中分布（对战详情） | 命中分布卡“尚无资料” | 缺陷 D2，排查中 |
| 击杀时间（击杀时间线） | 全部“R4 · 尚无资料” | 缺陷 D1，排查中 |
| 个人页“资料更新于” | 显示“尚无资料”（历史页正常） | 缺陷 D4，排查中 |
| 对局时长 | 显示 0:01/0:02 | 缺陷 D5，排查中 |
| 对方玩家页数据 | 段位/胜率/K/D 全空，10 场全算平局 | 缺陷 D8，排查中 |

## 历史限制总表

- **统计窗口：** 目前所有聚合统计基于接口实际返回的最近场次（真机只取到 10 场；阶段 3 代码上限 50 场，未进包）。**不是终身数据**，UI 必须标“最近 N 场”。
- **Lifetime 接口：** Henrik Lifetime Matches 只返回该 API 过去已获取过的比赛，不能当作完整历史保证；生涯统计只能靠自有数据库从首次查询起累计（待实现），并标明已收录场次、覆盖起始时间、最近同步时间。
- **RR 历史：** 过去 RR 无法恢复，只能从本次查询起累计。
- **赛季归属：** 接口暂不提供每场比赛赛季字段；当前按 8 条规则根据官方赛季时间表计算（见上表第四节）。
- **武器使用次数：** 接口不提供；击杀数绝不冒充使用次数。
- **KAST / 交易数据：** 无可靠来源；击杀时间正在排查，交易暂无法计算。
- **排行榜历史名次：** 只能由快照对比得出；无快照前无名次变化数据。
