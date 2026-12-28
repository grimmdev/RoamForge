import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/models/printer_models.dart';
import 'printer_driver.dart';

/// Moonraker / Klipper driver (JSON-RPC 2.0 over WebSocket + HTTP REST).
/// Works with Z-Mod on AD5X/AD5M, xblax Klipper Mod, and standard Klipper hosts.
class MoonrakerDriver implements PrinterDriver {
  @override
  final PrinterConfig config;

  @override
  bool get supportsMacros => true;

  @override
  bool get supportsConsole => true;

  @override
  bool get supportsIfs => config.hasIfs;

  @override
  bool get supportsFileUpload => true;

  final _telemetryController = StreamController<PrinterTelemetry>.broadcast();
  final _consoleController = StreamController<ConsoleEntry>.broadcast();

  PrinterTelemetry _telemetry = const PrinterTelemetry();

  WebSocketChannel? _channel;
  StreamSubscription? _wsSub;
  int _nextId = 1;
  bool _disposed = false;

  MoonrakerDriver(this.config);

  Uri get _httpBase => Uri.parse('http://${config.host}:${config.port}');
  Uri get _wsUri => Uri.parse('ws://${config.host}:${config.port}/websocket');

  @override
  Stream<PrinterTelemetry> get telemetryStream => _telemetryController.stream;

  @override
  Stream<ConsoleEntry> get consoleStream => _consoleController.stream;

  @override
  PrinterTelemetry get currentTelemetry => _telemetry;

  void _emitTelemetry(PrinterTelemetry next) {
    _telemetry = next;
    if (!_disposed && !_telemetryController.isClosed) {
      _telemetryController.add(next);
    }
  }

  void _log(String msg, {bool outgoing = false, bool error = false}) {
    if (!_disposed && !_consoleController.isClosed) {
      _consoleController.add(ConsoleEntry(
        timestamp: DateTime.now(),
        message: msg,
        isOutgoing: outgoing,
        isError: error,
      ));
    }
  }

  @override
  Future<void> connect() async {
    await disconnect();
    _emitTelemetry(_telemetry.copyWith(
      connection: ConnectionStateStatus.connecting,
      firmwareLabel: 'Connecting to Moonraker…',
      statusMessage: null,
    ));

    try {
      // Quick HTTP check to confirm Moonraker is reachable before opening WS.
      final infoRes = await http
          .get(_httpBase.replace(path: '/printer/info'))
          .timeout(const Duration(seconds: 5));

      String fwLabel = 'Klipper / Moonraker';
      if (infoRes.statusCode == 200) {
        final data = jsonDecode(infoRes.body) as Map<String, dynamic>;
        final result = data['result'] as Map<String, dynamic>?;
        final sw = result?['software_version'] as String?;
        final state = result?['state'] as String?;
        if (sw != null && sw.isNotEmpty) {
          fwLabel = 'Klipper $sw';
        }
        if (state != null && state != 'ready') {
          _log('Klipper state: $state', error: state == 'error');
        }
      }

      _channel = WebSocketChannel.connect(_wsUri);
      await _channel!.ready.timeout(const Duration(seconds: 5));

      _wsSub = _channel!.stream.listen(
        _handleMessage,
        onError: (Object err) {
          _log('WebSocket error: $err', error: true);
          _emitTelemetry(_telemetry.copyWith(
            connection: ConnectionStateStatus.error,
            statusMessage: err.toString(),
          ));
        },
        onDone: () {
          if (_telemetry.connection != ConnectionStateStatus.disconnected) {
            _emitTelemetry(_telemetry.copyWith(
              connection: ConnectionStateStatus.disconnected,
              firmwareLabel: 'Disconnected',
            ));
          }
        },
      );

      _emitTelemetry(_telemetry.copyWith(
        connection: ConnectionStateStatus.connected,
        firmwareLabel: fwLabel,
      ));
      _log('Connected to ${_wsUri.toString()}');

      // Subscribe to core Klipper telemetry objects.
      _sendRpc('printer.objects.subscribe', {
        'objects': {
          'toolhead': ['position', 'status'],
          'print_stats': ['filename', 'state', 'print_duration', 'info'],
          'virtual_sdcard': ['progress'],
          'display_status': ['progress', 'message'],
          'extruder': ['temperature', 'target'],
          'heater_bed': ['temperature', 'target'],
          'fan': ['speed'],
          'gcode_move': ['position'],
        },
      });
      _sendRpc('printer.objects.list', {});
      unawaited(_discoverCamera());
    } catch (e) {
      _log('Connection failed: $e', error: true);
      _emitTelemetry(_telemetry.copyWith(
        connection: ConnectionStateStatus.error,
        firmwareLabel: 'Offline',
        statusMessage: 'Could not reach ${config.host}:${config.port}',
      ));
    }
  }

