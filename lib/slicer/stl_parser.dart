import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/roamforge_core_bridge.dart';

class Vec3 {
  final double x;
  final double y;
  final double z;

  const Vec3(this.x, this.y, this.z);

  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double s) => Vec3(x * s, y * s, z * s);

  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  Vec3 cross(Vec3 o) => Vec3(
        y * o.z - z * o.y,
        z * o.x - x * o.z,
        x * o.y - y * o.x,
      );

  Vec3 normalized() {
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-9) return const Vec3(0, 0, 1);
    return Vec3(x / len, y / len, z / len);
  }
}

class StlTriangle {
  final Vec3 a;
  final Vec3 b;
  final Vec3 c;
  final Vec3 normal;

  const StlTriangle({
    required this.a,
    required this.b,
    required this.c,
    required this.normal,
  });
}

class StlMesh {
  final String name;
  final List<StlTriangle> triangles;
  final Vec3 min;
  final Vec3 max;
  final int? _triangleCountOverride;

  const StlMesh({
    required this.name,
    required this.triangles,
    required this.min,
    required this.max,
    int? triangleCountOverride,
  }) : _triangleCountOverride = triangleCountOverride;

  int get triangleCount => _triangleCountOverride ?? triangles.length;
  bool get hasGeometry => triangles.isNotEmpty;

  Vec3 get size => max - min;
  Vec3 get center => Vec3(
        (min.x + max.x) * 0.5,
        (min.y + max.y) * 0.5,
        (min.z + max.z) * 0.5,
      );

  /// Returns a new mesh centered in XY and resting flat on Z = 0.
  StlMesh centeredOnPlate() {
    final cx = (min.x + max.x) * 0.5;
    final cy = (min.y + max.y) * 0.5;
    final shift = Vec3(-cx, -cy, -min.z);
    final shifted = triangles
        .map(
          (t) => StlTriangle(
            a: t.a + shift,
            b: t.b + shift,
            c: t.c + shift,
            normal: t.normal,
          ),
        )
        .toList(growable: false);
    return StlMesh(
      name: name,
      triangles: shifted,
      min: min + shift,
      max: max + shift,
    );
  }
}

/// Pure-Dart parser supporting both Binary and ASCII STL files.
class StlParser {
  static StlMesh parse(Uint8List bytes, {String name = 'model.stl'}) {
    if (RoamForgeCoreBridge.isAvailable) {
      final data = RoamForgeCoreBridge.parseStlFull(bytes);
      if (data != null && !data.containsKey('error')) {
        final rawTris = data['triangles'];
        final summary = data['summary'];
        if (rawTris is List && summary is Map<String, dynamic>) {
          final minL = (summary['min'] as List).cast<num>();
          final maxL = (summary['max'] as List).cast<num>();
          final minX = minL[0].toDouble();
          final minY = minL[1].toDouble();
          final minZ = minL[2].toDouble();
          final maxX = maxL[0].toDouble();
          final maxY = maxL[1].toDouble();
          final maxZ = maxL[2].toDouble();
          final cx = (minX + maxX) * 0.5;
          final cy = (minY + maxY) * 0.5;
          final tris = <StlTriangle>[];
          for (final item in rawTris) {
            if (item is Map) {
              final a = (item['a'] as List).cast<num>();
              final b = (item['b'] as List).cast<num>();
              final c = (item['c'] as List).cast<num>();
              final va = Vec3(a[0].toDouble() - cx, a[1].toDouble() - cy, a[2].toDouble() - minZ);
              final vb = Vec3(b[0].toDouble() - cx, b[1].toDouble() - cy, b[2].toDouble() - minZ);
              final vc = Vec3(c[0].toDouble() - cx, c[1].toDouble() - cy, c[2].toDouble() - minZ);
              final ab = Vec3(vb.x - va.x, vb.y - va.y, vb.z - va.z);
              final ac = Vec3(vc.x - va.x, vc.y - va.y, vc.z - va.z);
              final nx = ab.y * ac.z - ab.z * ac.y;
              final ny = ab.z * ac.x - ab.x * ac.z;
              final nz = ab.x * ac.y - ab.y * ac.x;
              final nl = math.sqrt(nx * nx + ny * ny + nz * nz);
              final normal = nl > 1e-9
                  ? Vec3(nx / nl, ny / nl, nz / nl)
                  : const Vec3(0, 0, 1);
              tris.add(StlTriangle(a: va, b: vb, c: vc, normal: normal));
            }
          }
          return StlMesh(
            name: name,
            triangles: tris,
            min: Vec3(minX - cx, minY - cy, 0),
            max: Vec3(maxX - cx, maxY - cy, maxZ - minZ),
            triangleCountOverride: tris.length,
          );
        }
      }
    }
    if (_looksBinary(bytes)) {
      return _parseBinary(bytes, name);
    }
    return _parseAscii(utf8.decode(bytes, allowMalformed: true), name);
  }

