import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../slicer/gcode_parser.dart';
import '../../slicer/stl_parser.dart';
import '../../slicer/wgpu_renderer.dart';
import 'animated_pill_tabs.dart';

/// Interactive pure-Dart 3D build plate viewport (Android, Windows, Linux).
/// Supports drag-to-orbit, scroll-to-zoom, STL solid/wireframe rendering,
/// and layer-by-layer G-code toolpath preview.
class BuildPlateViewport extends StatefulWidget {
  final double plateWidth;
  final double plateDepth;
  final StlMesh? mesh;
  final Uint8List? meshBytes;
  final double meshScale;
  final double meshRotationZDeg;
  final GcodeToolpath? toolpath;
  final int maxVisibleLayer; // 0-indexed inclusive
  final bool showTravelMoves;
  final bool wireframe;
  final VoidCallback? onToggleWireframe;
  final VoidCallback? onToggleTravel;

  const BuildPlateViewport({
    super.key,
    this.plateWidth = 220,
    this.plateDepth = 220,
    this.mesh,
    this.meshBytes,
    this.meshScale = 1.0,
    this.meshRotationZDeg = 0.0,
    this.toolpath,
    this.maxVisibleLayer = 0,
    this.showTravelMoves = false,
    this.wireframe = false,
    this.onToggleWireframe,
    this.onToggleTravel,
  });

  @override
  State<BuildPlateViewport> createState() => _BuildPlateViewportState();
}

class _TpProjectionCache {
  GcodeToolpath? toolpath;
  double yaw = double.nan;
  double pitch = double.nan;
  double zoom = double.nan;
  Size size = Size.zero;
  int layerStep = 1;
  bool showTravelMoves = false;
  Float32List extrudeBuf = Float32List(0);
  List<int> extrudeLayerStarts = const [];
  List<int> extrudeLayerEnds = const [];
  Float32List travelBuf = Float32List(0);
  List<int> travelLayerEnds = const [];

  bool matches(
    GcodeToolpath tp,
    double y,
    double p,
    double z,
    Size s,
    int step,
    bool travel,
  ) =>
      identical(toolpath, tp) &&
      yaw == y &&
      pitch == p &&
      zoom == z &&
      size == s &&
      layerStep == step &&
      showTravelMoves == travel;
}

class _WireEdgeCache {
  StlMesh? mesh;
  // Packed per edge (12 floats):
  // [ax, ay, az, bx, by, bz, n1x, n1y, n1z, n2x, n2y, n2z]
  // Crease/boundary edges are stored first in [0 .. creaseCount * 12).
  // Remaining edges are tested for view-dependent silhouette each frame.
  Float32List edges = Float32List(0);
  int creaseCount = 0;

  Float32List getEdges(StlMesh m) {
    if (identical(mesh, m)) return edges;
    mesh = m;

    final tris = m.triangles;
    final highPoly = tris.length > 4000;
    final creaseCos = highPoly ? 0.90 : 0.999;

    final edgeMap = <String, _EdgeInfo>{};

    String vKey(Vec3 v) {
      final ix = (v.x * 100.0).round();
      final iy = (v.y * 100.0).round();
      final iz = (v.z * 100.0).round();
      return '$ix,$iy,$iz';
    }

    void addEdge(Vec3 p1, Vec3 p2, double nx, double ny, double nz) {
      final k1 = vKey(p1);
      final k2 = vKey(p2);
      if (k1 == k2) return;
      final key = k1.compareTo(k2) <= 0 ? '$k1|$k2' : '$k2|$k1';
      final existing = edgeMap[key];
      if (existing == null) {
        edgeMap[key] = _EdgeInfo(p1, p2, nx, ny, nz);
      } else {
        existing.count++;
        existing.n2x = nx;
        existing.n2y = ny;
        existing.n2z = nz;
        final dot = existing.nx * nx + existing.ny * ny + existing.nz * nz;
        if (dot < creaseCos) {
          existing.keep = true;
        }
      }
    }

    for (var i = 0; i < tris.length; i++) {
      final t = tris[i];
      final ux = t.b.x - t.a.x;
      final uy = t.b.y - t.a.y;
      final uz = t.b.z - t.a.z;
      final vx = t.c.x - t.a.x;
      final vy = t.c.y - t.a.y;
      final vz = t.c.z - t.a.z;
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
      final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen <= 1e-8) continue;
      final invN = 1.0 / nLen;
      final nnx = nx * invN;
      final nny = ny * invN;
      final nnz = nz * invN;

      addEdge(t.a, t.b, nnx, nny, nnz);
      addEdge(t.b, t.c, nnx, nny, nnz);
      addEdge(t.c, t.a, nnx, nny, nnz);
    }

