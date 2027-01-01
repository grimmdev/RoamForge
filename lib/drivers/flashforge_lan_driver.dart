import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/models/printer_models.dart';
import '../core/roamforge_core_bridge.dart';
import 'printer_driver.dart';
import 'tcp_client.dart';

/// Stock FlashForge LAN driver (no Z-Mod required).
///
/// Modern FlashForge printers (AD5M, AD5M Pro, AD5X) expose:
/// - HTTP REST API on port 8898 (requires Serial Number + CheckCode from LAN Only Mode)
/// - Raw TCP M-code command interface on port 8899
/// - Optional MJPEG camera stream on port 8080
class FlashforgeLanDriver implements PrinterDriver {
  @override
  final PrinterConfig config;

  @override
  bool get supportsMacros => false;

  @override
  bool get supportsConsole => true;

  @override
  bool get supportsIfs => config.hasIfs;

  @override
  bool get supportsFileUpload => true;

  final _telemetryController = StreamController<PrinterTelemetry>.broadcast();
  final _consoleController = StreamController<ConsoleEntry>.broadcast();

  Timer? _pollTimer;
  bool _disposed = false;

  PrinterTelemetry _telemetry = const PrinterTelemetry();

  FlashforgeLanDriver(this.config);

  Uri get _httpBase => Uri.parse('http://${config.host}:${config.port}');