  /// Queries Moonraker's webcam registry (`/server/webcams/list`) to
  /// automatically discover attached cameras AND interactive remote screens
  /// (e.g. Z-Mod's `S71screen` `/screen/streams` + `/screen/touch`).
  Future<void> _discoverCamera() async {
    String? manualCam = config.cameraUrl.isNotEmpty ? config.cameraUrl : null;
    if (manualCam != null) {
      _emitTelemetry(_telemetry.copyWith(
        cameraStreamUrl: manualCam,
        cameraName: 'Camera',
      ));
    }

    try {
      final res = await http
          .get(_httpBase.replace(path: '/server/webcams/list'))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return;

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final result = data['result'] as Map<String, dynamic>?;
      final webcams = result?['webcams'] as List<dynamic>?;
      if (webcams == null || webcams.isEmpty) return;

      final hostOrigin = Uri.parse('http://${config.host}');
      String? foundCamUrl = manualCam;
      String? foundCamName = manualCam != null ? 'Camera' : null;
      String? foundScreenStreamUrl;
      String? foundScreenTouchUrl;
      String? foundScreenName;
      var screenW = 800;
      var screenH = 480;

      for (final raw in webcams) {
        final cam = raw as Map<String, dynamic>;
        final enabled = cam['enabled'] as bool? ?? true;
        final rawStream = (cam['stream_url'] as String? ?? '').trim();
        if (!enabled || rawStream.isEmpty) continue;

        final name = (cam['name'] as String? ?? '').trim();
        final service = (cam['service'] as String? ?? '').toLowerCase();
        final resolved = rawStream.startsWith('http://') || rawStream.startsWith('https://')
            ? rawStream
            : hostOrigin.resolve(rawStream).toString();

        final isInteractiveScreen =
            (service == 'iframe' && rawStream.contains('/screen')) ||
                rawStream.contains('/screen/stream');

        if (isInteractiveScreen && foundScreenStreamUrl == null) {
          // Z-Mod serves the HTML iframe wrapper at /screen/ and raw MJPEG at /screen/streams.
          final uri = Uri.parse(resolved);
          final streamPath = uri.path.endsWith('/stream')
              ? '${uri.path}s'
              : uri.path.endsWith('/screen/')
                  ? '${uri.path}streams'
                  : uri.path;
          foundScreenStreamUrl = uri.replace(path: streamPath).toString();
          foundScreenTouchUrl = uri.replace(path: '/screen/touch', queryParameters: null).toString();
          foundScreenName = name.isNotEmpty ? name : 'Printer Screen';

          final aspect = (cam['aspect_ratio'] as String? ?? '').split(':');
          if (aspect.length == 2) {
            final w = int.tryParse(aspect[0].trim());
            final h = int.tryParse(aspect[1].trim());
            if (w != null && h != null && w > 0 && h > 0) {
              screenW = w;
              screenH = h;
            }
          }
        } else if (!isInteractiveScreen && foundCamUrl == null) {
          foundCamUrl = resolved;
          foundCamName = name.isNotEmpty ? name : 'Camera';
        }
      }

      if (foundCamUrl != null || foundScreenStreamUrl != null) {
        _emitTelemetry(_telemetry.copyWith(
          cameraStreamUrl: foundCamUrl,
          cameraName: foundCamName,
          remoteScreenStreamUrl: foundScreenStreamUrl,
          remoteScreenTouchUrl: foundScreenTouchUrl,
          remoteScreenWidth: screenW,
          remoteScreenHeight: screenH,
          remoteScreenName: foundScreenName,
        ));
        if (foundCamUrl != null) {
          _log('Discovered camera: $foundCamName');
        }
        if (foundScreenStreamUrl != null) {
          _log('Discovered interactive screen: $foundScreenName (${screenW}x$screenH)');
        }
      }
    } catch (_) {}
  }

