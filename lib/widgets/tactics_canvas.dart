// 战术画布: InteractiveViewer (双指缩放/平移) + CustomPainter (路线/形状/
// 文字) + 可拖动的特工/技能标记 + 点位名标签.
// 触屏规则: 单指按当前工具操作 (选择时拖动标记, 画笔时画线); 双指永远
// 缩放/平移地图; 画图工具激活时禁用单指平移, 避免画线变拖图.
// 标记触摸目标不小于 44x44; 小地图用 valorant-api.com displayIcon 原图.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/localization.dart';
import '../models/tactics.dart';
import '../services/tactics_assets.dart';
import '../state/tactics_editor_state.dart';
import '../theme.dart';

Color _parseColor(String hex, {Color fallback = Colors.white}) {
  try {
    final clean = hex.replaceAll('#', '');
    if (clean.length == 6) return Color(int.parse('FF$clean', radix: 16));
    if (clean.length == 8) return Color(int.parse(clean, radix: 16));
  } catch (_) {}
  return fallback;
}

class TacticsCanvas extends StatefulWidget {
  final TacticsEditorState state;
  final String locale;
  final TacticsAssets assets;
  final TacticsMapInfo map;
  final GlobalKey boundaryKey;
  final TransformationController transformationController;
  final TacticsAgentInfo? pendingPlaceAgent;
  final TacticsAgentInfo? pendingAbilityAgent;
  final int? pendingAbilitySlot;
  final ValueChanged<TacticsPlayer> onPlayerLongPress;
  final void Function(TacticsPoint point) onRequestText;
  final VoidCallback onPlaced;

  const TacticsCanvas({
    super.key,
    required this.state,
    required this.locale,
    required this.assets,
    required this.map,
    required this.boundaryKey,
    required this.transformationController,
    this.pendingPlaceAgent,
    this.pendingAbilityAgent,
    this.pendingAbilitySlot,
    required this.onPlayerLongPress,
    required this.onRequestText,
    required this.onPlaced,
  });

  @override
  State<TacticsCanvas> createState() => _TacticsCanvasState();
}

class _TacticsCanvasState extends State<TacticsCanvas> {
  TacticsPoint? _drawStart;
  TacticsPoint? _drawCurrent;
  List<TacticsPoint> _penPoints = [];
  String? _dragSnapshot;

  TacticsEditorState get _st => widget.state;

  TacticsPoint _toNormalized(Offset local, Size size) {
    return TacticsPoint(
      (local.dx / size.width).clamp(0, 1),
      (local.dy / size.height).clamp(0, 1),
    );
  }

  void _onPanStart(DragStartDetails d, Size size) {
    final p = _toNormalized(d.localPosition, size);
    final tool = _st.tool;
    if (tool == TacticsTool.pen) {
      setState(() => _penPoints = [p]);
    } else if (tool == TacticsTool.arrow || tool == TacticsTool.circle || tool == TacticsTool.rect) {
      setState(() {
        _drawStart = p;
        _drawCurrent = p;
      });
    }
  }

  void _onPanUpdate(DragUpdateDetails d, Size size) {
    final p = _toNormalized(d.localPosition, size);
    final tool = _st.tool;
    if (tool == TacticsTool.pen) {
      setState(() => _penPoints = [..._penPoints, p]);
    } else if (tool == TacticsTool.arrow || tool == TacticsTool.circle || tool == TacticsTool.rect) {
      setState(() => _drawCurrent = p);
    }
  }

  void _onPanEnd(Size size) {
    final tool = _st.tool;
    if (tool == TacticsTool.pen) {
      if (_penPoints.length >= 2) {
        _st.addDrawing(TacticsDrawing(
          id: 'd-${DateTime.now().microsecondsSinceEpoch}',
          kind: 'pen',
          points: _penPoints,
          color: '#FFFFFF',
          width: 3,
        ));
      }
      setState(() => _penPoints = []);
    } else if (tool == TacticsTool.arrow && _drawStart != null && _drawCurrent != null) {
      _st.addDrawing(TacticsDrawing(
        id: 'd-${DateTime.now().microsecondsSinceEpoch}',
        kind: 'arrow',
        from: _drawStart,
        to: _drawCurrent,
        color: '#FBE406',
        width: 3,
      ));
      setState(() {
        _drawStart = null;
        _drawCurrent = null;
      });
    } else if (tool == TacticsTool.circle && _drawStart != null && _drawCurrent != null) {
      _st.addDrawing(TacticsDrawing(
        id: 'd-${DateTime.now().microsecondsSinceEpoch}',
        kind: 'circle',
        center: _drawStart,
        rx: (_drawCurrent!.x - _drawStart!.x).abs(),
        ry: (_drawCurrent!.y - _drawStart!.y).abs(),
        color: '#E63329',
        width: 3,
      ));
      setState(() {
        _drawStart = null;
        _drawCurrent = null;
      });
    } else if (tool == TacticsTool.rect && _drawStart != null && _drawCurrent != null) {
      final x = math.min(_drawStart!.x, _drawCurrent!.x);
      final y = math.min(_drawStart!.y, _drawCurrent!.y);
      _st.addDrawing(TacticsDrawing(
        id: 'd-${DateTime.now().microsecondsSinceEpoch}',
        kind: 'rect',
        x: x,
        y: y,
        w: (_drawCurrent!.x - _drawStart!.x).abs(),
        h: (_drawCurrent!.y - _drawStart!.y).abs(),
        color: '#FFFFFF',
        width: 2,
      ));
      setState(() {
        _drawStart = null;
        _drawCurrent = null;
      });
    }
  }

