import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import '../models/catalog_model.dart';

/// Generates valid binary STL calibration models locally so the Browse tab
/// always has working, zero-latency models available offline.
class BuiltinModels {
  static final List<CatalogModelItem> items = [
    const CatalogModelItem(
      id: 'benchy-boat',
      source: CatalogSource.builtin,
      title: '3DBenchy',
      description: 'Official public-domain 3DBenchy benchmark boat by Creative Tools for testing overhangs, bridging, and surface quality.',
      thumbnailAsset: 'assets/models/3dbenchy_preview.png',
      fileName: '3DBenchy.stl',
      canDirectDownload: true,
      isBuiltin: true,
    ),
    const CatalogModelItem(
      id: 'cube-20mm',
      source: CatalogSource.builtin,
      title: '20mm Calibration Cube',
      description: 'Standard 20 by 20 by 20 mm cube to verify dimensional accuracy and flow.',
      fileName: 'calibration_cube_20mm.stl',
      canDirectDownload: true,
      isBuiltin: true,
    ),
    const CatalogModelItem(
      id: 'bed-level-squares',
      source: CatalogSource.builtin,
      title: 'Bed Level 5 Square Test',
      description: 'Five thin squares placed around the plate to check first layer squish.',
      fileName: 'bed_level_5_squares.stl',
      canDirectDownload: true,
      isBuiltin: true,
    ),
    const CatalogModelItem(
      id: 'overhang-steps',
      source: CatalogSource.builtin,
      title: 'Step Overhang Test',
      description: 'Stepped bridge and overhang tower to tune part cooling and layer adhesion.',
      fileName: 'step_overhang_test.stl',
      canDirectDownload: true,
      isBuiltin: true,
    ),
    const CatalogModelItem(
      id: 'tolerance-block',
      source: CatalogSource.builtin,
      title: 'Tolerance Gap Test Block',
      description: 'Twin calibration bars to verify wall thickness and clearance tolerances.',
      fileName: 'tolerance_gap_block.stl',
      canDirectDownload: true,
      isBuiltin: true,
    ),
  ];

  static const String benchyAssetPath = 'assets/models/3dbenchy.stl';

  static Future<Uint8List?> loadStl(String id) async {
    if (id == 'benchy-boat') {
      final data = await rootBundle.load(benchyAssetPath);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    return buildStl(id);
  }

  static Uint8List? buildStl(String id) {
    final tris = <_Tri>[];
    switch (id) {
      case 'cube-20mm':
        _addBox(tris, -10, -10, 0, 10, 10, 20);
        break;
      case 'bed-level-squares':
        const s = 12.0;
        const h = 0.6;
        const off = 55.0;
        _addBox(tris, -s, -s, 0, s, s, h);
        _addBox(tris, -off - s, -off - s, 0, -off + s, -off + s, h);
        _addBox(tris, off - s, -off - s, 0, off + s, -off + s, h);
        _addBox(tris, -off - s, off - s, 0, -off + s, off + s, h);
        _addBox(tris, off - s, off - s, 0, off + s, off + s, h);
        break;
      case 'overhang-steps':
        _addBox(tris, -12, -8, 0, 12, 8, 6);
        _addBox(tris, -12, -8, 6, 18, 8, 12);
        _addBox(tris, -12, -8, 12, 24, 8, 18);
        _addBox(tris, -12, -8, 18, 30, 8, 24);
        break;
      case 'tolerance-block':
        _addBox(tris, -20, -12, 0, 20, 12, 3);
        _addBox(tris, -18, -8, 3, -6, 8, 14);
        _addBox(tris, -5.6, -8, 3, 5.6, 8, 14);
        _addBox(tris, 6.2, -8, 3, 18, 8, 14);
        break;
      default:
        return null;
    }
    return _encodeBinaryStl(tris);
  }

  static void _addBox(
    List<_Tri> out,
    double x0,
    double y0,
    double z0,
    double x1,
    double y1,
    double z1,
  ) {
    final p000 = _V3(x0, y0, z0);
    final p100 = _V3(x1, y0, z0);
    final p110 = _V3(x1, y1, z0);
    final p010 = _V3(x0, y1, z0);
    final p001 = _V3(x0, y0, z1);
    final p101 = _V3(x1, y0, z1);
    final p111 = _V3(x1, y1, z1);
    final p011 = _V3(x0, y1, z1);

    // Bottom (-Z)
    _quad(out, p000, p010, p110, p100, const _V3(0, 0, -1));
    // Top (+Z)
    _quad(out, p001, p101, p111, p011, const _V3(0, 0, 1));
    // Front (-Y)
    _quad(out, p000, p100, p101, p001, const _V3(0, -1, 0));
    // Back (+Y)
    _quad(out, p110, p010, p011, p111, const _V3(0, 1, 0));
    // Left (-X)
    _quad(out, p010, p000, p001, p011, const _V3(-1, 0, 0));
    // Right (+X)
    _quad(out, p100, p110, p111, p101, const _V3(1, 0, 0));
  }

  static void _quad(List<_Tri> out, _V3 a, _V3 b, _V3 c, _V3 d, _V3 n) {
    out.add(_Tri(n, a, b, c));
    out.add(_Tri(n, a, c, d));
  }

  static Uint8List _encodeBinaryStl(List<_Tri> tris) {
    final len = 84 + tris.length * 50;
    final data = ByteData(len);
    data.setUint32(80, tris.length, Endian.little);
    var offset = 84;
    for (final t in tris) {
      for (final v in [t.n, t.a, t.b, t.c]) {
        data.setFloat32(offset, v.x, Endian.little);
        data.setFloat32(offset + 4, v.y, Endian.little);
        data.setFloat32(offset + 8, v.z, Endian.little);
        offset += 12;
      }
      data.setUint16(offset, 0, Endian.little);
      offset += 2;
    }
    return data.buffer.asUint8List();
  }
}

class _V3 {
  final double x, y, z;
  const _V3(this.x, this.y, this.z);
}

class _Tri {
  final _V3 n, a, b, c;
  const _Tri(this.n, this.a, this.b, this.c);
}