  void _sendRpc(String method, Map<String, dynamic> params) {
    final ch = _channel;
    if (ch == null) return;
    final payload = jsonEncode({
      'jsonrpc': '2.0',
      'method': method,
      'params': params,
      'id': _nextId++,
    });
    ch.sink.add(payload);
  }

  void _handleMessage(dynamic raw) {
    try {
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;
      final method = msg['method'] as String?;

      if (method == 'notify_status_update') {
        final params = msg['params'] as List<dynamic>?;
        if (params != null && params.isNotEmpty) {
          _applyStatus(params.first as Map<String, dynamic>);
        }
        return;
      }

      if (method == 'notify_gcode_response') {
        final params = msg['params'] as List<dynamic>?;
        if (params != null && params.isNotEmpty) {
          _log(params.first.toString());
        }
        return;
      }

      final result = msg['result'] as Map<String, dynamic>?;
      if (result != null) {
        if (result.containsKey('status')) {
          _applyStatus(result['status'] as Map<String, dynamic>);
        }
        if (result.containsKey('objects')) {
          final objects = (result['objects'] as List<dynamic>)
              .map((e) => e.toString())
              .where((o) => o.startsWith('gcode_macro '))
              .map((o) => o.replaceFirst('gcode_macro ', ''))
              .where((o) => !o.startsWith('_'))
              .toList()
            ..sort();
          if (objects.isNotEmpty) {
            _emitTelemetry(_telemetry.copyWith(macros: objects));
          }
        }
      }
    } catch (e) {
      _log('Parse error: $e', error: true);
    }
  }

