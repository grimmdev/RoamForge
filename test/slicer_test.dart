import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:roamforge/slicer/gcode_parser.dart';
import 'package:roamforge/slicer/slicer_service.dart';
import 'package:roamforge/slicer/stl_parser.dart';

void main() {
  test('StlParser parses ASCII STL and centers on plate', () {
    const stl = '''
solid tri
  facet normal 0 0 1
    outer loop
      vertex 10 10 5
      vertex 30 10 5
      vertex 20 30 15
    endloop
  endfacet
endsolid tri
''';
    final mesh = StlParser.parse(Uint8List.fromList(utf8.encode(stl)), name: 'tri.stl');
    expect(mesh.triangles.length, 1);
    expect(mesh.size.x, closeTo(20, 1e-4));
    expect(mesh.size.y, closeTo(20, 1e-4));
    expect(mesh.size.z, closeTo(10, 1e-4));
    expect(mesh.min.z, closeTo(0, 1e-4));
    expect(mesh.center.x, closeTo(0, 1e-4));
    expect(mesh.center.y, closeTo(0, 1e-4));
  });

  test('GcodeParser splits layers and extracts filament grams and print time', () {
    const gcode = '''
; filament used [mm] = 1402.61
; total filament used [g] = 4.18
; estimated printing time (normal mode) = 31m 48s
M83
G1 X10 Y10 Z0.2 F3000
G1 X30 Y10 E2.5 F1200
;LAYER_CHANGE
G1 Z0.4
G1 X30 Y30 E3.0 F1200
''';
    final tp = GcodeParser.parse(gcode, name: 'box.gcode');
    expect(tp.layers.length, 2);
    expect(tp.estimatedFilamentMm, closeTo(1402.61, 1e-2));
    expect(tp.displayGrams, closeTo(4.18, 1e-2));
    expect(tp.estimatedPrintTime, '31m 48s');
  });

  test('SliceJobOptions generates valid Flash Studio / OrcaSlicer JSON profiles', () {
    const opts = SliceJobOptions(
      layerHeight: 0.16,
      initialLayerHeight: 0.20,
      seamPosition: 'nearest',
      infillPercent: 20,
      infillPattern: 'gyroid',
      wallLoops: 4,
      topShellLayers: 5,
      bottomShellLayers: 4,
      outerWallSpeed: 100,
      innerWallSpeed: 180,
      infillSpeed: 220,
      travelSpeed: 380,
      enableSupports: true,
      supportType: 'tree(auto)',
      supportThresholdAngle: 35,
      supportOnBuildPlateOnly: true,
      brimType: 'outer_only',
      brimWidth: 6.0,
      skirtLoops: 2,
      nozzleTemp: 215,
      bedTemp: 60,
      fanMaxSpeed: 100,
      gcodeFlavor: 'klipper',
      plateWidth: 220,
      plateDepth: 220,
      plateHeight: 220,
    );
    final machine = opts.toMachineProfileJson();
    final process = opts.toProcessProfileJson();
    final filament = opts.toFilamentProfileJson();
    expect(machine['use_relative_e_distances'], '1');
    expect(machine['layer_change_gcode'], contains('G92 E0'));
    expect(process['compatible_printers'], contains(machine['name']));
    expect(process['layer_height'], '0.16');
    expect(process['sparse_infill_pattern'], 'gyroid');
    expect(process['support_type'], 'tree(auto)');
    expect(process['brim_type'], 'outer_only');
    expect(process['skirt_loops'], '2');
    expect(filament['nozzle_temperature'], ['215']);
    expect(filament['hot_plate_temp'], ['60']);
  });

  test('End-to-end cube G-code from Flash Studio matches 20x20x20mm', () {
    final gcodeFile = File(
      r'C:\Users\Sean\.gemini\antigravity\brain\885bb64b-460f-4c7e-a81e-02f667b5d594\scratch\slice_out6\plate_1.gcode',
    );
    if (!gcodeFile.existsSync()) return;
    final tp = GcodeParser.parse(gcodeFile.readAsStringSync(), name: 'cube_20mm.gcode');
    expect(tp.layers.length, 100);
    // Layer 1 includes the skirt loop (~2.4mm margin); upper layers are strictly the 20x20 cube.
    final midLayer = tp.layers[50];
    final extPoints = midLayer.segments.where((s) => s.isExtruding).map((s) => s.end).toList();
    final minX = extPoints.map((p) => p.x).reduce((a, b) => a < b ? a : b);
    final maxX = extPoints.map((p) => p.x).reduce((a, b) => a > b ? a : b);
    final minY = extPoints.map((p) => p.y).reduce((a, b) => a < b ? a : b);
    final maxY = extPoints.map((p) => p.y).reduce((a, b) => a > b ? a : b);
    expect(maxX - minX, closeTo(19.55, 0.2));
    expect(maxY - minY, closeTo(19.55, 0.2));
    expect(tp.max.z, closeTo(20.0, 0.25));
  });
}
