import 'dart:async';
import 'dart:typed_data';

import '../core/models/printer_models.dart';

/// Unified control interface for both Moonraker/Klipper (Z-Mod)
/// and Stock FlashForge LAN firmware (AD5M / 5M Pro / AD5X).
abstract class PrinterDriver {
  PrinterConfig get config;

  /// Capability flags so the UI adapts gracefully between Z-Mod and Stock.
  bool get supportsMacros;
  bool get supportsConsole;
  bool get supportsIfs;
  bool get supportsFileUpload;

  Stream<PrinterTelemetry> get telemetryStream;
  Stream<ConsoleEntry> get consoleStream;
  PrinterTelemetry get currentTelemetry;

  Future<void> connect();
  Future<void> disconnect();

  Future<void> sendGcode(String script);
  Future<void> homeAxes({bool x = true, bool y = true, bool z = true});
  Future<void> jog({double dx = 0, double dy = 0, double dz = 0, int feedrate = 6000});

  Future<void> setNozzleTemp(double target);
  Future<void> setBedTemp(double target);
  Future<void> setPartFan(double speed0to1);
  Future<void> setLed(bool on);

  /// Remote display / tuning controls (mirrors GuppyScreen / Fluidd panel).
  Future<void> setSpeedFactor(int percent);
  Future<void> setFlowFactor(int percent);
  Future<void> adjustZOffset(double deltaMm);
  Future<void> emergencyStop();
  Future<void> firmwareRestart();

  Future<void> pausePrint();
  Future<void> resumePrint();
  Future<void> cancelPrint();
  Future<void> startPrint(String filename);

  Future<List<RemoteGcodeFile>> listFiles();
  Future<void> deleteFile(String filename);
  Future<void> uploadFile(String filename, Uint8List bytes, {bool startAfterUpload = false});

  Future<void> selectFilamentSlot(int slotIndex);
  Future<void> updateFilamentSlot({
    required int slotIndex,
    String? material,
    int? colorHex,
  });

  void dispose();
}