  void _onTapUp(TapUpDetails d, Size size) {
    final p = _toNormalized(d.localPosition, size);
    final tool = _st.tool;
    if (tool == TacticsTool.text) {
      widget.onRequestText(p);
      return;
    }
    if (tool == TacticsTool.ability) {
      final agent = widget.pendingAbilityAgent;
      final slot = widget.pendingAbilitySlot;
      if (agent != null && slot != null) {
        final err = _st.addAbility(agent, slot, p.x, p.y);
        if (err == null) widget.onPlaced();
      }
      return;
    }
    if (widget.pendingPlaceAgent != null) {
      final err = _st.addPlayer(widget.pendingPlaceAgent!, p.x, p.y);
      if (err == null) widget.onPlaced();
      return;
    }
    if (tool == TacticsTool.select) {
      _st.selectPlayer(null);
    }
  }

  TacticsDrawing? get _preview {
    final tool = _st.tool;
    if (tool == TacticsTool.pen && _penPoints.length >= 2) {
      return TacticsDrawing(id: 'preview', kind: 'pen', points: _penPoints, color: '#FFFFFF', width: 3);
    }
    if (tool == TacticsTool.arrow && _drawStart != null && _drawCurrent != null) {
      return TacticsDrawing(id: 'preview', kind: 'arrow', from: _drawStart, to: _drawCurrent, color: '#FBE406', width: 3);
    }
    if (tool == TacticsTool.circle && _drawStart != null && _drawCurrent != null) {
      return TacticsDrawing(
        id: 'preview',
        kind: 'circle',
        center: _drawStart,
        rx: (_drawCurrent!.x - _drawStart!.x).abs(),
        ry: (_drawCurrent!.y - _drawStart!.y).abs(),
        color: '#E63329',
        width: 3,
      );
    }
    if (tool == TacticsTool.rect && _drawStart != null && _drawCurrent != null) {
      return TacticsDrawing(
        id: 'preview',
        kind: 'rect',
        x: math.min(_drawStart!.x, _drawCurrent!.x),
        y: math.min(_drawStart!.y, _drawCurrent!.y),
        w: (_drawCurrent!.x - _drawStart!.x).abs(),
        h: (_drawCurrent!.y - _drawStart!.y).abs(),
        color: '#FFFFFF',
        width: 2,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _st,
      builder: (context, _) {
        final data = _st.currentData;
        final isDrawingTool = _st.tool != TacticsTool.select && _st.tool != TacticsTool.ability;
        return LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(constraints.maxWidth, constraints.maxHeight);
            final mapSize = Size(size, size);
            return Center(
              child: RepaintBoundary(
                key: widget.boundaryKey,
                child: Container(
                  width: size,
                  height: size,
                  color: AppTheme.bgSecondary,
                  child: InteractiveViewer(
                    transformationController: widget.transformationController,
                    panEnabled: !isDrawingTool,
                    scaleEnabled: true,
                    minScale: 1,
                    maxScale: 4,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Image.network(
                            widget.map.minimapUrl,
                            fit: BoxFit.fill,
                            errorBuilder: (context, _, __) => Container(
                              color: AppTheme.card,
                              alignment: Alignment.center,
                              child: Text(tr(widget.locale, 'tacticsMapUnavailable'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: AppTheme.textSecondary)),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _TacticsPainter(
                              data: data,
                              preview: _preview,
                              selectedDrawingId: _st.selectedDrawingId,
                              selectedRouteId: _st.selectedRouteId,
                              playProgress: _st.isPlaying ? _st.playProgress : null,
                            ),
                          ),
                        ),
                        // 点位名标签.
                        for (final c in widget.map.callouts)
                          Positioned(
                            left: c.x * size - 30,
                            top: c.y * size - 8,
                            width: 60,
                            child: IgnorePointer(
                              child: Text(
                                c.regionName,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w400, color: Colors.white70),
                              ),
                            ),
                          ),
                        // 技能标记.
                        for (final a in data.abilities)
                          _abilityMarker(a, size),
                        // 特工标记 (可拖动, 44x44 触摸目标).
                        for (final p in data.players) _playerMarker(p, size),
                        // 画图/点按层 (标记在上层先拿到手势).
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTapUp: (d) => _onTapUp(d, mapSize),
                            onPanStart: isDrawingTool ? (d) => _onPanStart(d, mapSize) : null,
                            onPanUpdate: isDrawingTool ? (d) => _onPanUpdate(d, mapSize) : null,
                            onPanEnd: isDrawingTool ? (_) => _onPanEnd(mapSize) : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _abilityMarker(TacticsAbility a, double size) {
    final icon = widget.assets.abilityIcon(a.agentUuid, a.abilitySlot);
    final selected = _st.selectedAbilityId == a.id;
    return Positioned(
      left: a.x * size - 16,
      top: a.y * size - 16,
      width: 44,
      height: 44,
      child: GestureDetector(
        onTap: () => _st.selectAbility(a.id),
        child: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.black54,
            border: Border.all(color: selected ? AppTheme.ctaRed : Colors.white70, width: selected ? 2 : 1),
            borderRadius: BorderRadius.circular(6),
          ),
          child: icon == null
              ? const Text('!', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: Colors.white))
              : Image.network(icon, width: 26, height: 26, errorBuilder: (context, _, __) => const SizedBox.shrink()),
        ),
      ),
    );
  }

  Widget _playerMarker(TacticsPlayer p, double size) {
    // 播放时标记沿路线移动.
    var x = p.x;
    var y = p.y;
    if (_st.isPlaying) {
      final pos = _st.currentData.playerPositionAt(p.id, _st.playProgress);
      x = pos.x;
      y = pos.y;
    }
    final agent = widget.assets.agentByUuid(p.agentUuid);
    final isAlly = p.side == 'ally';
    final ringColor = isAlly
        ? (_st.side == 'attack' ? AppTheme.navSelectedRed : AppTheme.defenseGreen)
        : AppTheme.textSecondary;
    final selected = _st.selectedPlayerId == p.id;
    return Positioned(
      left: x * size - 22,
      top: y * size - 22,
      width: 44,
      height: 44,
      child: GestureDetector(
        onTap: () => _st.selectPlayer(p.id),
        onLongPress: () => widget.onPlayerLongPress(p),
        onPanStart: (_) => _dragSnapshot = _st.dragSnapshot(),
        onPanUpdate: (d) {
          // 标记中心跟随手指: 用全局坐标换算回画布归一化坐标.
          final box = context.findRenderObject() as RenderBox?;
          if (box == null) return;
          final local = box.globalToLocal(d.globalPosition);
          // 画布在 Center 里居中: 以实际渲染尺寸换算.
          final renderSize = box.size;
          final offsetX = (renderSize.width - size) / 2;
          final offsetY = (renderSize.height - size) / 2;
          _st.movePlayer(p.id, (local.dx - offsetX) / size, (local.dy - offsetY) / size);
        },
        onPanEnd: (_) {
          if (_dragSnapshot != null) _st.commitDrag(_dragSnapshot!);
          _dragSnapshot = null;
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: selected ? AppTheme.ctaRed : ringColor, width: selected ? 3 : 2),
                color: Colors.black54,
              ),
              child: ClipOval(
                child: agent == null
                    ? Center(child: Text(p.agentName.isEmpty ? '?' : p.agentName[0], style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: Colors.white)))
                    : Image.network(agent.iconUrl, fit: BoxFit.cover, errorBuilder: (context, _, __) => const SizedBox.shrink()),
              ),
            ),
            if (p.hasSpike)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(color: AppTheme.primaryYellow, borderRadius: BorderRadius.circular(4)),
                child: Text(tr(widget.locale, 'tacticsSpike'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w400, color: Colors.black)),
              )
            else if (p.label.isNotEmpty)
              Text(p.label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w400, color: Colors.white)),
          ],
        ),
      ),
    );
  }
}

