import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../slicer/android_proot_slicer.dart';
import '../slicer/native_slicer.dart';
import 'security/hybrid_encrypted_store.dart';

enum DependencyId {
  flashforgeProfiles,
  orcaSlicerEngine,
}

enum DependencyStatus {
  unknown,
  checking,
  missing,
  installed,
  detectedExternal,
  updateAvailable,
  downloading,
  extracting,
  notApplicable,
  error,
}

extension DependencyStatusInfo on DependencyStatus {
  String get label => switch (this) {
        DependencyStatus.unknown => 'Pending',
        DependencyStatus.checking => 'Checking…',
        DependencyStatus.missing => 'Not installed',
        DependencyStatus.installed => 'Up to date',
        DependencyStatus.detectedExternal => 'Detected locally',
        DependencyStatus.updateAvailable => 'Update available',
        DependencyStatus.downloading => 'Downloading…',
        DependencyStatus.extracting => 'Extracting…',
        DependencyStatus.notApplicable => 'Remote / Optional',
        DependencyStatus.error => 'Error',
      };

  bool get isReady =>
      this == DependencyStatus.installed ||
      this == DependencyStatus.detectedExternal ||
      this == DependencyStatus.updateAvailable ||
      this == DependencyStatus.notApplicable;
}

class DependencyItem {
  final DependencyId id;
  final String title;
  final String description;
  final DependencyStatus status;
  final String? installedVersion;
  final String? latestVersion;
  final String? installPath;
  final String? downloadUrl;
  final int? expectedBytes;
  final double progress; // 0.0 .. 1.0
  final String? errorMessage;

  const DependencyItem({
    required this.id,
    required this.title,
    required this.description,
    this.status = DependencyStatus.unknown,
    this.installedVersion,
    this.latestVersion,
    this.installPath,
    this.downloadUrl,
    this.expectedBytes,
    this.progress = 0.0,
    this.errorMessage,
  });

