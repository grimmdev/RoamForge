import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Selectable Material icons for saved printers (stored by key, no emojis).
const Map<String, IconData> kPrinterIconOptions = {
  'view_in_ar': Icons.view_in_ar_rounded,
  'print': Icons.print_rounded,
  'precision_manufacturing': Icons.precision_manufacturing_rounded,
  'memory': Icons.memory_rounded,
  'layers': Icons.layers_rounded,
  'widgets': Icons.widgets_rounded,
  'router': Icons.router_rounded,
  'lan': Icons.lan_rounded,
  'build': Icons.build_rounded,
  'local_fire_department': Icons.local_fire_department_rounded,
};

IconData printerIconForKey(String key) =>
    kPrinterIconOptions[key] ?? Icons.view_in_ar_rounded;

/// Selectable Material colors for saved printers.
const List<Color> kPrinterColorOptions = [
  Color(0xFF6750A4), // M3 Purple
  Color(0xFF1E88E5), // Material Blue
  Color(0xFF00897B), // Material Teal
  Color(0xFF43A047), // Material Green
  Color(0xFFFB8C00), // Material Orange
  Color(0xFFE53935), // Material Red
  Color(0xFFD81B60), // Material Pink
  Color(0xFF00ACC1), // Material Cyan
  Color(0xFFFDD835), // Material Yellow
  Color(0xFF546E7A), // Material Blue Grey
];

/// Protocol / firmware backend for a FlashForge printer.
enum PrinterProtocol {
  /// Moonraker / Klipper API (Z-Mod, xblax Klipper Mod, custom Klipper)
  moonraker,

  /// Stock FlashForge LAN API (HTTP :8898 with CheckCode + TCP :8899)
  flashforgeLan,
}

extension PrinterProtocolInfo on PrinterProtocol {
  String get label => switch (this) {
        PrinterProtocol.moonraker => 'Klipper / Moonraker',
        PrinterProtocol.flashforgeLan => 'Stock FlashForge LAN',
      };

  String get shortLabel => switch (this) {
        PrinterProtocol.moonraker => 'Moonraker',
        PrinterProtocol.flashforgeLan => 'Stock LAN',
      };

  int get defaultPort => switch (this) {
        PrinterProtocol.moonraker => 7125,
        PrinterProtocol.flashforgeLan => 8898,
      };
}

/// Persisted printer connection profile.
class PrinterConfig {
  final String id;
  final String name;
  final String model;
  final String host;
  final int port;
  final PrinterProtocol protocol;
  final String serialNumber;
  final String checkCode;
  final String cameraUrl;
  final bool hasIfs;
  final String iconKey;
  final int? colorValue;

  const PrinterConfig({
    required this.id,
    required this.name,
    required this.model,
    required this.host,
    required this.port,
    required this.protocol,
    this.serialNumber = '',
    this.checkCode = '',
    this.cameraUrl = '',
    this.hasIfs = false,
    this.iconKey = 'view_in_ar',
    this.colorValue,
  });

  PrinterConfig copyWith({
    String? id,
    String? name,
    String? model,
    String? host,
    int? port,
    PrinterProtocol? protocol,
    String? serialNumber,
    String? checkCode,
    String? cameraUrl,
    bool? hasIfs,
    String? iconKey,
    int? colorValue,
  }) {
    return PrinterConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      model: model ?? this.model,
      host: host ?? this.host,
      port: port ?? this.port,
      protocol: protocol ?? this.protocol,
      serialNumber: serialNumber ?? this.serialNumber,
      checkCode: checkCode ?? this.checkCode,
      cameraUrl: cameraUrl ?? this.cameraUrl,
      hasIfs: hasIfs ?? this.hasIfs,
      iconKey: iconKey ?? this.iconKey,
      colorValue: colorValue ?? this.colorValue,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'model': model,
        'host': host,
        'port': port,
        'protocol': protocol.name,
        'serialNumber': serialNumber,
        'checkCode': checkCode,
        'cameraUrl': cameraUrl,
        'hasIfs': hasIfs,
        'iconKey': iconKey,
        'colorValue': colorValue,
      };

