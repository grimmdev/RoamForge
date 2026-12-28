import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'android_proot_slicer.dart';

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

  Map<String, dynamic> toMachineProfileJson() {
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

    if (Platform.isAndroid && await AndroidProotSlicer.isInstalled()) {
      final outBytes = await AndroidProotSlicer.sliceWithProot(
        filename: filename,
        modelBytes: modelBytes,
        machineJson: options.toMachineProfileJson(),
        processJson: options.toProcessProfileJson(),
        filamentJson: options.toFilamentProfileJson(),
        onLog: onLog,
      );
      final baseName =
          filename.replaceAll(RegExp(r'\.(stl|3mf)$', caseSensitive: false), '');
      return SliceResult(
        gcodeFilename: '${baseName}_sliced.gcode',
        gcodeBytes: outBytes,
        engineLog: 'Sliced on-device via proot + OrcaSlicer ARM64',
      );
    }

    if ((Platform.isWindows || Platform.isLinux) &&
        orcaExecutablePath != null &&
        orcaExecutablePath.isNotEmpty &&
        await File(orcaExecutablePath).exists()) {
      return _sliceWithOrcaCli(
        executablePath: orcaExecutablePath,
        filename: filename,
        modelBytes: modelBytes,
        options: options,
        onLog: onLog,
      );
    }

    throw StateError(
      Platform.isAndroid
          ? 'On-device slicer is not set up yet. Open Printers > Dependencies & Updates to download OrcaSlicer ARM64 (proot), or set a self-hosted Slice Server URL in Slice > Settings.'
          : 'No slicer backend configured. Set your RoamForge Slice Server URL in Slice > Settings (see server/README.md), or install OrcaSlicer on desktop.',
    );
  }

  static Future<SliceResult> _sliceWithOrcaCli({
    required String executablePath,
    required String filename,
    required Uint8List modelBytes,
    required SliceJobOptions options,
    void Function(String line)? onLog,
  }) async {
    final tmp = await getTemporaryDirectory();
    final jobDir = Directory(
      '${tmp.path}${Platform.pathSeparator}roamforge_slice_${DateTime.now().millisecondsSinceEpoch}',
    );
    await jobDir.create(recursive: true);

    final inputFile = File('${jobDir.path}${Platform.pathSeparator}$filename');
    await inputFile.writeAsBytes(modelBytes);

    final machineFile = File('${jobDir.path}${Platform.pathSeparator}machine.json');
    await machineFile.writeAsString(jsonEncode(options.toMachineProfileJson()));

    final processFile = File('${jobDir.path}${Platform.pathSeparator}process.json');
    await processFile.writeAsString(jsonEncode(options.toProcessProfileJson()));

    final filamentFile = File('${jobDir.path}${Platform.pathSeparator}filament.json');
    await filamentFile.writeAsString(jsonEncode(options.toFilamentProfileJson()));

    final outDir = Directory('${jobDir.path}${Platform.pathSeparator}out');
    await outDir.create(recursive: true);

    final args = <String>[
      '--arrange',
      '1',
      '--slice',
      '1',
      '--outputdir',
      outDir.path,
      '--load-settings',
      '${machineFile.path};${processFile.path}',
      '--load-filaments',
      filamentFile.path,
      '--allow-newer-file',
      inputFile.path,
    ];

    final logs = StringBuffer();
    onLog?.call('Running OrcaSlicer CLI: $executablePath');

    final proc = await Process.start(executablePath, args);
    final outSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      logs.writeln(line);
      onLog?.call(line);
    });
    final errSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      logs.writeln(line);
      onLog?.call(line);
    });

    final exitCode = await proc.exitCode;
    await outSub.cancel();
    await errSub.cancel();

    if (exitCode != 0) {
      throw Exception('OrcaSlicer exited with code $exitCode.\n${logs.toString()}');
    }

    final gcodeFile = outDir
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere(
          (f) => f.path.toLowerCase().endsWith('.gcode'),
          orElse: () => throw Exception('No .gcode output generated by slicer.'),
        );

    final outBytes = await gcodeFile.readAsBytes();
    final outName = gcodeFile.uri.pathSegments.last;

    try {
      await jobDir.delete(recursive: true);
    } catch (_) {}

    return SliceResult(
      gcodeFilename: outName,
      gcodeBytes: outBytes,
      engineLog: logs.toString(),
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
