import '../core/roamforge_core_bridge.dart';
import 'stl_parser.dart';

class GcodeSegment {
  final Vec3 start;
  final Vec3 end;
  final bool isExtruding;

  const GcodeSegment({
    required this.start,
    required this.end,
    required this.isExtruding,
  });
}

class GcodeLayer {
  final int index;
  final double z;
  final List<GcodeSegment> segments;

  const GcodeLayer({
    required this.index,
    required this.z,
    required this.segments,
  });
}

class GcodeToolpath {
  final String name;
  final List<GcodeLayer> layers;
  final double estimatedFilamentMm;
  final double? estimatedFilamentGrams;
  final String? estimatedPrintTime;
  final Vec3 min;
  final Vec3 max;

  const GcodeToolpath({
    required this.name,
    required this.layers,
    required this.estimatedFilamentMm,
    this.estimatedFilamentGrams,
    this.estimatedPrintTime,
    required this.min,
    required this.max,
  });

  int get totalSegments =>
      layers.fold(0, (sum, layer) => sum + layer.segments.length);

  /// Filament weight in grams: uses slicer header when present and > 0,
  /// otherwise estimates from length using 1.75mm diameter and density 1.24 g/cm3.
  double get displayGrams {
    if (estimatedFilamentGrams != null && estimatedFilamentGrams! > 0) {
      return estimatedFilamentGrams!;
    }
    const radiusMm = 1.75 / 2.0;
    const densityGPerCm3 = 1.24;
    final volumeCm3 = (3.141592653589793 * radiusMm * radiusMm * estimatedFilamentMm) / 1000.0;
    return volumeCm3 * densityGPerCm3;
  }
}

