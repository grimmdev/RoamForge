import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'gcode_parser.dart';

typedef _RfAsyncNewC = ffi.Pointer<ffi.Void> Function(
  ffi.Uint32 width,
  ffi.Uint32 height,
);
typedef _RfAsyncNewDart = ffi.Pointer<ffi.Void> Function(int width, int height);

typedef _RfAsyncFreeC = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _RfAsyncFreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

typedef _RfAsyncSetCamC = ffi.Void Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Float yaw,
  ffi.Float pitch,
  ffi.Float zoom,
  ffi.Uint32 width,
  ffi.Uint32 height,
);
typedef _RfAsyncSetCamDart = void Function(
  ffi.Pointer<ffi.Void> ptr,
  double yaw,
  double pitch,
  double zoom,
  int width,
  int height,
);

typedef _RfAsyncSetModeC = ffi.Void Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Uint32 mode,
  ffi.Uint32 maxLayer,
);
typedef _RfAsyncSetModeDart = void Function(
  ffi.Pointer<ffi.Void> ptr,
  int mode,
  int maxLayer,
);

typedef _RfAsyncSetColorsC = ffi.Void Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Float br,
  ffi.Float bg,
  ffi.Float bb,
  ffi.Float ba,
  ffi.Float cr,
  ffi.Float cg,
  ffi.Float cb,
  ffi.Float ca,
);
typedef _RfAsyncSetColorsDart = void Function(
  ffi.Pointer<ffi.Void> ptr,
  double br,
  double bg,
  double bb,
  double ba,
  double cr,
  double cg,
  double cb,
  double ca,
);

typedef _RfAsyncSetXformC = ffi.Void Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Float scale,
  ffi.Float rotZDeg,
);
typedef _RfAsyncSetXformDart = void Function(
  ffi.Pointer<ffi.Void> ptr,
  double scale,
  double rotZDeg,
);

typedef _RfAsyncLoadStlC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Uint8> data,
  ffi.IntPtr len,
);
typedef _RfAsyncLoadStlDart = int Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Uint8> data,
  int len,
);

typedef _RfAsyncLoadGcodeC = ffi.Int32 Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Float> verts,
  ffi.IntPtr vertexCount,
  ffi.Pointer<ffi.Uint32> layerEnds,
  ffi.IntPtr layerCount,
);
typedef _RfAsyncLoadGcodeDart = int Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Float> verts,
  int vertexCount,
  ffi.Pointer<ffi.Uint32> layerEnds,
  int layerCount,
);

typedef _RfAsyncSetPlateC = ffi.Void Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Float plateW,
  ffi.Float plateD,
);
typedef _RfAsyncSetPlateDart = void Function(
  ffi.Pointer<ffi.Void> ptr,
  double plateW,
  double plateD,
);

typedef _RfAsyncPollC = ffi.Int64 Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Uint32> outW,
  ffi.Pointer<ffi.Uint32> outH,
  ffi.Pointer<ffi.Uint8> outRgba,
  ffi.IntPtr outCap,
);
typedef _RfAsyncPollDart = int Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Uint32> outW,
  ffi.Pointer<ffi.Uint32> outH,
  ffi.Pointer<ffi.Uint8> outRgba,
  int outCap,
);

typedef _MallocC = ffi.Pointer<ffi.Void> Function(ffi.IntPtr size);
typedef _MallocDart = ffi.Pointer<ffi.Void> Function(int size);
typedef _FreeC = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _FreeDart = void Function(ffi.Pointer<ffi.Void> ptr);

class _NativeAlloc {
  static _MallocDart? _malloc;
  static _FreeDart? _free;
  static bool _loaded = false;

  static void _ensure() {
    if (_loaded) return;
    _loaded = true;
    try {
      final lib = Platform.isWindows
          ? ffi.DynamicLibrary.open('ucrtbase.dll')
          : ffi.DynamicLibrary.process();
      _malloc = lib.lookupFunction<_MallocC, _MallocDart>('malloc');
      _free = lib.lookupFunction<_FreeC, _FreeDart>('free');
    } catch (_) {}
  }

