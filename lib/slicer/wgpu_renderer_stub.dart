import 'dart:typed_data';
import 'dart:ui' as ui;

import 'gcode_parser.dart';

/// Web stub: native wgpu FFI renderer is unavailable in browser builds.
class WgpuRenderer {
  WgpuRenderer._();

  static bool get isSupported => false;

  static WgpuRenderer? tryCreate({int width = 640, int height = 400}) => null;

  int loadStlBinary(Uint8List stlBytes) => -1;

  int loadGcode(
    GcodeToolpath toolpath, {
    required ui.Color extrudeColor,
    required ui.Color travelColor,
    required bool showTravel,
  }) =>
      -1;

  void setPlateSize(double width, double depth) {}

  void setColors({required ui.Color base, required ui.Color clear}) {}

  void setMeshTransform(double scale, double rotZDeg) {}

  void setCamera({
    required double yaw,
    required double pitch,
    required double zoom,
    required int width,
    required int height,
  }) {}

  void setViewMode({required int mode, required int maxVisibleLayer}) {}

  Future<ui.Image?> pollFrame() async => null;

  void dispose() {}
}
