import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';

typedef _RfSliceStlNative = Int32 Function(
  Pointer<Utf8> stlPath,
  Pointer<Utf8> outGcodePath,
  Pointer<Pointer<Utf8>> configJsonPaths,
  Int32 configCount,
  Double plateWidth,
  Double plateDepth,
  Pointer<Utf8> resourcesDir,
  Pointer<Utf8> errBuf,
  Int32 errBufLen,
);
typedef _RfSliceStlDart = int Function(
  Pointer<Utf8> stlPath,
  Pointer<Utf8> outGcodePath,
  Pointer<Pointer<Utf8>> configJsonPaths,
  int configCount,
  double plateWidth,
  double plateDepth,
  Pointer<Utf8> resourcesDir,
  Pointer<Utf8> errBuf,
  int errBufLen,
);

/// In-process headless OrcaSlicer (`libslic3r`) C FFI bridge.
/// Runs inside a background isolate so the Flutter UI stays responsive.
class NativeSlicer {
  static String? _cachedLibPath;
  static bool? _available;

  static String? _resolveLibraryPath() {
    if (_cachedLibPath != null) return _cachedLibPath;
    if (Platform.isAndroid) {
      // Android linker resolves libraries bundled in jniLibs/<abi>/ by soname.
      _cachedLibPath = 'libroamforge_slicer.so';
      return _cachedLibPath;
    }
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidate = '$exeDir${Platform.pathSeparator}roamforge_slicer.dll';
      if (File(candidate).existsSync()) {
        _cachedLibPath = candidate;
        return candidate;
      }
      return null;
    }
    if (Platform.isLinux) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidates = [
        '$exeDir${Platform.pathSeparator}lib${Platform.pathSeparator}libroamforge_slicer.so',
        '$exeDir${Platform.pathSeparator}libroamforge_slicer.so',
      ];
      for (final c in candidates) {
        if (File(c).existsSync()) {
          _cachedLibPath = c;
          return c;
        }
      }
      return null;
    }
    if (Platform.isMacOS) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final candidate = '$exeDir${Platform.pathSeparator}libroamforge_slicer.dylib';
      if (File(candidate).existsSync()) {
        _cachedLibPath = candidate;
        return candidate;
      }
      return null;
    }
    if (Platform.isIOS) {
      _cachedLibPath = '__process__';
      return _cachedLibPath;
    }
    return null;
  }

  /// True if the native headless `libslic3r` library can be loaded.
  static bool isAvailable() {
    if (_available != null) return _available!;
    final path = _resolveLibraryPath();
    if (path == null) {
      _available = false;
      return false;
    }
    try {
      final lib = path == '__process__'
          ? DynamicLibrary.process()
          : DynamicLibrary.open(path);
      lib.lookup<NativeFunction<_RfSliceStlNative>>('rf_slice_stl');
      _available = true;
    } catch (_) {
      _available = false;
    }
    return _available!;
  }

  /// Slices [modelBytes] directly in-process via `libslic3r` inside a background isolate.
  static Future<Uint8List> sliceStl({
    required String filename,
    required Uint8List modelBytes,
    required Map<String, dynamic> machineJson,
    required Map<String, dynamic> processJson,
    required Map<String, dynamic> filamentJson,
    double plateWidth = 220.0,
    double plateDepth = 220.0,
    String resourcesDir = '',
  }) async {
    final libPath = _resolveLibraryPath();
    if (libPath == null) {
      throw StateError('Native headless slicer library not found on this platform.');
    }

    final tmp = await getTemporaryDirectory();
    final jobDir = Directory(
      '${tmp.path}${Platform.pathSeparator}rf_native_${DateTime.now().millisecondsSinceEpoch}',
    );
    await jobDir.create(recursive: true);

    try {
      final stlFile = File('${jobDir.path}${Platform.pathSeparator}$filename');
      final outFile = File('${jobDir.path}${Platform.pathSeparator}output.gcode');
      final machineFile = File('${jobDir.path}${Platform.pathSeparator}machine.json');
      final processFile = File('${jobDir.path}${Platform.pathSeparator}process.json');
      final filamentFile = File('${jobDir.path}${Platform.pathSeparator}filament.json');

      await stlFile.writeAsBytes(modelBytes);
      await machineFile.writeAsString(jsonEncode(machineJson));
      await processFile.writeAsString(jsonEncode(processJson));
      await filamentFile.writeAsString(jsonEncode(filamentJson));

      final stlPath = stlFile.path;
      final outPath = outFile.path;
      final cfgPaths = [machineFile.path, processFile.path, filamentFile.path];

      final errorMsg = await Isolate.run<String?>(() {
        final lib = libPath == '__process__'
            ? DynamicLibrary.process()
            : DynamicLibrary.open(libPath);
        final fn = lib.lookupFunction<_RfSliceStlNative, _RfSliceStlDart>('rf_slice_stl');

        final stlPtr = stlPath.toNativeUtf8();
        final outPtr = outPath.toNativeUtf8();
        final resPtr = resourcesDir.toNativeUtf8();
        const errLen = 2048;
        final errPtr = calloc<Uint8>(errLen).cast<Utf8>();
        final cfgArr = calloc<Pointer<Utf8>>(cfgPaths.length);
        final cfgPtrs = <Pointer<Utf8>>[];
        try {
          for (var i = 0; i < cfgPaths.length; i++) {
            final p = cfgPaths[i].toNativeUtf8();
            cfgPtrs.add(p);
            cfgArr[i] = p;
          }
          final rc = fn(
            stlPtr,
            outPtr,
            cfgArr,
            cfgPaths.length,
            plateWidth,
            plateDepth,
            resPtr,
            errPtr,
            errLen,
          );
          if (rc != 0) {
            final msg = errPtr.toDartString();
            return msg.isEmpty ? 'Native slicer failed with code $rc' : msg;
          }
          return null;
        } finally {
          for (final p in cfgPtrs) {
            calloc.free(p);
          }
          calloc.free(cfgArr);
          calloc.free(errPtr);
          calloc.free(resPtr);
          calloc.free(outPtr);
          calloc.free(stlPtr);
        }
      });

      if (errorMsg != null) {
        throw Exception(errorMsg);
      }
      if (!await outFile.exists()) {
        throw Exception('Native slicer returned success but produced no G-code file.');
      }
      return await outFile.readAsBytes();
    } finally {
      try {
        await jobDir.delete(recursive: true);
      } catch (_) {}
    }
  }
}
