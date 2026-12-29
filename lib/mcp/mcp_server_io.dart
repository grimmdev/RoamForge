import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/app_state.dart';
import '../core/catalog/model_catalog_service.dart';
import '../core/models/catalog_model.dart';
import '../core/models/filament_spool.dart';
import '../core/models/gcode_script.dart';
import '../core/models/temp_preset.dart';
import '../slicer/slicer_service.dart';

/// Metadata for each toggleable MCP tool exposed to AI clients.
class McpToolDef {
  final String name;
  final String label;
  final String description;
  final bool defaultEnabled;
  final Map<String, dynamic> inputSchema;

  const McpToolDef({
    required this.name,
    required this.label,
    required this.description,
    this.defaultEnabled = true,
    required this.inputSchema,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'description': description,
        'inputSchema': inputSchema,
      };
}

const List<McpToolDef> kMcpTools = [
  McpToolDef(
    name: 'get_printer_status',
    label: 'Printer Status',
    description: 'Get live connection state, print status, progress, temps, and position.',
    inputSchema: {'type': 'object', 'properties': {}},
  ),
  McpToolDef(
    name: 'get_camera_snapshot',
    label: 'Camera & Screen Snapshot',
    description: 'Capture a JPEG frame from the active printer camera or interactive screen.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'source': {
          'type': 'string',
          'enum': ['camera', 'screen'],
          'description': 'Which feed to capture (defaults to camera, falls back to screen).',
        },
      },
    },
  ),
  McpToolDef(
    name: 'set_temperatures',
    label: 'Set Temperatures',
    description: 'Set nozzle and/or bed target temperatures in Celsius.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'nozzle': {'type': 'number', 'description': 'Target nozzle temperature (C).'},
        'bed': {'type': 'number', 'description': 'Target bed temperature (C).'},
      },
    },
  ),
  McpToolDef(
    name: 'home_and_jog',
    label: 'Home & Jog Axes',
    description: 'Home axes (G28) or jog X/Y/Z by a relative distance in mm.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'home': {'type': 'boolean'},
        'dx': {'type': 'number'},
        'dy': {'type': 'number'},
        'dz': {'type': 'number'},
      },
    },
  ),
  McpToolDef(
    name: 'print_control',
    label: 'Print Control',
    description: 'Start, pause, resume, or cancel a print job on the active printer.',
    inputSchema: {
      'type': 'object',
      'required': ['action'],
      'properties': {
        'action': {
          'type': 'string',
          'enum': ['start', 'pause', 'resume', 'cancel'],
        },
        'filename': {'type': 'string'},
      },
    },
  ),
  McpToolDef(
    name: 'list_and_manage_files',
    label: 'Files & Upload',
    description: 'List or delete G-code files stored on the active printer.',
    inputSchema: {
      'type': 'object',
      'required': ['action'],
      'properties': {
        'action': {
          'type': 'string',
          'enum': ['list', 'delete'],
        },
        'filename': {'type': 'string'},
      },
    },
  ),
  McpToolDef(
    name: 'slice_stl',
    label: 'Slice STL',
    description:
        'Slice an STL file with full print settings using the configured OrcaSlicer backend and optionally upload and print.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'stl_path': {
          'type': 'string',
          'description': 'Local path to an .stl file on the desktop host.',
        },
        'stl_base64': {
          'type': 'string',
          'description': 'Base64-encoded .stl file bytes if not using stl_path.',
        },
        'filename': {'type': 'string', 'description': 'Model filename, e.g. part.stl.'},
        'layer_height': {'type': 'number'},
        'initial_layer_height': {'type': 'number'},
        'seam_position': {'type': 'string', 'enum': ['aligned', 'nearest', 'back', 'random']},
        'wall_loops': {'type': 'integer'},
        'top_shell_layers': {'type': 'integer'},
        'bottom_shell_layers': {'type': 'integer'},
        'infill_percent': {'type': 'integer'},
        'infill_pattern': {
          'type': 'string',
          'enum': ['gyroid', 'grid', 'cubic', 'rectilinear', 'honeycomb', 'triangles', 'lightning'],
        },
        'outer_wall_speed': {'type': 'integer'},
        'inner_wall_speed': {'type': 'integer'},
        'infill_speed': {'type': 'integer'},
        'travel_speed': {'type': 'integer'},
        'enable_supports': {'type': 'boolean'},
        'support_type': {'type': 'string', 'enum': ['tree(auto)', 'normal(auto)']},
        'support_threshold_angle': {'type': 'integer'},
        'support_on_build_plate_only': {'type': 'boolean'},
        'brim_type': {
          'type': 'string',
          'enum': ['no_brim', 'outer_only', 'inner_only', 'outer_and_inner', 'auto_brim'],
        },
        'brim_width': {'type': 'number'},
        'skirt_loops': {'type': 'integer'},
        'nozzle_temp': {'type': 'integer'},
        'bed_temp': {'type': 'integer'},
        'fan_max_speed': {'type': 'integer'},
        'scale': {'type': 'number'},
        'rotation_z_deg': {'type': 'number'},
        'upload': {'type': 'boolean', 'description': 'Upload sliced G-code to the active printer.'},
        'print_now': {'type': 'boolean', 'description': 'Start printing immediately after upload.'},
        'output_filename': {
          'type': 'string',
          'description': 'Optional output G-code filename (e.g. part.gcode) used when uploading.',
        },
        'output_path': {
          'type': 'string',
          'description': 'Optional local file path on the desktop host to save the sliced G-code.',
        },
      },
    },
  ),
  McpToolDef(
    name: 'manage_temp_presets',
    label: 'Temperature Presets',
    description: 'List, create, update, delete, or apply custom nozzle/bed temperature presets.',
    inputSchema: {
      'type': 'object',
      'required': ['action'],
      'properties': {
        'action': {'type': 'string', 'enum': ['list', 'create', 'update', 'delete', 'apply']},
        'id': {'type': 'string'},
        'name': {'type': 'string'},
        'nozzle_temp': {'type': 'number'},
        'bed_temp': {'type': 'number'},
      },
    },
  ),
  McpToolDef(
    name: 'manage_gcode_scripts',
    label: 'G-Code Scripts',
    description: 'List, create, update, delete, or run saved custom G-code scripts.',
    defaultEnabled: false,
    inputSchema: {
      'type': 'object',
      'required': ['action'],
      'properties': {
        'action': {'type': 'string', 'enum': ['list', 'create', 'update', 'delete', 'run']},
        'id': {'type': 'string'},
        'name': {'type': 'string'},
        'gcode': {'type': 'string'},
        'auto_execute': {'type': 'boolean'},
      },
    },
  ),
  McpToolDef(
    name: 'send_gcode',
    label: 'Raw G-Code / Macros',
    description: 'Send raw G-code commands or Klipper macros directly to the printer.',
    defaultEnabled: false,
    inputSchema: {
      'type': 'object',
      'required': ['script'],
      'properties': {
        'script': {'type': 'string'},
      },
    },
  ),
  McpToolDef(
    name: 'manage_spools',
    label: 'Filament Inventory',
    description:
        'List, create/update, delete, or link local filament inventory spools to printer slots.',
    inputSchema: {
      'type': 'object',
      'required': ['action'],
      'properties': {
        'action': {
          'type': 'string',
          'enum': ['list', 'upsert', 'delete', 'link'],
        },
        'id': {'type': 'string'},
        'name': {'type': 'string'},
        'brand': {'type': 'string'},
        'material': {'type': 'string'},
        'color_hex': {'type': 'string', 'description': 'Hex color like #161616'},
        'total_grams': {'type': 'number'},
        'remaining_grams': {'type': 'number'},
        'cost_per_kg': {'type': 'number'},
        'slot_index': {'type': 'integer', 'description': '0-based slot index (or null to unlink)'},
      },
    },
  ),
  McpToolDef(
    name: 'manage_filament_slots',
    label: 'Multi-Material Slots',
    description:
        'List live multi-material/IFS slots (with linked spool grams), switch active lane, or update slot material and color on the printer.',
    inputSchema: {
      'type': 'object',
      'required': ['action'],
      'properties': {
        'action': {
          'type': 'string',
          'enum': ['list', 'select', 'update'],
        },
        'slot_index': {'type': 'integer', 'description': '0-based slot index'},
        'material': {'type': 'string'},
        'color_hex': {'type': 'string', 'description': 'Hex color like #FFFFFF'},
      },
    },
  ),
  McpToolDef(
    name: 'get_print_history',
    label: 'Print History',
    description: 'List observed print job history or clear it.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'action': {
          'type': 'string',
          'enum': ['list', 'clear'],
        },
        'limit': {'type': 'integer'},
      },
    },
  ),
  McpToolDef(
    name: 'get_temp_history',
    label: 'Temperature History',
    description: 'Return rolling 15-minute nozzle and bed temperature telemetry samples.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'minutes': {'type': 'number', 'description': 'Lookback window in minutes (max 15)'},
      },
    },
  ),
  McpToolDef(
    name: 'search_market_models',
    label: 'Browse & Search Market',
    description:
        'Browse or search 3D models across Built-in and all configured Market sources.',
    inputSchema: {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'description': 'Search keywords (omit to browse built-in/default).'},
        'source': {
          'type': 'string',
          'enum': ['builtin', 'thingiverse', 'myMiniFactory', 'manyfold', 'cults3d'],
          'description': 'Optional source filter.',
        },
      },
    },
  ),
  McpToolDef(
    name: 'download_market_model',
    label: 'Download Market STL',
    description:
        'Download an STL model from Market (Built-in, Thingiverse, or Manyfold), save it to Saved models, and optionally write it to output_path for slicing.',
    inputSchema: {
      'type': 'object',
      'required': ['source', 'id'],
      'properties': {
        'source': {
          'type': 'string',
          'enum': ['builtin', 'thingiverse', 'manyfold'],
        },
        'id': {'type': 'string', 'description': 'Model ID returned by search_market_models.'},
        'filename': {'type': 'string', 'description': 'Optional STL filename (defaults to model filename).'},
        'output_path': {'type': 'string', 'description': 'Optional local path to write the downloaded .stl file.'},
      },
    },
  ),
  McpToolDef(
    name: 'emergency_stop',
    label: 'Emergency Stop',
    description: 'Trigger an immediate emergency stop (M112 / Klipper E-Stop).',
    defaultEnabled: false,
    inputSchema: {'type': 'object', 'properties': {}},
  ),
];

