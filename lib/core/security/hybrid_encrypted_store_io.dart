import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:post_quantum_cryptography/post_quantum_cryptography.dart' as pqc;
import 'package:shared_preferences/shared_preferences.dart';

/// Abstraction for storing the 32-byte X-Wing root seed.
/// Uses OS secure storage (Android Keystore / Windows DPAPI / Linux libsecret)
/// in production, and can be swapped with an in-memory store in tests.
abstract class RootSeedBackend {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class SecureStorageRootSeedBackend implements RootSeedBackend {
  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);
}

class InMemoryRootSeedBackend implements RootSeedBackend {
  final Map<String, String> _map = {};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

/// Hybrid Post-Quantum + Classical encrypted key-value store.
///
/// Construction:
/// - **KEM:** X-Wing (`ML-KEM-768` FIPS 203 + `X25519` RFC 7748) via `post_quantum_cryptography`
/// - **AEAD:** `AES-256-GCM` via `cryptography`, binding each ciphertext to its key via AAD
/// - **Root Seed:** 32-byte X-Wing secret seed stored inside OS secure storage
///
/// Note: The pure-Dart `post_quantum_cryptography` library documents that it is
/// not audited / not constant-time. For maximum assurance, pair with OS-level
/// full-disk encryption and hardware-backed keystore storage (enabled here).
class HybridEncryptedStore {
  static const String algorithmLabel = 'X-Wing (ML-KEM-768 + X25519) + AES-256-GCM';
  static const String _rootSeedKey = 'rf_pqc_xwing_root_seed_v1';
  static const String _envelopePrefix = 'rf_enc_v1:';

  final RootSeedBackend _seedBackend;
  final AesGcm _aesGcm = AesGcm.with256bits();

  Uint8List? _secretSeed;
  Uint8List? _publicKey;
  SharedPreferences? _prefs;

  HybridEncryptedStore({RootSeedBackend? seedBackend})
      : _seedBackend = seedBackend ?? SecureStorageRootSeedBackend();

  bool get isInitialized => _secretSeed != null && _publicKey != null;

  /// Initializes the encrypted vault, generating a fresh X-Wing root keypair
  /// on first launch or loading the existing one from OS secure storage.
  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();

    final existingB64 = await _seedBackend.read(_rootSeedKey);
    if (existingB64 != null && existingB64.isNotEmpty) {
      final seed = Uint8List.fromList(base64Decode(existingB64));
      final pair = pqc.mlKem768X25519.keygen(seed);
      _secretSeed = pair.secretKey;
      _publicKey = pair.publicKey;
    } else {
      final pair = pqc.mlKem768X25519.keygen();
      _secretSeed = pair.secretKey;
      _publicKey = pair.publicKey;
      await _seedBackend.write(_rootSeedKey, base64Encode(pair.secretKey));
    }
  }

  String _storageKey(String logicalKey) => '$_envelopePrefix$logicalKey';

  /// Encrypts and writes a UTF-8 string value bound to [key] via AAD.
  Future<void> writeString(String key, String value) async {
    final pk = _publicKey;
    final prefs = _prefs;
    if (pk == null || prefs == null) {
      throw StateError('HybridEncryptedStore.init() must be called before writeString().');
    }

    // 1. Fresh hybrid post-quantum + classical key encapsulation.
    final encap = pqc.mlKem768X25519.encapsulate(pk);
    try {
      final secretKey = SecretKey(encap.sharedSecret);
      final nonce = _aesGcm.newNonce();
      final aad = utf8.encode(key);

      // 2. Authenticated encryption with AES-256-GCM.
      final box = await _aesGcm.encrypt(
        utf8.encode(value),
        secretKey: secretKey,
        nonce: nonce,
        aad: aad,
      );

      final envelope = jsonEncode({
        'v': 1,
        'alg': 'X-Wing+AES-256-GCM',
        'ct': base64Encode(encap.cipherText),
        'n': base64Encode(box.nonce),
        'd': base64Encode(box.cipherText),
        'm': base64Encode(box.mac.bytes),
      });

      await prefs.setString(_storageKey(key), envelope);
      // Remove any legacy plaintext entry for the same key.
      if (prefs.containsKey(key)) {
        await prefs.remove(key);
      }
    } finally {
      pqc.wipe(encap.sharedSecret);
    }
  }

  /// Reads, decapsulates, verifies GCM tag/AAD, and decrypts the string for [key].
  /// Automatically migrates legacy plaintext entries if found.
  Future<String?> readString(String key) async {
    final sk = _secretSeed;
    final prefs = _prefs;
    if (sk == null || prefs == null) {
      throw StateError('HybridEncryptedStore.init() must be called before readString().');
    }

    final rawEnvelope = prefs.getString(_storageKey(key));
    if (rawEnvelope == null) {
      // One-time transparent migration from legacy plaintext SharedPreferences.
      final legacy = prefs.get(key);
      if (legacy != null) {
        final asString = legacy.toString();
        await writeString(key, asString);
        return asString;
      }
      return null;
    }

    final map = jsonDecode(rawEnvelope) as Map<String, dynamic>;
    final kemCt = Uint8List.fromList(base64Decode(map['ct'] as String));
    final nonce = base64Decode(map['n'] as String);
    final cipherText = base64Decode(map['d'] as String);
    final macBytes = base64Decode(map['m'] as String);

    final sharedSecret = pqc.mlKem768X25519.decapsulate(kemCt, sk);
    try {
      final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
      final clear = await _aesGcm.decrypt(
        box,
        secretKey: SecretKey(sharedSecret),
        aad: utf8.encode(key),
      );
      return utf8.decode(clear);
    } finally {
      pqc.wipe(sharedSecret);
    }
  }

  Future<void> writeBool(String key, bool value) => writeString(key, value ? '1' : '0');

  Future<bool?> readBool(String key) async {
    final v = await readString(key);
    if (v == null) return null;
    if (v == '1' || v == 'true') return true;
    if (v == '0' || v == 'false') return false;
    return null;
  }

  Future<void> writeInt(String key, int value) => writeString(key, value.toString());

  Future<int?> readInt(String key) async {
    final v = await readString(key);
    return v == null ? null : int.tryParse(v);
  }

  Future<void> delete(String key) async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.remove(_storageKey(key));
    await prefs.remove(key);
  }
}