  void _applyStatus(Map<String, dynamic> status) {
    var next = _telemetry;

    final extruder = status['extruder'] as Map<String, dynamic>?;
    if (extruder != null) {
      next = next.copyWith(
        nozzleTemp: (extruder['temperature'] as num?)?.toDouble() ?? next.nozzleTemp,
        nozzleTarget: (extruder['target'] as num?)?.toDouble() ?? next.nozzleTarget,
      );
    }

    final bed = status['heater_bed'] as Map<String, dynamic>?;
    if (bed != null) {
      next = next.copyWith(
        bedTemp: (bed['temperature'] as num?)?.toDouble() ?? next.bedTemp,
        bedTarget: (bed['target'] as num?)?.toDouble() ?? next.bedTarget,
      );
    }

    final fan = status['fan'] as Map<String, dynamic>?;
    if (fan != null) {
      next = next.copyWith(
        partFanSpeed: (fan['speed'] as num?)?.toDouble() ?? next.partFanSpeed,
      );
    }

    final toolhead = status['toolhead'] as Map<String, dynamic>?;
    if (toolhead != null && toolhead['position'] is List) {
      final pos = toolhead['position'] as List;
      if (pos.length >= 3) {
        next = next.copyWith(
          posX: (pos[0] as num).toDouble(),
          posY: (pos[1] as num).toDouble(),
          posZ: (pos[2] as num).toDouble(),
        );
      }
    }

    final sd = status['virtual_sdcard'] as Map<String, dynamic>?;
    final display = status['display_status'] as Map<String, dynamic>?;

    final stats = status['print_stats'] as Map<String, dynamic>?;
    if (stats != null) {
      final stateStr = stats['state'] as String?;
      final jobState = switch (stateStr) {
        'printing' => PrintJobState.printing,
        'paused' => PrintJobState.paused,
        'complete' => PrintJobState.complete,
        'cancelled' => PrintJobState.cancelled,
        'error' => PrintJobState.error,
        'standby' => PrintJobState.standby,
        _ => next.jobState,
      };
      final info = stats['info'] as Map<String, dynamic>?;
      final newFilename = stats['filename'] as String? ?? next.filename;
      final jobChanged =
          newFilename != next.filename && newFilename.isNotEmpty;
      next = next.copyWith(
        jobState: jobState,
        filename: newFilename,
        progress: jobChanged
            ? 0.0
            : (jobState == PrintJobState.complete ? 1.0 : next.progress),
        printDurationSeconds:
            (stats['print_duration'] as num?)?.toInt() ?? next.printDurationSeconds,
        currentLayer: (info?['current_layer'] as num?)?.toInt() ?? next.currentLayer,
        totalLayers: (info?['total_layer'] as num?)?.toInt() ?? next.totalLayers,
      );
    }

    // Prefer virtual_sdcard.progress; fall back to display_status.progress.
    // Clamp monotonically during an active print to prevent source-switching flicker.
    double? reportedProgress;
    if (sd != null && sd['progress'] is num) {
      reportedProgress = (sd['progress'] as num).toDouble().clamp(0.0, 1.0);
    } else if (display != null && display['progress'] is num) {
      reportedProgress = (display['progress'] as num).toDouble().clamp(0.0, 1.0);
    }

    if (reportedProgress != null) {
      if (next.jobState == PrintJobState.printing) {
        if (reportedProgress >= next.progress) {
          next = next.copyWith(progress: reportedProgress);
        }
      } else if (next.jobState == PrintJobState.complete) {
        next = next.copyWith(progress: 1.0);
      } else {
        next = next.copyWith(progress: reportedProgress);
      }
    }

    _emitTelemetry(next);
  }

  @override
  Future<void> disconnect() async {
    await _wsSub?.cancel();
    _wsSub = null;
    await _channel?.sink.close();
    _channel = null;
    _emitTelemetry(_telemetry.copyWith(
      connection: ConnectionStateStatus.disconnected,
      firmwareLabel: 'Disconnected',
    ));
  }

  @override
  Future<void> sendGcode(String script) async {
    _log(script, outgoing: true);
    _sendRpc('printer.gcode.script', {'script': script});
  }

  @override
  Future<void> homeAxes({bool x = true, bool y = true, bool z = true}) async {
    final axes = [if (x) 'X', if (y) 'Y', if (z) 'Z'].join(' ');
    await sendGcode(axes.isEmpty ? 'G28' : 'G28 $axes');
  }

  @override
  Future<void> jog({double dx = 0, double dy = 0, double dz = 0, int feedrate = 6000}) async {
    final parts = <String>[
      if (dx != 0) 'X${dx.toStringAsFixed(2)}',
      if (dy != 0) 'Y${dy.toStringAsFixed(2)}',
      if (dz != 0) 'Z${dz.toStringAsFixed(2)}',
    ];
    if (parts.isEmpty) return;
    await sendGcode('G91\nG1 ${parts.join(' ')} F$feedrate\nG90');
  }

  @override
  Future<void> setNozzleTemp(double target) async {
    await sendGcode('M104 S${target.round()}');
    _emitTelemetry(_telemetry.copyWith(nozzleTarget: target));
  }

  @override
  Future<void> setBedTemp(double target) async {
    await sendGcode('M140 S${target.round()}');
    _emitTelemetry(_telemetry.copyWith(bedTarget: target));
  }

