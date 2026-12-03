# v1.1 回退方案（ROLLBACK）

- 检查日期：2026-12-03
- 目的：v1.2 推送后如需回退到 v1.1，按本文件操作。**本文件只写步骤，不执行任何回退操作。**

## v1.1 的版本标识

| 项目 | 值 |
|---|---|
| 版本号 | 1.1.0+2（`pubspec.yaml`） |
| 远程 main 上的 v1.1 提交 | `34d9e93`（提交信息："v1.1: 60s timeout, retry once, detailed network errors + network diagnostics"，2026-12-03 08:58 CST 推送） |
| 构建 | GitHub Actions Run #8 "Build APK + Web"，https://github.com/NV1D1A999/valorant-pro-tracker/actions/runs/47007648133，2026-12-03 09:07 CST 完成，结论 Success |
| v1.1 APK 产物 | artifact `valorant-pro-tracker-apk`，21.5 MB，SHA-256 `a8bc4bcaab149e1fba968e9c324ce9478dccaac4148f9d9522904bfa9fe5e09f` |
| v1.1 Web 产物 | artifact `valorant-pro-tracker-web`，7.42 MB |

> 说明：2026-12-03 推送前检查时，未登录的 GitHub API 对该私有仓库返回 404（符合私有仓库预期，无法用匿名 API 核对）。上述 commit 与构建信息来自 2026-12-03 09:23 已登录浏览器对 Run #8 的复查记录（GOAL.md），推送时请在仓库页面再次核对 commit `34d9e93` 仍在 main 历史中。

## v1.1 与 v1.2 的关键区别

- v1.1：本地直连 Henrik 模式，API Key 由用户在设置页填入、只存本机；超时 60 秒、失败重试 1 次、带网络诊断。
- v1.2：后端-only 模式。正式版不再直连 Henrik，查询必须走后端（设置页填后端地址并登录后端账号），设置页已删除 Key 填入口。计次口径：完整查询扣 1 次，免费每天 5 次，北京时间 00:00 重置。

## 回退方式 A：只回退手机上的 APP（推荐，最快）

1. 打开 Run #8 页面（上表链接，需登录 GitHub 账号 NV1D1A999）。
2. 拉到页面底部 Artifacts，下载 `valorant-pro-tracker-apk`，解压。
3. 在手机上直接安装该 APK（覆盖安装即可，无需先卸载 v1.2）。
4. 打开 APP，确认设置页有 API Key 入口，重新确认本机 Key 仍在（覆盖安装一般保留；如被清除，需去 https://api.henrikdev.xyz/dashboard/api-keys 复制 VALORANT-PRO-TRACKER 的 Key 重新填入——Key 只存在用户本机和 Henrik 仪表板，**不要发给任何人**）。
5. 用 `KiasaaToT#impig`（地区 AP）查一次，确认能出数据。

## 回退方式 B：代码回退到 v1.1（需在有 git 的环境执行，不要在无备份时执行）

```bash
# 1. 先确认当前 v1.2 已有备份（见下）
# 2. 把 main 重置回 v1.1 的提交（会丢弃该提交之后的所有提交，需谨慎）
git checkout main
git reset --hard 34d9e93
git push --force-with-lease origin main
# 3. 等 GitHub Actions 重新构建，下载新的 v1.1 APK 安装
```

> 注意：方式 B 是破坏性操作（改写 main 历史），只有 v1.2 出现严重问题且方式 A 不够用时才考虑，执行前必须先备份 v1.2。

## v1.2 备份位置

- 本地备份：`~/workspace/projects/valorant-pro-tracker-backups/valorant-pro-tracker-v1.2-2026-12-03.tar.gz`（218K，168 个文件，已核对可列出；排除了 `build/`、`.dart_tool/`、node_modules）。
- 恢复：`tar -xzf valorant-pro-tracker-v1.2-2026-12-03.tar.gz`。

## 回退检查清单

- [ ] Run #8 的 v1.1 APK 仍可下载（artifact 未过期/未删除）
- [ ] v1.2 备份 tar.gz 完好
- [ ] 回退后用 KiasaaToT#impig 真查一次通过