/// Pure-Dart G-code parser for layer-by-layer preview on Android & Desktop.
class GcodeParser {
  static GcodeToolpath parse(String text, {String name = 'preview.gcode'}) {
    if (RoamForgeCoreBridge.isAvailable) {
      final data = RoamForgeCoreBridge.parseGcodeFull(text);
      if (data != null && !data.containsKey('error')) {
        final rawLayers = data['layers'];
        final summary = data['summary'];
        if (rawLayers is List && summary is Map<String, dynamic>) {
          final layers = <GcodeLayer>[];
          var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
          var maxX = double.negativeInfinity, maxY = double.negativeInfinity, maxZ = double.negativeInfinity;
          for (final item in rawLayers) {
            if (item is! Map) continue;
            final segs = <GcodeSegment>[];
            final moves = item['moves'];
            if (moves is List) {
              for (final m in moves) {
                if (m is! Map) continue;
                final f = (m['from'] as List).cast<num>();
                final t = (m['to'] as List).cast<num>();
                final ext = m['extruding'] == true;
                final end = Vec3(t[0].toDouble(), t[1].toDouble(), t[2].toDouble());
                segs.add(GcodeSegment(
                  start: Vec3(f[0].toDouble(), f[1].toDouble(), f[2].toDouble()),
                  end: end,
                  isExtruding: ext,
                ));
                if (ext) {
                  if (end.x < minX) minX = end.x;
                  if (end.y < minY) minY = end.y;
                  if (end.z < minZ) minZ = end.z;
                  if (end.x > maxX) maxX = end.x;
                  if (end.y > maxY) maxY = end.y;
                  if (end.z > maxZ) maxZ = end.z;
                }
              }
            }
            layers.add(GcodeLayer(
              index: (item['index'] as num?)?.toInt() ?? layers.length,
              z: (item['z'] as num?)?.toDouble() ?? 0.0,
              segments: segs,
            ));
          }
          final secs = (summary['estimated_time_seconds'] as num?)?.toInt();
          String? estTime;
          if (secs != null && secs > 0) {
            final h = secs ~/ 3600;
            final m = (secs % 3600) ~/ 60;
            final s = secs % 60;
            estTime = h > 0 ? '${h}h ${m}m ${s}s' : (m > 0 ? '${m}m ${s}s' : '${s}s');
          }
          return GcodeToolpath(
            name: name,
            layers: layers,
            estimatedFilamentMm: (summary['filament_mm'] as num?)?.toDouble() ?? 0.0,
            estimatedFilamentGrams: (summary['filament_grams'] as num?)?.toDouble(),
            estimatedPrintTime: estTime,
            min: minX.isFinite ? Vec3(minX, minY, minZ) : const Vec3(0, 0, 0),
            max: maxX.isFinite ? Vec3(maxX, maxY, maxZ) : const Vec3(0, 0, 0),
          );
        }
      }
    }
    final layers = <GcodeLayer>[];
    var currentSegments = <GcodeSegment>[];
    var currentZ = 0.0;
    var x = 0.0, y = 0.0, z = 0.0, e = 0.0;
    var relativeE = true; // Klipper / Orca-Flashforge default (M83)
    var hasExplicitLayerMarkers = text.contains(';LAYER_CHANGE') || text.contains(';LAYER:');
    var totalFilamentMm = 0.0;
    double? headerFilamentMm;
    double? headerFilamentGrams;
    String? headerPrintTime;

    final mmHeaderRe = RegExp(r';\s*filament used \[mm\]\s*=\s*([\d.]+)');
    final gHeaderRe = RegExp(r';\s*(?:total )?filament used \[g\]\s*=\s*([\d.]+)');
    final timeHeaderRe = RegExp(r';\s*estimated printing time(?: \([^)]*\))?\s*=\s*(.+)');

    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity,
        maxY = double.negativeInfinity,
        maxZ = double.negativeInfinity;

    final paramRe = RegExp(r'([XYZEF])([-+]?\d*\.?\d+)');

    void flushLayer() {
      if (currentSegments.isNotEmpty) {
        layers.add(GcodeLayer(
          index: layers.length,
          z: currentZ,
          segments: currentSegments,
        ));
        currentSegments = <GcodeSegment>[];
      }
    }

    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith(';')) {
        if (line.contains('LAYER_CHANGE') || line.startsWith(';LAYER:')) {
          flushLayer();
        } else {
          final mmMatch = mmHeaderRe.firstMatch(line);
          if (mmMatch != null) {
            headerFilamentMm = double.tryParse(mmMatch.group(1)!);
          }
          final gMatch = gHeaderRe.firstMatch(line);
          if (gMatch != null) {
            final g = double.tryParse(gMatch.group(1)!);
            if (g != null && g > 0) headerFilamentGrams = g;
          }
          final tMatch = timeHeaderRe.firstMatch(line);
          if (tMatch != null && headerPrintTime == null) {
            headerPrintTime = tMatch.group(1)!.trim();
          }
        }
        continue;
      }

      final code = line.split(';').first.trim();
      if (code.startsWith('M82')) {
        relativeE = false;
        continue;
      }
      if (code.startsWith('M83')) {
        relativeE = true;
        continue;
      }
      if (code.startsWith('G92')) {
        for (final m in paramRe.allMatches(code)) {
          if (m.group(1) == 'E') {
            e = double.tryParse(m.group(2)!) ?? 0.0;
          }
        }
        continue;
      }
      if (!code.startsWith('G0') && !code.startsWith('G1')) continue;

      var nx = x, ny = y, nz = z, ne = e;
      var hasMove = false;
      var hasE = false;
      var eDelta = 0.0;

      for (final m in paramRe.allMatches(code)) {
        final axis = m.group(1)!;
        final val = double.tryParse(m.group(2)!);
        if (val == null) continue;
        switch (axis) {
          case 'X':
            nx = val;
            hasMove = true;
          case 'Y':
            ny = val;
            hasMove = true;
          case 'Z':
            nz = val;
            if (!hasExplicitLayerMarkers &&
                (nz - currentZ).abs() > 0.001 &&
                currentSegments.isNotEmpty) {
              flushLayer();
            }
            currentZ = nz;
          case 'E':
            hasE = true;
            if (relativeE) {
              eDelta = val;
            } else {
              eDelta = val - e;
              ne = val;
            }
        }
      }