  factory PrinterConfig.fromJson(Map<String, dynamic> json) => PrinterConfig(
        id: json['id'] as String? ?? 'default',
        name: json['name'] as String? ?? 'FlashForge Printer',
        model: json['model'] as String? ?? '',
        host: json['host'] as String? ?? '',
        port: json['port'] as int? ?? 7125,
        protocol: PrinterProtocol.values.firstWhere(
          (e) => e.name == json['protocol'],
          orElse: () => PrinterProtocol.moonraker,
        ),
        serialNumber: json['serialNumber'] as String? ?? '',
        checkCode: json['checkCode'] as String? ?? '',
        cameraUrl: json['cameraUrl'] as String? ?? '',
        hasIfs: json['hasIfs'] as bool? ?? false,
        iconKey: json['iconKey'] as String? ?? 'view_in_ar',
        colorValue: json['colorValue'] as int?,
      );

  static String encodeList(List<PrinterConfig> printers) =>
      jsonEncode(printers.map((p) => p.toJson()).toList());

  static List<PrinterConfig> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => PrinterConfig.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}

enum ConnectionStateStatus {
  disconnected,
  connecting,
  connected,
  error,
}

enum PrintJobState {
  standby,
  printing,
  paused,
  complete,
  cancelled,
  error,
}

extension PrintJobStateLabel on PrintJobState {
  String get label => switch (this) {
        PrintJobState.standby => 'Ready',
        PrintJobState.printing => 'Printing',
        PrintJobState.paused => 'Paused',
        PrintJobState.complete => 'Complete',
        PrintJobState.cancelled => 'Cancelled',
        PrintJobState.error => 'Error',
      };
}

/// Filament slot state for AD5X IFS / AFC (E0–E3).
class FilamentSlot {
  final int index; // 0..3 -> E0..E3
  final String label;
  final String material;
  final int colorHex;
  final bool loaded;
  final bool active;

  const FilamentSlot({
    required this.index,
    required this.label,
    required this.material,
    required this.colorHex,
    this.loaded = true,
    this.active = false,
  });

  FilamentSlot copyWith({
    String? material,
    int? colorHex,
    bool? loaded,
    bool? active,
  }) =>
      FilamentSlot(
        index: index,
        label: label,
        material: material ?? this.material,
        colorHex: colorHex ?? this.colorHex,
        loaded: loaded ?? this.loaded,
        active: active ?? this.active,
      );
}

/// Live telemetry snapshot from either Moonraker or Stock FlashForge LAN.
class PrinterTelemetry {
  final ConnectionStateStatus connection;
  final String? statusMessage;
  final String firmwareLabel;
  final PrintJobState jobState;
  final String filename;
  final double progress; // 0.0 .. 1.0
  final int printDurationSeconds;
  final int currentLayer;
  final int totalLayers;
  final double nozzleTemp;
  final double nozzleTarget;
  final double bedTemp;
  final double bedTarget;
  final double chamberTemp;
  final double chamberTarget;
  final double partFanSpeed; // 0.0 .. 1.0
  final double auxFanSpeed; // 0.0 .. 1.0
  final bool ledOn;
  final double posX;
  final double posY;
  final double posZ;
  final List<FilamentSlot> slots;
  final List<String> macros;
  final String? cameraStreamUrl;
  final String? cameraName;
  final String? remoteScreenStreamUrl;
  final String? remoteScreenTouchUrl;
  final int remoteScreenWidth;
  final int remoteScreenHeight;
  final String? remoteScreenName;
  final String? jobThumbnailUrl;

  const PrinterTelemetry({
    this.connection = ConnectionStateStatus.disconnected,
    this.statusMessage,
    this.firmwareLabel = 'Disconnected',
    this.jobState = PrintJobState.standby,
    this.filename = '',
    this.progress = 0.0,
    this.printDurationSeconds = 0,
    this.currentLayer = 0,
    this.totalLayers = 0,
    this.nozzleTemp = 0,
    this.nozzleTarget = 0,
    this.bedTemp = 0,
    this.bedTarget = 0,
    this.chamberTemp = 0,
    this.chamberTarget = 0,
    this.partFanSpeed = 0,
    this.auxFanSpeed = 0,
    this.ledOn = false,
    this.posX = 0,
    this.posY = 0,
    this.posZ = 0,
    this.slots = const [],
    this.macros = const [],
    this.cameraStreamUrl,
    this.cameraName,
    this.remoteScreenStreamUrl,
    this.remoteScreenTouchUrl,
    this.remoteScreenWidth = 800,
    this.remoteScreenHeight = 480,
    this.remoteScreenName,
    this.jobThumbnailUrl,
  });

