import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:roamforge/core/roamforge_core_bridge.dart';

void main() {
  test('RoamForgeCoreBridge calls native Rust core over FFI', () {
    expect(RoamForgeCoreBridge.isAvailable, isTrue);
    expect(RoamForgeCoreBridge.version(), '0.1.0');

    final asciiStl = Uint8List.fromList(utf8.encode(
      'solid tri\n'
      '  facet normal 0 0 1\n'
      '    outer loop\n'
      '      vertex 0 0 0\n'
      '      vertex 10 0 0\n'
      '      vertex 0 10 0\n'
      '    endloop\n'
      '  endfacet\n'
      'endsolid tri\n',
    ));
    final stlSummary = RoamForgeCoreBridge.inspectStl(asciiStl);
    expect(stlSummary, isNotNull);
    expect(stlSummary!['triangle_count'], 1);
    expect(stlSummary['is_binary'], isFalse);

    final gcodeSummary = RoamForgeCoreBridge.analyzeGcode(
      '; total layer number: 50\n'
      '; max_z_height: 10.00\n'
      '; filament used [g] = 2.50\n'
      'M83\n'
      'G1 X10 Y10 E0.5\n',
    );
    expect(gcodeSummary, isNotNull);
    expect(gcodeSummary!['layer_count'], 50);
    expect(gcodeSummary['filament_grams'], 2.5);

    final tools = RoamForgeCoreBridge.mcpTools();
    expect(tools, isNotNull);
    expect(tools!.length, 18);

    // Verify hybrid post-quantum X25519 + ML-KEM-768 + AES-256-GCM over Dart FFI.
    final kp = RoamForgeCoreBridge.pqGenerateKeypair();
    expect(kp, isNotNull);
    expect(kp!['alg'], 'X25519+ML-KEM-768+HKDF-SHA256+AES-256-GCM');
    final pubKey = {
      'x25519_public_b64': kp['x25519_public_b64'],
      'mlkem768_ek_b64': kp['mlkem768_ek_b64'],
    };
    final secret = Uint8List.fromList(utf8.encode('roamforge-pq-dart-ffi-test'));
    final env = RoamForgeCoreBridge.pqEncrypt(pubKey, secret);
    expect(env, isNotNull);
    final decrypted = RoamForgeCoreBridge.pqDecrypt(kp, env!);
    expect(decrypted, isNotNull);
    expect(utf8.decode(decrypted!), 'roamforge-pq-dart-ffi-test');

    // Verify OrcaSlicer profile builder over Dart FFI.
    final profiles = RoamForgeCoreBridge.buildOrcaProfiles({
      'layer_height': 0.16,
      'initial_layer_height': 0.20,
      'seam_position': 'aligned',
      'wall_loops': 3,
      'top_shell_layers': 4,
      'bottom_shell_layers': 3,
      'infill_percent': 25,
      'infill_pattern': 'gyroid',
      'outer_wall_speed': 120,
      'inner_wall_speed': 200,
      'infill_speed': 250,
      'travel_speed': 400,
      'enable_supports': false,
      'support_type': 'tree(auto)',
      'support_threshold_angle': 30,
      'support_on_build_plate_only': false,
      'brim_type': 'no_brim',
      'brim_width': 5.0,
      'skirt_loops': 1,
      'nozzle_temp': 210,
      'bed_temp': 60,
      'fan_max_speed': 100,
      'gcode_flavor': 'klipper',
      'plate_width': 220.0,
      'plate_depth': 220.0,
      'plate_height': 220.0,
      'nozzle_diameter': 0.4,
      'start_gcode': '',
      'end_gcode': '',
      'scale': 1.0,
      'rotation_z_deg': 0.0,
    });
    expect(profiles, isNotNull);
    expect(profiles!['process']['sparse_infill_density'], '25%');

    // Verify full geometry parsers and stateful RoamForgeRuntimeHandle over FFI.
    final fullStl = RoamForgeCoreBridge.parseStlFull(asciiStl);
    expect(fullStl, isNotNull);
    expect((fullStl!['triangles'] as List).length, 1);

    final fullGcode = RoamForgeCoreBridge.parseGcodeFull(
      ';LAYER_CHANGE\nM83\nG1 X10 Y10 Z0.2 E0.4\n;LAYER_CHANGE\nG1 X10 Y20 Z0.4 E0.4\n',
    );
    expect(fullGcode, isNotNull);
    expect((fullGcode!['layers'] as List).length, 2);

    final rt = RoamForgeRuntimeHandle();
    expect(rt.isAvailable, isTrue);
    final disp = rt.dispatch('upsert_printer', {
      'id': 'ad5m',
      'name': 'AD5M Pro',
      'kind': 'flash_forge_lan',
      'host': '192.0.2.10',
      'port': 8899,
    });
    expect(disp?['ok'], isTrue);
    expect(rt.snapshot()?['active_printer_id'], 'ad5m');
    rt.dispose();
  });
}
