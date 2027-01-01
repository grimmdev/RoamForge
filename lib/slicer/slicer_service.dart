import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/roamforge_core_bridge.dart';
import 'local_slicer.dart';

class SliceJobOptions {
  // Quality
  final double layerHeight;
  final double initialLayerHeight;
  final String seamPosition;

  // Strength
  final int wallLoops;
  final int topShellLayers;
  final int bottomShellLayers;
  final int infillPercent;
  final String infillPattern;

  // Speed (mm/s)
  final int outerWallSpeed;
  final int innerWallSpeed;
  final int infillSpeed;
  final int travelSpeed;

  // Support
  final bool enableSupports;
  final String supportType;
  final int supportThresholdAngle;
  final bool supportOnBuildPlateOnly;

  // Adhesion
  final String brimType;
  final double brimWidth;
  final int skirtLoops;

  // Filament & Cooling
  final int nozzleTemp;
  final int bedTemp;
  final int fanMaxSpeed;

  // Machine / Transform
  final String gcodeFlavor;
  final double plateWidth;
  final double plateDepth;
  final double plateHeight;
  final double nozzleDiameter;
  final String startGcode;
  final String endGcode;
  final double scale;
  final double rotationZDeg;
  final String? remoteSlicerUrl;

  const SliceJobOptions({
    this.layerHeight = 0.20,
    this.initialLayerHeight = 0.20,
    this.seamPosition = 'aligned',
    this.wallLoops = 3,
    this.topShellLayers = 4,
    this.bottomShellLayers = 3,
    this.infillPercent = 15,
    this.infillPattern = 'gyroid',
    this.outerWallSpeed = 120,
    this.innerWallSpeed = 200,
    this.infillSpeed = 250,
    this.travelSpeed = 400,
    this.enableSupports = false,
    this.supportType = 'tree(auto)',
    this.supportThresholdAngle = 30,
    this.supportOnBuildPlateOnly = false,
    this.brimType = 'no_brim',
    this.brimWidth = 5.0,
    this.skirtLoops = 1,
    this.nozzleTemp = 210,
    this.bedTemp = 60,
    this.fanMaxSpeed = 100,
    this.gcodeFlavor = 'klipper',
    this.plateWidth = 220,
    this.plateDepth = 220,
    this.plateHeight = 220,
    this.nozzleDiameter = 0.4,
    this.startGcode = '',
    this.endGcode = '',
    this.scale = 1.0,
    this.rotationZDeg = 0.0,
    this.remoteSlicerUrl,
  });

  bool get enableBrim => brimType != 'no_brim';

  Map<String, dynamic> _toCoreOptionsMap() => {
        'layer_height': layerHeight,
        'initial_layer_height': initialLayerHeight,
        'seam_position': seamPosition,
        'wall_loops': wallLoops,
        'top_shell_layers': topShellLayers,
        'bottom_shell_layers': bottomShellLayers,
        'infill_percent': infillPercent,
        'infill_pattern': infillPattern,
        'outer_wall_speed': outerWallSpeed,
        'inner_wall_speed': innerWallSpeed,
        'infill_speed': infillSpeed,
        'travel_speed': travelSpeed,
        'enable_supports': enableSupports,
        'support_type': supportType,
        'support_threshold_angle': supportThresholdAngle,
        'support_on_build_plate_only': supportOnBuildPlateOnly,
        'brim_type': brimType,
        'brim_width': brimWidth,
        'skirt_loops': skirtLoops,
        'nozzle_temp': nozzleTemp,
        'bed_temp': bedTemp,
        'fan_max_speed': fanMaxSpeed,
        'gcode_flavor': gcodeFlavor,
        'plate_width': plateWidth,
        'plate_depth': plateDepth,
        'plate_height': plateHeight,
        'nozzle_diameter': nozzleDiameter,
        'start_gcode': startGcode,
        'end_gcode': endGcode,
        'scale': scale,
        'rotation_z_deg': rotationZDeg,
      };

  Map<String, dynamic> toMachineProfileJson() {
    if (RoamForgeCoreBridge.isAvailable) {
      final res = RoamForgeCoreBridge.buildOrcaProfiles(_toCoreOptionsMap());
      final m = res?['machine'];
      if (m is Map<String, dynamic>) return m;
    }
    final w = plateWidth.round();
    final d = plateDepth.round();
    final h = plateHeight.round();
    return {
      'type': 'machine',
      'from': 'system',
      'name': 'RoamForge Machine',
      'printer_settings_id': 'RoamForge Machine',
      'gcode_flavor': gcodeFlavor,
      'use_relative_e_distances': '1',
      'layer_change_gcode': ';LAYER_CHANGE\nG92 E0',
      'printable_area': ['0x0', '${w}x0', '${w}x$d', '0x$d'],
      'printable_height': '$h',
      'nozzle_diameter': [nozzleDiameter.toString()],
      if (startGcode.trim().isNotEmpty) 'machine_start_gcode': startGcode,
      if (endGcode.trim().isNotEmpty) 'machine_end_gcode': endGcode,
    };
  }

