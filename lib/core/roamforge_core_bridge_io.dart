import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _VersionC = ffi.Pointer<Utf8> Function();
typedef _FreeStrC = ffi.Void Function(ffi.Pointer<Utf8> ptr);
typedef _FreeStrDart = void Function(ffi.Pointer<Utf8> ptr);
typedef _BufJsonC = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Uint8> ptr,
  ffi.IntPtr len,
);
typedef _BufJsonDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Uint8> ptr,
  int len,
);
typedef _NoArgJsonC = ffi.Pointer<Utf8> Function();
typedef _BufDoubleC = ffi.Double Function(
  ffi.Pointer<ffi.Uint8> ptr,
  ffi.IntPtr len,
);
typedef _BufDoubleDart = double Function(
  ffi.Pointer<ffi.Uint8> ptr,
  int len,
);
typedef _TwoBufJsonC = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Uint8> a,
  ffi.IntPtr aLen,
  ffi.Pointer<ffi.Uint8> b,
  ffi.IntPtr bLen,
);
typedef _TwoBufJsonDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Uint8> a,
  int aLen,
  ffi.Pointer<ffi.Uint8> b,
  int bLen,
);
typedef _RtNewC = ffi.Pointer<ffi.Void> Function();
typedef _RtFreeC = ffi.Void Function(ffi.Pointer<ffi.Void> ptr);
typedef _RtFreeDart = void Function(ffi.Pointer<ffi.Void> ptr);
typedef _RtSnapC = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void> ptr);
typedef _RtDispatchC = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Uint8> json,
  ffi.IntPtr len,
);
typedef _RtDispatchDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void> ptr,
  ffi.Pointer<ffi.Uint8> json,
  int len,
);

/// Flutter dart:ffi bridge to `native/roamforge_core`.
class RoamForgeCoreBridge {
  static ffi.DynamicLibrary? _lib;
  static bool _loaded = false;

  static ffi.DynamicLibrary? _ensureLoaded() {
    if (_loaded) return _lib;
    _loaded = true;
    if (Platform.isIOS) {
      try {
        _lib = ffi.DynamicLibrary.process();
        return _lib;
      } catch (_) {
        return null;
      }
    }
    final candidates = _libraryCandidates();
    for (final path in candidates) {
      try {
        _lib = ffi.DynamicLibrary.open(path);
        return _lib;
      } catch (_) {}
    }
    return null;
  }