  DependencyItem copyWith({
    String? description,
    DependencyStatus? status,
    String? installedVersion,
    String? latestVersion,
    String? installPath,
    String? downloadUrl,
    int? expectedBytes,
    double? progress,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DependencyItem(
      id: id,
      title: title,
      description: description ?? this.description,
      status: status ?? this.status,
      installedVersion: installedVersion ?? this.installedVersion,
      latestVersion: latestVersion ?? this.latestVersion,
      installPath: installPath ?? this.installPath,
      downloadUrl: downloadUrl ?? this.downloadUrl,
      expectedBytes: expectedBytes ?? this.expectedBytes,
      progress: progress ?? this.progress,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages first-run dependency checks, downloads, extraction, and updates.
///
/// - On **Windows / Linux**: checks/downloads **OrcaSlicer CLI** (from GitHub
///   Releases) and **FlashForge JSON profiles** (or detects an existing local
///   Orca-Flashforge / OrcaSlicer install).
/// - On **Android**: syncs FlashForge JSON profiles locally and flags the
///   desktop slicer engine as optional/remote.
class DependencyManager extends ChangeNotifier {
  static const _kFirstRunDoneKey = 'rf_first_run_deps_done_v1';
  static const _kProfilesVersionKey = 'rf_dep_profiles_version';
  static const _kProfilesPathKey = 'rf_dep_profiles_path';
  static const _kOrcaVersionKey = 'rf_dep_orca_version';
  static const _kOrcaPathKey = 'rf_dep_orca_path';
  static const _kLegacySlicerMigratedKey = 'rf_legacy_slicer_migrated_v1';
  static const _kLastCheckKey = 'rf_dep_last_check_ms';

  static const _kOrcaReleaseApi =
      'https://api.github.com/repos/OrcaSlicer/OrcaSlicer/releases/latest';

  final HybridEncryptedStore _store;

  DependencyManager({HybridEncryptedStore? store})
      : _store = store ?? HybridEncryptedStore();

  bool _firstRunComplete = false;
  bool _checking = false;
  DateTime? _lastChecked;
  final Map<DependencyId, DependencyItem> _items = {
    DependencyId.flashforgeProfiles: const DependencyItem(
      id: DependencyId.flashforgeProfiles,
      title: 'FlashForge Profile Bundle',
      description:
          'Machine, process, and filament presets for all supported FlashForge printers.',
    ),
    DependencyId.orcaSlicerEngine: const DependencyItem(
      id: DependencyId.orcaSlicerEngine,
      title: 'OrcaSlicer Backend',
      description:
          'Configure a RoamForge Slice Server URL in Slice → Settings for Android & Desktop, or install official OrcaSlicer CLI on desktop.',
      status: DependencyStatus.notApplicable,
    ),
  };

  bool get firstRunComplete => _firstRunComplete;
  bool get checking => _checking;
  DateTime? get lastChecked => _lastChecked;
  List<DependencyItem> get items => _items.values.toList(growable: false);

  bool get allReady => _items.values.every((i) => i.status.isReady);
  bool get hasUpdates =>
      _items.values.any((i) => i.status == DependencyStatus.updateAvailable);
  bool get hasMissing =>
      _items.values.any((i) => i.status == DependencyStatus.missing);

  DependencyItem itemFor(DependencyId id) => _items[id]!;

  Future<void> init({bool autoCheck = false}) async {
    if (!_store.isInitialized) {
      await _store.init();
    }
    _firstRunComplete = await _store.readBool(_kFirstRunDoneKey) ?? false;
    final lastMs = await _store.readInt(_kLastCheckKey);
    if (lastMs != null) {
      _lastChecked = DateTime.fromMillisecondsSinceEpoch(lastMs);
    }

    // Restore previously installed versions quickly before hitting network.
    final pVer = await _store.readString(_kProfilesVersionKey);
    final pPath = await _store.readString(_kProfilesPathKey);
    if (pVer != null && pPath != null && await Directory(pPath).exists()) {
      _updateItem(
        DependencyId.flashforgeProfiles,
        (it) => it.copyWith(
          installedVersion: pVer,
          installPath: pPath,
          status: DependencyStatus.installed,
        ),
      );
    }

    // One-time migration: remove legacy RoamForge-managed slicer downloads
    // (Android proot/Ubuntu linux_env, desktop deps/orcaslicer) when the
    // built-in native libslic3r library is present.
    await _migrateLegacySlicerIfNeeded();

    if (NativeSlicer.isAvailable()) {
      _updateItem(
        DependencyId.orcaSlicerEngine,
        (it) => it.copyWith(
          status: DependencyStatus.installed,
          installedVersion: 'Built-in',
          latestVersion: 'Built-in',
          description:
              'Native headless OrcaSlicer core is built into RoamForge. No extra slicer download or update required.',
          clearError: true,
        ),
      );
    } else {
      final oVer = await _store.readString(_kOrcaVersionKey);
      final oPath = await _store.readString(_kOrcaPathKey);
      if (oVer != null && oPath != null && await File(oPath).exists()) {
        _updateItem(
          DependencyId.orcaSlicerEngine,
          (it) => it.copyWith(
            installedVersion: oVer,
            installPath: oPath,
            status: DependencyStatus.installed,
          ),
        );
      }
    }

    if (autoCheck) {
      await checkAll();
    } else {
      notifyListeners();
    }
  }

  /// Removes legacy RoamForge-managed slicer files once the built-in native
  /// `libslic3r` library is active. Never touches externally installed desktop
  /// OrcaSlicer copies.
  Future<void> _migrateLegacySlicerIfNeeded() async {
    if (!NativeSlicer.isAvailable()) return;
    final alreadyDone =
        await _store.readBool(_kLegacySlicerMigratedKey) ?? false;
    if (alreadyDone) return;

    try {
      final support = await getApplicationSupportDirectory();
      final sep = Platform.pathSeparator;
      final legacyDirs = <Directory>[
        if (Platform.isAndroid) Directory('${support.path}${sep}linux_env'),
        Directory('${support.path}${sep}deps${sep}orcaslicer'),
      ];
      final legacyFiles = <File>[
        File('${support.path}${sep}deps${sep}orcaSlicerEngine.download'),
      ];

      for (final dir in legacyDirs) {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      }
      for (final file in legacyFiles) {
        if (await file.exists()) {
          await file.delete();
        }
      }

      // Clear stale managed-engine keys (leaving user external installs alone).
      await _store.delete(_kOrcaVersionKey);
      await _store.delete(_kOrcaPathKey);
      await _store.writeBool(_kLegacySlicerMigratedKey, true);
    } catch (e) {
      debugPrint('Legacy slicer cleanup skipped: $e');
    }
  }

  Future<void> markFirstRunComplete() async {
    _firstRunComplete = true;
    await _store.writeBool(_kFirstRunDoneKey, true);
    notifyListeners();
  }

  void _updateItem(
    DependencyId id,
    DependencyItem Function(DependencyItem) transform,
  ) {
    _items[id] = transform(_items[id]!);
    notifyListeners();
  }

  Future<Directory> _depsRoot() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}deps');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Checks local installations and upstream GitHub releases for updates.
  Future<void> checkAll() async {
    if (_checking) return;
    _checking = true;
    for (final id in _items.keys) {
      _updateItem(
        id,
        (it) => it.copyWith(
          status: DependencyStatus.checking,
          clearError: true,
        ),
      );
    }

    // Fetch latest OrcaSlicer release metadata once (covers both engine & profiles).
    String? latestTag;
    String? engineDownloadUrl;
    int? engineBytes;
    String? fetchError;

    try {
      final res = await http
          .get(
            Uri.parse(_kOrcaReleaseApi),
            headers: {
              'Accept': 'application/vnd.github+json',
              'User-Agent': 'RoamForge-App',
            },
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        latestTag = data['tag_name'] as String?;
        final assets = (data['assets'] as List<dynamic>? ?? []);
        final picked = _pickPlatformAsset(assets);
        if (picked != null) {
          engineDownloadUrl = picked['browser_download_url'] as String?;
          engineBytes = (picked['size'] as num?)?.toInt();
        }
      } else {
        fetchError = 'GitHub API returned HTTP ${res.statusCode}';
      }
    } catch (e) {
      fetchError = 'Offline or unable to check updates ($e)';
    }

    await _checkProfiles(latestTag: latestTag, fetchError: fetchError);
    await _checkOrcaEngine(
      latestTag: latestTag,
      downloadUrl: engineDownloadUrl,
      expectedBytes: engineBytes,
      fetchError: fetchError,
    );

    _lastChecked = DateTime.now();
    await _store.writeInt(_kLastCheckKey, _lastChecked!.millisecondsSinceEpoch);
    _checking = false;
    notifyListeners();
  }

  Map<String, dynamic>? _pickPlatformAsset(List<dynamic> assets) {
    if (Platform.isWindows) {
      for (final raw in assets) {
        final a = raw as Map<String, dynamic>;
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.contains('windows') && name.endsWith('.zip') && !name.contains('arm')) {
          return a;
        }
      }
    } else if (Platform.isLinux) {
      for (final raw in assets) {
        final a = raw as Map<String, dynamic>;
        final name = (a['name'] as String? ?? '').toLowerCase();
        if (name.contains('linux') && (name.endsWith('.appimage') || name.endsWith('.tar.gz'))) {
          return a;
        }
      }
    }
    return null;
  }

  Future<void> _checkProfiles({
    String? latestTag,
    String? fetchError,
  }) async {
    final storedVersion = await _store.readString(_kProfilesVersionKey);
    final storedPath = await _store.readString(_kProfilesPathKey);

    // 1. Check managed RoamForge profile directory first.
    if (storedPath != null && await Directory(storedPath).exists()) {
      final hasUpdate =
          latestTag != null && storedVersion != null && latestTag != storedVersion;
      _updateItem(
        DependencyId.flashforgeProfiles,
        (it) => it.copyWith(
          status: hasUpdate
              ? DependencyStatus.updateAvailable
              : DependencyStatus.installed,
          installedVersion: storedVersion ?? 'installed',
          latestVersion: latestTag,
          installPath: storedPath,
          downloadUrl: latestTag != null
              ? 'https://github.com/OrcaSlicer/OrcaSlicer/archive/refs/tags/$latestTag.zip'
              : null,
          clearError: true,
        ),
      );
      return;
    }

    // 2. Check existing local Orca-Flashforge / Flash Studio profiles on Windows.
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData != null) {
        final orcaFf = Directory('$appData\\Orca-Flashforge\\system\\Flashforge');
        if (await orcaFf.exists()) {
          _updateItem(
            DependencyId.flashforgeProfiles,
            (it) => it.copyWith(
              status: DependencyStatus.detectedExternal,
              installedVersion: 'Orca-Flashforge local',
              latestVersion: latestTag,
              installPath: orcaFf.path,
              downloadUrl: latestTag != null
                  ? 'https://github.com/OrcaSlicer/OrcaSlicer/archive/refs/tags/$latestTag.zip'
                  : null,
              clearError: true,
            ),
          );
          return;
        }
      }
    }

    // 3. Not found locally — offer download (or report offline).
    _updateItem(
      DependencyId.flashforgeProfiles,
      (it) => it.copyWith(
        status: DependencyStatus.missing,
        latestVersion: latestTag,
        downloadUrl: latestTag != null
            ? 'https://github.com/OrcaSlicer/OrcaSlicer/archive/refs/tags/$latestTag.zip'
            : null,
        errorMessage: fetchError,
      ),
    );
  }