      final isExtruding = hasE && eDelta > 0.0001;
      if (isExtruding) {
        totalFilamentMm += eDelta;
      }

      if (hasMove && (nx != x || ny != y || nz != z)) {
        final start = Vec3(x, y, z);
        final end = Vec3(nx, ny, nz);
        var merged = false;
        if (currentSegments.isNotEmpty) {
          final prev = currentSegments.last;
          if (prev.isExtruding == isExtruding &&
              (prev.end.x - start.x).abs() < 1e-4 &&
              (prev.end.y - start.y).abs() < 1e-4 &&
              (prev.end.z - start.z).abs() < 1e-4 &&
              (end.z - prev.start.z).abs() < 1e-4) {
            final vx1 = prev.end.x - prev.start.x;
            final vy1 = prev.end.y - prev.start.y;
            final vx2 = end.x - prev.end.x;
            final vy2 = end.y - prev.end.y;
            final l1 = vx1 * vx1 + vy1 * vy1;
            final l2 = vx2 * vx2 + vy2 * vy2;
            if (l1 > 1e-6 && l2 > 1e-6) {
              final dot = vx1 * vx2 + vy1 * vy2;
              if (dot > 0 && dot * dot >= 0.997 * l1 * l2) {
                currentSegments[currentSegments.length - 1] = GcodeSegment(
                  start: prev.start,
                  end: end,
                  isExtruding: isExtruding,
                );
                merged = true;
              } else if (isExtruding && l1 < 0.025 && l2 < 0.025) {
                // Merge tiny sub-0.16mm curved micro-segments for cleaner preview density.
                currentSegments[currentSegments.length - 1] = GcodeSegment(
                  start: prev.start,
                  end: end,
                  isExtruding: isExtruding,
                );
                merged = true;
              }
            }
          }
        }
        if (!merged) {
          currentSegments.add(GcodeSegment(
            start: start,
            end: end,
            isExtruding: isExtruding,
          ));
        }
        if (isExtruding) {
          if (end.x < minX) minX = end.x;
          if (end.y < minY) minY = end.y;
          if (end.z < minZ) minZ = end.z;
          if (end.x > maxX) maxX = end.x;
          if (end.y > maxY) maxY = end.y;
          if (end.z > maxZ) maxZ = end.z;
        }
      }

      x = nx;
      y = ny;
      z = nz;
      e = relativeE ? e : ne;
    }

    flushLayer();

    double? rustFilamentMm;
    double? rustFilamentGrams;
    String? rustPrintTime;
    if (RoamForgeCoreBridge.isAvailable) {
      final sum = RoamForgeCoreBridge.analyzeGcode(text);
      if (sum != null) {
        final mm = (sum['filament_mm'] as num?)?.toDouble();
        if (mm != null && mm > 0) rustFilamentMm = mm;
        final g = (sum['filament_grams'] as num?)?.toDouble();
        if (g != null && g > 0) rustFilamentGrams = g;
        final secs = (sum['estimated_time_seconds'] as num?)?.toInt();
        if (secs != null && secs > 0) {
          final h = secs ~/ 3600;
          final m = (secs % 3600) ~/ 60;
          final s = secs % 60;
          rustPrintTime = h > 0 ? '${h}h ${m}m ${s}s' : (m > 0 ? '${m}m ${s}s' : '${s}s');
        }
      }
    }

    return GcodeToolpath(
      name: name,
      layers: layers,
      estimatedFilamentMm: rustFilamentMm ?? headerFilamentMm ?? totalFilamentMm,
      estimatedFilamentGrams: rustFilamentGrams ?? headerFilamentGrams,
      estimatedPrintTime: rustPrintTime ?? headerPrintTime,
      min: minX.isFinite ? Vec3(minX, minY, minZ) : const Vec3(0, 0, 0),
      max: maxX.isFinite ? Vec3(maxX, maxY, maxZ) : const Vec3(0, 0, 0),
    );
  }
}
