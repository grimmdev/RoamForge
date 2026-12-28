import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../slicer/gcode_parser.dart';
import '../../slicer/stl_parser.dart';

/// Interactive pure-Dart 3D build plate viewport (Android, Windows, Linux).
/// Supports drag-to-orbit, scroll-to-zoom, STL solid/wireframe rendering,
/// and layer-by-layer G-code toolpath preview.
class BuildPlateViewport extends StatefulWidget {
  final double plateWidth;
  final double plateDepth;
  final StlMesh? mesh;
  final double meshScale;
  final double meshRotationZDeg;
  final GcodeToolpath? toolpath;
  final int maxVisibleLayer; // 0-indexed inclusive
  final bool showTravelMoves;
  final bool wireframe;

  const BuildPlateViewport({
    super.key,
    this.plateWidth = 220,
    this.plateDepth = 220,
    this.mesh,
    this.meshScale = 1.0,
    this.meshRotationZDeg = 0.0,
    this.toolpath,
    this.maxVisibleLayer = 0,
    this.showTravelMoves = false,
    this.wireframe = false,
  });

  @override
  State<BuildPlateViewport> createState() => _BuildPlateViewportState();
}

class _BuildPlateViewportState extends State<BuildPlateViewport> {
  double _yaw = -0.68; // radians
  double _pitch = 0.58; // radians
  double _zoom = 1.0;

  void _resetCamera() {
    setState(() {
      _yaw = -0.68;
      _pitch = 0.58;
      _zoom = 1.0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasToolpath = widget.toolpath != null && widget.toolpath!.layers.isNotEmpty;
    final hasMesh = widget.mesh != null && widget.mesh!.triangles.isNotEmpty;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: 16 / 10,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onPanUpdate: (d) {
                setState(() {
                  _yaw += d.delta.dx * 0.01;
                  _pitch = (_pitch + d.delta.dy * 0.008).clamp(0.12, 1.45);
                });
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _BuildPlatePainter(
                    plateWidth: widget.plateWidth,
                    plateDepth: widget.plateDepth,
                    yaw: _yaw,
                    pitch: _pitch,
                    zoom: _zoom,
                    mesh: hasToolpath ? null : widget.mesh,
                    meshScale: widget.meshScale,
                    meshRotationZDeg: widget.meshRotationZDeg,
                    toolpath: widget.toolpath,
                    maxVisibleLayer: widget.maxVisibleLayer,
                    showTravelMoves: widget.showTravelMoves,
                    wireframe: widget.wireframe,
                    primaryColor: scheme.primary,
                    surfaceColor: scheme.surfaceContainerLowest,
                    gridColor: scheme.outlineVariant.withValues(alpha: 0.45),
                    plateEdgeColor: scheme.outline,
                    travelColor: scheme.tertiary.withValues(alpha: 0.45),
                    mutedExtrusionColor: scheme.primary.withValues(alpha: 0.35),
                  ),
                ),
              ),
            ),
            if (!hasMesh && !hasToolpath)
              IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      'Import an STL or G-code file to preview',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                ),
              ),
            // Overlay HUD controls
            Positioned(
              top: 10,
              left: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  hasToolpath
                      ? 'G-code • Layer ${widget.maxVisibleLayer + 1}/${widget.toolpath!.layers.length}'
                      : hasMesh
                          ? '${widget.mesh!.name} • ${widget.mesh!.triangles.length} tris'
                          : '${widget.plateWidth.round()} × ${widget.plateDepth.round()} mm',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: 10,
              right: 10,
              child: Row(
                children: [
                  _HudButton(
                    icon: Icons.zoom_in_rounded,
                    tooltip: 'Zoom in',
                    onTap: () => setState(() => _zoom = (_zoom * 1.2).clamp(0.4, 4.0)),
                  ),
                  const SizedBox(width: 6),
                  _HudButton(
                    icon: Icons.zoom_out_rounded,
                    tooltip: 'Zoom out',
                    onTap: () => setState(() => _zoom = (_zoom * 0.82).clamp(0.4, 4.0)),
                  ),
                  const SizedBox(width: 6),
                  _HudButton(
                    icon: Icons.center_focus_strong_rounded,
                    tooltip: 'Reset view',
                    onTap: _resetCamera,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HudButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HudButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, color: Colors.white, size: 18),
          ),
        ),
      ),
    );
  }
}

class _ProjectedTri {
  final Offset a;
  final Offset b;
  final Offset c;
  final double depth;
  final double shade;

  const _ProjectedTri(this.a, this.b, this.c, this.depth, this.shade);
}

