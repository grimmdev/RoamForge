import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'slicer_service.dart';

@JS('RoamForgeWasmSlicer')
external _WasmSlicerJs? get _wasmSlicer;

extension type _WasmSlicerJs(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> isAvailable();
  external JSPromise<JSObject> sliceStl(
    JSString reqJson,
    JSUint8Array stlBytes,
  );
}

extension type _SliceResponseJs(JSObject _) implements JSObject {
  external JSString? get gcode;
}

Future<SliceResult> sliceLocally({
  required String filename,
  required Uint8List modelBytes,
  required SliceJobOptions options,
  String? orcaExecutablePath,
  void Function(String line)? onLog,
}) async {
  final bridge = _wasmSlicer;
  if (bridge == null) {
    throw StateError(
      'Wasm slicer bridge not loaded. Configure a RoamForge Server URL under Slice Settings.',
    );
  }
  final ok = (await bridge.isAvailable().toDart).toDart;
  if (!ok) {
    throw StateError(
      'Offline Wasm slicer runtime (./engine/manifest.json) is not hosted on this origin. Configure a RoamForge Server URL under Slice Settings.',
    );
  }
  onLog?.call('Slicing locally in WebAssembly (engine-st.wasm)...');
  final req = jsonEncode({
    'filename': filename,
    'machine': options.toMachineProfileJson(),
    'process': options.toProcessProfileJson(),
    'filament': options.toFilamentProfileJson(),
  });
  final raw = await bridge
      .sliceStl(req.toJS, modelBytes.toJS)
      .toDart;
  final resp = _SliceResponseJs(raw);
  final gcode = resp.gcode?.toDart ?? '';
  if (gcode.isEmpty) {
    throw StateError('Wasm slicer returned empty G-code output.');
  }
  return SliceResult(
    gcodeFilename: '${filename.replaceAll(RegExp(r'\.[^.]+$'), '')}.gcode',
    gcodeBytes: Uint8List.fromList(utf8.encode(gcode)),
    engineLog: 'Sliced in browser with OrcaSlicer engine-st.wasm',
  );
}
