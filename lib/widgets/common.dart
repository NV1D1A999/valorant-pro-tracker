import 'package:flutter/material.dart';
import '../theme.dart';

/// 原创品牌 Logo: 红色斜切方块 + 白色 V 字 (原创设计, 不复制 Riot/VALORANT
/// 或任何现有产品的 Logo、专属素材).
class BrandLogo extends StatelessWidget {
  final double size;
  const BrandLogo({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppTheme.valorantRed, AppTheme.valorantRedDark],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: AppTheme.valorantRed.withOpacity(0.45),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: CustomPaint(painter: _VMarkPainter()),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'VALORANT',
              style: TextStyle(
                color: AppTheme.textPrimary,
                fontSize: size * 0.42,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.5,
                height: 1.0,
              ),
            ),
            Text(
              'PRO TRACKER',
              style: TextStyle(
                color: AppTheme.valorantRed,
                fontSize: size * 0.34,
                fontWeight: FontWeight.w800,
                letterSpacing: 2.2,
                height: 1.1,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _VMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill
      ..strokeWidth = size.width * 0.14
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(size.width * 0.2, size.height * 0.22)
      ..lineTo(size.width * 0.5, size.height * 0.78)
      ..lineTo(size.width * 0.8, size.height * 0.22);
    canvas.drawPath(path, paint..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 精致卡片: 12px 圆角 + 细边框 + 微弱阴影, 顶部可选 1px 红线点缀.
class VCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool accentTop;
  final VoidCallback? onTap;
  const VCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.accentTop = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final card = Container(
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        border: Border.all(color: AppTheme.border, width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x73000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (accentTop)
              Container(height: 2, color: AppTheme.valorantRed),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
    if (onTap == null) return card;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.cardRadius),
        child: card,
      ),
    );
  }
}

/// 胜 / 负 文字徽章 + 图标 (不单靠颜色, 避免与队伍红/绿混淆).
class WinLossBadge extends StatelessWidget {
  final bool? won;
  final String winLabel;
  final String lossLabel;
  const WinLossBadge({
    super.key,
    required this.won,
    required this.winLabel,
    required this.lossLabel,
  });

  @override
  Widget build(BuildContext context) {
    if (won == null) {
      return const _Badge(text: '—', color: AppTheme.textMuted);
    }
    return _Badge(
      text: won! ? winLabel : lossLabel,
      color: won! ? AppTheme.winGreen : AppTheme.lossRed,
      icon: won! ? Icons.check : Icons.close,
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const _Badge({required this.text, required this.color, this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 12, color: color),
          if (icon != null) const SizedBox(width: 3),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// MVP 特殊视觉标识.
class MvpBadge extends StatelessWidget {
  final String label;
  const MvpBadge({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFD166), Color(0xFFFF9F1C)],
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.star, size: 12, color: Color(0xFF1A2733)),
          const SizedBox(width: 3),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF1A2733),
              fontSize: 12,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

/// 骨架屏 (加载时用, 150-250ms 淡入).
class SkeletonBox extends StatefulWidget {
  final double width;
  final double height;
  final double radius;
  const SkeletonBox({
    super.key,
    required this.width,
    required this.height,
    this.radius = 8,
  });

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: Color.lerp(
            const Color(0xFF22303D),
            const Color(0xFF2E4152),
            _c.value,
          ),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

/// 玩家主页骨架屏.
class PlayerSkeleton extends StatelessWidget {
  const PlayerSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(AppTheme.pagePadding),
      children: const [
        Row(
          children: [
            SkeletonBox(width: 72, height: 72, radius: 36),
            SizedBox(width: 16),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: 180, height: 20),
                SizedBox(height: 8),
                SkeletonBox(width: 120, height: 14),
              ],
            ),
          ],
        ),
        SizedBox(height: 16),
        SkeletonBox(width: double.infinity, height: 96, radius: 12),
        SizedBox(height: 12),
        SkeletonBox(width: double.infinity, height: 180, radius: 12),
        SizedBox(height: 12),
        SkeletonBox(width: double.infinity, height: 84, radius: 12),
        SizedBox(height: 12),
        SkeletonBox(width: double.infinity, height: 84, radius: 12),
      ],
    );
  }
}

/// 专属状态界面 (不只一行字): 图标 + 标题 + 说明 + 操作按钮.
class StateScreen extends StatelessWidget {
  final IconData icon;
  final String title;
  final String desc;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const StateScreen({
    super.key,
    required this.icon,
    required this.title,
    required this.desc,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.border),
              ),
              child: Icon(icon, size: 34, color: AppTheme.valorantRed),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              desc,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                height: 1.6,
                color: AppTheme.textSecondary,
              ),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
            if (secondaryLabel != null) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: onSecondary,
                child: Text(
                  secondaryLabel!,
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 数据卡片 (独立统计模块): 标题 + 大数字 + 副标题.
class StatCard extends StatelessWidget {
  final String label;
  final String value;
  final String? sub;
  final IconData icon;
  final Color? accent;
  const StatCard({
    super.key,
    required this.label,
    required this.value,
    this.sub,
    required this.icon,
    this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return VCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: accent ?? AppTheme.textSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: AppTheme.num(22),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(
              sub!,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 段位进度条 (RR).
class RankProgressBar extends StatelessWidget {
  final int rr; // 0..100
  final String label;
  const RankProgressBar({super.key, required this.rr, required this.label});

  @override
  Widget build(BuildContext context) {
    final pct = (rr.clamp(0, 100)) / 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.textSecondary)),
            Text('$rr RR', style: AppTheme.num(13)),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            minHeight: 6,
            backgroundColor: AppTheme.border,
            valueColor: const AlwaysStoppedAnimation<Color>(
                AppTheme.valorantRed),
          ),
        ),
      ],
    );
  }
}