  Future<void> _checkOrcaEngine({
    String? latestTag,
    String? downloadUrl,
    int? expectedBytes,
    String? fetchError,
  }) async {
    if (NativeSlicer.isAvailable()) {
      _updateItem(
        DependencyId.orcaSlicerEngine,
        (it) => it.copyWith(
          status: DependencyStatus.installed,
          installedVersion: 'Built-in',
          latestVersion: 'Built-in',
          description:
              'Native headless OrcaSlicer core is built into RoamForge. No extra slicer download or update required.',
          clearError: true,
        ),
      );
      return;
    }

    if (Platform.isAndroid) {
      final hasRootfs = await AndroidProotSlicer.isRootfsPresent();
      final hasOrca = await AndroidProotSlicer.hasOrcaPayload();
      final hasProot = (await AndroidProotSlicer.findProotBinary()) != null;
      final needsMigrate = await AndroidProotSlicer.needsMigration();
      final arm64Asset = await AndroidProotSlicer.fetchLatestArm64Asset().catchError((_) => null);
      final ready = hasRootfs && hasOrca && hasProot && !needsMigrate;
      final status = !hasRootfs || !hasOrca || !hasProot
          ? DependencyStatus.missing
          : (needsMigrate
              ? DependencyStatus.updateAvailable
              : DependencyStatus.installed);

      _updateItem(
        DependencyId.orcaSlicerEngine,
        (it) => it.copyWith(
          status: status,
          installedVersion: ready
              ? 'Ubuntu 24.04 + OrcaSlicer ARM64 (v${AndroidProotSlicer.currentRuntimeVersion})'
              : (needsMigrate
                  ? 'Runtime update required'
                  : (hasRootfs && hasOrca && !hasProot
                      ? 'Downloaded (needs libproot.so)'
                      : null)),
          latestVersion: needsMigrate
              ? 'v${AndroidProotSlicer.currentRuntimeVersion}'
              : (arm64Asset?.tag ?? latestTag),
          downloadUrl: arm64Asset?.url ?? 'proot://android-arm64',
          expectedBytes: needsMigrate ? null : arm64Asset?.size,
          description: needsMigrate
              ? 'Updates your existing on-device Ubuntu/OrcaSlicer runtime in place and cleans up ~500 MB of temporary apt/AppImage files.'
              : 'Downloads Ubuntu 24.04 ARM64 rootfs + official OrcaSlicer aarch64 AppImage for on-device proot slicing. Self-hosted server/ URL also stays supported.',
          clearError: hasProot || !hasOrca,
          errorMessage: (hasRootfs && hasOrca && !hasProot)
              ? 'Bundle libproot.so, libproot-loader.so, libtalloc.so, and libandroid-shmem.so in android/app/src/main/jniLibs/arm64-v8a/, or use a self-hosted Slice Server URL.'
              : null,
        ),
      );
      return;
    }

    if (Platform.isIOS) {
      _updateItem(
        DependencyId.orcaSlicerEngine,
        (it) => it.copyWith(
          status: DependencyStatus.notApplicable,
          latestVersion: latestTag,
          clearError: true,
        ),
      );
      return;
    }

    final storedVersion = await _store.readString(_kOrcaVersionKey);
    final storedPath = await _store.readString(_kOrcaPathKey);
    if (storedPath != null && await File(storedPath).exists()) {
      final hasUpdate =
          latestTag != null && storedVersion != null && latestTag != storedVersion;
      _updateItem(
        DependencyId.orcaSlicerEngine,
        (it) => it.copyWith(
          status: hasUpdate
              ? DependencyStatus.updateAvailable
              : DependencyStatus.installed,
          installedVersion: storedVersion ?? 'installed',
          latestVersion: latestTag,
          installPath: storedPath,
          downloadUrl: downloadUrl,
          expectedBytes: expectedBytes,
          clearError: true,
        ),
      );
      return;
    }

    final candidates = <String>[
      if (Platform.isWindows) r'C:\Program Files\OrcaSlicer\orca-slicer.exe',
      if (Platform.isLinux) '/usr/bin/orca-slicer',
      if (Platform.isLinux) '/usr/local/bin/orca-slicer',
    ];
    for (final path in candidates) {
      if (await File(path).exists()) {
        _updateItem(
          DependencyId.orcaSlicerEngine,
          (it) => it.copyWith(
            status: DependencyStatus.detectedExternal,
            installedVersion: 'OrcaSlicer CLI',
            latestVersion: latestTag,
            installPath: path,
            downloadUrl: downloadUrl,
            expectedBytes: expectedBytes,
            clearError: true,
          ),
        );
        return;
      }
    }

    _updateItem(
      DependencyId.orcaSlicerEngine,
      (it) => it.copyWith(
        status: downloadUrl != null
            ? DependencyStatus.missing
            : DependencyStatus.notApplicable,
        latestVersion: latestTag,
        downloadUrl: downloadUrl,
        expectedBytes: expectedBytes,
        description:
            'Official OrcaSlicer CLI binary for self-contained offline slicing on Windows/Linux using RoamForge profiles.',
        clearError: true,
      ),
    );
  }

