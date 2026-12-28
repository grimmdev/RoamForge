import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/models/print_history_entry.dart';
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
  bool _manualDisconnect = false;
  int _reconnectAttempt = 0;
  Timer? _reconnectTimer;
  final Map<int, String> _slotLaneNames = {};
  final List<String> _afcObjects = [];
  bool _hasZmodColor = false;
  bool _hasLedOnOffMacros = false;
  String? _ledObjectName;
  String? _lastThumbFilename;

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
      _manualDisconnect = false;
      _reconnectAttempt = 0;
      _reconnectTimer?.cancel();

      _wsSub = _channel!.stream.listen(
        _handleMessage,
        onError: (Object err) {
          _log('WebSocket error: $err', error: true);
          _emitTelemetry(_telemetry.copyWith(
            connection: ConnectionStateStatus.error,
            statusMessage: err.toString(),
          ));
          _scheduleReconnect();
        },
        onDone: () {
          if (_telemetry.connection != ConnectionStateStatus.disconnected) {
            _emitTelemetry(_telemetry.copyWith(
              connection: ConnectionStateStatus.disconnected,
              firmwareLabel: 'Disconnected',
            ));
          }
          _scheduleReconnect();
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
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _manualDisconnect) return;
    if (_reconnectTimer?.isActive == true) return;
    const delays = [2, 5, 10, 20];
    final sec = delays[_reconnectAttempt.clamp(0, delays.length - 1)];
    _reconnectAttempt++;
    _log('Reconnecting in ${sec}s…');
    _reconnectTimer = Timer(Duration(seconds: sec), () {
      _reconnectTimer = null;
      if (!_disposed && !_manualDisconnect) {
        unawaited(connect());
      }
    });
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
          final allObjects =
              (result['objects'] as List<dynamic>).map((e) => e.toString()).toList();
          final macros = allObjects
              .where((o) => o.startsWith('gcode_macro '))
              .map((o) => o.replaceFirst('gcode_macro ', ''))
              .where((o) => !o.startsWith('_'))
              .toList()
            ..sort();
          if (macros.isNotEmpty) {
            _emitTelemetry(_telemetry.copyWith(macros: macros));
          }
          _hasLedOnOffMacros =
              macros.contains('LED_ON') && macros.contains('LED_OFF');

          // Discover LED object (e.g. `led chamber_led`) for live LED state.
          final ledObj = allObjects.firstWhere(
            (o) => o.startsWith('led ') || o.startsWith('output_pin led'),
            orElse: () => '',
          );
          if (ledObj.isNotEmpty) {
            _ledObjectName = ledObj;
            _sendRpc('printer.objects.query', {
              'objects': {ledObj: null},
            });
            _sendRpc('printer.objects.subscribe', {
              'objects': {ledObj: null},
            });
          }

          // Discover Z-Mod multi-material color/IFS object or AFC lanes.
          final hasZmod = allObjects.contains('zmod_color');
          if (hasZmod) {
            _hasZmodColor = true;
            _sendRpc('printer.objects.query', {
              'objects': {'zmod_color': null},
            });
            _sendRpc('printer.objects.subscribe', {
              'objects': {'zmod_color': null},
            });
          }

          final afcObjs = allObjects
              .where((o) =>
                  o == 'AFC' ||
                  o.startsWith('AFC_stepper ') ||
                  o.startsWith('AFC_lane '))
              .toList()
            ..sort();
          if (afcObjs.isNotEmpty) {
            _afcObjects
              ..clear()
              ..addAll(afcObjs);
            final queryMap = <String, dynamic>{};
            for (final obj in afcObjs) {
              queryMap[obj] = null;
            }
            _sendRpc('printer.objects.query', {'objects': queryMap});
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
      if (newFilename.isEmpty) {
        _lastThumbFilename = null;
        next = next.copyWith(clearJobThumbnail: true);
      } else if (newFilename != _lastThumbFilename) {
        _lastThumbFilename = newFilename;
        unawaited(_fetchJobThumbnail(newFilename));
      }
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

    // Parse LED state if discovered (e.g. `led chamber_led`).
    if (_ledObjectName != null) {
      final ledData = status[_ledObjectName!] as Map<String, dynamic>?;
      if (ledData != null) {
        final colorData = ledData['color_data'] as List<dynamic>?;
        if (colorData != null && colorData.isNotEmpty) {
          final first = colorData.first;
          if (first is List) {
            final isOn = first.any((v) => (v is num) && v > 0.01);
            next = next.copyWith(ledOn: isOn);
          }
        } else if (ledData['value'] is num) {
          next = next.copyWith(ledOn: (ledData['value'] as num) > 0.01);
        }
      }
    }

    // Parse Z-Mod `zmod_color` IFS slots when present.
    final zmodColor = status['zmod_color'] as Map<String, dynamic>?;
    if (zmodColor != null) {
      _hasZmodColor = true;
      final rawSlots = zmodColor['slots'] as List<dynamic>?;
      final activeChannel = (zmodColor['channel'] as num?)?.toInt();
      if (rawSlots != null && rawSlots.isNotEmpty) {
        final parsed = rawSlots.whereType<Map<String, dynamic>>().map((s) {
          final idNum = int.tryParse(s['ID']?.toString() ?? '') ?? 1;
          final slotIndex = idNum > 0 ? idNum - 1 : idNum;
          final mat = (s['Material'] as String? ?? '').trim();
          final hex = (s['HEX'] as String? ?? '').trim();
          final hasFilament = s['hasFilament'] as bool? ?? true;
          return FilamentSlot(
            index: slotIndex,
            label: 'Slot $idNum',
            material: hasFilament ? (mat.isNotEmpty ? mat : 'Unknown') : 'Empty',
            colorHex: _parseHexColor(hex) ?? 0xFF90A4AE,
            active: activeChannel != null && activeChannel == idNum,
          );
        }).toList()
          ..sort((a, b) => a.index.compareTo(b.index));
        next = next.copyWith(slots: parsed);
      }
    }

    // Parse multi-material AFC / lane objects when present.
    final afcRoot = status['AFC'] as Map<String, dynamic>?;
    final activeLaneName = afcRoot?['current_load'] as String?;
    final discoveredSlots = <FilamentSlot>[];
    for (final entry in status.entries) {
      final key = entry.key;
      if (!key.startsWith('AFC_stepper ') && !key.startsWith('AFC_lane ')) {
        continue;
      }
      final data = entry.value;
      if (data is! Map<String, dynamic>) continue;
      final laneName = key.replaceFirst(RegExp(r'^AFC_(stepper|lane)\s+'), '');
      final mapVal = (data['map'] as String? ?? '').toUpperCase();
      final idxMatch = RegExp(r'\d+').firstMatch(mapVal) ??
          RegExp(r'\d+').firstMatch(laneName);
      final rawIdx = int.tryParse(idxMatch?.group(0) ?? '') ?? discoveredSlots.length;
      final slotIndex = mapVal.startsWith('T') ? rawIdx : rawIdx;
      final material = (data['material'] as String? ?? '').trim();
      final rawColor = (data['color'] as String? ?? '').trim();
      final colorHex = _parseHexColor(rawColor) ?? 0xFF90A4AE;
      final isActive = (activeLaneName != null && activeLaneName == laneName) ||
          (data['status']?.toString().toLowerCase() == 'loaded') ||
          (data['load'] == true);
      _slotLaneNames[slotIndex] = laneName;
      discoveredSlots.add(FilamentSlot(
        index: slotIndex,
        label: mapVal.isNotEmpty ? mapVal : laneName,
        material: material.isNotEmpty ? material : 'Unknown',
        colorHex: colorHex,
        active: isActive,
      ));
    }
    if (discoveredSlots.isNotEmpty) {
      discoveredSlots.sort((a, b) => a.index.compareTo(b.index));
      next = next.copyWith(slots: discoveredSlots);
    } else if (activeLaneName != null && next.slots.isNotEmpty) {
      next = next.copyWith(
        slots: next.slots
            .map((s) => s.copyWith(active: _slotLaneNames[s.index] == activeLaneName))
            .toList(),
      );
    }

    _emitTelemetry(next);
  }

  Future<void> _fetchJobThumbnail(String filename) async {
    try {
      final res = await http
          .get(
            _httpBase.replace(
              path: '/server/files/metadata',
              queryParameters: {'filename': filename},
            ),
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final result = data['result'] as Map<String, dynamic>?;
      final thumbs = result?['thumbnails'] as List<dynamic>?;
      if (thumbs == null || thumbs.isEmpty) {
        if (!_disposed && _lastThumbFilename == filename) {
          _emitTelemetry(_telemetry.copyWith(clearJobThumbnail: true));
        }
        return;
      }

      // Pick the largest available thumbnail by width * height.
      Map<String, dynamic>? best;
      var bestArea = -1;
      for (final item in thumbs.whereType<Map<String, dynamic>>()) {
        final w = (item['width'] as num?)?.toInt() ?? 0;
        final h = (item['height'] as num?)?.toInt() ?? 0;
        final rel = (item['relative_path'] as String? ?? '').trim();
        if (rel.isEmpty) continue;
        final area = w * h;
        if (area >= bestArea) {
          bestArea = area;
          best = item;
        }
      }
      final relPath = (best?['relative_path'] as String? ?? '').trim();
      if (relPath.isEmpty) return;

      final dir = filename.contains('/')
          ? filename.substring(0, filename.lastIndexOf('/') + 1)
          : '';
      final fullPath = '$dir$relPath';
      final thumbUrl = _httpBase
          .replace(
            path: '/server/files/gcodes/$fullPath',
            queryParameters: null,
          )
          .toString();

      if (!_disposed && _lastThumbFilename == filename) {
        _emitTelemetry(_telemetry.copyWith(jobThumbnailUrl: thumbUrl));
      }
    } catch (_) {}
  }

  int? _parseHexColor(String raw) {
    final cleaned = raw.replaceAll('#', '').trim();
    if (cleaned.length == 6) {
      final val = int.tryParse('FF$cleaned', radix: 16);
      return val;
    }
    if (cleaned.length == 8) {
      return int.tryParse(cleaned, radix: 16);
    }
    return null;
  }

  @override
  Future<void> disconnect() async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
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
    if (_hasLedOnOffMacros) {
      await sendGcode(on ? 'LED_ON' : 'LED_OFF');
    } else if (_ledObjectName != null && _ledObjectName!.startsWith('led ')) {
      final name = _ledObjectName!.substring(4).trim();
      await sendGcode('SET_LED LED=$name WHITE=${on ? 1 : 0}');
    } else {
      await sendGcode(on ? 'LED_ON' : 'LED_OFF');
    }
    _emitTelemetry(_telemetry.copyWith(ledOn: on));
  }

  Future<List<PrintHistoryEntry>> fetchHistory({int limit = 50}) async {
    final res = await http
        .get(
          _httpBase.replace(
            path: '/server/history/list',
            queryParameters: {'limit': '$limit', 'order': 'desc'},
          ),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) return const [];
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final result = data['result'] as Map<String, dynamic>?;
    final jobs = result?['jobs'] as List<dynamic>? ?? const [];
    return jobs.whereType<Map<String, dynamic>>().map((job) {
      final status = (job['status'] as String? ?? '').toLowerCase();
      final outcome = switch (status) {
        'completed' => 'complete',
        'cancelled' => 'cancelled',
        _ => 'error',
      };
      final endSec = (job['end_time'] as num?)?.toDouble() ??
          (DateTime.now().millisecondsSinceEpoch / 1000.0);
      final filMm = (job['filament_used'] as num?)?.toDouble();
      // 1.75mm PLA/PETG approx: pi * (0.875)^2 * 1.24 / 1000 ~= 0.002982 g/mm.
      final filGrams = (filMm != null && filMm > 0) ? filMm * 0.002982 : null;
      return PrintHistoryEntry(
        id: 'mr-${job['job_id'] ?? job['filename'] ?? endSec}',
        filename: job['filename'] as String? ?? 'Unknown job',
        printerName: config.name,
        outcome: outcome,
        durationSeconds: (job['print_duration'] as num?)?.round() ?? 0,
        finishedAt: DateTime.fromMillisecondsSinceEpoch((endSec * 1000).round()),
        filamentGrams: filGrams,
      );
    }).toList();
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
        .get(_httpBase.replace(
          path: '/server/files/directory',
          queryParameters: {'path': 'gcodes', 'extended': 'true'},
        ))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw Exception('HTTP ${res.statusCode}: ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final result = data['result'] as Map<String, dynamic>?;
    final list = (result?['files'] as List<dynamic>? ?? const []);
    return list.whereType<Map<String, dynamic>>().map((map) {
      final mod = (map['modified'] as num?)?.toDouble();
      final name = map['filename'] as String? ?? map['path'] as String? ?? '';
      final estSec = (map['estimated_time'] as num?)?.round();
      final filG = (map['filament_weight_total'] as num?)?.toDouble();
      String? thumbUrl;
      final thumbs = map['thumbnails'] as List<dynamic>?;
      if (thumbs != null && thumbs.isNotEmpty) {
        Map<String, dynamic>? best;
        var bestArea = -1;
        for (final t in thumbs.whereType<Map<String, dynamic>>()) {
          final rel = (t['relative_path'] as String? ?? '').trim();
          if (rel.isEmpty) continue;
          final area = ((t['width'] as num?)?.toInt() ?? 0) *
              ((t['height'] as num?)?.toInt() ?? 0);
          if (area >= bestArea) {
            bestArea = area;
            best = t;
          }
        }
        final relPath = (best?['relative_path'] as String? ?? '').trim();
        if (relPath.isNotEmpty) {
          final dir = name.contains('/')
              ? name.substring(0, name.lastIndexOf('/') + 1)
              : '';
          thumbUrl = _httpBase
              .replace(
                path: '/server/files/gcodes/$dir$relPath',
                queryParameters: null,
              )
              .toString();
        }
      }
      return RemoteGcodeFile(
        name: name,
        sizeBytes: (map['size'] as num?)?.toInt() ?? 0,
        modified: mod != null
            ? DateTime.fromMillisecondsSinceEpoch((mod * 1000).round())
            : null,
        estimatedSeconds: estSec,
        filamentGrams: filG,
        thumbnailUrl: thumbUrl,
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
    if (_hasZmodColor) {
      await sendGcode('SET_EXTRUDER_SLOT SLOT=${slotIndex + 1}');
    } else {
      await sendGcode('T$slotIndex');
    }
    final updated = _telemetry.slots
        .map((s) => s.copyWith(active: s.index == slotIndex))
        .toList();
    _emitTelemetry(_telemetry.copyWith(slots: updated));
  }

  @override
  Future<void> updateFilamentSlot({
    required int slotIndex,
    String? material,
    int? colorHex,
  }) async {
    final existing = _telemetry.slots.firstWhere(
      (s) => s.index == slotIndex,
      orElse: () => FilamentSlot(
        index: slotIndex,
        label: 'Slot ${slotIndex + 1}',
        material: 'PLA',
        colorHex: 0xFFFFFFFF,
      ),
    );
    final nextMat =
        (material != null && material.isNotEmpty) ? material : existing.material;
    final nextColor = colorHex ?? existing.colorHex;
    final rgbHex =
        (nextColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

    if (_hasZmodColor) {
      await sendGcode(
        'CHANGE_ZCOLOR SLOT=${slotIndex + 1} HEX=$rgbHex TYPE=$nextMat SILENT=1',
      );
      _sendRpc('printer.objects.query', {
        'objects': {'zmod_color': null},
      });
    } else {
      final laneName = _slotLaneNames[slotIndex];
      if (laneName != null && material != null && material.isNotEmpty) {
        await sendGcode('SET_MATERIAL LANE=$laneName MATERIAL=$material');
      }
      if (laneName != null && colorHex != null) {
        await sendGcode('SET_COLOR LANE=$laneName COLOR=$rgbHex');
      }
    }

    final updated = _telemetry.slots.map((s) {
      if (s.index != slotIndex) return s;
      return s.copyWith(
        material: nextMat,
        colorHex: nextColor,
      );
    }).toList();
    _emitTelemetry(_telemetry.copyWith(slots: updated));
  }

  @override
  void dispose() {
    _disposed = true;
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _wsSub?.cancel();
    _channel?.sink.close();
    _telemetryController.close();
    _consoleController.close();
  }
}