  Map<String, dynamic> toProcessProfileJson() {
    if (RoamForgeCoreBridge.isAvailable) {
      final res = RoamForgeCoreBridge.buildOrcaProfiles(_toCoreOptionsMap());
      final p = res?['process'];
      if (p is Map<String, dynamic>) return p;
    }
    return {
      'type': 'process',
      'from': 'system',
      'name': 'RoamForge Process',
      'print_settings_id': 'RoamForge Process',
      'compatible_printers': ['RoamForge Machine'],
      'layer_height': layerHeight.toStringAsFixed(2),
      'initial_layer_print_height': initialLayerHeight.toStringAsFixed(2),
      'seam_position': seamPosition,
      'wall_loops': wallLoops.toString(),
      'top_shell_layers': topShellLayers.toString(),
      'bottom_shell_layers': bottomShellLayers.toString(),
      'sparse_infill_density': '$infillPercent%',
      'sparse_infill_pattern': infillPattern,
      'outer_wall_speed': outerWallSpeed.toString(),
      'inner_wall_speed': innerWallSpeed.toString(),
      'sparse_infill_speed': infillSpeed.toString(),
      'travel_speed': travelSpeed.toString(),
      'enable_support': enableSupports ? '1' : '0',
      'support_type': supportType,
      'support_threshold_angle': supportThresholdAngle.toString(),
      'support_on_build_plate_only': supportOnBuildPlateOnly ? '1' : '0',
      'brim_type': brimType,
      'brim_width': brimWidth.toStringAsFixed(1),
      'skirt_loops': skirtLoops.toString(),
    };
  }

  Map<String, dynamic> toFilamentProfileJson() {
    if (RoamForgeCoreBridge.isAvailable) {
      final res = RoamForgeCoreBridge.buildOrcaProfiles(_toCoreOptionsMap());
      final f = res?['filament'];
      if (f is Map<String, dynamic>) return f;
    }
    return {
      'type': 'filament',
      'from': 'system',
      'name': 'RoamForge Filament',
      'filament_settings_id': ['RoamForge Filament'],
      'compatible_printers': ['RoamForge Machine'],
      'nozzle_temperature': [nozzleTemp.toString()],
      'nozzle_temperature_initial_layer': [nozzleTemp.toString()],
      'hot_plate_temp': [bedTemp.toString()],
      'hot_plate_temp_initial_layer': [bedTemp.toString()],
      'textured_plate_temp': [bedTemp.toString()],
      'textured_plate_temp_initial_layer': [bedTemp.toString()],
      'fan_max_speed': [fanMaxSpeed.toString()],
    };
  }
}

class SliceResult {
  final String gcodeFilename;
  final Uint8List gcodeBytes;
  final String engineLog;

  const SliceResult({
    required this.gcodeFilename,
    required this.gcodeBytes,
    required this.engineLog,
  });
}

/// Unified slicing client backed by **real OrcaSlicer**:
/// 1. **Primary (Android & Desktop):** sends the model + generated JSON profiles
///    to a `roamforge-slice-server` instance (`POST /slice`).
/// 2. **Optional Desktop fallback:** runs a local official `orca-slicer` binary
///    if downloaded/installed via DependencyManager.
class SlicerService {
  static Future<SliceResult> sliceModel({
    required String filename,
    required Uint8List modelBytes,
    required SliceJobOptions options,
    String? orcaExecutablePath,
    void Function(String line)? onLog,
  }) async {
    final remoteUrl = options.remoteSlicerUrl?.trim();
    if (remoteUrl != null && remoteUrl.isNotEmpty) {
      return _sliceRemote(
        remoteUrl: remoteUrl,
        filename: filename,
        modelBytes: modelBytes,
        options: options,
        onLog: onLog,
      );
    }

    return sliceLocally(
      filename: filename,
      modelBytes: modelBytes,
      options: options,
      orcaExecutablePath: orcaExecutablePath,
      onLog: onLog,
    );
  }

  static Future<SliceResult> _sliceRemote({
    required String remoteUrl,
    required String filename,
    required Uint8List modelBytes,
    required SliceJobOptions options,
    void Function(String line)? onLog,
  }) async {
    final normalized = remoteUrl.endsWith('/slice')
        ? remoteUrl
        : '${remoteUrl.replaceAll(RegExp(r'/+$'), '')}/slice';
    final uri = Uri.parse(normalized);
    onLog?.call('Uploading $filename to slice server at $uri…');

    final req = http.MultipartRequest('POST', uri);
    req.fields['process_json'] = jsonEncode(options.toProcessProfileJson());
    req.fields['filament_json'] = jsonEncode(options.toFilamentProfileJson());
    req.fields['machine_json'] = jsonEncode(options.toMachineProfileJson());
    req.fields['scale'] = options.scale.toStringAsFixed(4);
    req.fields['rotation_z_deg'] = options.rotationZDeg.toStringAsFixed(2);
    req.files.add(http.MultipartFile.fromBytes('file', modelBytes, filename: filename));

    final streamed = await req.send().timeout(const Duration(minutes: 3));
    final body = await streamed.stream.toBytes();
    if (streamed.statusCode >= 300) {
      throw Exception(
        'Slice server returned HTTP ${streamed.statusCode}: ${utf8.decode(body, allowMalformed: true)}',
      );
    }

    final baseName = filename.replaceAll(RegExp(r'\.(stl|3mf)$', caseSensitive: false), '');
    final outName = '${baseName}_sliced.gcode';
    onLog?.call('Received $outName (${(body.length / 1024).toStringAsFixed(1)} KB)');

    return SliceResult(
      gcodeFilename: outName,
      gcodeBytes: body,
      engineLog: 'Sliced via remote OrcaSlicer server $uri',
    );
  }
}
