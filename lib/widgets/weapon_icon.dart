import 'package:flutter/material.dart';
import '../l10n/game_terms.dart';
import '../theme.dart';

/// 武器图标 (2.1.2): 每把武器名后面都跟它自己的图.
/// 图源优先级: 调用方给的 Henrik display_icon (iconUrl) >
/// valorant-api.com 静态 displayIcon (按规范英文 id 查,
/// GameTerms.weaponIconUrl) > 占位方块 (不显示错图).
/// 名字一律先过 GameTerms.canonicalWeaponId 归一
/// (暴徒/狂徒/Vandal/UUID 都是 Vandal).
class WeaponIcon extends StatelessWidget {
  final String weaponName;
  final String? iconUrl;
  final double width;
  final double height;
  const WeaponIcon({
    super.key,
    required this.weaponName,
    this.iconUrl,
    this.width = 56,
    this.height = 20,
  });

  /// 该武器的图标地址 (Henrik 图优先, 否则 valorant-api 静态图).
  static String? iconUrlFor(String rawName, [String? overrideUrl]) {
    if (overrideUrl != null && overrideUrl.isNotEmpty) return overrideUrl;
    return GameTerms.weaponIconUrl(GameTerms.canonicalWeaponId(rawName));
  }

  @override
  Widget build(BuildContext context) {
    final url = iconUrlFor(weaponName, iconUrl);
    if (url == null || url.isEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.border,
            borderRadius: BorderRadius.circular(4),
          ),
          alignment: Alignment.center,
          child: Text(
            GameTerms.canonicalWeaponId(weaponName).isEmpty
                ? '?'
                : GameTerms.canonicalWeaponId(weaponName)[0],
            style: const TextStyle(
                fontSize: 11, color: AppTheme.textSecondary, fontWeight: FontWeight.w500),
          ),
        ),
      );
    }
    return Image.network(
      url,
      width: width,
      height: height,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) =>
          SizedBox(width: width, height: height),
    );
  }
}