  /// Fast metadata-only parse for binary STLs (zero per-triangle heap objects).
  /// Uses native `roamforge_core` (Rust) via FFI when available; falls back to
  /// pure Dart on web or ASCII STLs.
  static StlMesh parseMetadata(Uint8List bytes, {String name = 'model.stl'}) {
    if (RoamForgeCoreBridge.isAvailable) {
      final sum = RoamForgeCoreBridge.inspectStl(bytes);
      if (sum != null && !sum.containsKey('error')) {
        final triCount = (sum['triangle_count'] as num?)?.toInt() ?? 0;
        if (triCount == 0) {
          return StlMesh(
            name: name,
            triangles: const [],
            min: const Vec3(0, 0, 0),
            max: const Vec3(0, 0, 0),
            triangleCountOverride: 0,
          );
        }
        final minL = (sum['min'] as List).cast<num>();
        final maxL = (sum['max'] as List).cast<num>();
        final minX = minL[0].toDouble();
        final minY = minL[1].toDouble();
        final minZ = minL[2].toDouble();
        final maxX = maxL[0].toDouble();
        final maxY = maxL[1].toDouble();
        final maxZ = maxL[2].toDouble();
        final cx = (minX + maxX) * 0.5;
        final cy = (minY + maxY) * 0.5;
        return StlMesh(
          name: name,
          triangles: const [],
          min: Vec3(minX - cx, minY - cy, 0),
          max: Vec3(maxX - cx, maxY - cy, maxZ - minZ),
          triangleCountOverride: triCount,
        );
      }
    }

    if (!_looksBinary(bytes)) {
      return _parseAscii(utf8.decode(bytes, allowMalformed: true), name);
    }
    final bd = ByteData.sublistView(bytes);
    final triCount = bd.getUint32(80, Endian.little);
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity,
        maxY = double.negativeInfinity,
        maxZ = double.negativeInfinity;
    var validCount = 0;

    var offset = 84;
    for (var i = 0; i < triCount && offset + 50 <= bytes.length; i++) {
      for (var v = 0; v < 3; v++) {
        final vo = offset + 12 + v * 12;
        final x = bd.getFloat32(vo, Endian.little);
        final y = bd.getFloat32(vo + 4, Endian.little);
        final z = bd.getFloat32(vo + 8, Endian.little);
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (z < minZ) minZ = z;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        if (z > maxZ) maxZ = z;
      }
      validCount++;
      offset += 50;
    }

    if (validCount == 0) {
      return StlMesh(
        name: name,
        triangles: const [],
        min: const Vec3(0, 0, 0),
        max: const Vec3(0, 0, 0),
        triangleCountOverride: 0,
      );
    }

    final cx = (minX + maxX) * 0.5;
    final cy = (minY + maxY) * 0.5;
    return StlMesh(
      name: name,
      triangles: const [],
      min: Vec3(minX - cx, minY - cy, 0),
      max: Vec3(maxX - cx, maxY - cy, maxZ - minZ),
      triangleCountOverride: validCount,
    );
  }

  static bool _looksBinary(Uint8List bytes) {
    if (bytes.length < 84) return false;
    final bd = ByteData.sublistView(bytes);
    final triCount = bd.getUint32(80, Endian.little);
    final expectedLen = 84 + triCount * 50;
    if (expectedLen == bytes.length) return true;
    final header = utf8.decode(bytes.sublist(0, 5), allowMalformed: true);
    return !header.startsWith('solid');
  }