    final creases = <_EdgeInfo>[];
    final smooth = <_EdgeInfo>[];
    for (final e in edgeMap.values) {
      if (e.keep || e.count == 1) {
        creases.add(e);
      } else if (e.count >= 2) {
        final dot = e.nx * e.n2x + e.ny * e.n2y + e.nz * e.n2z;
        // Skip dead-flat coplanar interior edges; keep curved ones for silhouette detection.
        if (dot < 0.9999) {
          smooth.add(e);
        }
      }
    }

    creaseCount = creases.length;
    final total = creases.length + smooth.length;
    final buf = Float32List(total * 12);
    var j = 0;
    for (final list in [creases, smooth]) {
      for (final e in list) {
        buf[j++] = e.a.x;
        buf[j++] = e.a.y;
        buf[j++] = e.a.z;
        buf[j++] = e.b.x;
        buf[j++] = e.b.y;
        buf[j++] = e.b.z;
        buf[j++] = e.nx;
        buf[j++] = e.ny;
        buf[j++] = e.nz;
        buf[j++] = e.n2x;
        buf[j++] = e.n2y;
        buf[j++] = e.n2z;
      }
    }
    edges = buf;
    return edges;
  }
}

class _EdgeInfo {
  final Vec3 a;
  final Vec3 b;
  final double nx;
  final double ny;
  final double nz;
  double n2x = 0.0;
  double n2y = 0.0;
  double n2z = 0.0;
  int count = 1;
  bool keep = false;

  _EdgeInfo(this.a, this.b, this.nx, this.ny, this.nz);
}

class _BuildPlateViewportState extends State<BuildPlateViewport> {
  double _yaw = -0.68; // radians
  double _pitch = 0.58; // radians
  double _zoom = 1.0;
  bool _showPreview = true;
  bool _isDragging = false;
  final _tpCache = _TpProjectionCache();
  final _wireCache = _WireEdgeCache();

  static bool _savedPreferGpu = true;
  WgpuRenderer? _gpu;
  bool _gpuInitTried = false;
  late bool _preferGpu = _savedPreferGpu;
  ui.Image? _gpuFrame;
  Timer? _gpuPollTimer;
  Uint8List? _gpuStlBytes;
  GcodeToolpath? _gpuToolpath;
  bool _gpuShowTravel = false;

  @override
  void initState() {
    super.initState();
  }