  static ffi.Pointer<T> alloc<T extends ffi.NativeType>(int byteCount) {
    _ensure();
    final m = _malloc;
    if (m == null) return ffi.Pointer.fromAddress(0);
    return m(byteCount).cast<T>();
  }

  static void free(ffi.Pointer<ffi.NativeType> ptr) {
    if (ptr.address == 0) return;
    _ensure();
    _free?.call(ptr.cast<ffi.Void>());
  }
}

/// Non-blocking Rust + wgpu 3D renderer running on a dedicated native worker
/// thread. UI calls enqueue state in < 0.01 ms and never block on GPU waits.
class WgpuRenderer {
  final ffi.DynamicLibrary _lib;
  ffi.Pointer<ffi.Void> _handle;
  ffi.Pointer<ffi.Uint8> _outPtr = ffi.Pointer.fromAddress(0);
  int _outCap = 0;
  final ffi.Pointer<ffi.Uint32> _wPtr;
  final ffi.Pointer<ffi.Uint32> _hPtr;
  Uint8List _rgbaCopy = Uint8List(0);
  bool _decoding = false;

  late final _RfAsyncFreeDart _rfFree;
  late final _RfAsyncSetCamDart _rfSetCamera;
  late final _RfAsyncSetModeDart _rfSetMode;
  late final _RfAsyncSetColorsDart _rfSetColors;
  late final _RfAsyncSetXformDart _rfSetXform;
  late final _RfAsyncLoadStlDart _rfLoadStl;
  late final _RfAsyncLoadGcodeDart _rfLoadGcode;
  late final _RfAsyncSetPlateDart _rfSetPlateSize;
  late final _RfAsyncPollDart _rfPoll;

  WgpuRenderer._(this._lib, this._handle)
      : _wPtr = _NativeAlloc.alloc<ffi.Uint32>(4),
        _hPtr = _NativeAlloc.alloc<ffi.Uint32>(4) {
    _rfFree = _lib.lookupFunction<_RfAsyncFreeC, _RfAsyncFreeDart>('rf_async_free');
    _rfSetCamera =
        _lib.lookupFunction<_RfAsyncSetCamC, _RfAsyncSetCamDart>('rf_async_set_camera');
    _rfSetMode =
        _lib.lookupFunction<_RfAsyncSetModeC, _RfAsyncSetModeDart>('rf_async_set_mode');
    _rfSetColors =
        _lib.lookupFunction<_RfAsyncSetColorsC, _RfAsyncSetColorsDart>('rf_async_set_colors');
    _rfSetXform =
        _lib.lookupFunction<_RfAsyncSetXformC, _RfAsyncSetXformDart>('rf_async_set_xform');
    _rfLoadStl =
        _lib.lookupFunction<_RfAsyncLoadStlC, _RfAsyncLoadStlDart>('rf_async_load_stl');
    _rfLoadGcode =
        _lib.lookupFunction<_RfAsyncLoadGcodeC, _RfAsyncLoadGcodeDart>('rf_async_load_gcode');
    _rfSetPlateSize = _lib.lookupFunction<_RfAsyncSetPlateC, _RfAsyncSetPlateDart>(
      'rf_async_set_plate_size',
    );
    _rfPoll = _lib.lookupFunction<_RfAsyncPollC, _RfAsyncPollDart>('rf_async_poll_frame');
  }

  static bool get isSupported =>
      Platform.isWindows ||
      Platform.isLinux ||
      Platform.isMacOS ||
      Platform.isAndroid;

