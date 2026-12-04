// 特工头像与地图图 (v1.4.4).
// 优先级: 1) 对局响应自带的 assets.agent.small (最准, 无需查表);
// 2) valorant-api.com /v1/agents 按特工名查 displayIcon (缓存, 免费);
// 3) 首字母占位 (无图时绝不显示破图占位).
// 地图图同理: 1) MatchSummary.mapImage (若对局数据自带);
// 2) valorant-api.com /v1/maps splash; 3) 不显示图片.
import 'package:flutter/material.dart';
import '../services/valorant_assets.dart';
import '../theme.dart';

class AgentAvatar extends StatelessWidget {
  final String? agentName;
  final String? imageUrl; // 对局响应里的 assets.agent.small
  final ValorantAssets assets;
  final double size;
  const AgentAvatar({
    super.key,
    this.agentName,
    this.imageUrl,
    required this.assets,
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    final direct = imageUrl;
    if (direct != null && direct.isNotEmpty) {
      return _image(direct);
    }
    return FutureBuilder<void>(
      future: assets.warmUp(),
      builder: (context, snapshot) {
        final icon = assets.agentIcon(agentName);
        if (icon != null && icon.isNotEmpty) return _image(icon);
        if (snapshot.connectionState != ConnectionState.done) {
          return _placeholder(loading: true);
        }
        return _placeholder();
      },
    );
  }

  Widget _image(String url) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _placeholder(),
      ),
    );
  }

  Widget _placeholder({bool loading = false}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      alignment: Alignment.center,
      child: loading
          ? SizedBox(
              width: size * 0.4,
              height: size * 0.4,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(
              (agentName ?? '?').isNotEmpty
                  ? (agentName ?? '?')[0].toUpperCase()
                  : '?',
              style: const TextStyle(
                  fontWeight: FontWeight.w400,
                  color: AppTheme.primaryYellow),
            ),
    );
  }
}

/// 玩家卡面小图 (assets.card.small) 作头像; 失败回退首字母.
class CardAvatar extends StatelessWidget {
  final String? cardSmallImage;
  final String name;
  final double size;
  const CardAvatar({
    super.key,
    this.cardSmallImage,
    required this.name,
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    final url = cardSmallImage;
    if (url == null || url.isEmpty) return _placeholder();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _placeholder(),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      alignment: Alignment.center,
      child: Text(
        name.isNotEmpty ? name[0].toUpperCase() : '?',
        style: const TextStyle(
            fontWeight: FontWeight.w400, color: AppTheme.primaryYellow),
      ),
    );
  }
}

/// 地图 splash 背景 (低透明度覆盖用); 无图时返回空, 不占位、不破图.
class MapSplashBackground extends StatelessWidget {
  final String? mapName;
  final String? mapImage; // 对局数据自带的 mapImage (若有)
  final ValorantAssets assets;
  final double opacity;
  const MapSplashBackground({
    super.key,
    this.mapName,
    this.mapImage,
    required this.assets,
    this.opacity = 0.25,
  });

  @override
  Widget build(BuildContext context) {
    final direct = mapImage;
    if (direct != null && direct.isNotEmpty) {
      return _image(direct);
    }
    return FutureBuilder<void>(
      future: assets.warmUp(),
      builder: (context, snapshot) {
        final splash = assets.mapSplash(mapName);
        if (splash == null || splash.isEmpty) {
          return const SizedBox.shrink();
        }
        return _image(splash);
      },
    );
  }

  Widget _image(String url) {
    return Positioned.fill(
      child: Opacity(
        opacity: opacity,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}
