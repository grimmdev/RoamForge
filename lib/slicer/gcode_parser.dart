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
  final Vec3 min;
  final Vec3 max;

  const GcodeToolpath({
    required this.name,
    required this.layers,
    required this.estimatedFilamentMm,
    required this.min,
    required this.max,
  });

  int get totalSegments =>
      layers.fold(0, (sum, layer) => sum + layer.segments.length);
}

/// Pure-Dart G-code parser for layer-by-layer preview on Android & Desktop.
class GcodeParser {
  static GcodeToolpath parse(String text, {String name = 'preview.gcode'}) {
    final layers = <GcodeLayer>[];
    var currentSegments = <GcodeSegment>[];
    var currentZ = 0.0;
    var x = 0.0, y = 0.0, z = 0.0, e = 0.0;
    var relativeE = true; // Klipper / Orca-Flashforge default (M83)
    var hasExplicitLayerMarkers = text.contains(';LAYER_CHANGE') || text.contains(';LAYER:');
    var totalFilamentMm = 0.0;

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
        currentSegments.add(GcodeSegment(
          start: start,
          end: end,
          isExtruding: isExtruding,
        ));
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

    return GcodeToolpath(
      name: name,
      layers: layers,
      estimatedFilamentMm: totalFilamentMm,
      min: minX.isFinite ? Vec3(minX, minY, minZ) : const Vec3(0, 0, 0),
      max: maxX.isFinite ? Vec3(maxX, maxY, maxZ) : const Vec3(0, 0, 0),
    );
  }
}