class _TacticsPainter extends CustomPainter {
  final TacticsPageData data;
  final TacticsDrawing? preview;
  final String? selectedDrawingId;
  final String? selectedRouteId;
  final double? playProgress;

  _TacticsPainter({required this.data, this.preview, this.selectedDrawingId, this.selectedRouteId, this.playProgress});

  @override
  void paint(Canvas canvas, Size size) {
    // 路线 (虚线 + 终点箭头).
    for (final r in data.routes) {
      if (r.points.length < 2) continue;
      final color = _parseColor(r.color);
      final paint = Paint()
        ..color = r.id == selectedRouteId ? AppTheme.ctaRed : color
        ..strokeWidth = 3
        ..style = PaintingStyle.stroke;
      final path = Path();
      path.moveTo(r.points.first.x * size.width, r.points.first.y * size.height);
      for (var i = 1; i < r.points.length; i++) {
        path.lineTo(r.points[i].x * size.width, r.points[i].y * size.height);
      }
      if (r.dashed) {
        _drawDashed(canvas, path, paint);
      } else {
        canvas.drawPath(path, paint);
      }
      _drawArrowHead(canvas, r.points[r.points.length - 2], r.points.last, size, paint.color);
    }
    // 绘图.
    final drawings = [...data.drawings, if (preview != null) preview!];
    for (final d in drawings) {
      final selected = d.id == selectedDrawingId;
      final color = selected ? AppTheme.ctaRed : _parseColor(d.color);
      final paint = Paint()
        ..color = color
        ..strokeWidth = d.width
        ..style = PaintingStyle.stroke;
      switch (d.kind) {
        case 'pen':
          if (d.points.length >= 2) {
            final path = Path();
            path.moveTo(d.points.first.x * size.width, d.points.first.y * size.height);
            for (var i = 1; i < d.points.length; i++) {
              path.lineTo(d.points[i].x * size.width, d.points[i].y * size.height);
            }
            canvas.drawPath(path, paint);
          }
        case 'arrow':
          if (d.from != null && d.to != null) {
            canvas.drawLine(
              Offset(d.from!.x * size.width, d.from!.y * size.height),
              Offset(d.to!.x * size.width, d.to!.y * size.height),
              paint,
            );
            _drawArrowHead(canvas, d.from!, d.to!, size, color);
          }
        case 'circle':
          if (d.center != null) {
            canvas.drawOval(
              Rect.fromCenter(
                center: Offset(d.center!.x * size.width, d.center!.y * size.height),
                width: (d.rx ?? 0.05) * 2 * size.width,
                height: (d.ry ?? 0.05) * 2 * size.height,
              ),
              paint,
            );
          }
        case 'rect':
          if (d.x != null && d.y != null) {
            canvas.drawRect(
              Rect.fromLTWH(d.x! * size.width, d.y! * size.height, (d.w ?? 0.1) * size.width, (d.h ?? 0.1) * size.height),
              paint,
            );
          }
        case 'text':
          if (d.text != null && d.x != null && d.y != null) {
            final tp = TextPainter(
              text: TextSpan(text: d.text, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: color)),
              textDirection: TextDirection.ltr,
            )..layout(maxWidth: size.width * 0.6);
            tp.paint(canvas, Offset(d.x! * size.width, d.y! * size.height));
          }
      }
    }
  }

  void _drawDashed(Canvas canvas, Path path, Paint paint) {
    // 简单虚线: 沿路径按 10px 实 / 6px 空分段画.
    final metrics = path.computeMetrics();
    for (final metric in metrics) {
      var dist = 0.0;
      while (dist < metric.length) {
        final end = math.min(dist + 10, metric.length);
        canvas.drawPath(metric.extractPath(dist, end), paint);
        dist += 16;
      }
    }
  }

  void _drawArrowHead(Canvas canvas, TacticsPoint from, TacticsPoint to, Size size, Color color) {
    final dx = to.x - from.x;
    final dy = to.y - from.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len <= 0) return;
    final ux = dx / len;
    final uy = dy / len;
    final tip = Offset(to.x * size.width, to.y * size.height);
    const headLen = 14.0;
    const headWidth = 7.0;
    final base = Offset(tip.dx - ux * headLen, tip.dy - uy * headLen);
    final perp = Offset(-uy, ux);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(base.dx + perp.dx * headWidth, base.dy + perp.dy * headWidth)
      ..lineTo(base.dx - perp.dx * headWidth, base.dy - perp.dy * headWidth)
      ..close();
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(covariant _TacticsPainter old) =>
      old.data != data || old.preview != preview || old.selectedDrawingId != selectedDrawingId || old.selectedRouteId != selectedRouteId || old.playProgress != playProgress;
}