  PrinterTelemetry copyWith({
    ConnectionStateStatus? connection,
    String? statusMessage,
    String? firmwareLabel,
    PrintJobState? jobState,
    String? filename,
    double? progress,
    int? printDurationSeconds,
    int? currentLayer,
    int? totalLayers,
    double? nozzleTemp,
    double? nozzleTarget,
    double? bedTemp,
    double? bedTarget,
    double? chamberTemp,
    double? chamberTarget,
    double? partFanSpeed,
    double? auxFanSpeed,
    bool? ledOn,
    double? posX,
    double? posY,
    double? posZ,
    List<FilamentSlot>? slots,
    List<String>? macros,
    String? cameraStreamUrl,
    String? cameraName,
    String? remoteScreenStreamUrl,
    String? remoteScreenTouchUrl,
    int? remoteScreenWidth,
    int? remoteScreenHeight,
    String? remoteScreenName,
    String? jobThumbnailUrl,
    bool clearJobThumbnail = false,
  }) {
    return PrinterTelemetry(
      connection: connection ?? this.connection,
      statusMessage: statusMessage ?? this.statusMessage,
      firmwareLabel: firmwareLabel ?? this.firmwareLabel,
      jobState: jobState ?? this.jobState,
      filename: filename ?? this.filename,
      progress: progress ?? this.progress,
      printDurationSeconds: printDurationSeconds ?? this.printDurationSeconds,
      currentLayer: currentLayer ?? this.currentLayer,
      totalLayers: totalLayers ?? this.totalLayers,
      nozzleTemp: nozzleTemp ?? this.nozzleTemp,
      nozzleTarget: nozzleTarget ?? this.nozzleTarget,
      bedTemp: bedTemp ?? this.bedTemp,
      bedTarget: bedTarget ?? this.bedTarget,
      chamberTemp: chamberTemp ?? this.chamberTemp,
      chamberTarget: chamberTarget ?? this.chamberTarget,
      partFanSpeed: partFanSpeed ?? this.partFanSpeed,
      auxFanSpeed: auxFanSpeed ?? this.auxFanSpeed,
      ledOn: ledOn ?? this.ledOn,
      posX: posX ?? this.posX,
      posY: posY ?? this.posY,
      posZ: posZ ?? this.posZ,
      slots: slots ?? this.slots,
      macros: macros ?? this.macros,
      cameraStreamUrl: cameraStreamUrl ?? this.cameraStreamUrl,
      cameraName: cameraName ?? this.cameraName,
      remoteScreenStreamUrl: remoteScreenStreamUrl ?? this.remoteScreenStreamUrl,
      remoteScreenTouchUrl: remoteScreenTouchUrl ?? this.remoteScreenTouchUrl,
      remoteScreenWidth: remoteScreenWidth ?? this.remoteScreenWidth,
      remoteScreenHeight: remoteScreenHeight ?? this.remoteScreenHeight,
      remoteScreenName: remoteScreenName ?? this.remoteScreenName,
      jobThumbnailUrl: clearJobThumbnail
          ? null
          : (jobThumbnailUrl ?? this.jobThumbnailUrl),
    );
  }
}

class RemoteGcodeFile {
  final String name;
  final int sizeBytes;
  final DateTime? modified;
  final int? estimatedSeconds;
  final double? filamentGrams;
  final String? thumbnailUrl;

  const RemoteGcodeFile({
    required this.name,
    this.sizeBytes = 0,
    this.modified,
    this.estimatedSeconds,
    this.filamentGrams,
    this.thumbnailUrl,
  });

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String? get formattedDuration {
    final s = estimatedSeconds;
    if (s == null || s <= 0) return null;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    if (h > 0) return '${h}h ${m}m';
    return '${m}m';
  }
}

class ConsoleEntry {
  final DateTime timestamp;
  final String message;
  final bool isOutgoing;
  final bool isError;

  const ConsoleEntry({
    required this.timestamp,
    required this.message,
    this.isOutgoing = false,
    this.isError = false,
  });
}
