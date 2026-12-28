import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Web implementation: persists settings via `shared_preferences` without
/// importing `post_quantum_cryptography` (which uses 64-bit integer literals
/// unsupported by dart2js). Native builds use full X-Wing + AES-256-GCM.
class HybridEncryptedStore {
  static const _prefix = 'rf_web_';
  final RootSeedBackend seedBackend;
  SharedPreferences? _prefs;

  HybridEncryptedStore({RootSeedBackend? seedBackend})
      : seedBackend = seedBackend ?? SecureStorageRootSeedBackend();

  bool get isInitialized => _prefs != null;

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> writeString(String key, String value) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.setString('$_prefix$key', value);
  }

  Future<String?> readString(String key) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    return prefs.getString('$_prefix$key');
  }

  Future<void> writeBool(String key, bool value) =>
      writeString(key, value ? '1' : '0');

  Future<bool?> readBool(String key) async {
    final raw = await readString(key);
    if (raw == null) return null;
    return raw == '1';
  }

  Future<void> writeInt(String key, int value) =>
      writeString(key, value.toString());

  Future<int?> readInt(String key) async {
    final raw = await readString(key);
    if (raw == null) return null;
    return int.tryParse(raw);
  }

  Future<void> delete(String key) async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$key');
  }
}
