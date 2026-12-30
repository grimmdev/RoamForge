import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// Pre-projected, backface-culled, depth-sorted solid mesh buffers produced on
/// a background isolate so the Flutter UI thread only submits a single
/// `Canvas.drawVertices` call.
class ProjectedMeshBuffers {
  final Float32List positions;
  final Int32List colors;
  final int triangleCount;

  const ProjectedMeshBuffers({
    required this.positions,
    required this.colors,
    required this.triangleCount,
  });
}

class _ProjectMeshArgs {
  final Float32List triCoords;
  final double width;
  final double height;
  final double yaw;
  final double pitch;
  final double scale;
  final double meshScale;
  final double meshRotationZDeg;
  final int sr0;
  final int sg0;
  final int sb0;
  final int dr;
  final int dg;
  final int db;

  const _ProjectMeshArgs({
    required this.triCoords,
    required this.width,
    required this.height,
    required this.yaw,
    required this.pitch,
    required this.scale,
    required this.meshScale,
    required this.meshRotationZDeg,
    required this.sr0,
    required this.sg0,
    required this.sb0,
    required this.dr,
    required this.dg,
    required this.db,
  });
}

ProjectedMeshBuffers _projectMeshSync(_ProjectMeshArgs a) {
  final triCoords = a.triCoords;
  final totalTris = triCoords.length ~/ 9;
  if (totalTris == 0) {
    return ProjectedMeshBuffers(
      positions: Float32List(0),
      colors: Int32List(0),
      triangleCount: 0,
    );
  }

  final cosY = math.cos(a.yaw);
  final sinY = math.sin(a.yaw);
  final cosP = math.cos(a.pitch);
  final sinP = math.sin(a.pitch);
  final rotRad = a.meshRotationZDeg * math.pi / 180.0;
  final cr = math.cos(rotRad) * a.meshScale;
  final sr = math.sin(rotRad) * a.meshScale;
  final ms = a.meshScale;
  final scale = a.scale;
  final halfW = a.width * 0.5;
  final halfH = a.height * 0.58;

  final keyLen = math.sqrt(0.35 * 0.35 + 0.55 * 0.55 + 0.76 * 0.76);
  final kx = -0.35 / keyLen;
  final ky = -0.55 / keyLen;
  final kz = 0.76 / keyLen;
  final fillLen = math.sqrt(0.55 * 0.55 + 0.45 * 0.45 + 0.25 * 0.25);
  final fx = 0.55 / fillLen;
  final fy = 0.45 / fillLen;
  final fz = 0.25 / fillLen;

  final coords = Float32List(totalTris * 6);
  final depths = Float32List(totalTris);
  final cols = Int32List(totalTris);
  final order = List<int>.filled(totalTris, 0);
  var count = 0;

  for (var i = 0; i < totalTris; i++) {
    final base = i * 9;
    final ax = triCoords[base];
    final ay = triCoords[base + 1];
    final az = triCoords[base + 2];
    final bx = triCoords[base + 3];
    final by = triCoords[base + 4];
    final bz = triCoords[base + 5];
    final cx = triCoords[base + 6];
    final cy = triCoords[base + 7];
    final cz = triCoords[base + 8];

    final tax = ax * cr - ay * sr;
    final tay = ax * sr + ay * cr;
    final taz = az * ms;
    final tbx = bx * cr - by * sr;
    final tby = bx * sr + by * cr;
    final tbz = bz * ms;
    final tcx = cx * cr - cy * sr;
    final tcy = cx * sr + cy * cr;
    final tcz = cz * ms;

    final arx = tax * cosY - tay * sinY;
    final ary = tax * sinY + tay * cosY;
    final ad = ary * cosP - taz * sinP;
    final ap = scale / (1.0 + ad * 0.0012);
    final pax = halfW + arx * ap;
    final pay = halfH + (-ary * sinP - taz * cosP) * ap;

    final brx = tbx * cosY - tby * sinY;
    final bry = tbx * sinY + tby * cosY;
    final bd = bry * cosP - tbz * sinP;
    final bp = scale / (1.0 + bd * 0.0012);
    final pbx = halfW + brx * bp;
    final pby = halfH + (-bry * sinP - tbz * cosP) * bp;

    final crx = tcx * cosY - tcy * sinY;
    final cry = tcx * sinY + tcy * cosY;
    final cd = cry * cosP - tcz * sinP;
    final cp = scale / (1.0 + cd * 0.0012);
    final pcx = halfW + crx * cp;
    final pcy = halfH + (-cry * sinP - tcz * cosP) * cp;

    final area2 = (pbx - pax) * (pcy - pay) - (pby - pay) * (pcx - pax);
    if (area2 >= 0) continue;

    if ((pax < 0 && pbx < 0 && pcx < 0) ||
        (pax > a.width && pbx > a.width && pcx > a.width) ||
        (pay < 0 && pby < 0 && pcy < 0) ||
        (pay > a.height && pby > a.height && pcy > a.height)) {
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

    final rr = (a.sr0 + (a.dr * shade).round()).clamp(0, 255);
    final gg = (a.sg0 + (a.dg * shade).round()).clamp(0, 255);
    final bb = (a.sb0 + (a.db * shade).round()).clamp(0, 255);
    cols[count] = (0xFF << 24) | (rr << 16) | (gg << 8) | bb;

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
    return ProjectedMeshBuffers(
      positions: Float32List(0),
      colors: Int32List(0),
      triangleCount: 0,
    );
  }

  final activeOrder = order.sublist(0, count);
  activeOrder.sort((ia, ib) => depths[ib].compareTo(depths[ia]));

  final positions = Float32List(count * 6);
  final outColors = Int32List(count * 3);
  for (var i = 0; i < count; i++) {
    final idx = activeOrder[i];
    final src = idx * 6;
    final dst = i * 6;
    positions[dst] = coords[src];
    positions[dst + 1] = coords[src + 1];
    positions[dst + 2] = coords[src + 2];
    positions[dst + 3] = coords[src + 3];
    positions[dst + 4] = coords[src + 4];
    positions[dst + 5] = coords[src + 5];
    final c = cols[idx];
    final cDst = i * 3;
    outColors[cDst] = c;
    outColors[cDst + 1] = c;
    outColors[cDst + 2] = c;
  }

  return ProjectedMeshBuffers(
    positions: positions,
    colors: outColors,
    triangleCount: count,
  );
}

/// Runs mesh projection, backface culling, lighting, and painter's-algorithm
/// depth sorting on a background Dart isolate (runs inline on Web).
Future<ProjectedMeshBuffers> projectMeshInBackground({
  required Float32List triCoords,
  required double width,
  required double height,
  required double yaw,
  required double pitch,
  required double scale,
  required double meshScale,
  required double meshRotationZDeg,
  required int sr0,
  required int sg0,
  required int sb0,
  required int dr,
  required int dg,
  required int db,
}) {
  final args = _ProjectMeshArgs(
    triCoords: triCoords,
    width: width,
    height: height,
    yaw: yaw,
    pitch: pitch,
    scale: scale,
    meshScale: meshScale,
    meshRotationZDeg: meshRotationZDeg,
    sr0: sr0,
    sg0: sg0,
    sb0: sb0,
    dr: dr,
    dg: dg,
    db: db,
  );
  return Isolate.run(() => _projectMeshSync(args));
}