  static ffi.DynamicLibrary? _tryOpenLibrary() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      if (Platform.isWindows) ...[
        '$exeDir\\roamforge_renderer.dll',
        'native\\roamforge_renderer\\target\\release\\roamforge_renderer.dll',
        'roamforge_renderer.dll',
      ],
      if (Platform.isLinux || Platform.isAndroid) ...[
        '$exeDir/libroamforge_renderer.so',
        'native/roamforge_renderer/target/release/libroamforge_renderer.so',
        'libroamforge_renderer.so',
      ],
      if (Platform.isMacOS) ...[
        '$exeDir/libroamforge_renderer.dylib',
        'native/roamforge_renderer/target/release/libroamforge_renderer.dylib',
        'libroamforge_renderer.dylib',
      ],
    ];
    for (final path in candidates) {
      try {
        return ffi.DynamicLibrary.open(path);
      } catch (_) {}
    }
    return null;
  }

  static WgpuRenderer? tryCreate({int width = 640, int height = 400}) {
    if (!isSupported) return null;
    final lib = _tryOpenLibrary();
    if (lib == null) return null;
    try {
      final rfNew = lib.lookupFunction<_RfAsyncNewC, _RfAsyncNewDart>('rf_async_new');
      final handle = rfNew(width.clamp(1, 4096), height.clamp(1, 4096));
      if (handle.address == 0) return null;
      return WgpuRenderer._(lib, handle);
    } catch (_) {
      return null;
    }
  }

  void _ensureOutCap(int needed) {
    if (_outCap >= needed) return;
    _NativeAlloc.free(_outPtr);
    _outPtr = _NativeAlloc.alloc<ffi.Uint8>(needed);
    _outCap = _outPtr.address == 0 ? 0 : needed;
  }

  int loadStlBinary(Uint8List stlBytes) {
    if (_handle.address == 0 || stlBytes.isEmpty) return -1;
    final ptr = _NativeAlloc.alloc<ffi.Uint8>(stlBytes.length);
    if (ptr.address == 0) return -1;
    try {
      ptr.asTypedList(stlBytes.length).setAll(0, stlBytes);
      return _rfLoadStl(_handle, ptr, stlBytes.length);
    } finally {
      _NativeAlloc.free(ptr);
    }
  }

  int loadGcode(
    GcodeToolpath toolpath, {
    required ui.Color extrudeColor,
    required ui.Color travelColor,
    required bool showTravel,
  }) {
    if (_handle.address == 0) return -1;
    final cx = (toolpath.min.x + toolpath.max.x) * 0.5;
    final cy = (toolpath.min.y + toolpath.max.y) * 0.5;
    final layers = toolpath.layers;

    var segCount = 0;
    for (final l in layers) {
      for (final s in l.segments) {
        if (s.isExtruding || showTravel) segCount++;
      }
    }
    if (segCount == 0) {
      return _rfLoadGcode(_handle, ffi.Pointer.fromAddress(0), 0, ffi.Pointer.fromAddress(0), 0);
    }

    final vertCount = segCount * 2;
    final vPtr = _NativeAlloc.alloc<ffi.Float>(vertCount * 7 * 4);
    final ePtr = _NativeAlloc.alloc<ffi.Uint32>(layers.length * 4);
    if (vPtr.address == 0 || ePtr.address == 0) {
      _NativeAlloc.free(vPtr);
      _NativeAlloc.free(ePtr);
      return -1;
    }

    try {
      final vBuf = vPtr.asTypedList(vertCount * 7);
      final eBuf = ePtr.asTypedList(layers.length);
      final er = extrudeColor.r, eg = extrudeColor.g, eb = extrudeColor.b;
      final tr = travelColor.r, tg = travelColor.g, tb = travelColor.b, ta = travelColor.a;
      final layerDenom = layers.length > 1 ? (layers.length - 1).toDouble() : 1.0;
      var vi = 0;
      for (var li = 0; li < layers.length; li++) {
        // Subtle vertical gradient + alternating layer band so stacked layers read clearly.
        final zFrac = li / layerDenom;
        final band = (li & 1) == 0 ? 1.0 : 0.90;
        final baseShade = (0.58 + zFrac * 0.30) * band;
        final segs = layers[li].segments;
        for (var si = 0; si < segs.length; si++) {
          final s = segs[si];
          if (!s.isExtruding && !showTravel) continue;
          double r, g, b, a;
          if (s.isExtruding) {
            final dx = s.end.x - s.start.x;
            final dy = s.end.y - s.start.y;
            final lenSq = dx * dx + dy * dy;
            var dirShade = 1.0;
            if (lenSq > 1e-6) {
              // Cheap perpendicular pseudo-normal shaded against a fixed diagonal key light.
              final inv = 1.0 / math.sqrt(lenSq);
              final nx = -dy * inv;
              final ny = dx * inv;
              final dot = (nx * -0.55 + ny * 0.835).abs();
              dirShade = 0.72 + dot * 0.40;
            }
            final shade = (baseShade * dirShade).clamp(0.32, 1.08);
            r = (er * shade).clamp(0.0, 1.0);
            g = (eg * shade).clamp(0.0, 1.0);
            b = (eb * shade).clamp(0.0, 1.0);
            a = 1.0;
          } else {
            r = tr;
            g = tg;
            b = tb;
            a = ta.clamp(0.0, 0.85);
          }
          final o = vi * 7;
          vBuf[o] = s.start.x - cx;
          vBuf[o + 1] = s.start.y - cy;
          vBuf[o + 2] = s.start.z;
          vBuf[o + 3] = r;
          vBuf[o + 4] = g;
          vBuf[o + 5] = b;
          vBuf[o + 6] = a;
          final o2 = (vi + 1) * 7;
          vBuf[o2] = s.end.x - cx;
          vBuf[o2 + 1] = s.end.y - cy;
          vBuf[o2 + 2] = s.end.z;
          vBuf[o2 + 3] = r;
          vBuf[o2 + 4] = g;
          vBuf[o2 + 5] = b;
          vBuf[o2 + 6] = a;
          vi += 2;
        }
        eBuf[li] = vi;
      }
      return _rfLoadGcode(_handle, vPtr, vi, ePtr, layers.length);
    } finally {
      _NativeAlloc.free(vPtr);
      _NativeAlloc.free(ePtr);
    }
  }

  void setPlateSize(double width, double depth) {
    if (_handle.address == 0) return;
    _rfSetPlateSize(_handle, width, depth);
  }

  void setColors({required ui.Color base, required ui.Color clear}) {
    if (_handle.address == 0) return;
    _rfSetColors(_handle, base.r, base.g, base.b, base.a, clear.r, clear.g, clear.b, clear.a);
  }

  void setMeshTransform(double scale, double rotZDeg) {
    if (_handle.address == 0) return;
    _rfSetXform(_handle, scale, rotZDeg);
  }

  void setCamera({
    required double yaw,
    required double pitch,
    required double zoom,
    required int width,
    required int height,
  }) {
    if (_handle.address == 0) return;
    final w = width.clamp(1, 4096);
    final h = height.clamp(1, 4096);
    _ensureOutCap(w * h * 4);
    _rfSetCamera(_handle, yaw, pitch, zoom, w, h);
  }

  void setViewMode({required int mode, required int maxVisibleLayer}) {
    if (_handle.address == 0) return;
    _rfSetMode(_handle, mode, maxVisibleLayer);
  }

  /// Non-blocking poll for the latest completed frame from the Rust GPU worker.
  Future<ui.Image?> pollFrame() async {
    if (_handle.address == 0 || _decoding || _outPtr.address == 0) return null;
    final rc = _rfPoll(_handle, _wPtr, _hPtr, _outPtr, _outCap);
    if (rc == -1) {
      final w = _wPtr.value;
      final h = _hPtr.value;
      if (w > 0 && h > 0) {
        _ensureOutCap(w * h * 4);
      }
      return null;
    }
    if (rc <= 0) return null;
    final w = _wPtr.value;
    final h = _hPtr.value;
    final needed = w * h * 4;
    if (w == 0 || h == 0 || needed > _outCap) return null;

    if (_rgbaCopy.length != needed) {
      _rgbaCopy = Uint8List(needed);
    }
    _rgbaCopy.setAll(0, _outPtr.asTypedList(needed));
    _decoding = true;
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      _rgbaCopy,
      w,
      h,
      ui.PixelFormat.rgba8888,
      (img) {
        _decoding = false;
        completer.complete(img);
      },
    );
    return completer.future;
  }

  void dispose() {
    if (_handle.address != 0) {
      _rfFree(_handle);
      _handle = ffi.Pointer.fromAddress(0);
    }
    _NativeAlloc.free(_outPtr);
    _outPtr = ffi.Pointer.fromAddress(0);
    _outCap = 0;
    _NativeAlloc.free(_wPtr);
    _NativeAlloc.free(_hPtr);
  }
}