  void _ensureGpuInitialized() {
    if (_gpuInitTried || _gpu != null) return;
    _gpuInitTried = true;
    final g = WgpuRenderer.tryCreate(width: 640, height: 400);
    if (g == null) return;
    _gpu = g;
    _gpuPollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final cur = _gpu;
      if (cur == null || !_preferGpu || !mounted) return;
      cur.pollFrame().then((img) {
        if (img == null) return;
        if (!mounted) {
          img.dispose();
          return;
        }
        final old = _gpuFrame;
        setState(() => _gpuFrame = img);
        old?.dispose();
      });
    });
  }

  @override
  void dispose() {
    _gpuPollTimer?.cancel();
    _gpuFrame?.dispose();
    _gpu?.dispose();
    super.dispose();
  }

  void _syncGpuState({
    required bool showingPreview,
    required Color primaryColor,
    required Color surfaceColor,
    required Color travelColor,
    required int targetW,
    required int targetH,
  }) {
    final gpu = _gpu;
    if (gpu == null) return;
    if (targetW < 16 || targetH < 16) return;

    if (!identical(widget.meshBytes, _gpuStlBytes)) {
      _gpuStlBytes = widget.meshBytes;
      if (widget.meshBytes != null && widget.meshBytes!.isNotEmpty) {
        gpu.loadStlBinary(widget.meshBytes!);
      }
    }

    if (!identical(widget.toolpath, _gpuToolpath) ||
        widget.showTravelMoves != _gpuShowTravel) {
      _gpuToolpath = widget.toolpath;
      _gpuShowTravel = widget.showTravelMoves;
      if (widget.toolpath != null && widget.toolpath!.layers.isNotEmpty) {
        gpu.loadGcode(
          widget.toolpath!,
          extrudeColor: primaryColor,
          travelColor: travelColor,
          showTravel: widget.showTravelMoves,
        );
      }
    }

    gpu.setColors(base: primaryColor, clear: surfaceColor);
    gpu.setMeshTransform(widget.meshScale, widget.meshRotationZDeg);
    gpu.setCamera(
      yaw: _yaw,
      pitch: _pitch,
      zoom: _zoom,
      width: targetW,
      height: targetH,
    );
    gpu.setViewMode(
      mode: showingPreview ? 2 : (widget.wireframe ? 1 : 0),
      maxVisibleLayer: widget.maxVisibleLayer,
    );
  }

  @override
  void didUpdateWidget(covariant BuildPlateViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldHasTp = oldWidget.toolpath != null && oldWidget.toolpath!.layers.isNotEmpty;
    final newHasTp = widget.toolpath != null && widget.toolpath!.layers.isNotEmpty;
    if (newHasTp && (!oldHasTp || oldWidget.toolpath != widget.toolpath)) {
      _showPreview = true;
    } else if (!newHasTp && oldHasTp) {
      _showPreview = false;
    }
    // Forward layer slider scrubs straight to the Rust GPU worker without waiting for post-frame.
    final gpu = _gpu;
    if (gpu != null && _preferGpu && oldWidget.maxVisibleLayer != widget.maxVisibleLayer) {
      final showingPreview = newHasTp && (_showPreview || !(widget.mesh != null && widget.mesh!.triangles.isNotEmpty));
      gpu.setViewMode(
        mode: showingPreview ? 2 : (widget.wireframe ? 1 : 0),
        maxVisibleLayer: widget.maxVisibleLayer,
      );
    }
  }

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
    final showingPreview = hasToolpath && (_showPreview || !hasMesh);
    if (!_gpuInitTried) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ensureGpuInitialized();
        if (_gpu != null) setState(() {});
      });
    }
    final useGpu = _gpu != null && _preferGpu;
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: AspectRatio(
        aspectRatio: 16 / 10,
        child: LayoutBuilder(
          builder: (ctx, constraints) {
            // Smooth 0.6x drag LOD while orbiting, crisp full HiDPI when idle.
            final mult = _isDragging ? 0.6 : dpr;
            final targetW = (constraints.maxWidth * mult).round().clamp(64, 1920);
            final targetH = (constraints.maxHeight * mult).round().clamp(64, 1200);
            if (useGpu) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                _syncGpuState(
                  showingPreview: showingPreview,
                  primaryColor: scheme.primary,
                  surfaceColor: scheme.surfaceContainerLowest,
                  travelColor: scheme.tertiary.withValues(alpha: 0.45),
                  targetW: targetW,
                  targetH: targetH,
                );
              });
            }
            return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onPanStart: (_) {
                _isDragging = true;
                if (!useGpu) setState(() {});
              },
              onPanUpdate: (d) {
                _yaw += d.delta.dx * 0.01;
                _pitch = (_pitch + d.delta.dy * 0.008).clamp(0.12, 1.45);
                if (useGpu) {
                  // Direct-to-GPU camera update: skips rebuilding the Flutter widget tree on drag ticks!
                  _gpu!.setCamera(
                    yaw: _yaw,
                    pitch: _pitch,
                    zoom: _zoom,
                    width: targetW,
                    height: targetH,
                  );
                } else {
                  setState(() {});
                }
              },
              onPanEnd: (_) {
                _isDragging = false;
                if (useGpu) {
                  final idleW = (constraints.maxWidth * dpr).round().clamp(64, 1920);
                  final idleH = (constraints.maxHeight * dpr).round().clamp(64, 1200);
                  _gpu!.setCamera(
                    yaw: _yaw,
                    pitch: _pitch,
                    zoom: _zoom,
                    width: idleW,
                    height: idleH,
                  );
                } else {
                  setState(() {});
                }
              },
              onPanCancel: () {
                _isDragging = false;
                if (!useGpu) setState(() {});
              },
              child: RepaintBoundary(
                child: useGpu
                    ? (_gpuFrame != null
                        ? RawImage(
                            image: _gpuFrame,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.medium,
                          )
                        : ColoredBox(
                            color: scheme.surfaceContainerLowest,
                            child: const Center(
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ),
                          ))
                    : CustomPaint(
                  painter: _BuildPlatePainter(
                    plateWidth: widget.plateWidth,
                    plateDepth: widget.plateDepth,
                    yaw: _yaw,
                    pitch: _pitch,
                    zoom: _zoom,
                    mesh: showingPreview ? null : widget.mesh,
                    meshScale: widget.meshScale,
                    meshRotationZDeg: widget.meshRotationZDeg,
                    toolpath: showingPreview ? widget.toolpath : null,
                    maxVisibleLayer: widget.maxVisibleLayer,
                    showTravelMoves: widget.showTravelMoves,
                    wireframe: widget.wireframe,
                    isDragging: _isDragging,
                    tpCache: _tpCache,
                    wireCache: _wireCache,
                    primaryColor: scheme.primary,
                    surfaceColor: scheme.surfaceContainerLowest,
                    gridColor: scheme.outlineVariant.withValues(alpha: 0.45),
                    plateEdgeColor: scheme.outline,
                    travelColor: scheme.tertiary.withValues(alpha: 0.45),
                    mutedExtrusionColor:
                        Color.lerp(Colors.black, scheme.primary, 0.80)!,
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
                  (showingPreview
                          ? 'G-code • Layer ${widget.maxVisibleLayer + 1}/${widget.toolpath!.layers.length}'
                          : hasMesh
                              ? '${widget.mesh!.name} • ${widget.mesh!.triangles.length} tris'
                              : '${widget.plateWidth.round()} × ${widget.plateDepth.round()} mm') +
                      ((useGpu && _gpuFrame != null) ? ' • wgpu' : ''),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: Row(
                children: [
                  if (_gpu != null) ...[
                    _HudButton(
                      icon: Icons.memory_rounded,
                      tooltip: _preferGpu ? 'wgpu renderer' : 'Classic 2D renderer',
                      active: _preferGpu,
                      onTap: () {
                        setState(() {
                          _preferGpu = !_preferGpu;
                          _BuildPlateViewportState._savedPreferGpu = _preferGpu;
                        });
                      },
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (hasMesh && !showingPreview && widget.onToggleWireframe != null)
                    _HudButton(
                      icon: Icons.grid_4x4_rounded,
                      tooltip: widget.wireframe ? 'Solid view' : 'Wireframe view',
                      active: widget.wireframe,
                      onTap: widget.onToggleWireframe!,
                    ),
                  if (showingPreview && widget.onToggleTravel != null)
                    _HudButton(
                      icon: Icons.timeline_rounded,
                      tooltip: widget.showTravelMoves
                          ? 'Hide travel moves'
                          : 'Show travel moves',
                      active: widget.showTravelMoves,
                      onTap: widget.onToggleTravel!,
                    ),
                ],
              ),
            ),
            if (hasMesh && hasToolpath)
              Positioned(
                bottom: 10,
                left: 10,
                child: constraints.maxWidth < 500
                    ? Row(
                        children: [
                          _HudButton(
                            icon: Icons.view_in_ar_rounded,
                            tooltip: 'Edit model',
                            active: !_showPreview,
                            onTap: () => setState(() => _showPreview = false),
                          ),
                          const SizedBox(width: 6),
                          _HudButton(
                            icon: Icons.layers_rounded,
                            tooltip: 'Preview G-code',
                            active: _showPreview,
                            onTap: () => setState(() => _showPreview = true),
                          ),
                        ],
                      )
                    : AnimatedPillTabs(
                        labels: const ['Edit', 'Preview'],
                        selectedIndex: _showPreview ? 1 : 0,
                        height: 32,
                        maxWidth: 168,
                        onChanged: (i) => setState(() => _showPreview = i == 1),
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
        );
          },
        ),
      ),
    );
  }
}

