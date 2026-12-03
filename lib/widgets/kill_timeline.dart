// 击杀时间线 (v1.4.5): 对局详情里 kills[] 的逐条时间线.
// 时间一律是比赛相对时间 (kill_time_in_round, 显示为回合内 m:ss),
// 绝不显示真实时钟时间; 时间缺失显示「暂无数据」, 不编造.
// 筛选: 回合 / 玩家 / 武器 (下拉, 可组合); 点击杀者或受害者名字
// 即按该玩家筛选 (击杀者或受害者任一侧都算该玩家的事件).
import 'package:flutter/material.dart';
import '../services/match_stats.dart';
import '../services/models.dart';
import '../theme.dart';
import 'common.dart';

/// 本地化取词函数 (与 AppState.t 同签名).
typedef KillTimelineTranslator = String Function(String key,
    {Map<String, String>? params});

class KillTimelineCard extends StatefulWidget {
  final List<KillEvent> kills;
  final KillTimelineTranslator t;
  const KillTimelineCard({super.key, required this.kills, required this.t});

  @override
  State<KillTimelineCard> createState() => _KillTimelineCardState();
}

class _KillTimelineCardState extends State<KillTimelineCard> {
  int? _roundFilter;
  String? _playerFilter;
  String? _weaponFilter;

  bool get _hasFilter =>
      _roundFilter != null || _playerFilter != null || _weaponFilter != null;

  void _clearFilters() {
    setState(() {
      _roundFilter = null;
      _playerFilter = null;
      _weaponFilter = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.t;
    final sorted = sortKillsChronologically(widget.kills);
    final filtered = filterKills(
      sorted,
      round: _roundFilter,
      playerKey: _playerFilter,
      weaponName: _weaponFilter,
    );
    final rounds = killRounds(widget.kills);
    final players = killPlayerOptions(widget.kills);
    final weapons = killWeapons(widget.kills);
    return VCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${t('killTimeline')} (${widget.kills.length})',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w800),
                ),
              ),
              if (_hasFilter)
                TextButton(
                  onPressed: _clearFilters,
                  child: Text(t('clearFilters')),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            t('killTimelineNote'),
            style:
                const TextStyle(fontSize: 11, color: AppTheme.textMuted),
          ),
          const SizedBox(height: 12),
          if (widget.kills.isEmpty)
            Text(
              t('killTimelineEmpty'),
              style: const TextStyle(
                  fontSize: 13, color: AppTheme.textSecondary),
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _filterDropdown<int>(
                  value: _roundFilter,
                  hint: t('filterByRound'),
                  allLabel: t('allRounds'),
                  items: rounds
                      .map((r) =>
                          DropdownMenuItem<int>(value: r, child: Text('R$r')))
                      .toList(),
                  onChanged: (v) => setState(() => _roundFilter = v),
                ),
                _filterDropdown<String>(
                  value: _playerFilter,
                  hint: t('filterByPlayer'),
                  allLabel: t('allPlayers'),
                  items: players
                      .map((p) => DropdownMenuItem<String>(
                          value: p.key, child: Text(p.label)))
                      .toList(),
                  onChanged: (v) => setState(() => _playerFilter = v),
                ),
                _filterDropdown<String>(
                  value: _weaponFilter,
                  hint: t('filterByWeapon'),
                  allLabel: t('allWeapons'),
                  items: weapons
                      .map((w) => DropdownMenuItem<String>(
                          value: w, child: Text(w)))
                      .toList(),
                  onChanged: (v) => setState(() => _weaponFilter = v),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (filtered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  t('noData'),
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.textSecondary),
                ),
              )
            else
              ...filtered.map((k) => _killRow(t, k)),
          ],
        ],
      ),
    );
  }

  Widget _filterDropdown<T>({
    required T? value,
    required String hint,
    required String allLabel,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T?>(
          value: value,
          dropdownColor: AppTheme.card,
          icon: const Icon(Icons.arrow_drop_down,
              color: AppTheme.textSecondary),
          hint: Text(hint,
              style: const TextStyle(
                  fontSize: 13, color: AppTheme.textSecondary)),
          items: [
            DropdownMenuItem<T?>(value: null, child: Text(allLabel)),
            ...items,
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _killRow(KillTimelineTranslator t, KillEvent k) {
    final timeText = formatTimeInRound(k.timeInRoundMs) ?? t('noData');
    final roundLabel = k.roundNumber > 0 ? 'R${k.roundNumber}' : t('noData');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(
              '$roundLabel · $timeText',
              style: AppTheme.num(12),
            ),
          ),
          // Phase 5 (截图问题 7): 杀者/受害者上下两行排, 各占整行宽度,
          // 全名看得清 (之前左右并排挤在约一半宽度里, 全被截成
          // Sov... / NV1...); 点名字仍按该玩家筛选.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _playerName(
                  k.killerName,
                  k.killerTag,
                  killPlayerKey(
                      puuid: k.killerPuuid,
                      name: k.killerName,
                      tag: k.killerTag),
                ),
                Row(
                  children: [
                    const Text('→ ',
                        style: TextStyle(
                            fontSize: 12, color: AppTheme.textMuted)),
                    Expanded(
                      child: _playerName(
                        k.victimName,
                        k.victimTag,
                        killPlayerKey(
                            puuid: k.victimPuuid,
                            name: k.victimName,
                            tag: k.victimTag),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (k.weaponIconUrl != null)
            Image.network(
              k.weaponIconUrl!,
              width: 44,
              height: 16,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  const SizedBox(width: 44, height: 16),
            )
          else
            const SizedBox(width: 44, height: 16),
          const SizedBox(width: 6),
          SizedBox(
            width: 76,
            child: Text(
              k.weaponName ?? widget.t('noData'),
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.textSecondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }

  /// 玩家名 (可点): 点即按该玩家筛选时间线. 无名时只显示暂无数据, 不可点.
  Widget _playerName(String? name, String? tag, String key) {
    if (name == null || name.isEmpty) {
      return Text(
        widget.t('noData'),
        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    final label = '$name#${tag ?? ''}';
    return GestureDetector(
      onTap: () => setState(() => _playerFilter = key),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppTheme.valorantRed,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