  static List<String> _libraryCandidates() {
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir\\roamforge_core.dll',
        'native\\roamforge_core\\target\\release\\roamforge_core.dll',
        'native\\roamforge_core\\target\\debug\\roamforge_core.dll',
        'roamforge_core.dll',
      ];
    }
    if (Platform.isAndroid) {
      return ['libroamforge_core.so'];
    }
    if (Platform.isLinux) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir/lib/libroamforge_core.so',
        'native/roamforge_core/target/release/libroamforge_core.so',
        'libroamforge_core.so',
      ];
    }
    if (Platform.isMacOS) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      return [
        '$exeDir/libroamforge_core.dylib',
        'native/roamforge_core/target/release/libroamforge_core.dylib',
        'libroamforge_core.dylib',
      ];
    }
    return const [];
  }

  static bool get isAvailable => _ensureLoaded() != null;

  static String? version() {
    final lib = _ensureLoaded();
    if (lib == null) return null;
    try {
      final fn = lib.lookupFunction<_VersionC, _VersionC>('rf_core_version');
      final ptr = fn();
      return ptr == ffi.nullptr ? null : ptr.toDartString();
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? inspectStl(Uint8List bytes) {
    return _callBufJson('rf_core_inspect_stl_json', bytes);
  }

  static Map<String, dynamic>? analyzeGcode(String gcode) {
    final encoded = Uint8List.fromList(utf8.encode(gcode));
    return _callBufJson('rf_core_analyze_gcode_json', encoded);
  }

  static List<Map<String, dynamic>>? mcpTools() {
    final lib = _ensureLoaded();
    if (lib == null) return null;
    try {
      final fn = lib.lookupFunction<_NoArgJsonC, _NoArgJsonC>(
        'rf_core_mcp_tools_json',
      );
      final freeFn = lib.lookupFunction<_FreeStrC, _FreeStrDart>(
        'rf_core_free_string',
      );
      final ptr = fn();
      if (ptr == ffi.nullptr) return null;
      final raw = ptr.toDartString();
      freeFn(ptr);
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return null;
  }

  static Map<String, dynamic>? parseFlashForgeM105(String reply) {
    final encoded = Uint8List.fromList(utf8.encode(reply));
    return _callBufJson('rf_core_ff_parse_m105_json', encoded);
  }

  static double? parseFlashForgeM27(String reply) {
    final lib = _ensureLoaded();
    if (lib == null || reply.isEmpty) return null;
    final bytes = Uint8List.fromList(utf8.encode(reply));
    final nativeBuf = calloc<ffi.Uint8>(bytes.length);
    try {
      nativeBuf.asTypedList(bytes.length).setAll(0, bytes);
      final fn = lib.lookupFunction<_BufDoubleC, _BufDoubleDart>(
        'rf_core_ff_parse_m27_progress',
      );
      final pct = fn(nativeBuf, bytes.length);
      return pct >= 0 ? pct : null;
    } catch (_) {
      return null;
    } finally {
      calloc.free(nativeBuf);
    }
  }

  static Map<String, dynamic>? pqGenerateKeypair() {
    final lib = _ensureLoaded();
    if (lib == null) return null;
    try {
      final fn = lib.lookupFunction<_NoArgJsonC, _NoArgJsonC>(
        'rf_core_pq_generate_keypair_json',
      );
      final freeFn = lib.lookupFunction<_FreeStrC, _FreeStrDart>(
        'rf_core_free_string',
      );
      final ptr = fn();
      if (ptr == ffi.nullptr) return null;
      final raw = ptr.toDartString();
      freeFn(ptr);
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? pqEncrypt(
    Map<String, dynamic> pubkey,
    Uint8List plaintext,
  ) {
    final pkBytes = Uint8List.fromList(utf8.encode(jsonEncode(pubkey)));
    return _callTwoBufJson('rf_core_pq_encrypt_json', pkBytes, plaintext);
  }

  static Uint8List? pqDecrypt(
    Map<String, dynamic> keypair,
    Map<String, dynamic> envelope,
  ) {
    final kpBytes = Uint8List.fromList(utf8.encode(jsonEncode(keypair)));
    final envBytes = Uint8List.fromList(utf8.encode(jsonEncode(envelope)));
    final res = _callTwoBufJson('rf_core_pq_decrypt_json', kpBytes, envBytes);
    final b64 = res?['plaintext_b64'] as String?;
    if (b64 == null) return null;
    return Uint8List.fromList(base64Decode(b64));
  }

  static Map<String, dynamic>? buildOrcaProfiles(
    Map<String, dynamic> options,
  ) {
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(options)));
    return _callBufJson('rf_core_build_orca_profiles_json', bytes);
  }

  static Map<String, dynamic>? parseStlFull(Uint8List bytes) {
    return _callBufJson('rf_core_parse_stl_full_json', bytes);
  }

  static Map<String, dynamic>? parseGcodeFull(String gcode) {
    final bytes = Uint8List.fromList(utf8.encode(gcode));
    return _callBufJson('rf_core_parse_gcode_full_json', bytes);
  }

  static Map<String, dynamic>? _callTwoBufJson(
    String symbol,
    Uint8List a,
    Uint8List b,
  ) {
    final lib = _ensureLoaded();
    if (lib == null || a.isEmpty) return null;
    final aBuf = calloc<ffi.Uint8>(a.length);
    final bBuf = b.isNotEmpty ? calloc<ffi.Uint8>(b.length) : ffi.nullptr;
    try {
      aBuf.asTypedList(a.length).setAll(0, a);
      if (b.isNotEmpty) {
        bBuf.asTypedList(b.length).setAll(0, b);
      }
      final fn = lib.lookupFunction<_TwoBufJsonC, _TwoBufJsonDart>(symbol);
      final freeFn = lib.lookupFunction<_FreeStrC, _FreeStrDart>(
        'rf_core_free_string',
      );
      final ptr = fn(aBuf, a.length, bBuf, b.length);
      if (ptr == ffi.nullptr) return null;
      final raw = ptr.toDartString();
      freeFn(ptr);
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      calloc.free(aBuf);
      if (bBuf != ffi.nullptr) calloc.free(bBuf);
    }
  }

  static Map<String, dynamic>? _callBufJson(String symbol, Uint8List bytes) {
    final lib = _ensureLoaded();
    if (lib == null || bytes.isEmpty) return null;
    final nativeBuf = calloc<ffi.Uint8>(bytes.length);
    try {
      nativeBuf.asTypedList(bytes.length).setAll(0, bytes);
      final fn = lib.lookupFunction<_BufJsonC, _BufJsonDart>(symbol);
      final freeFn = lib.lookupFunction<_FreeStrC, _FreeStrDart>(
        'rf_core_free_string',
      );
      final ptr = fn(nativeBuf, bytes.length);
      if (ptr == ffi.nullptr) return null;
      final raw = ptr.toDartString();
      freeFn(ptr);
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      calloc.free(nativeBuf);
    }
  }
}

/// Stateful handle wrapping Rust `RoamForgeRuntime` over `dart:ffi`.
class RoamForgeRuntimeHandle {
  ffi.Pointer<ffi.Void>? _ptr;

  RoamForgeRuntimeHandle() {
    final lib = RoamForgeCoreBridge._ensureLoaded();
    if (lib != null) {
      try {
        final fn = lib.lookupFunction<_RtNewC, _RtNewC>('rf_core_runtime_new');
        final p = fn();
        if (p != ffi.nullptr) _ptr = p;
      } catch (_) {}
    }
  }

  bool get isAvailable => _ptr != null;

  Map<String, dynamic>? snapshot() {
    final p = _ptr;
    final lib = RoamForgeCoreBridge._ensureLoaded();
    if (p == null || lib == null) return null;
    try {
      final fn = lib.lookupFunction<_RtSnapC, _RtSnapC>('rf_core_runtime_snapshot_json');
      final freeFn = lib.lookupFunction<_FreeStrC, _FreeStrDart>('rf_core_free_string');
      final res = fn(p);
      if (res == ffi.nullptr) return null;
      final raw = res.toDartString();
      freeFn(res);
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? dispatch(String action, [Map<String, dynamic>? payload]) {
    final p = _ptr;
    final lib = RoamForgeCoreBridge._ensureLoaded();
    if (p == null || lib == null) return null;
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode({
      'action': action,
      'payload': payload ?? <String, dynamic>{},
    })));
    final nativeBuf = calloc<ffi.Uint8>(bytes.length);
    try {
      nativeBuf.asTypedList(bytes.length).setAll(0, bytes);
      final fn = lib.lookupFunction<_RtDispatchC, _RtDispatchDart>(
        'rf_core_runtime_dispatch_json',
      );
      final freeFn = lib.lookupFunction<_FreeStrC, _FreeStrDart>('rf_core_free_string');
      final res = fn(p, nativeBuf, bytes.length);
      if (res == ffi.nullptr) return null;
      final raw = res.toDartString();
      freeFn(res);
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      calloc.free(nativeBuf);
    }
  }

  void dispose() {
    final p = _ptr;
    final lib = RoamForgeCoreBridge._ensureLoaded();
    _ptr = null;
    if (p != null && lib != null) {
      try {
        final fn = lib.lookupFunction<_RtFreeC, _RtFreeDart>('rf_core_runtime_free');
        fn(p);
      } catch (_) {}
    }
  }
}