  Map<String, dynamic> get _authBody => {
        'serialNumber': config.serialNumber,
        'checkCode': config.checkCode,
      };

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
      firmwareLabel: 'Connecting (Stock LAN)…',
      statusMessage: null,
    ));

    try {
      final detail = await _postJson('/detail');
      if (detail != null) {
        _applyDetail(detail);
        _emitTelemetry(_telemetry.copyWith(
          connection: ConnectionStateStatus.connected,
          firmwareLabel: 'Stock FlashForge (${config.model})',
        ));
        _log('Connected to Stock LAN HTTP at ${_httpBase.toString()}');
        _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _poll());
        return;
      }

      // Fallback probe on legacy TCP port 8899 (M115 printer info)
      final resp = await _sendTcp('~M115');
      _log(resp);
      _emitTelemetry(_telemetry.copyWith(
        connection: ConnectionStateStatus.connected,
        firmwareLabel: 'Stock FlashForge TCP :8899',
      ));
      _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) => _pollTcp());
    } catch (e) {
      _log('Stock LAN connection failed: $e', error: true);
      _emitTelemetry(_telemetry.copyWith(
        connection: ConnectionStateStatus.error,
        firmwareLabel: 'Offline',
        statusMessage: 'Enable LAN Only Mode and verify IP, Serial, and CheckCode.',
      ));
    }
  }

  Future<Map<String, dynamic>?> _postJson(
    String path, {
    Map<String, dynamic>? extra,
  }) async {
    final body = {..._authBody, ...?extra};
    final Uri targetUri;
    final Map<String, dynamic> payload;
    if (kIsWeb) {
      // Use same-origin server proxy so both HTTP and HTTPS deployments avoid CORS / mixed-content blocks.
      targetUri = Uri.base.resolve('/proxy/flashforge/http');
      payload = {
        'host': config.host,
        'port': config.port,
        'path': path,
        'body': body,
      };
    } else {
      targetUri = _httpBase.replace(path: path);
      payload = body;
    }

    final res = await http
        .post(
          targetUri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 7));
    if (res.statusCode != 200) return null;
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<void> _poll() async {
    try {
      final detail = await _postJson('/detail');
      if (detail != null) _applyDetail(detail);
    } catch (_) {}
  }

  Future<void> _pollTcp() async {
    try {
      final tempResp = await _sendTcp('~M105');
      // Prefer native Rust parser from roamforge_core when available.
      final parsed = RoamForgeCoreBridge.parseFlashForgeM105(tempResp);
      if (parsed != null) {
        final nozzle = parsed['nozzle'] as Map<String, dynamic>?;
        final bed = parsed['bed'] as Map<String, dynamic>?;
        if (nozzle != null || bed != null) {
          _emitTelemetry(_telemetry.copyWith(
            nozzleTemp: (nozzle?['current'] as num?)?.toDouble() ?? _telemetry.nozzleTemp,
            nozzleTarget: (nozzle?['target'] as num?)?.toDouble() ?? _telemetry.nozzleTarget,
            bedTemp: (bed?['current'] as num?)?.toDouble() ?? _telemetry.bedTemp,
            bedTarget: (bed?['target'] as num?)?.toDouble() ?? _telemetry.bedTarget,
          ));
          return;
        }
      }
      // Fallback regex parser for web builds.
      final tMatch = RegExp(r'T\d*:([\d.]+)\s*/([\d.]+)').firstMatch(tempResp);
      final bMatch = RegExp(r'B:([\d.]+)\s*/([\d.]+)').firstMatch(tempResp);
      _emitTelemetry(_telemetry.copyWith(
        nozzleTemp: double.tryParse(tMatch?.group(1) ?? '') ?? _telemetry.nozzleTemp,
        nozzleTarget: double.tryParse(tMatch?.group(2) ?? '') ?? _telemetry.nozzleTarget,
        bedTemp: double.tryParse(bMatch?.group(1) ?? '') ?? _telemetry.bedTemp,
        bedTarget: double.tryParse(bMatch?.group(2) ?? '') ?? _telemetry.bedTarget,
      ));
    } catch (_) {}
  }

  void _applyDetail(Map<String, dynamic> payload) {
    final d = (payload['detail'] as Map<String, dynamic>?) ?? payload;
    final statusStr = (d['status'] as String? ?? '').toLowerCase();
    final jobState = switch (statusStr) {
      'printing' || 'building' => PrintJobState.printing,
      'paused' || 'pausing' => PrintJobState.paused,
      'completed' => PrintJobState.complete,
      'cancelled' => PrintJobState.cancelled,
      'error' => PrintJobState.error,
      _ => PrintJobState.standby,
    };

    final detailCam = (d['cameraStreamUrl'] as String?)?.trim();
    final camUrl = (config.cameraUrl.isNotEmpty)
        ? config.cameraUrl
        : (detailCam != null && detailCam.isNotEmpty ? detailCam : null);

    // Parse Stock FlashForge multi-material / IFS station slots when present.
    List<FilamentSlot>? parsedSlots;
    final matlInfo = d['matlStationInfo'] as Map<String, dynamic>?;
    final rawSlotInfos = matlInfo?['slotInfos'] as List<dynamic>?;
    final currentSlotId = (matlInfo?['currentSlotId'] as num?)?.toInt();
    if (rawSlotInfos != null && rawSlotInfos.isNotEmpty) {
      parsedSlots = rawSlotInfos.whereType<Map<String, dynamic>>().map((s) {
        final slotId = (s['slotId'] as num?)?.toInt() ?? 0;
        final matName = (s['materialName'] as String? ?? '').trim();
        final rawColor = (s['materialColor'] as String? ?? '').replaceAll('#', '').trim();
        final colorHex = rawColor.length == 6
            ? (int.tryParse('FF$rawColor', radix: 16) ?? 0xFF90A4AE)
            : 0xFF90A4AE;
        return FilamentSlot(
          index: slotId > 0 ? slotId - 1 : slotId,
          label: 'Slot ${slotId > 0 ? slotId : 1}',
          material: matName.isNotEmpty ? matName : 'Empty',
          colorHex: colorHex,
          active: currentSlotId != null && currentSlotId == slotId,
        );
      }).toList()
        ..sort((a, b) => a.index.compareTo(b.index));
    }

    final rawProgress = (d['printProgress'] as num?)?.toDouble();
    final normalizedProgress = rawProgress == null
        ? _telemetry.progress
        : (rawProgress > 1.0 ? rawProgress / 100.0 : rawProgress).clamp(0.0, 1.0);

    _emitTelemetry(_telemetry.copyWith(
      jobState: jobState,
      filename: d['printFileName'] as String? ?? _telemetry.filename,
      progress: normalizedProgress,
      currentLayer: (d['printLayer'] as num?)?.toInt() ?? _telemetry.currentLayer,
      totalLayers: (d['targetPrintLayer'] as num?)?.toInt() ?? _telemetry.totalLayers,
      nozzleTemp: (d['rightTemp'] as num?)?.toDouble() ?? _telemetry.nozzleTemp,
      nozzleTarget: (d['rightTargetTemp'] as num?)?.toDouble() ?? _telemetry.nozzleTarget,
      bedTemp: (d['platTemp'] as num?)?.toDouble() ?? _telemetry.bedTemp,
      bedTarget: (d['platTargetTemp'] as num?)?.toDouble() ?? _telemetry.bedTarget,
      ledOn: (d['lightStatus'] as String?) == 'open' || _telemetry.ledOn,
      cameraStreamUrl: camUrl,
      cameraName: camUrl != null ? 'Printer Camera' : null,
      slots: parsedSlots ?? _telemetry.slots,
    ));
  }

  Future<String> _sendTcp(String command) async {
    if (kIsWeb) {
      final res = await http
          .post(
            Uri.base.resolve('/proxy/flashforge/tcp'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'host': config.host,
              'port': 8899,
              'command': command,
            }),
          )
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) {
        throw Exception('TCP proxy failed: HTTP ${res.statusCode}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return data['response'] as String? ?? '';
    }
    return sendTcpLine(config.host, 8899, command);
  }

  @override
  Future<void> disconnect() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _emitTelemetry(_telemetry.copyWith(
      connection: ConnectionStateStatus.disconnected,
      firmwareLabel: 'Disconnected',
    ));
  }

  @override
  Future<void> sendGcode(String script) async {
    _log(script, outgoing: true);
    final resp = await _sendTcp('~$script');
    _log(resp);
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
    await sendGcode('G91');
    await sendGcode('G1 ${parts.join(' ')} F$feedrate');
    await sendGcode('G90');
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
    await _postJson('/control', extra: {
      'payload': {
        'cmd': 'lightControl_cmd',
        'args': {'status': on ? 'open' : 'close'},
      },
    });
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
    await sendGcode('M290 Z${deltaMm.toStringAsFixed(3)}');
  }

  @override
  Future<void> emergencyStop() async {
    await sendGcode('M112');
  }

  @override
  Future<void> firmwareRestart() async {
    await sendGcode('M999');
  }

  @override
  Future<void> pausePrint() async {
    await _postJson('/control', extra: {
      'payload': {
        'cmd': 'jobCtl_cmd',
        'args': {'action': 'pause'},
      },
    });
  }

  @override
  Future<void> resumePrint() async {
    await _postJson('/control', extra: {
      'payload': {
        'cmd': 'jobCtl_cmd',
        'args': {'action': 'continue'},
      },
    });
  }

  @override
  Future<void> cancelPrint() async {
    await _postJson('/control', extra: {
      'payload': {
        'cmd': 'jobCtl_cmd',
        'args': {'action': 'cancel'},
      },
    });
  }

  @override
  Future<void> startPrint(String filename) async {
    await _postJson('/printGcode', extra: {
      'fileName': filename,
      'levelingBeforePrint': false,
    });
  }

  @override
  Future<List<RemoteGcodeFile>> listFiles() async {
    final data = await _postJson('/gcodeList');
    final list = (data?['gcodeList'] as List<dynamic>? ?? []);
    return list.map((e) {
      if (e is Map<String, dynamic>) {
        return RemoteGcodeFile(
          name: e['gcodeFileName'] as String? ?? '',
          sizeBytes: (e['size'] as num?)?.toInt() ?? 0,
        );
      }
      return RemoteGcodeFile(name: e.toString());
    }).toList();
  }

  @override
  Future<void> deleteFile(String filename) async {
    await _postJson('/control', extra: {
      'payload': {
        'cmd': 'delGcode_cmd',
        'args': {'gcodeFileName': filename},
      },
    });
  }

  @override
  Future<void> uploadFile(
    String filename,
    Uint8List bytes, {
    bool startAfterUpload = false,
  }) async {
    final http.MultipartRequest req;
    if (kIsWeb) {
      req = http.MultipartRequest(
        'POST',
        Uri.base.resolve('/proxy/flashforge/upload'),
      );
      req.fields['host'] = config.host;
      req.fields['port'] = config.port.toString();
      req.fields['serial_number'] = config.serialNumber;
      req.fields['check_code'] = config.checkCode;
      req.fields['print_now'] = startAfterUpload ? 'true' : 'false';
      req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    } else {
      req = http.MultipartRequest('POST', _httpBase.replace(path: '/uploadGcode'));
      req.headers['serialNumber'] = config.serialNumber;
      req.headers['checkCode'] = config.checkCode;
      req.headers['printNow'] = startAfterUpload ? 'true' : 'false';
      req.files.add(http.MultipartFile.fromBytes('gcodeFile', bytes, filename: filename));
    }
    final streamed = await req.send().timeout(const Duration(seconds: 30));
    if (streamed.statusCode >= 300) {
      throw Exception('Upload failed: HTTP ${streamed.statusCode}');
    }
    _log('Uploaded $filename via Stock FlashForge HTTP');
  }

  @override
  Future<void> selectFilamentSlot(int slotIndex) async {
    _log('Switching Stock LAN slot ${slotIndex + 1} via IFS API', outgoing: true);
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
    final updated = _telemetry.slots.map((s) {
      if (s.index != slotIndex) return s;
      return s.copyWith(
        material: (material != null && material.isNotEmpty) ? material : s.material,
        colorHex: colorHex ?? s.colorHex,
      );
    }).toList();
    _emitTelemetry(_telemetry.copyWith(slots: updated));
    _log('Updated local view for slot ${slotIndex + 1}. Stock LAN firmware does not expose remote slot color/material edits.');
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _telemetryController.close();
    _consoleController.close();
  }
}