class _HudButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  const _HudButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? scheme.primary : Colors.black54,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(
              icon,
              color: active ? scheme.onPrimary : Colors.white,
              size: 18,
            ),
          ),
        ),
      ),
    );
  }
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
  final bool isDragging;
  final _TpProjectionCache tpCache;
  final _WireEdgeCache wireCache;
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
    required this.isDragging,
    required this.tpCache,
    required this.wireCache,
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
    canvas.save();
    canvas.clipRect(Offset.zero & size);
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
      final layerCount = tp.layers.length;
      final limit = maxVisibleLayer.clamp(0, layerCount - 1);
      final layerStep = isDragging
          ? (layerCount > 200
              ? 4
              : (layerCount > 120 ? 3 : (layerCount > 60 ? 2 : 1)))
          : 1;

      // Rebuild projected buffers ONLY when camera, zoom, size, LOD, or file changes.
      // Scrubbing the layer slider does ZERO trig/projection — pure O(1) slice draw!
      if (!tpCache.matches(tp, yaw, pitch, zoom, size, layerStep, showTravelMoves)) {
        final cx = (tp.min.x + tp.max.x) * 0.5;
        final cy = (tp.min.y + tp.max.y) * 0.5;
        final cosY = math.cos(yaw);
        final sinY = math.sin(yaw);
        final cosP = math.cos(pitch);
        final sinP = math.sin(pitch);
        final halfWpx = size.width * 0.5;
        final halfHpx = size.height * 0.58;

        var totalExt = 0;
        for (var li = 0; li < layerCount; li++) {
          if (li % layerStep != 0 && li != layerCount - 1) continue;
          totalExt += tp.layers[li].segments.length;
        }

        final needed = totalExt * 4;
        final extBuf = tpCache.extrudeBuf.length >= needed
            ? tpCache.extrudeBuf
            : Float32List(needed);
        final trvBuf = showTravelMoves
            ? (tpCache.travelBuf.length >= needed
                ? tpCache.travelBuf
                : Float32List(needed))
            : Float32List(0);
        final extStarts = List<int>.filled(layerCount, 0);
        final extEnds = List<int>.filled(layerCount, 0);
        final trvEnds = List<int>.filled(layerCount, 0);
        var eIdx = 0;
        var tIdx = 0;

        for (var li = 0; li < layerCount; li++) {
          extStarts[li] = eIdx;
          if (li % layerStep == 0 || li == layerCount - 1) {
            final segs = tp.layers[li].segments;
            for (var si = 0; si < segs.length; si++) {
              final seg = segs[si];
              if (!seg.isExtruding && !showTravelMoves) continue;
              final s = seg.start;
              final e = seg.end;
              final ddx = e.x - s.x;
              final ddy = e.y - s.y;
              final ddz = e.z - s.z;
              if (ddx * ddx + ddy * ddy + ddz * ddz < 1e-4) continue;

              final sx = s.x - cx;
              final sy = s.y - cy;
              final srx = sx * cosY - sy * sinY;
              final sry = sx * sinY + sy * cosY;
              final sp = scale / (1.0 + (sry * cosP - s.z * sinP) * 0.0012);
              final px1 = halfWpx + srx * sp;
              final py1 = halfHpx + (-sry * sinP - s.z * cosP) * sp;

              final ex = e.x - cx;
              final ey = e.y - cy;
              final erx = ex * cosY - ey * sinY;
              final ery = ex * sinY + ey * cosY;
              final ep = scale / (1.0 + (ery * cosP - e.z * sinP) * 0.0012);
              final px2 = halfWpx + erx * ep;
              final py2 = halfHpx + (-ery * sinP - e.z * cosP) * ep;

              // Sub-pixel culling: skip segments smaller than 0.7 px on screen
              final sdx = px2 - px1;
              final sdy = py2 - py1;
              if (sdx * sdx + sdy * sdy < 0.49) continue;

              // Viewport frustum culling: skip segments completely off-screen when zoomed in
              if ((px1 < 0 && px2 < 0) ||
                  (px1 > size.width && px2 > size.width) ||
                  (py1 < 0 && py2 < 0) ||
                  (py1 > size.height && py2 > size.height)) {
                continue;
              }

              if (seg.isExtruding) {
                extBuf[eIdx++] = px1;
                extBuf[eIdx++] = py1;
                extBuf[eIdx++] = px2;
                extBuf[eIdx++] = py2;
              } else {
                trvBuf[tIdx++] = px1;
                trvBuf[tIdx++] = py1;
                trvBuf[tIdx++] = px2;
                trvBuf[tIdx++] = py2;
              }
            }
          }
          extEnds[li] = eIdx;
          trvEnds[li] = tIdx;
        }

        tpCache
          ..toolpath = tp
          ..yaw = yaw
          ..pitch = pitch
          ..zoom = zoom
          ..size = size
          ..layerStep = layerStep
          ..showTravelMoves = showTravelMoves
          ..extrudeBuf = extBuf
          ..extrudeLayerStarts = extStarts
          ..extrudeLayerEnds = extEnds
          ..travelBuf = trvBuf
          ..travelLayerEnds = trvEnds;
      }

      final lowerEnd = limit > 0 ? tpCache.extrudeLayerEnds[limit - 1] : 0;
      final topStart = tpCache.extrudeLayerStarts[limit];
      final topEnd = tpCache.extrudeLayerEnds[limit];
      final trvEnd = tpCache.travelLayerEnds[limit];
      final layerStroke = isDragging ? 1.8 : 1.6;

      if (lowerEnd > 0) {
        canvas.drawRawPoints(
          ui.PointMode.lines,
          Float32List.sublistView(tpCache.extrudeBuf, 0, lowerEnd),
          Paint()
            ..color = mutedExtrusionColor
            ..strokeWidth = layerStroke,
        );
      }
      if (showTravelMoves && trvEnd > 0) {
        canvas.drawRawPoints(
          ui.PointMode.lines,
          Float32List.sublistView(tpCache.travelBuf, 0, trvEnd),
          Paint()
            ..color = travelColor
            ..strokeWidth = 0.8,
        );
      }
      if (topEnd > topStart) {
        canvas.drawRawPoints(
          ui.PointMode.lines,
          Float32List.sublistView(tpCache.extrudeBuf, topStart, topEnd),
          Paint()
            ..color = primaryColor
            ..strokeWidth = 2.0,
        );
      }
      canvas.restore();
      return;
    }

    // 4. Render STL mesh (true CAD crease wireframe OR solid GPU vertex buffers)
    final m = mesh;
    if (m != null && m.triangles.isNotEmpty) {
      final cosY = math.cos(yaw);
      final sinY = math.sin(yaw);
      final cosP = math.cos(pitch);
      final sinP = math.sin(pitch);
      final rotRad = meshRotationZDeg * math.pi / 180.0;
      final cr = math.cos(rotRad) * meshScale;
      final sr = math.sin(rotRad) * meshScale;
      final halfWpx = size.width * 0.5;
      final halfHpx = size.height * 0.58;

      if (wireframe) {
        final rawEdges = wireCache.getEdges(m);
        final totalEdges = rawEdges.length ~/ 12;
        if (totalEdges == 0) {
          canvas.restore();
          return;
        }

        // Camera view vector in model space (pointing toward viewer: rotated -Y/+Z).
        final camWorldX = -sinY * cosP;
        final camWorldY = -cosY * cosP;
        final camWorldZ = sinP;
        final cmr = math.cos(-rotRad);
        final smr = math.sin(-rotRad);
        final vx = camWorldX * cmr - camWorldY * smr;
        final vy = camWorldX * smr + camWorldY * cmr;
        final vz = camWorldZ;

        final creaseLimit = wireCache.creaseCount;
        final lines = Float32List(totalEdges * 4);
        var li = 0;
        for (var ei = 0; ei < totalEdges; ei++) {
          final i = ei * 12;
          if (ei >= creaseLimit) {
            final d1 = rawEdges[i + 6] * vx +
                rawEdges[i + 7] * vy +
                rawEdges[i + 8] * vz;
            final d2 = rawEdges[i + 9] * vx +
                rawEdges[i + 10] * vy +
                rawEdges[i + 11] * vz;
            // Keep only view-dependent silhouette edges on smooth curved surfaces.
            if (d1 * d2 > 0) continue;
          }

          final ax0 = rawEdges[i];
          final ay0 = rawEdges[i + 1];
          final az0 = rawEdges[i + 2];
          final bx0 = rawEdges[i + 3];
          final by0 = rawEdges[i + 4];
          final bz0 = rawEdges[i + 5];

          final tax = ax0 * cr - ay0 * sr;
          final tay = ax0 * sr + ay0 * cr;
          final taz = az0 * meshScale;
          final arx = tax * cosY - tay * sinY;
          final ary = tax * sinY + tay * cosY;
          final ap = scale / (1.0 + (ary * cosP - taz * sinP) * 0.0012);

          final tbx = bx0 * cr - by0 * sr;
          final tby = bx0 * sr + by0 * cr;
          final tbz = bz0 * meshScale;
          final brx = tbx * cosY - tby * sinY;
          final bry = tbx * sinY + tby * cosY;
          final bp = scale / (1.0 + (bry * cosP - tbz * sinP) * 0.0012);

          final px1 = halfWpx + arx * ap;
          final py1 = halfHpx + (-ary * sinP - taz * cosP) * ap;
          final px2 = halfWpx + brx * bp;
          final py2 = halfHpx + (-bry * sinP - tbz * cosP) * bp;

          // Viewport frustum culling: skip off-screen edges when zoomed in
          if ((px1 < 0 && px2 < 0) ||
              (px1 > size.width && px2 > size.width) ||
              (py1 < 0 && py2 < 0) ||
              (py1 > size.height && py2 > size.height)) {
            continue;
          }

          lines[li++] = px1;
          lines[li++] = py1;
          lines[li++] = px2;
          lines[li++] = py2;
        }
        if (li > 0) {
          canvas.drawRawPoints(
            ui.PointMode.lines,
            Float32List.sublistView(lines, 0, li),
            Paint()
              ..color = primaryColor.withValues(alpha: 0.92)
              ..strokeWidth = 1.05,
          );
        }
        canvas.restore();
        return;
      }

      final keyLen = math.sqrt(0.35 * 0.35 + 0.55 * 0.55 + 0.76 * 0.76);
      final kx = -0.35 / keyLen;
      final ky = -0.55 / keyLen;
      final kz = 0.76 / keyLen;
      final fillLen = math.sqrt(0.55 * 0.55 + 0.45 * 0.45 + 0.25 * 0.25);
      final fx = 0.55 / fillLen;
      final fy = 0.45 / fillLen;
      final fz = 0.25 / fillLen;

      final tris = m.triangles;
      final totalTris = tris.length;
      const step = 1;

      final shadowColor = Color.lerp(Colors.black, primaryColor, 0.28)!;
      final highlightColor = Color.lerp(primaryColor, Colors.white, 0.22)!;
      final sr0 = (shadowColor.r * 255.0).round();
      final sg0 = (shadowColor.g * 255.0).round();
      final sb0 = (shadowColor.b * 255.0).round();
      final dr = (highlightColor.r * 255.0).round() - sr0;
      final dg = (highlightColor.g * 255.0).round() - sg0;
      final db = (highlightColor.b * 255.0).round() - sb0;

      final maxCount = (totalTris + step - 1) ~/ step;
      final coords = Float32List(maxCount * 6);
      final depths = Float32List(maxCount);
      final cols = Int32List(maxCount);
      final order = List<int>.filled(maxCount, 0);
      var count = 0;

      for (var i = 0; i < totalTris; i += step) {
        final t = tris[i];

        final tax = t.a.x * cr - t.a.y * sr;
        final tay = t.a.x * sr + t.a.y * cr;
        final taz = t.a.z * meshScale;
        final tbx = t.b.x * cr - t.b.y * sr;
        final tby = t.b.x * sr + t.b.y * cr;
        final tbz = t.b.z * meshScale;
        final tcx = t.c.x * cr - t.c.y * sr;
        final tcy = t.c.x * sr + t.c.y * cr;
        final tcz = t.c.z * meshScale;

        final arx = tax * cosY - tay * sinY;
        final ary = tax * sinY + tay * cosY;
        final ad = ary * cosP - taz * sinP;
        final ap = scale / (1.0 + ad * 0.0012);
        final pax = halfWpx + arx * ap;
        final pay = halfHpx + (-ary * sinP - taz * cosP) * ap;

        final brx = tbx * cosY - tby * sinY;
        final bry = tbx * sinY + tby * cosY;
        final bd = bry * cosP - tbz * sinP;
        final bp = scale / (1.0 + bd * 0.0012);
        final pbx = halfWpx + brx * bp;
        final pby = halfHpx + (-bry * sinP - tbz * cosP) * bp;

        final crx = tcx * cosY - tcy * sinY;
        final cry = tcx * sinY + tcy * cosY;
        final cd = cry * cosP - tcz * sinP;
        final cp = scale / (1.0 + cd * 0.0012);
        final pcx = halfWpx + crx * cp;
        final pcy = halfHpx + (-cry * sinP - tcz * cosP) * cp;

        if (!wireframe) {
          final area2 = (pbx - pax) * (pcy - pay) - (pby - pay) * (pcx - pax);
          if (area2 >= 0) continue;

          // Frustum culling: skip triangles fully outside the viewport
          if ((pax < 0 && pbx < 0 && pcx < 0) ||
              (pax > size.width && pbx > size.width && pcx > size.width) ||
              (pay < 0 && pby < 0 && pcy < 0) ||
              (pay > size.height && pby > size.height && pcy > size.height)) {
            continue;
          }

          final ux = tbx - tax;
          final uy = tby - tay;
          final uz = tbz - taz;
          final vx = tcx - tax;
          final vy = tcy - tay;
          final vz = tcz - taz;
          final nx = uy * vz - uz * vy;
          final ny = uz * vx - ux * vz;
          final nz = ux * vy - uy * vx;
          final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
          if (nLen <= 1e-8) continue;
          final invN = 1.0 / nLen;
          final nnx = nx * invN;
          final nny = ny * invN;
          final nnz = nz * invN;

          final keyDot = nnx * kx + nny * ky + nnz * kz;
          final fillDot = nnx * fx + nny * fy + nnz * fz;
          final key = keyDot > 0.0 ? keyDot : 0.0;
          final fill = fillDot > 0.0 ? fillDot * 0.35 : 0.0;
          final shade = (0.28 + key * 0.62 + fill).clamp(0.22, 1.0);

          final rr = (sr0 + (dr * shade).round()).clamp(0, 255);
          final gg = (sg0 + (dg * shade).round()).clamp(0, 255);
          final bb = (sb0 + (db * shade).round()).clamp(0, 255);
          cols[count] = (0xFF << 24) | (rr << 16) | (gg << 8) | bb;
        }

        final o6 = count * 6;
        coords[o6] = pax;
        coords[o6 + 1] = pay;
        coords[o6 + 2] = pbx;
        coords[o6 + 3] = pby;
        coords[o6 + 4] = pcx;
        coords[o6 + 5] = pcy;
        depths[count] = ad + bd + cd;
        order[count] = count;
        count++;
      }

      if (count == 0) {
        canvas.restore();
        return;
      }

      if (wireframe) {
        final lines = Float32List(count * 12);
        var li = 0;
        for (var i = 0; i < count; i++) {
          final o6 = i * 6;
          final ax = coords[o6];
          final ay = coords[o6 + 1];
          final bx = coords[o6 + 2];
          final by = coords[o6 + 3];
          final cx = coords[o6 + 4];
          final cy = coords[o6 + 5];
          lines[li++] = ax;
          lines[li++] = ay;
          lines[li++] = bx;
          lines[li++] = by;
          lines[li++] = bx;
          lines[li++] = by;
          lines[li++] = cx;
          lines[li++] = cy;
          lines[li++] = cx;
          lines[li++] = cy;
          lines[li++] = ax;
          lines[li++] = ay;
        }
        canvas.drawRawPoints(
          ui.PointMode.lines,
          lines,
          Paint()
            ..color = primaryColor.withValues(alpha: 0.65)
            ..strokeWidth = 0.7,
        );
        canvas.restore();
        return;
      }

      final sortedOrder = order.sublist(0, count);
      sortedOrder.sort((a, b) => depths[b].compareTo(depths[a]));

      final positions = Float32List(count * 6);
      final vertColors = Int32List(count * 3);
      for (var i = 0; i < count; i++) {
        final idx = sortedOrder[i];
        final src6 = idx * 6;
        final dst6 = i * 6;
        positions[dst6] = coords[src6];
        positions[dst6 + 1] = coords[src6 + 1];
        positions[dst6 + 2] = coords[src6 + 2];
        positions[dst6 + 3] = coords[src6 + 3];
        positions[dst6 + 4] = coords[src6 + 4];
        positions[dst6 + 5] = coords[src6 + 5];
        final c = cols[idx];
        final dst3 = i * 3;
        vertColors[dst3] = c;
        vertColors[dst3 + 1] = c;
        vertColors[dst3 + 2] = c;
      }

      final vertices = ui.Vertices.raw(
        ui.VertexMode.triangles,
        positions,
        colors: vertColors,
      );
      canvas.drawVertices(vertices, BlendMode.dst, Paint());
    }
    canvas.restore();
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
      old.isDragging != isDragging ||
      old.plateWidth != plateWidth ||
      old.plateDepth != plateDepth ||
      old.primaryColor != primaryColor;
}