  static StlMesh _parseBinary(Uint8List bytes, String name) {
    final bd = ByteData.sublistView(bytes);
    final triCount = bd.getUint32(80, Endian.little);
    final triangles = <StlTriangle>[];

    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity,
        maxY = double.negativeInfinity,
        maxZ = double.negativeInfinity;

    var offset = 84;
    for (var i = 0; i < triCount && offset + 50 <= bytes.length; i++) {
      final nx = bd.getFloat32(offset, Endian.little);
      final ny = bd.getFloat32(offset + 4, Endian.little);
      final nz = bd.getFloat32(offset + 8, Endian.little);

      final ax = bd.getFloat32(offset + 12, Endian.little);
      final ay = bd.getFloat32(offset + 16, Endian.little);
      final az = bd.getFloat32(offset + 20, Endian.little);

      final bx = bd.getFloat32(offset + 24, Endian.little);
      final by = bd.getFloat32(offset + 28, Endian.little);
      final bz = bd.getFloat32(offset + 32, Endian.little);

      final cx = bd.getFloat32(offset + 36, Endian.little);
      final cy = bd.getFloat32(offset + 40, Endian.little);
      final cz = bd.getFloat32(offset + 44, Endian.little);

      offset += 50;

      final a = Vec3(ax, ay, az);
      final b = Vec3(bx, by, bz);
      final c = Vec3(cx, cy, cz);
      var normal = Vec3(nx, ny, nz);
      if (normal.dot(normal) < 1e-8) {
        normal = (b - a).cross(c - a).normalized();
      } else {
        normal = normal.normalized();
      }

      triangles.add(StlTriangle(a: a, b: b, c: c, normal: normal));

      for (final p in [a, b, c]) {
        if (p.x < minX) minX = p.x;
        if (p.y < minY) minY = p.y;
        if (p.z < minZ) minZ = p.z;
        if (p.x > maxX) maxX = p.x;
        if (p.y > maxY) maxY = p.y;
        if (p.z > maxZ) maxZ = p.z;
      }
    }

    if (triangles.isEmpty) {
      return StlMesh(
        name: name,
        triangles: const [],
        min: const Vec3(0, 0, 0),
        max: const Vec3(0, 0, 0),
      );
    }

    return StlMesh(
      name: name,
      triangles: triangles,
      min: Vec3(minX, minY, minZ),
      max: Vec3(maxX, maxY, maxZ),
    ).centeredOnPlate();
  }

  static StlMesh _parseAscii(String text, String name) {
    final triangles = <StlTriangle>[];
    final lines = text.split(RegExp(r'\r?\n'));
    final verts = <Vec3>[];
    Vec3 currentNormal = const Vec3(0, 0, 1);

    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity,
        maxY = double.negativeInfinity,
        maxZ = double.negativeInfinity;

    final numRe = RegExp(r'[-+]?\d*\.?\d+(?:[eE][-+]?\d+)?');

    for (final raw in lines) {
      final line = raw.trim();
      if (line.startsWith('facet normal')) {
        final nums = numRe.allMatches(line).map((m) => double.parse(m.group(0)!)).toList();
        if (nums.length >= 3) {
          currentNormal = Vec3(nums[0], nums[1], nums[2]).normalized();
        }
        verts.clear();
      } else if (line.startsWith('vertex')) {
        final nums = numRe.allMatches(line).map((m) => double.parse(m.group(0)!)).toList();
        if (nums.length >= 3) {
          final p = Vec3(nums[0], nums[1], nums[2]);
          verts.add(p);
          if (p.x < minX) minX = p.x;
          if (p.y < minY) minY = p.y;
          if (p.z < minZ) minZ = p.z;
          if (p.x > maxX) maxX = p.x;
          if (p.y > maxY) maxY = p.y;
          if (p.z > maxZ) maxZ = p.z;
        }
      } else if (line.startsWith('endfacet') && verts.length >= 3) {
        final a = verts[0];
        final b = verts[1];
        final c = verts[2];
        final n = currentNormal.dot(currentNormal) < 1e-8
            ? (b - a).cross(c - a).normalized()
            : currentNormal;
        triangles.add(StlTriangle(a: a, b: b, c: c, normal: n));
        verts.clear();
      }
    }

    if (triangles.isEmpty) {
      return StlMesh(
        name: name,
        triangles: const [],
        min: const Vec3(0, 0, 0),
        max: const Vec3(0, 0, 0),
      );
    }

    return StlMesh(
      name: name,
      triangles: triangles,
      min: Vec3(minX, minY, minZ),
      max: Vec3(maxX, maxY, maxZ),
    ).centeredOnPlate();
  }
}
