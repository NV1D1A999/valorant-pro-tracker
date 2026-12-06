import 'package:flutter/material.dart';
import '../theme.dart';

/// 小尺寸段位图标 (共享, 排行榜 / 关注页用).
///
/// 与 PlayerPage / ProfilePage 的大段位图标用同一素材
/// (valorant-api.com 竞技段位 largeicon), tier id 与
/// GameTerms.localizeRank 共用同一 0-27 编号 (27 = 輻能戰魂,
/// 24-26 = 神话 1-3, 15-17 = 白金 1-3, 0 = 牌階未定).
///
/// - tier 为 null 或 0 时不渲染图标 (不编造段位);
/// - 图片加载失败时回退为通用盾牌占位, 绝不显示错段位图标.
class RankTierIcon extends StatelessWidget {
  final int? tier;
  final double size;

  const RankTierIcon({super.key, required this.tier, this.size = 20});

  /// 段位图标 URL; tier 为 null 或 0 时返回 null (无图标).
  static String? iconUrl(int? tier) {
    if (tier == null || tier <= 0) return null;
    return 'https://media.valorant-api.com/competitivetiers/03621f52-342b-cf4e-4f86-9350a49c6d04/$tier/largeicon.png';
  }

  @override
  Widget build(BuildContext context) {
    final url = iconUrl(tier);
    if (url == null) return const SizedBox.shrink();
    return Image.network(
      url,
      width: size,
      height: size,
      errorBuilder: (_, __, ___) => Icon(
        Icons.shield_outlined,
        size: size,
        color: AppTheme.textMuted,
      ),
    );
  }
}