class _BuildPlatePainter extends CustomPainter {
  final double plateWidth;
  final double plateDepth;
  final double yaw;
  final double pitch;
  final double zoom;
  final StlMesh? mesh;
  final double meshScale;
  final double meshRotationZDeg;
  final GcodeToolpath? toolpath;
  final int maxVisibleLayer;
  final bool showTravelMoves;
  final bool wireframe;
  final Color primaryColor;
  final Color surfaceColor;
  final Color gridColor;
  final Color plateEdgeColor;
  final Color travelColor;
  final Color mutedExtrusionColor;

  _BuildPlatePainter({
    required this.plateWidth,
    required this.plateDepth,
    required this.yaw,
    required this.pitch,
    required this.zoom,
    required this.mesh,
    required this.meshScale,
    required this.meshRotationZDeg,
    required this.toolpath,
    required this.maxVisibleLayer,
    required this.showTravelMoves,
    required this.wireframe,
    required this.primaryColor,
    required this.surfaceColor,
    required this.gridColor,
    required this.plateEdgeColor,
    required this.travelColor,
    required this.mutedExtrusionColor,
  });

  (Offset, double) _project(Vec3 p, Size size, double scale) {
    final cosY = math.cos(yaw);
    final sinY = math.sin(yaw);
    final cosP = math.cos(pitch);
    final sinP = math.sin(pitch);

    // Rotate around Z (yaw)
    final rx = p.x * cosY - p.y * sinY;
    final ry = p.x * sinY + p.y * cosY;
    final rz = p.z;

    // Tilt around X (pitch) looking from front-above (-Y, +Z) toward origin:
    // Back (+ry) -> higher on screen (negative screenY) and farther (positive depth).
    // Top  (+rz) -> higher on screen (negative screenY) and closer (negative depth).
    final screenY = -ry * sinP - rz * cosP;
    final depth = ry * cosP - rz * sinP;

    final persp = 1.0 / (1.0 + depth * 0.0012);
    return (
      Offset(
        size.width * 0.5 + rx * scale * persp,
        size.height * 0.58 + screenY * scale * persp,
      ),
      depth,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = surfaceColor);

    final maxDim = math.max(plateWidth, plateDepth);
    final scale = (math.min(size.width, size.height) * 0.72 / maxDim) * zoom;
    final halfW = plateWidth * 0.5;
    final halfD = plateDepth * 0.5;

    // 1. Build plate grid
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;
    const steps = 10;
    for (var i = 0; i <= steps; i++) {
      final frac = i / steps;
      final x = -halfW + plateWidth * frac;
      final y = -halfD + plateDepth * frac;
      canvas.drawLine(
        _project(Vec3(x, -halfD, 0), size, scale).$1,
        _project(Vec3(x, halfD, 0), size, scale).$1,
        gridPaint,
      );
      canvas.drawLine(
        _project(Vec3(-halfW, y, 0), size, scale).$1,
        _project(Vec3(halfW, y, 0), size, scale).$1,
        gridPaint,
      );
    }

    // Build plate outer border
    final borderPaint = Paint()
      ..color = plateEdgeColor
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    final c0 = _project(Vec3(-halfW, -halfD, 0), size, scale).$1;
    final c1 = _project(Vec3(halfW, -halfD, 0), size, scale).$1;
    final c2 = _project(Vec3(halfW, halfD, 0), size, scale).$1;
    final c3 = _project(Vec3(-halfW, halfD, 0), size, scale).$1;
    canvas.drawPath(
      Path()
        ..moveTo(c0.dx, c0.dy)
        ..lineTo(c1.dx, c1.dy)
        ..lineTo(c2.dx, c2.dy)
        ..lineTo(c3.dx, c3.dy)
        ..close(),
      borderPaint,
    );

    // 2. Origin axes triad
    final origin = _project(Vec3(-halfW, -halfD, 0), size, scale).$1;
    canvas.drawLine(
      origin,
      _project(Vec3(-halfW + 30, -halfD, 0), size, scale).$1,
      Paint()
        ..color = Colors.redAccent
        ..strokeWidth = 2.2,
    );
    canvas.drawLine(
      origin,
      _project(Vec3(-halfW, -halfD + 30, 0), size, scale).$1,
      Paint()
        ..color = Colors.greenAccent
        ..strokeWidth = 2.2,
    );
    canvas.drawLine(
      origin,
      _project(Vec3(-halfW, -halfD, 30), size, scale).$1,
      Paint()
        ..color = Colors.lightBlueAccent
        ..strokeWidth = 2.2,
    );

    // 3. Render G-code toolpath if loaded
    final tp = toolpath;
    if (tp != null && tp.layers.isNotEmpty) {
      final limit = maxVisibleLayer.clamp(0, tp.layers.length - 1);
      final cx = (tp.min.x + tp.max.x) * 0.5;
      final cy = (tp.min.y + tp.max.y) * 0.5;
      final shift = Vec3(-cx, -cy, 0);

      final lowerPaint = Paint()
        ..color = mutedExtrusionColor
        ..strokeWidth = 1.2;
      final topPaint = Paint()
        ..color = primaryColor
        ..strokeWidth = 2.0;
      final travelPaint = Paint()
        ..color = travelColor
        ..strokeWidth = 0.8;

      // Sample down gracefully only if a huge file exceeds 40k visible segments.
      for (var li = 0; li <= limit; li++) {
        final layer = tp.layers[li];
        final isTop = li == limit;
        final paint = isTop ? topPaint : lowerPaint;
        final segStep = (!isTop && layer.segments.length > 400) ? 2 : 1;
        for (var si = 0; si < layer.segments.length; si += segStep) {
          final seg = layer.segments[si];
          if (!seg.isExtruding && !showTravelMoves) continue;
          final p1 = _project(seg.start + shift, size, scale).$1;
          final p2 = _project(seg.end + shift, size, scale).$1;
          canvas.drawLine(p1, p2, seg.isExtruding ? paint : travelPaint);
        }
      }
      return;
    }

    // 4. Render STL mesh if loaded
    final m = mesh;
    if (m != null && m.triangles.isNotEmpty) {
      final keyLight = const Vec3(-0.35, -0.55, 0.76).normalized();
      final fillLight = const Vec3(0.55, 0.45, 0.25).normalized();
      final rotRad = meshRotationZDeg * math.pi / 180.0;
      final cr = math.cos(rotRad);
      final sr = math.sin(rotRad);

      Vec3 transform(Vec3 p) {
        final sx = p.x * meshScale;
        final sy = p.y * meshScale;
        final sz = p.z * meshScale;
        return Vec3(sx * cr - sy * sr, sx * sr + sy * cr, sz);
      }

      final projected = <_ProjectedTri>[];
      // Render all triangles for solid fidelity (no Swiss-cheese skipping).
      // Cap only extreme meshes above 120k triangles to keep UI responsive.
      final step =
          m.triangles.length > 120000 ? (m.triangles.length ~/ 120000) : 1;
      for (var i = 0; i < m.triangles.length; i += step) {
        final t = m.triangles[i];
        final ta = transform(t.a);
        final tb = transform(t.b);
        final tc = transform(t.c);

        final pa = _project(ta, size, scale);
        final pb = _project(tb, size, scale);
        final pc = _project(tc, size, scale);

        // Screen-space backface culling (right-handed CCW outward normals have
        // negative 2D cross product in screen coords where Y points down).
        final area2 = (pb.$1.dx - pa.$1.dx) * (pc.$1.dy - pa.$1.dy) -
            (pb.$1.dy - pa.$1.dy) * (pc.$1.dx - pa.$1.dx);
        if (!wireframe && area2 >= 0) continue;

        final geoNormal = (tb - ta).cross(tc - ta).normalized();
        final key = math.max(0.0, geoNormal.dot(keyLight));
        final fill = math.max(0.0, geoNormal.dot(fillLight)) * 0.35;
        final shade = (0.28 + key * 0.62 + fill).clamp(0.22, 1.0);

        projected.add(_ProjectedTri(
          pa.$1,
          pb.$1,
          pc.$1,
          (pa.$2 + pb.$2 + pc.$2) / 3.0,
          shade,
        ));
      }

      projected.sort((a, b) => b.depth.compareTo(a.depth));

      final fillPaint = Paint()..style = PaintingStyle.fill;
      final seamPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.55;
      final wirePaint = Paint()
        ..color = primaryColor.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7;

      final shadowColor = Color.lerp(Colors.black, primaryColor, 0.28)!;
      final highlightColor = Color.lerp(primaryColor, Colors.white, 0.22)!;

      for (final tri in projected) {
        final path = Path()
          ..moveTo(tri.a.dx, tri.a.dy)
          ..lineTo(tri.b.dx, tri.b.dy)
          ..lineTo(tri.c.dx, tri.c.dy)
          ..close();
        if (!wireframe) {
          final color = Color.lerp(
            shadowColor,
            highlightColor,
            tri.shade,
          )!;
          fillPaint.color = color;
          seamPaint.color = color;
          canvas.drawPath(path, fillPaint);
          canvas.drawPath(path, seamPaint);
        } else {
          canvas.drawPath(path, wirePaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BuildPlatePainter old) =>
      old.yaw != yaw ||
      old.pitch != pitch ||
      old.zoom != zoom ||
      old.mesh != mesh ||
      old.meshScale != meshScale ||
      old.meshRotationZDeg != meshRotationZDeg ||
      old.toolpath != toolpath ||
      old.maxVisibleLayer != maxVisibleLayer ||
      old.showTravelMoves != showTravelMoves ||
      old.wireframe != wireframe ||
      old.plateWidth != plateWidth ||
      old.plateDepth != plateDepth ||
      old.primaryColor != primaryColor;
}
