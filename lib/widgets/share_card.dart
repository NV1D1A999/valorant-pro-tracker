import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/models.dart';
import '../theme.dart';

/// 分享卡片 (2.0.0 G, 任务书 §五-5): 玩家卡片与单局卡片.
///
/// - 卡片内容只用真实数据: 任一数字为 null 时显示调用方传入的
///   noDataLabel (暂无数据), 绝不编数字、绝不补 0.
/// - 渲染: 调用方把卡片放进 RepaintBoundary (见 shareCardPng),
///   截图成 PNG 后走现有 share_plus 系统分享.
/// - 全部文字一律 w500 (用户 2026-12-07 细化: w600 再降一档), 不用 bold, 字号按五档 (见卡片内各 TextStyle).
String _fmt(double? v, [int digits = 1]) =>
    v == null ? '' : v.toStringAsFixed(digits);

Widget _cardCell(String label, String value) {
  return Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
        ),
      ],
    ),
  );
}

/// 玩家战绩卡片: 名字、段位、胜率、场次、K/D、ACS、ADR、爆头率、
/// 数据更新时间. 只展示调用方传进来的真实聚合, 不另查数据.
class PlayerShareCard extends StatelessWidget {
  final String riotId;
  final String tierName;
  final PlayerStats stats;
  final String noDataLabel;
  final String updatedAtLabel;
  final String winRateLabel;
  final String matchesLabel;
  final String kdLabel;
  final String acsLabel;
  final String adrLabel;
  final String headshotLabel;

  const PlayerShareCard({
    super.key,
    required this.riotId,
    required this.tierName,
    required this.stats,
    required this.noDataLabel,
    required this.updatedAtLabel,
    required this.winRateLabel,
    required this.matchesLabel,
    required this.kdLabel,
    required this.acsLabel,
    required this.adrLabel,
    required this.headshotLabel,
  });

  @override
  Widget build(BuildContext context) {
    String pct(double? v) => v == null ? noDataLabel : '${(v * 100).toStringAsFixed(1)}%';
    return Container(
      width: 360,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            riotId,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 4),
          Text(
            tierName,
            style: const TextStyle(fontSize: 14, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _cardCell(winRateLabel, pct(stats.winRate)),
              _cardCell(matchesLabel, '${stats.totalMatches}'),
              _cardCell(kdLabel,
                  stats.avgKd == null ? noDataLabel : _fmt(stats.avgKd, 2)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _cardCell(acsLabel,
                  stats.avgAcs == null ? noDataLabel : _fmt(stats.avgAcs)),
              _cardCell(adrLabel,
                  stats.avgAdr == null ? noDataLabel : _fmt(stats.avgAdr)),
              _cardCell(
                  headshotLabel,
                  stats.headshotPct == null
                      ? noDataLabel
                      : '${_fmt(stats.headshotPct)}%'),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            updatedAtLabel,
            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }
}

/// 单局战绩卡片: 地图、模式、比分、选手、K/D/A、ACS、ADR、伤害、
/// 爆头率、MVP 标记. 胜负只在双方比分都真实存在时才写, 否则不写.
class MatchShareCard extends StatelessWidget {
  final String mapName;
  final String mode;
  final int? teamScore;
  final int? enemyScore;
  final String playerName;
  final String agentName;
  final int? kills;
  final int? deaths;
  final int? assists;
  final int? acs;
  final double? adr;
  final int? damage;
  final double? headshotPct;
  final bool isMvp;
  final String noDataLabel;
  final String mvpLabel;
  final String kdLabel;
  final String acsLabel;
  final String adrLabel;
  final String damageLabel;
  final String headshotLabel;

  const MatchShareCard({
    super.key,
    required this.mapName,
    required this.mode,
    this.teamScore,
    this.enemyScore,
    required this.playerName,
    required this.agentName,
    this.kills,
    this.deaths,
    this.assists,
    this.acs,
    this.adr,
    this.damage,
    this.headshotPct,
    this.isMvp = false,
    required this.noDataLabel,
    required this.mvpLabel,
    required this.kdLabel,
    required this.acsLabel,
    required this.adrLabel,
    required this.damageLabel,
    required this.headshotLabel,
  });

  @override
  Widget build(BuildContext context) {
    final kda =
        '${kills ?? '—'}/${deaths ?? '—'}/${assists ?? '—'}';
    final score = teamScore != null && enemyScore != null
        ? '$teamScore : $enemyScore'
        : noDataLabel;
    return Container(
      width: 360,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  mapName,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w500),
                ),
              ),
              Text(
                score,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            mode,
            style: const TextStyle(fontSize: 14, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  playerName,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                agentName,
                style: const TextStyle(
                    fontSize: 14, color: AppTheme.textSecondary),
              ),
              if (isMvp) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.primaryYellow,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    mvpLabel,
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.bg),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _cardCell(kdLabel, kda),
              _cardCell(
                  acsLabel, acs == null ? noDataLabel : '$acs'),
              _cardCell(adrLabel, adr == null ? noDataLabel : _fmt(adr)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _cardCell(damageLabel,
                  damage == null ? noDataLabel : '$damage'),
              _cardCell(
                  headshotLabel,
                  headshotPct == null
                      ? noDataLabel
                      : '${_fmt(headshotPct)}%'),
              const Expanded(child: SizedBox()),
            ],
          ),
        ],
      ),
    );
  }
}

/// 把 RepaintBoundary 包住的卡片截图成 PNG, 走系统分享.
/// 返回 true = 已调起分享, false = 截图/分享失败 (调用方提示).
Future<bool> shareCardPng(
  GlobalKey boundaryKey,
  String fileName,
  String shareText,
) async {
  try {
    final boundary =
        boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return false;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return false;
    final dir = await getTemporaryDirectory();
    final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final file = File(
        '${dir.path}/$safe-${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(bytes.buffer.asUint8List());
    await SharePlus.instance
        .share(ShareParams(files: [XFile(file.path)], text: shareText));
    return true;
  } catch (_) {
    return false;
  }
}
