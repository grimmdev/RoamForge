import 'dart:typed_data';

class NativeSlicer {
  static bool isAvailable() => false;

  static Future<Uint8List> sliceStl({
    required String filename,
    required Uint8List modelBytes,
    required Map<String, dynamic> machineJson,
    required Map<String, dynamic> processJson,
    required Map<String, dynamic> filamentJson,
    double plateWidth = 220.0,
    double plateDepth = 220.0,
    String resourcesDir = '',
  }) {
    throw UnsupportedError('Native headless slicer is not available on web.');
  }
}