  /// Downloads and extracts a managed dependency into RoamForge's app support dir.
  Future<void> installOrUpdate(DependencyId id) async {
    if (id == DependencyId.orcaSlicerEngine && NativeSlicer.isAvailable()) {
      _updateItem(
        id,
        (it) => it.copyWith(
          status: DependencyStatus.installed,
          installedVersion: 'Built-in',
          latestVersion: 'Built-in',
          description:
              'Native headless OrcaSlicer core is built into RoamForge. No extra slicer download or update required.',
          clearError: true,
        ),
      );
      return;
    }

    if (Platform.isAndroid && id == DependencyId.orcaSlicerEngine) {
      _updateItem(
        id,
        (it) => it.copyWith(
          status: DependencyStatus.downloading,
          progress: 0.0,
          clearError: true,
        ),
      );
      try {
        final migrateOnly = await AndroidProotSlicer.needsMigration();
        String tag;
        if (migrateOnly) {
          await AndroidProotSlicer.migrateExisting(
            onProgress: (p) => _updateItem(
              id,
              (it) => it.copyWith(progress: p),
            ),
            onStatus: (msg) => _updateItem(
              id,
              (it) => it.copyWith(description: msg),
            ),
          );
          tag = await _store.readString(_kOrcaVersionKey) ??
              'v${AndroidProotSlicer.currentRuntimeVersion}';
        } else {
          tag = await AndroidProotSlicer.downloadAndSetup(
            onProgress: (p) => _updateItem(
              id,
              (it) => it.copyWith(progress: p),
            ),
            onStatus: (msg) => _updateItem(
              id,
              (it) => it.copyWith(description: msg),
            ),
          );
        }
        final hasProot = (await AndroidProotSlicer.findProotBinary()) != null;
        final prefs = await _store.readString(_kOrcaVersionKey);
        if (prefs != tag) {
          await _store.writeString(_kOrcaVersionKey, tag);
        }
        _updateItem(
          id,
          (it) => it.copyWith(
            status: hasProot ? DependencyStatus.installed : DependencyStatus.missing,
            installedVersion: hasProot
                ? 'Ubuntu 24.04 + OrcaSlicer ARM64 (v${AndroidProotSlicer.currentRuntimeVersion})'
                : 'Downloaded ($tag, needs libproot.so)',
            progress: 1.0,
            clearError: hasProot,
            errorMessage: hasProot
                ? null
                : 'Bundle libproot.so, libproot-loader.so, libtalloc.so, and libandroid-shmem.so in android/app/src/main/jniLibs/arm64-v8a/, or use a self-hosted Slice Server URL.',
          ),
        );
      } catch (e) {
        _updateItem(
          id,
          (it) => it.copyWith(
            status: DependencyStatus.error,
            errorMessage: 'Setup failed: $e',
          ),
        );
      }
      return;
    }

    final item = _items[id]!;
    final url = item.downloadUrl;
    if (url == null || url.isEmpty) {
      _updateItem(
        id,
        (it) => it.copyWith(
          status: DependencyStatus.error,
          errorMessage: 'No download URL available. Check internet and re-check.',
        ),
      );
      return;
    }

    _updateItem(
      id,
      (it) => it.copyWith(
        status: DependencyStatus.downloading,
        progress: 0.0,
        clearError: true,
      ),
    );

    final client = http.Client();
    try {
      final root = await _depsRoot();
      final archiveFile = File(
        '${root.path}${Platform.pathSeparator}${id.name}.download',
      );
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] = 'RoamForge-App';
      final response = await client.send(req).timeout(const Duration(seconds: 20));
      if (response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }

      final total = response.contentLength ?? item.expectedBytes ?? 0;
      var received = 0;
      final sink = archiveFile.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          _updateItem(
            id,
            (it) => it.copyWith(progress: (received / total).clamp(0.0, 1.0)),
          );
        }
      }
      await sink.flush();
      await sink.close();

      _updateItem(
        id,
        (it) => it.copyWith(status: DependencyStatus.extracting, progress: 1.0),
      );

      final tag = item.latestVersion ?? 'latest';

      if (id == DependencyId.flashforgeProfiles) {
        final targetDir =
            Directory('${root.path}${Platform.pathSeparator}flashforge_profiles');
        if (await targetDir.exists()) await targetDir.delete(recursive: true);
        await targetDir.create(recursive: true);

        final bytes = await archiveFile.readAsBytes();
        final archive = ZipDecoder().decodeBytes(bytes);
        for (final entry in archive) {
          if (!entry.isFile) continue;
          final normalized = entry.name.replaceAll('\\', '/');
          final idx = normalized.indexOf('resources/profiles/Flashforge/');
          if (idx < 0) continue;
          final rel = normalized.substring(idx + 'resources/profiles/Flashforge/'.length);
          if (rel.isEmpty || !rel.toLowerCase().endsWith('.json')) continue;
          final outFile = File('${targetDir.path}${Platform.pathSeparator}$rel');
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(entry.content as List<int>);
        }

        await _store.writeString(_kProfilesVersionKey, tag);
        await _store.writeString(_kProfilesPathKey, targetDir.path);
        _updateItem(
          id,
          (it) => it.copyWith(
            status: DependencyStatus.installed,
            installedVersion: tag,
            installPath: targetDir.path,
            clearError: true,
          ),
        );
      } else if (id == DependencyId.orcaSlicerEngine) {
        final targetDir = Directory('${root.path}${Platform.pathSeparator}orcaslicer');
        if (await targetDir.exists()) await targetDir.delete(recursive: true);
        await targetDir.create(recursive: true);

        if (Platform.isWindows && url.toLowerCase().endsWith('.zip')) {
          final bytes = await archiveFile.readAsBytes();
          final archive = ZipDecoder().decodeBytes(bytes);
          String? exePath;
          const skippedResourceDirs = [
            '/resources/hms/',
            '/resources/tools/',
            '/resources/i18n/',
            '/resources/images/',
            '/resources/fonts/',
            '/resources/web/',
            '/resources/textures/',
            '/resources/handy_models/',
            '/resources/calib/',
            '/resources/tooltip/',
          ];
          for (final entry in archive) {
            if (!entry.isFile) continue;
            final norm = '/${entry.name.replaceAll('\\', '/')}';
            if (skippedResourceDirs.any(norm.contains)) continue;
            final outFile = File('${targetDir.path}${Platform.pathSeparator}${entry.name}');
            await outFile.parent.create(recursive: true);
            await outFile.writeAsBytes(entry.content as List<int>);
            if (entry.name.toLowerCase().endsWith('orca-slicer.exe')) {
              exePath = outFile.path;
            }
          }
          final finalPath = exePath ?? targetDir.path;
          await _store.writeString(_kOrcaVersionKey, tag);
          await _store.writeString(_kOrcaPathKey, finalPath);
          _updateItem(
            id,
            (it) => it.copyWith(
              status: DependencyStatus.installed,
              installedVersion: tag,
              installPath: finalPath,
              clearError: true,
            ),
          );
        } else {
          final outFile = File('${targetDir.path}${Platform.pathSeparator}orca-slicer.AppImage');
          await archiveFile.rename(outFile.path);
          await Process.run('chmod', ['+x', outFile.path]);
          await _store.writeString(_kOrcaVersionKey, tag);
          await _store.writeString(_kOrcaPathKey, outFile.path);
          _updateItem(
            id,
            (it) => it.copyWith(
              status: DependencyStatus.installed,
              installedVersion: tag,
              installPath: outFile.path,
              clearError: true,
            ),
          );
        }
      }

      if (await archiveFile.exists()) {
        await archiveFile.delete();
      }
    } catch (e) {
      _updateItem(
        id,
        (it) => it.copyWith(
          status: DependencyStatus.error,
          errorMessage: 'Install failed: $e',
        ),
      );
    } finally {
      client.close();
    }
  }

  Future<void> installAllMissingOrOutdated() async {
    for (final item in _items.values.toList()) {
      if (item.status == DependencyStatus.missing ||
          item.status == DependencyStatus.updateAvailable) {
        await installOrUpdate(item.id);
      }
    }
  }
}
