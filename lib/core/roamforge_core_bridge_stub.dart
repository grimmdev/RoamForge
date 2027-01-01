import 'dart:typed_data';

/// Web/stub fallback when native `roamforge_core` shared library is unavailable.
class RoamForgeCoreBridge {
  static bool get isAvailable => false;
  static String? version() => null;
  static Map<String, dynamic>? inspectStl(Uint8List bytes) => null;
  static Map<String, dynamic>? analyzeGcode(String gcode) => null;
  static List<Map<String, dynamic>>? mcpTools() => null;
  static Map<String, dynamic>? parseFlashForgeM105(String reply) => null;
  static double? parseFlashForgeM27(String reply) => null;
  static Map<String, dynamic>? pqGenerateKeypair() => null;
  static Map<String, dynamic>? pqEncrypt(
    Map<String, dynamic> pubkey,
    Uint8List plaintext,
  ) =>
      null;
  static Uint8List? pqDecrypt(
    Map<String, dynamic> keypair,
    Map<String, dynamic> envelope,
  ) =>
      null;
  static Map<String, dynamic>? buildOrcaProfiles(
    Map<String, dynamic> options,
  ) =>
      null;
  static Map<String, dynamic>? parseStlFull(Uint8List bytes) => null;
  static Map<String, dynamic>? parseGcodeFull(String gcode) => null;
}

/// Web/stub fallback for stateful Rust `RoamForgeRuntime`.
class RoamForgeRuntimeHandle {
  bool get isAvailable => false;
  Map<String, dynamic>? snapshot() => null;
  Map<String, dynamic>? dispatch(String action, [Map<String, dynamic>? payload]) => null;
  void dispose() {}
}
