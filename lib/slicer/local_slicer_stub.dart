import 'dart:typed_data';

import 'slicer_service.dart';

Future<SliceResult> sliceLocally({
  required String filename,
  required Uint8List modelBytes,
  required SliceJobOptions options,
  String? orcaExecutablePath,
  void Function(String line)? onLog,
}) {
  throw StateError(
    'No remote slicer URL configured. Enter your RoamForge Server URL under Slice Settings > Machine & Profile.',
  );
}