/// Local MCP (Model Context Protocol) HTTP JSON-RPC 2.0 server for desktop.
/// Binds to `127.0.0.1` by default and enforces per-tool enable toggles.
class RoamForgeMcpServer {
  final AppState appState;
  HttpServer? _server;

  RoamForgeMcpServer(this.appState);

  bool get isRunning => _server != null;
  int? get boundPort => _server?.port;
  String get endpointUrl => 'http://127.0.0.1:${_server?.port ?? appState.mcpPort}/mcp';

  Future<void> start({int? port}) async {
    await stop();
    final targetPort = port ?? appState.mcpPort;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, targetPort);
    _server = server;
    unawaited(_serve(server));
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
    }
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      try {
        await _handleRequest(req);
      } catch (e) {
        try {
          _writeJson(req.response, HttpStatus.internalServerError, {
            'error': e.toString(),
          });
        } catch (_) {}
      }
    }
  }

  bool _isAuthorized(HttpRequest req) {
    final key = appState.mcpApiKey.trim();
    if (key.isEmpty) return true;
    final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    final xKey = req.headers.value('x-api-key') ?? '';
    return xKey == key || auth == 'Bearer $key';
  }

  Future<void> _handleRequest(HttpRequest req) async {
    req.response.headers.set('Access-Control-Allow-Origin', '*');
    req.response.headers.set('Access-Control-Allow-Headers', 'Content-Type, Authorization, X-API-Key');
    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      return;
    }

    if (req.method == 'GET' && req.uri.path == '/health') {
      _writeJson(req.response, HttpStatus.ok, {
        'ok': true,
        'server': 'roamforge-mcp',
        'enabled_tools': appState.mcpEnabledTools.toList()..sort(),
      });
      return;
    }

    if (req.method != 'POST' || req.uri.path != '/mcp') {
      _writeJson(req.response, HttpStatus.notFound, {'error': 'Not found'});
      return;
    }

    if (!_isAuthorized(req)) {
      _writeJson(req.response, HttpStatus.unauthorized, {'error': 'Unauthorized'});
      return;
    }

    final body = await utf8.decoder.bind(req).join();
    final msg = jsonDecode(body) as Map<String, dynamic>;
    final id = msg['id'];
    final method = msg['method'] as String? ?? '';
    final params = (msg['params'] as Map<String, dynamic>?) ?? const {};

    if (method == 'notifications/initialized') {
      req.response.statusCode = HttpStatus.accepted;
      await req.response.close();
      return;
    }

    switch (method) {
      case 'initialize':
        _writeJson(req.response, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': '2025-03-26',
            'capabilities': {'tools': {}},
            'serverInfo': {'name': 'roamforge-mcp', 'version': '1.0.0'},
          },
        });
      case 'tools/list':
        final enabled = kMcpTools
            .where((t) => appState.isMcpToolEnabled(t.name))
            .map((t) => t.toJson())
            .toList();
        _writeJson(req.response, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'result': {'tools': enabled},
        });
      case 'tools/call':
        final toolName = params['name'] as String? ?? '';
        final args = (params['arguments'] as Map<String, dynamic>?) ?? const {};
        if (!appState.isMcpToolEnabled(toolName)) {
          _writeJson(req.response, HttpStatus.ok, {
            'jsonrpc': '2.0',
            'id': id,
            'error': {'code': -32601, 'message': 'Tool "$toolName" is disabled in RoamForge.'},
          });
          return;
        }
        try {
          final content = await _executeTool(toolName, args);
          _writeJson(req.response, HttpStatus.ok, {
            'jsonrpc': '2.0',
            'id': id,
            'result': {'content': content, 'isError': false},
          });
        } catch (e) {
          _writeJson(req.response, HttpStatus.ok, {
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'content': [
                {'type': 'text', 'text': 'Error: $e'},
              ],
              'isError': true,
            },
          });
        }
      default:
        _writeJson(req.response, HttpStatus.ok, {
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32601, 'message': 'Unknown method: $method'},
        });
    }
  }

  Future<List<Map<String, dynamic>>> _executeTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    final driver = appState.driver;
    final t = appState.telemetry;
    final printer = appState.activePrinter;

    switch (name) {
      case 'get_printer_status':
        return [
          {
            'type': 'text',
            'text': jsonEncode({
              'printer': printer?.name,
              'model': printer?.model,
              'protocol': printer?.protocol.name,
              'connection': t.connection.name,
              'job_state': t.jobState.name,
              'filename': t.filename,
              'progress': t.progress,
              'print_duration_seconds': t.printDurationSeconds,
              'layer': t.currentLayer,
              'total_layers': t.totalLayers,
              'nozzle_temp': t.nozzleTemp,
              'nozzle_target': t.nozzleTarget,
              'bed_temp': t.bedTemp,
              'bed_target': t.bedTarget,
              'position': {'x': t.posX, 'y': t.posY, 'z': t.posZ},
              'camera_available': (t.cameraStreamUrl ?? '').isNotEmpty,
              'screen_available': (t.remoteScreenStreamUrl ?? '').isNotEmpty,
            }),
          },
        ];

      case 'get_camera_snapshot':
        final source = args['source'] as String? ?? 'camera';
        final url = source == 'screen'
            ? (t.remoteScreenStreamUrl ?? t.cameraStreamUrl)
            : (t.cameraStreamUrl ?? t.remoteScreenStreamUrl);
        if (url == null || url.isEmpty) {
          throw StateError('No camera or printer screen stream available.');
        }
        final frame = await _grabSingleJpegFrame(url);
        return [
          {
            'type': 'image',
            'data': base64Encode(frame),
            'mimeType': 'image/jpeg',
          },
        ];

      case 'set_temperatures':
        if (driver == null) throw StateError('No active printer.');
        if (args['nozzle'] is num) {
          await driver.setNozzleTemp((args['nozzle'] as num).toDouble());
        }
        if (args['bed'] is num) {
          await driver.setBedTemp((args['bed'] as num).toDouble());
        }
        return [
          {'type': 'text', 'text': 'Temperatures updated.'},
        ];

      case 'home_and_jog':
        if (driver == null) throw StateError('No active printer.');
        if (args['home'] == true) {
          await driver.homeAxes();
        } else {
          await driver.jog(
            dx: (args['dx'] as num?)?.toDouble() ?? 0,
            dy: (args['dy'] as num?)?.toDouble() ?? 0,
            dz: (args['dz'] as num?)?.toDouble() ?? 0,
          );
        }
        return [
          {'type': 'text', 'text': 'Motion command sent.'},
        ];

      case 'print_control':
        if (driver == null) throw StateError('No active printer.');
        switch (args['action']) {
          case 'start':
            final file = args['filename'] as String?;
            if (file == null || file.isEmpty) {
              throw ArgumentError('filename is required to start a print');
            }
            await driver.startPrint(file);
          case 'pause':
            await driver.pausePrint();
          case 'resume':
            await driver.resumePrint();
          case 'cancel':
            await driver.cancelPrint();
          default:
            throw ArgumentError('Invalid print_control action');
        }
        return [
          {'type': 'text', 'text': 'Print action "${args['action']}" sent.'},
        ];

      case 'list_and_manage_files':
        if (driver == null) throw StateError('No active printer.');
        if (args['action'] == 'delete') {
          final file = args['filename'] as String?;
          if (file == null || file.isEmpty) {
            throw ArgumentError('filename is required to delete');
          }
          await driver.deleteFile(file);
          return [
            {'type': 'text', 'text': 'Deleted $file'},
          ];
        }
        final files = await driver.listFiles();
        return [
          {
            'type': 'text',
            'text': jsonEncode(
              files.map((f) => {'name': f.name, 'size_bytes': f.sizeBytes}).toList(),
            ),
          },
        ];

      case 'slice_stl':
        final stlPath = (args['stl_path'] as String?)?.trim() ?? '';
        final stlB64 = (args['stl_base64'] as String?)?.trim() ?? '';
        Uint8List modelBytes;
        String filename = (args['filename'] as String?)?.trim() ?? 'model.stl';
        if (stlPath.isNotEmpty) {
          final file = File(stlPath);
          if (!await file.exists()) {
            throw ArgumentError('STL file not found: $stlPath');
          }
          modelBytes = await file.readAsBytes();
          filename = file.uri.pathSegments.last;
        } else if (stlB64.isNotEmpty) {
          modelBytes = base64Decode(stlB64);
        } else {
          throw ArgumentError('Provide either stl_path or stl_base64.');
        }

        final result = await SlicerService.sliceModel(
          filename: filename,
          modelBytes: modelBytes,
          options: SliceJobOptions(
            layerHeight: (args['layer_height'] as num?)?.toDouble() ??
                appState.sliceLayerHeight,
            initialLayerHeight: (args['initial_layer_height'] as num?)?.toDouble() ??
                appState.sliceInitialLayerHeight,
            seamPosition: args['seam_position'] as String? ?? appState.sliceSeamPosition,
            wallLoops: (args['wall_loops'] as num?)?.toInt() ?? appState.sliceWallLoops,
            topShellLayers:
                (args['top_shell_layers'] as num?)?.toInt() ?? appState.sliceTopLayers,
            bottomShellLayers:
                (args['bottom_shell_layers'] as num?)?.toInt() ?? appState.sliceBottomLayers,
            infillPercent: (args['infill_percent'] as num?)?.toInt() ??
                appState.sliceInfillPercent,
            infillPattern: args['infill_pattern'] as String? ?? appState.sliceInfillPattern,
            outerWallSpeed:
                (args['outer_wall_speed'] as num?)?.toInt() ?? appState.sliceOuterWallSpeed,
            innerWallSpeed:
                (args['inner_wall_speed'] as num?)?.toInt() ?? appState.sliceInnerWallSpeed,
            infillSpeed: (args['infill_speed'] as num?)?.toInt() ?? appState.sliceInfillSpeed,
            travelSpeed: (args['travel_speed'] as num?)?.toInt() ?? appState.sliceTravelSpeed,
            enableSupports:
                args['enable_supports'] as bool? ?? appState.sliceSupports,
            supportType: args['support_type'] as String? ?? appState.sliceSupportType,
            supportThresholdAngle:
                (args['support_threshold_angle'] as num?)?.toInt() ?? appState.sliceSupportAngle,
            supportOnBuildPlateOnly:
                args['support_on_build_plate_only'] as bool? ?? appState.sliceSupportPlateOnly,
            brimType: args['brim_type'] as String? ?? appState.sliceBrimType,
            brimWidth: (args['brim_width'] as num?)?.toDouble() ?? appState.sliceBrimWidth,
            skirtLoops: (args['skirt_loops'] as num?)?.toInt() ?? appState.sliceSkirtLoops,
            nozzleTemp: (args['nozzle_temp'] as num?)?.toInt() ?? appState.sliceNozzleTemp,
            bedTemp: (args['bed_temp'] as num?)?.toInt() ?? appState.sliceBedTemp,
            fanMaxSpeed: (args['fan_max_speed'] as num?)?.toInt() ?? appState.sliceFanMaxSpeed,
            scale: (args['scale'] as num?)?.toDouble() ?? 1.0,
            rotationZDeg: (args['rotation_z_deg'] as num?)?.toDouble() ?? 0.0,
            remoteSlicerUrl: appState.remoteSlicerUrl,
          ),
        );

        var gcodeFilename = result.gcodeFilename;
        final requestedOutputName = (args['output_filename'] as String?)?.trim() ?? '';
        if (requestedOutputName.isNotEmpty) {
          final base = requestedOutputName.split(RegExp(r'[/\\]')).last.trim();
          if (base.isNotEmpty) {
            gcodeFilename = base.toLowerCase().endsWith('.gcode') ? base : '$base.gcode';
          }
        }

        final outputPath = (args['output_path'] as String?)?.trim() ?? '';
        String? savedPath;
        if (outputPath.isNotEmpty) {
          final outFile = File(outputPath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(result.gcodeBytes);
          savedPath = outFile.path;
        }

        final shouldUpload =
            args['upload'] == true || args['print_now'] == true;
        if (shouldUpload) {
          if (driver == null) throw StateError('No active printer to upload to.');
          await driver.uploadFile(
            gcodeFilename,
            result.gcodeBytes,
            startAfterUpload: args['print_now'] == true,
          );
        }

        return [
          {
            'type': 'text',
            'text': jsonEncode({
              'gcode_filename': gcodeFilename,
              'size_bytes': result.gcodeBytes.length,
              'output_path': ?savedPath,
              'uploaded': shouldUpload,
              'printing': args['print_now'] == true,
            }),
          },
        ];

      case 'manage_temp_presets':
        switch (args['action']) {
          case 'list':
            return [
              {
                'type': 'text',
                'text': jsonEncode(appState.tempPresets.map((p) => p.toJson()).toList()),
              },
            ];
          case 'create':
            final name = (args['name'] as String? ?? '').trim();
            final nozzle = (args['nozzle_temp'] as num?)?.toDouble();
            final bed = (args['bed_temp'] as num?)?.toDouble();
            if (name.isEmpty || nozzle == null || bed == null) {
              throw ArgumentError('name, nozzle_temp, and bed_temp are required.');
            }
            final preset = TempPreset(
              id: 'tp-${DateTime.now().millisecondsSinceEpoch}',
              name: name,
              nozzleTemp: nozzle,
              bedTemp: bed,
            );
            await appState.upsertTempPreset(preset);
            return [
              {'type': 'text', 'text': jsonEncode(preset.toJson())},
            ];
          case 'update':
            final id = args['id'] as String? ?? '';
            final existing = appState.tempPresets.where((p) => p.id == id).firstOrNull;
            if (existing == null) throw ArgumentError('Preset not found: $id');
            final updated = existing.copyWith(
              name: (args['name'] as String?)?.trim(),
              nozzleTemp: (args['nozzle_temp'] as num?)?.toDouble(),
              bedTemp: (args['bed_temp'] as num?)?.toDouble(),
            );
            await appState.upsertTempPreset(updated);
            return [
              {'type': 'text', 'text': jsonEncode(updated.toJson())},
            ];
          case 'delete':
            final id = args['id'] as String? ?? '';
            await appState.deleteTempPreset(id);
            return [
              {'type': 'text', 'text': 'Deleted preset $id'},
            ];
          case 'apply':
            final id = args['id'] as String? ?? '';
            final name = (args['name'] as String? ?? '').toLowerCase();
            final preset = appState.tempPresets
                .where((p) => p.id == id || (name.isNotEmpty && p.name.toLowerCase() == name))
                .firstOrNull;
            if (preset == null) throw ArgumentError('Preset not found.');
            await appState.applyTempPreset(preset);
            return [
              {'type': 'text', 'text': 'Applied preset "${preset.name}".'},
            ];
          default:
            throw ArgumentError('Invalid manage_temp_presets action');
        }

      case 'manage_gcode_scripts':
        switch (args['action']) {
          case 'list':
            return [
              {
                'type': 'text',
                'text': jsonEncode(appState.scripts.map((s) => s.toJson()).toList()),
              },
            ];
          case 'create':
            final name = (args['name'] as String? ?? '').trim();
            final gcode = (args['gcode'] as String? ?? '').trim();
            if (name.isEmpty || gcode.isEmpty) {
              throw ArgumentError('name and gcode are required.');
            }
            final script = GcodeScript(
              id: 's-${DateTime.now().millisecondsSinceEpoch}',
              name: name,
              gcode: gcode,
              autoExecute: args['auto_execute'] as bool? ?? false,
            );
            await appState.upsertScript(script);
            return [
              {'type': 'text', 'text': jsonEncode(script.toJson())},
            ];
          case 'update':
            final id = args['id'] as String? ?? '';
            final existing = appState.scripts.where((s) => s.id == id).firstOrNull;
            if (existing == null) throw ArgumentError('Script not found: $id');
            final updated = existing.copyWith(
              name: (args['name'] as String?)?.trim(),
              gcode: (args['gcode'] as String?)?.trim(),
              autoExecute: args['auto_execute'] as bool?,
            );
            await appState.upsertScript(updated);
            return [
              {'type': 'text', 'text': jsonEncode(updated.toJson())},
            ];
          case 'delete':
            final id = args['id'] as String? ?? '';
            await appState.deleteScript(id);
            return [
              {'type': 'text', 'text': 'Deleted script $id'},
            ];
          case 'run':
            final id = args['id'] as String? ?? '';
            final name = (args['name'] as String? ?? '').toLowerCase();
            final script = appState.scripts
                .where((s) => s.id == id || (name.isNotEmpty && s.name.toLowerCase() == name))
                .firstOrNull;
            if (script == null) throw ArgumentError('Script not found.');
            await appState.runScript(script);
            return [
              {'type': 'text', 'text': 'Executed script "${script.name}".'},
            ];
          default:
            throw ArgumentError('Invalid manage_gcode_scripts action');
        }

      case 'send_gcode':
        if (driver == null) throw StateError('No active printer.');
        final script = args['script'] as String? ?? '';
        if (script.trim().isEmpty) throw ArgumentError('script is required');
        await driver.sendGcode(script.trim());
        return [
          {'type': 'text', 'text': 'G-code sent.'},
        ];

      case 'manage_spools':
        final action = args['action'] as String? ?? 'list';
        switch (action) {
          case 'list':
            final items = appState.spools.map((s) => s.toJson()).toList();
            return [
              {'type': 'text', 'text': jsonEncode({'spools': items})},
            ];
          case 'upsert':
            final id = (args['id'] as String?)?.trim().isNotEmpty == true
                ? (args['id'] as String).trim()
                : 'sp-${DateTime.now().millisecondsSinceEpoch}';
            final existing = appState.spools.where((s) => s.id == id).firstOrNull;
            final name = (args['name'] as String?)?.trim() ?? existing?.name ?? '';
            if (name.isEmpty) throw ArgumentError('name is required');
            final rawHex = (args['color_hex'] as String? ?? '')
                .replaceAll('#', '')
                .trim();
            final parsedColor = rawHex.length == 6
                ? int.tryParse('FF$rawHex', radix: 16)
                : (rawHex.length == 8 ? int.tryParse(rawHex, radix: 16) : null);
            final spool = FilamentSpool(
              id: id,
              name: name,
              brand: (args['brand'] as String?)?.trim() ?? existing?.brand ?? '',
              material:
                  (args['material'] as String?)?.trim() ?? existing?.material ?? 'PLA',
              colorHex: parsedColor ?? existing?.colorHex ?? 0xFF90A4AE,
              totalGrams: (args['total_grams'] as num?)?.toDouble() ??
                  existing?.totalGrams ??
                  1000,
              remainingGrams: (args['remaining_grams'] as num?)?.toDouble() ??
                  existing?.remainingGrams ??
                  1000,
              costPerKg: (args['cost_per_kg'] as num?)?.toDouble() ??
                  existing?.costPerKg ??
                  0,
              assignedSlotIndex: args.containsKey('slot_index')
                  ? (args['slot_index'] as num?)?.toInt()
                  : existing?.assignedSlotIndex,
            );
            await appState.upsertSpool(spool);
            return [
              {'type': 'text', 'text': jsonEncode(spool.toJson())},
            ];
          case 'delete':
            final id = args['id'] as String? ?? '';
            if (id.isEmpty) throw ArgumentError('id is required');
            await appState.deleteSpool(id);
            return [
              {'type': 'text', 'text': 'Deleted spool $id'},
            ];
          case 'link':
            final slotIdx = (args['slot_index'] as num?)?.toInt();
            if (slotIdx == null) throw ArgumentError('slot_index is required');
            final spoolId = (args['id'] as String?)?.trim();
            await appState.linkSpoolToSlot(
              slotIdx,
              (spoolId != null && spoolId.isNotEmpty) ? spoolId : null,
            );
            return [
              {
                'type': 'text',
                'text': spoolId != null && spoolId.isNotEmpty
                    ? 'Linked spool $spoolId to slot ${slotIdx + 1}.'
                    : 'Unlinked spool from slot ${slotIdx + 1}.',
              },
            ];
          default:
            throw ArgumentError('Invalid manage_spools action');
        }

      case 'manage_filament_slots':
        final action = args['action'] as String? ?? 'list';
        final t = appState.telemetry;
        switch (action) {
          case 'list':
            final slots = t.slots.map((s) {
              final linked = appState.spoolForSlot(s.index);
              return {
                'index': s.index,
                'label': s.label,
                'material': s.material,
                'colorHex':
                    '#${(s.colorHex & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
                'active': s.active,
                if (linked != null)
                  'linkedSpool': {
                    'id': linked.id,
                    'name': linked.name,
                    'remainingGrams': linked.remainingGrams,
                    'totalGrams': linked.totalGrams,
                  },
              };
            }).toList();
            return [
              {'type': 'text', 'text': jsonEncode({'slots': slots})},
            ];
          case 'select':
            if (driver == null) throw StateError('No active printer.');
            final slotIdx = (args['slot_index'] as num?)?.toInt();
            if (slotIdx == null) throw ArgumentError('slot_index is required');
            await driver.selectFilamentSlot(slotIdx);
            return [
              {'type': 'text', 'text': 'Switched to slot ${slotIdx + 1}.'},
            ];
          case 'update':
            if (driver == null) throw StateError('No active printer.');
            final slotIdx = (args['slot_index'] as num?)?.toInt();
            if (slotIdx == null) throw ArgumentError('slot_index is required');
            final mat = (args['material'] as String?)?.trim();
            final rawHex = (args['color_hex'] as String? ?? '')
                .replaceAll('#', '')
                .trim();
            final parsedColor = rawHex.length == 6
                ? int.tryParse('FF$rawHex', radix: 16)
                : (rawHex.length == 8 ? int.tryParse(rawHex, radix: 16) : null);
            await driver.updateFilamentSlot(
              slotIndex: slotIdx,
              material: (mat != null && mat.isNotEmpty) ? mat : null,
              colorHex: parsedColor,
            );
            return [
              {'type': 'text', 'text': 'Updated slot ${slotIdx + 1}.'},
            ];
          default:
            throw ArgumentError('Invalid manage_filament_slots action');
        }

      case 'get_print_history':
        final action = args['action'] as String? ?? 'list';
        if (action == 'clear') {
          await appState.clearPrintHistory();
          return [
            {'type': 'text', 'text': 'Cleared print history.'},
          ];
        }
        final limit = ((args['limit'] as num?)?.toInt() ?? 50).clamp(1, 200);
        final items =
            appState.printHistory.take(limit).map((e) => e.toJson()).toList();
        return [
          {'type': 'text', 'text': jsonEncode({'history': items})},
        ];

      case 'get_temp_history':
        final mins =
            ((args['minutes'] as num?)?.toDouble() ?? 15.0).clamp(0.5, 15.0);
        final cutoff =
            DateTime.now().subtract(Duration(seconds: (mins * 60).round()));
        final samples = appState.tempHistory
            .where((s) => !s.timestamp.isBefore(cutoff))
            .map((s) => {
                  'timestamp': s.timestamp.toIso8601String(),
                  'nozzleTemp': s.nozzleTemp,
                  'nozzleTarget': s.nozzleTarget,
                  'bedTemp': s.bedTemp,
                  'bedTarget': s.bedTarget,
                })
            .toList();
        return [
          {'type': 'text', 'text': jsonEncode({'samples': samples})},
        ];

      case 'search_market_models':
        final query = (args['query'] as String?)?.trim() ?? '';
        final sourceStr = (args['source'] as String?)?.trim();
        CatalogSource? sourceFilter;
        if (sourceStr != null && sourceStr.isNotEmpty) {
          sourceFilter = CatalogSource.values.cast<CatalogSource?>().firstWhere(
                (s) => s!.name == sourceStr,
                orElse: () => null,
              );
        }
        final res = await ModelCatalogService.searchAll(
          query: query,
          config: appState.catalogConfig,
          sourceFilter: sourceFilter,
        );
        return [
          {
            'type': 'text',
            'text': jsonEncode({
              'models': res.items
                  .map((i) => {
                        'id': i.id,
                        'source': i.source.name,
                        'source_label': i.source.label,
                        'title': i.title,
                        'description': i.description,
                        'file_name': i.fileName,
                        'can_direct_download': i.canDirectDownload,
                        if (i.pageUrl != null) 'page_url': i.pageUrl,
                      })
                  .toList(),
              if (res.errors.isNotEmpty) 'errors': res.errors,
            }),
          },
        ];

      case 'download_market_model':
        final sourceName = (args['source'] as String?)?.trim() ?? '';
        final id = (args['id'] as String?)?.trim() ?? '';
        if (sourceName.isEmpty || id.isEmpty) {
          throw ArgumentError('source and id are required.');
        }
        final source = CatalogSource.values.firstWhere(
          (s) => s.name == sourceName,
          orElse: () => throw ArgumentError('Unsupported source: $sourceName'),
        );
        final rawFileName = (args['filename'] as String?)?.trim() ?? '';
        final fileName = rawFileName.isNotEmpty
            ? (rawFileName.toLowerCase().endsWith('.stl')
                ? rawFileName
                : '$rawFileName.stl')
            : '${source.name}_$id.stl';
        final item = CatalogModelItem(
          id: id,
          source: source,
          title: sanitizeCatalogText('$sourceName $id', maxLength: 48),
          description: 'Downloaded via MCP.',
          fileName: fileName,
          canDirectDownload: true,
          isBuiltin: source == CatalogSource.builtin,
        );
        final bytes = await ModelCatalogService.downloadStl(
          item: item,
          config: appState.catalogConfig,
        );
        appState.saveCatalogModel(item, bytes);
        final outputPath = (args['output_path'] as String?)?.trim() ?? '';
        String? savedPath;
        if (outputPath.isNotEmpty) {
          final outFile = File(outputPath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(bytes);
          savedPath = outFile.path;
        }
        return [
          {
            'type': 'text',
            'text': jsonEncode({
              'source': source.name,
              'id': id,
              'filename': fileName,
              'size_bytes': bytes.length,
              'output_path': ?savedPath,
            }),
          },
        ];

      case 'emergency_stop':
        if (driver == null) throw StateError('No active printer.');
        await driver.emergencyStop();
        return [
          {'type': 'text', 'text': 'Emergency stop sent.'},
        ];

      default:
        throw ArgumentError('Unknown tool: $name');
    }
  }

  Future<List<int>> _grabSingleJpegFrame(String url) async {
    final client = http.Client();
    try {
      final res = await client
          .send(http.Request('GET', Uri.parse(url)))
          .timeout(const Duration(seconds: 6));
      final buffer = <int>[];
      var inFrame = false;
      await for (final chunk in res.stream.timeout(const Duration(seconds: 6))) {
        for (final b in chunk) {
          if (!inFrame) {
            buffer.add(b);
            final len = buffer.length;
            if (len >= 2 && buffer[len - 2] == 0xFF && buffer[len - 1] == 0xD8) {
              buffer
                ..clear()
                ..add(0xFF)
                ..add(0xD8);
              inFrame = true;
            } else if (len > 4096) {
              buffer.removeRange(0, len - 2);
            }
          } else {
            buffer.add(b);
            final len = buffer.length;
            if (len >= 2 && buffer[len - 2] == 0xFF && buffer[len - 1] == 0xD9) {
              return List<int>.from(buffer);
            }
            if (len > 5 * 1024 * 1024) {
              buffer.clear();
              inFrame = false;
            }
          }
        }
      }
      throw StateError('No JPEG frame received from stream.');
    } finally {
      client.close();
    }
  }

  void _writeJson(HttpResponse res, int status, Map<String, dynamic> body) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    res.close();
  }
}