  @override
  Future<void> setPartFan(double speed0to1) async {
    final pwm = (speed0to1.clamp(0.0, 1.0) * 255).round();
    await sendGcode('M106 S$pwm');
    _emitTelemetry(_telemetry.copyWith(partFanSpeed: speed0to1.clamp(0.0, 1.0)));
  }

  @override
  Future<void> setLed(bool on) async {
    await sendGcode(on ? 'SET_LED_ON' : 'SET_LED_OFF');
    _emitTelemetry(_telemetry.copyWith(ledOn: on));
  }

  @override
  Future<void> setSpeedFactor(int percent) async {
    await sendGcode('M220 S${percent.clamp(10, 300)}');
  }

  @override
  Future<void> setFlowFactor(int percent) async {
    await sendGcode('M221 S${percent.clamp(10, 200)}');
  }

  @override
  Future<void> adjustZOffset(double deltaMm) async {
    await sendGcode('SET_GCODE_OFFSET Z_ADJUST=${deltaMm.toStringAsFixed(3)} MOVE=1');
  }

  @override
  Future<void> emergencyStop() async {
    _log('EMERGENCY STOP', outgoing: true, error: true);
    _sendRpc('printer.emergency_stop', {});
  }

  @override
  Future<void> firmwareRestart() async {
    _log('FIRMWARE RESTART', outgoing: true);
    _sendRpc('printer.firmware_restart', {});
  }

  @override
  Future<void> pausePrint() async {
    _sendRpc('printer.print.pause', {});
  }

  @override
  Future<void> resumePrint() async {
    _sendRpc('printer.print.resume', {});
  }

  @override
  Future<void> cancelPrint() async {
    _sendRpc('printer.print.cancel', {});
  }

  @override
  Future<void> startPrint(String filename) async {
    _sendRpc('printer.print.start', {'filename': filename});
  }

  @override
  Future<List<RemoteGcodeFile>> listFiles() async {
    final res = await http
        .get(_httpBase.replace(path: '/server/files/list', queryParameters: {'root': 'gcodes'}))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}: ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['result'] as List<dynamic>? ?? []);
    return list.map((item) {
      final map = item as Map<String, dynamic>;
      final mod = (map['modified'] as num?)?.toDouble();
      return RemoteGcodeFile(
        name: map['path'] as String? ?? '',
        sizeBytes: (map['size'] as num?)?.toInt() ?? 0,
        modified: mod != null
            ? DateTime.fromMillisecondsSinceEpoch((mod * 1000).round())
            : null,
      );
    }).toList();
  }

  @override
  Future<void> deleteFile(String filename) async {
    final encoded = Uri.encodeComponent(filename);
    await http
        .delete(_httpBase.replace(path: '/server/files/gcodes/$encoded'))
        .timeout(const Duration(seconds: 6));
  }

  @override
  Future<void> uploadFile(
    String filename,
    Uint8List bytes, {
    bool startAfterUpload = false,
  }) async {
    final req = http.MultipartRequest(
      'POST',
      _httpBase.replace(path: '/server/files/upload'),
    );
    req.fields['print'] = startAfterUpload ? 'true' : 'false';
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    final streamed = await req.send().timeout(const Duration(seconds: 30));
    if (streamed.statusCode >= 300) {
      throw Exception('Upload failed: HTTP ${streamed.statusCode}');
    }
    _log('Uploaded $filename${startAfterUpload ? ' (starting print)' : ''}');
  }

  @override
  Future<void> selectFilamentSlot(int slotIndex) async {
    await sendGcode('T$slotIndex');
    final updated = _telemetry.slots
        .map((s) => s.copyWith(active: s.index == slotIndex))
        .toList();
    _emitTelemetry(_telemetry.copyWith(slots: updated));
  }

  @override
  void dispose() {
    _disposed = true;
    _wsSub?.cancel();
    _channel?.sink.close();
    _telemetryController.close();
    _consoleController.close();
  }
}
