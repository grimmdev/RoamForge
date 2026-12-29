import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Manages an on-device **proot + Ubuntu 24.04 ARM64 + official OrcaSlicer**
/// runtime on Android so slicing works offline without an external server.
///
/// Android 10+ (W^X) forbids executing downloaded binaries directly from app
/// data storage, so `libproot.so` must be packaged in `jniLibs/arm64-v8a/`
/// (with `useLegacyPackaging = true`). Everything large (Ubuntu rootfs and
/// official `aarch64` OrcaSlicer AppImage) is downloaded on first run.
class AndroidProotSlicer {
  static const _channel = MethodChannel('com.roamforge/native');
  static const _ubuntuReleaseDir =
      'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/';
  static const _ubuntuRootfsFallbackUrl =
      'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz';

  static Future<String> _resolveLatestUbuntuRootfsUrl() async {
    try {
      final res = await http
          .get(
            Uri.parse(_ubuntuReleaseDir),
            headers: const {'User-Agent': 'RoamForge-App'},
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final matches = RegExp(r'ubuntu-base-24\.04(?:\.(\d+))?-base-arm64\.tar\.gz')
            .allMatches(res.body)
            .toList();
        if (matches.isNotEmpty) {
          matches.sort((a, b) {
            final pa = int.tryParse(a.group(1) ?? '0') ?? 0;
            final pb = int.tryParse(b.group(1) ?? '0') ?? 0;
            return pb.compareTo(pa);
          });
          return '$_ubuntuReleaseDir${matches.first.group(0)!}';
        }
      }
    } catch (_) {}
    return _ubuntuRootfsFallbackUrl;
  }
  static const _orcaApiUrl =
      'https://api.github.com/repos/OrcaSlicer/OrcaSlicer/releases/latest';

  /// Bump whenever required Ubuntu packages, permissions, or extraction layout
  /// change so older installs trigger a lightweight in-place migration.
  static const int currentRuntimeVersion = 4;

  static Future<File> _runtimeVersionFile() async {
    final root = await envRoot();
    return File('${root.path}${Platform.pathSeparator}.runtime_version');
  }

  static Future<int> readRuntimeVersion() async {
    try {
      final f = await _runtimeVersionFile();
      if (!await f.exists()) return 0;
      return int.tryParse((await f.readAsString()).trim()) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> _writeRuntimeVersion(int version) async {
    final f = await _runtimeVersionFile();
    await f.writeAsString('$version\n');
  }

  static Future<bool> isOrcaExtracted() async {
    final rootfs = await rootfsDir();
    return File('${rootfs.path}/opt/orcaslicer/AppRun').exists();
  }

  static Future<bool> hasOrcaPayload() async {
    return await isOrcaExtracted() || await (await orcaAppImageFile()).exists();
  }

  static Future<bool> _hasRuntimeDeps() async {
    final root = await envRoot();
    final rfs = await rootfsDir();
    final marker = File('${root.path}/.runtime_deps_ok');
    final hasAwk = await File('${rfs.path}/usr/bin/awk').exists() ||
        await File('${rfs.path}/usr/bin/mawk').exists() ||
        await File('${rfs.path}/usr/bin/gawk').exists();
    final hasOpenGl =
        await File('${rfs.path}/usr/lib/aarch64-linux-gnu/libOpenGL.so.0')
            .exists();
    final hasWebKit = await File(
            '${rfs.path}/usr/lib/aarch64-linux-gnu/libwebkit2gtk-4.1.so.0')
        .exists();
    return await marker.exists() &&
        await File('${rfs.path}/usr/bin/xvfb-run').exists() &&
        hasAwk &&
        hasOpenGl &&
        hasWebKit;
  }

  /// True when an existing Android rootfs/Orca install needs an in-place
  /// migration (permissions, missing runtime packages, extraction, or cleanup).
  static Future<bool> needsMigration() async {
    if (!Platform.isAndroid) return false;
    final hasRootfs = await isRootfsPresent();
    final hasOrca = await hasOrcaPayload();
    if (!hasRootfs || !hasOrca) return false;
    final ver = await readRuntimeVersion();
    if (ver < currentRuntimeVersion) return true;
    if (!await _hasRuntimeDeps()) return true;
    // Also migrate if the AppImage is still sitting around unextracted.
    if (!await isOrcaExtracted() && await (await orcaAppImageFile()).exists()) {
      return true;
    }
    return false;
  }

  /// Removes ~300 MB of GUI-only assets, translations, docs, and icon themes
  /// that headless OrcaSlicer CLI slicing never uses.
  static Future<void> _trimHeadlessBloat(Directory rfs) async {
    final paths = [
      // Unused Ubuntu desktop/doc bloat (~60 MB)
      '${rfs.path}/usr/share/icons',
      '${rfs.path}/usr/share/doc',
      '${rfs.path}/usr/share/man',
      '${rfs.path}/usr/share/info',
      '${rfs.path}/usr/share/locale',
      '${rfs.path}/usr/share/lintian',
      '${rfs.path}/usr/share/bash-completion',
      '${rfs.path}/usr/share/zsh',
      '${rfs.path}/usr/share/hunspell',
      // Unused OrcaSlicer GUI assets (~239 MB; keeps profiles/printers/shaders)
      '${rfs.path}/opt/orcaslicer/resources/hms',
      '${rfs.path}/opt/orcaslicer/resources/tools',
      '${rfs.path}/opt/orcaslicer/resources/i18n',
      '${rfs.path}/opt/orcaslicer/resources/images',
      '${rfs.path}/opt/orcaslicer/resources/fonts',
      '${rfs.path}/opt/orcaslicer/resources/web',
      '${rfs.path}/opt/orcaslicer/resources/textures',
      '${rfs.path}/opt/orcaslicer/resources/handy_models',
      '${rfs.path}/opt/orcaslicer/resources/calib',
      '${rfs.path}/opt/orcaslicer/resources/tooltip',
    ];
    for (final p in paths) {
      final d = Directory(p);
      if (await d.exists()) {
        try {
          await d.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  static Future<void> _cleanupLeftoverJobs(Directory root) async {
    try {
      for (final entity in root.listSync()) {
        if (entity is Directory &&
            entity.path.split(Platform.pathSeparator).last.startsWith('job_')) {
          try {
            await entity.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<Directory> envRoot() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}linux_env');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<Directory> rootfsDir() async {
    final root = await envRoot();
    return Directory('${root.path}${Platform.pathSeparator}rootfs');
  }

  static Future<File> orcaAppImageFile() async {
    final root = await envRoot();
    return File('${root.path}${Platform.pathSeparator}orca-slicer-aarch64.AppImage');
  }

  /// Queries Android `applicationInfo.nativeLibraryDir` for bundled `libproot.so`.
  static Future<String?> findProotBinary() async {
    if (!Platform.isAndroid) return null;
    try {
      final nativeDir = await _channel.invokeMethod<String>('getNativeLibraryDir');
      if (nativeDir == null || nativeDir.isEmpty) return null;
      final candidate = File('$nativeDir/libproot.so');
      if (await candidate.exists()) return candidate.path;
    } catch (_) {}
    return null;
  }

  static Future<bool> isInstalled() async {
    if (!Platform.isAndroid) return false;
    final proot = await findProotBinary();
    return proot != null &&
        await isRootfsPresent() &&
        await hasOrcaPayload() &&
        await _hasRuntimeDeps() &&
        await readRuntimeVersion() >= currentRuntimeVersion;
  }

  static Future<bool> isRootfsPresent() async {
    final rootfs = await rootfsDir();
    return File('${rootfs.path}/bin/sh').exists();
  }

  static Future<({String url, String tag, int size})?> fetchLatestArm64Asset() async {
    final res = await http
        .get(
          Uri.parse(_orcaApiUrl),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'RoamForge-App',
          },
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = data['tag_name'] as String? ?? 'latest';
    final assets = (data['assets'] as List<dynamic>? ?? []);
    for (final raw in assets) {
      final a = raw as Map<String, dynamic>;
      final name = (a['name'] as String? ?? '');
      if (name.contains('Linux') && name.contains('aarch64') && name.endsWith('.AppImage')) {
        return (
          url: a['browser_download_url'] as String,
          tag: tag,
          size: (a['size'] as num?)?.toInt() ?? 0,
        );
      }
    }
    return null;
  }

  static Future<void> _downloadToFile(
    String url,
    File dest, {
    int expectedBytes = 0,
    void Function(double progress)? onProgress,
  }) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] = 'RoamForge-App';
      final res = await client.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode >= 300) {
        throw Exception('HTTP ${res.statusCode} downloading $url');
      }
      final total = res.contentLength ?? expectedBytes;
      var received = 0;
      final sink = dest.openWrite();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress?.call((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();
    } finally {
      client.close();
    }
  }

  /// Downloads the Ubuntu 24.04 ARM64 rootfs and official `aarch64` OrcaSlicer AppImage.
  static Future<String> downloadAndSetup({
    void Function(double progress)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    final root = await envRoot();
    final rfs = await rootfsDir();

    // Step 1: Ubuntu 24.04 ARM64 base rootfs
    if (!await isRootfsPresent()) {
      onStatus?.call('Downloading Ubuntu 24.04 ARM64 rootfs…');
      final tarGz = File('${root.path}/ubuntu-base-arm64.tar.gz');
      final rootfsUrl = await _resolveLatestUbuntuRootfsUrl();
      await _downloadToFile(
        rootfsUrl,
        tarGz,
        onProgress: (p) => onProgress?.call(p * 0.45),
      );
      onStatus?.call('Extracting Ubuntu 24.04 rootfs…');
      if (await rfs.exists()) await rfs.delete(recursive: true);
      await rfs.create(recursive: true);

      final gzBytes = await tarGz.readAsBytes();
      final tarBytes = GZipDecoder().decodeBytes(gzBytes);
      final archive = TarDecoder().decodeBytes(tarBytes);
      await extractArchiveToDisk(archive, rfs.path);
      if (await tarGz.exists()) await tarGz.delete();
      await _ensureExecutableBits(rfs, await orcaAppImageFile());
      await _ensureResolvConf(rfs);
    }

    // Step 2: Official OrcaSlicer aarch64 AppImage (skip if already extracted)
    final appImage = await orcaAppImageFile();
    String resultTag = 'installed';
    if (!await isOrcaExtracted() && !await appImage.exists()) {
      onStatus?.call('Checking latest OrcaSlicer ARM64 release…');
      final asset = await fetchLatestArm64Asset();
      if (asset == null) {
        throw Exception(
          'Could not find an aarch64 Linux AppImage in latest OrcaSlicer release.',
        );
      }
      resultTag = asset.tag;
      onStatus?.call('Downloading OrcaSlicer ${asset.tag} (ARM64)…');
      await _downloadToFile(
        asset.url,
        appImage,
        expectedBytes: asset.size,
        onProgress: (p) => onProgress?.call(0.45 + p * 0.45),
      );
    } else if (await appImage.exists()) {
      onStatus?.call('Using existing OrcaSlicer AppImage…');
    }
    await _ensureExecutableBits(rfs, appImage);
    await _ensureResolvConf(rfs);

    // Step 3: Install runtime deps, extract AppImage, and reclaim disk space
    final prootPath = await findProotBinary();
    if (prootPath != null) {
      onStatus?.call('Installing headless display & runtime libraries…');
      onProgress?.call(0.90);
      await _ensureRuntimeDeps(
        prootPath: prootPath,
        rfs: rfs,
        root: root,
        onLog: (l) => debugPrint('[proot-setup] $l'),
      );
      onStatus?.call('Extracting OrcaSlicer AppImage…');
      onProgress?.call(0.95);
      await _ensureAppImageExtracted(
        prootPath: prootPath,
        rfs: rfs,
        root: root,
        appImage: appImage,
        onLog: (l) => debugPrint('[proot-setup] $l'),
      );
      await _trimHeadlessBloat(rfs);
      await _cleanupLeftoverJobs(root);
      await _writeRuntimeVersion(currentRuntimeVersion);
    }

    onProgress?.call(1.0);
    onStatus?.call('Ready (OrcaSlicer $resultTag)');
    return resultTag;
  }

  /// Runs an in-place migration on an older Android runtime without
  /// re-downloading the Ubuntu rootfs or OrcaSlicer AppImage.
  static Future<void> migrateExisting({
    void Function(double progress)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    final root = await envRoot();
    final rfs = await rootfsDir();
    final appImage = await orcaAppImageFile();
    final prootPath = await findProotBinary();
    if (prootPath == null) {
      throw StateError('libproot.so is not bundled in this APK.');
    }

    onStatus?.call('Repairing runtime permissions…');
    onProgress?.call(0.15);
    await _ensureExecutableBits(rfs, appImage);
    await _ensureResolvConf(rfs);

    onStatus?.call('Updating runtime libraries & cleaning apt cache…');
    onProgress?.call(0.45);
    await _ensureRuntimeDeps(
      prootPath: prootPath,
      rfs: rfs,
      root: root,
      onLog: (l) => debugPrint('[proot-migrate] $l'),
    );

    onStatus?.call('Extracting OrcaSlicer & reclaiming space…');
    onProgress?.call(0.80);
    await _ensureAppImageExtracted(
      prootPath: prootPath,
      rfs: rfs,
      root: root,
      appImage: appImage,
      onLog: (l) => debugPrint('[proot-migrate] $l'),
    );
    await _trimHeadlessBloat(rfs);
    await _cleanupLeftoverJobs(root);
    await _writeRuntimeVersion(currentRuntimeVersion);
    onProgress?.call(1.0);
    onStatus?.call('Runtime migrated (v$currentRuntimeVersion)');
  }

  /// Restores Unix execute bits stripped by Dart's `extractArchiveToDisk`.
  static Future<void> _ensureExecutableBits(Directory rfs, File appImage) async {
    final execDirs = [
      '${rfs.path}/bin',
      '${rfs.path}/sbin',
      '${rfs.path}/usr/bin',
      '${rfs.path}/usr/sbin',
      '${rfs.path}/usr/local/bin',
      '${rfs.path}/usr/local/sbin',
      '${rfs.path}/usr/libexec',
      '${rfs.path}/lib',
      '${rfs.path}/usr/lib',
      '${rfs.path}/usr/share/debconf',
      '${rfs.path}/var/lib/dpkg/info',
    ];
    for (final d in execDirs) {
      if (await Directory(d).exists()) {
        await Process.run('chmod', ['-R', '755', d]);
      }
    }
    if (await appImage.exists()) {
      await Process.run('chmod', ['755', appImage.path]);
    }
  }

  /// Ensures DNS resolution works inside the Ubuntu `proot` rootfs.
  static Future<void> _ensureResolvConf(Directory rfs) async {
    final resolv = File('${rfs.path}/etc/resolv.conf');
    if (!await resolv.exists() || (await resolv.readAsString()).trim().isEmpty) {
      await resolv.parent.create(recursive: true);
      await resolv.writeAsString('nameserver 8.8.8.8\nnameserver 1.1.1.1\n');
    }
  }

  static Future<int> _runProotCommand({
    required String prootPath,
    required Directory root,
    required List<String> args,
    void Function(String line)? onLog,
  }) async {
    final prootDir = File(prootPath).parent.path;
    final tmpDir = Directory('${root.path}/tmp');
    if (!await tmpDir.exists()) await tmpDir.create(recursive: true);

    final loaderFile = File('$prootDir/libproot-loader.so');
    final proc = await Process.start(
      prootPath,
      args,
      environment: {
        'PROOT_TMP_DIR': tmpDir.path,
        'LD_LIBRARY_PATH': prootDir,
        'PROOT_NO_SECCOMP': '1',
        if (loaderFile.existsSync()) 'PROOT_LOADER': loaderFile.path,
      },
    );
    final outSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
      debugPrint('[proot] $l');
      onLog?.call(l);
    });
    final errSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
      debugPrint('[proot:err] $l');
      onLog?.call(l);
    });
    final code = await proc.exitCode;
    await outSub.cancel();
    await errSub.cancel();
    return code;
  }

  static Future<void> _ensureRuntimeDeps({
    required String prootPath,
    required Directory rfs,
    required Directory root,
    void Function(String line)? onLog,
  }) async {
    final marker = File('${root.path}/.runtime_deps_ok');
    if (await _hasRuntimeDeps()) {
      return;
    }
    await _ensureResolvConf(rfs);
    onLog?.call('Installing xvfb and OrcaSlicer runtime libraries via apt…');
    final code = await _runProotCommand(
      prootPath: prootPath,
      root: root,
      args: [
        '--link2symlink',
        '-0',
        '-r',
        rfs.path,
        '-b',
        '/dev',
        '-b',
        '/proc',
        '-b',
        '/sys',
        '-w',
        '/root',
        '/usr/bin/env',
        '-i',
        'HOME=/root',
        'DEBIAN_FRONTEND=noninteractive',
        'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
        '/bin/sh',
        '-c',
        'chmod 755 /usr/share/debconf/frontend 2>/dev/null || true; '
            'dpkg --configure -a && '
            'apt-get update && apt-get install -y --no-install-recommends '
            'xvfb xauth mawk libopengl0 libegl1 libgl1 libglu1-mesa '
            'libwebkit2gtk-4.1-0 libglib2.0-0 libgtk-3-0 libstdc++6 '
            'libsm6 libxext6 libxrender1 libfontconfig1 libdbus-1-3 && '
            'apt-get clean && '
            'rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*',
      ],
      onLog: onLog,
    );
    if (code != 0) {
      throw Exception('Failed to install Ubuntu runtime packages (exit $code).');
    }
    await marker.writeAsString('ok\n');
  }

  static Future<void> _ensureAppImageExtracted({
    required String prootPath,
    required Directory rfs,
    required Directory root,
    required File appImage,
    void Function(String line)? onLog,
  }) async {
    final appRun = File('${rfs.path}/opt/orcaslicer/AppRun');
    if (await appRun.exists()) {
      // Remove leftover AppImage (~189 MB) if already extracted.
      if (await appImage.exists()) {
        try {
          await appImage.delete();
        } catch (_) {}
      }
      return;
    }
    if (!await appImage.exists()) return;
    onLog?.call('Extracting OrcaSlicer AppImage (FUSE is unavailable in proot)…');
    final code = await _runProotCommand(
      prootPath: prootPath,
      root: root,
      args: [
        '--link2symlink',
        '-0',
        '-r',
        rfs.path,
        '-b',
        '/dev',
        '-b',
        '/proc',
        '-b',
        '/sys',
        '-b',
        '${appImage.path}:/orca-slicer-aarch64.AppImage',
        '-w',
        '/opt',
        '/usr/bin/env',
        '-i',
        'HOME=/root',
        'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
        '/bin/sh',
        '-c',
        'rm -rf /opt/orcaslicer /opt/squashfs-root && '
            '/orca-slicer-aarch64.AppImage --appimage-extract && '
            'mv /opt/squashfs-root /opt/orcaslicer && '
            'chmod -R 755 /opt/orcaslicer',
      ],
      onLog: onLog,
    );
    if (code == 0 && await appRun.exists()) {
      // Reclaim ~189 MB now that OrcaSlicer is extracted to /opt/orcaslicer.
      try {
        await appImage.delete();
      } catch (_) {}
    } else {
      onLog?.call('AppImage pre-extraction returned $code; will try extract-and-run.');
    }
  }

  /// Runs official OrcaSlicer CLI inside `proot` using the extracted Ubuntu rootfs.
  static Future<Uint8List> sliceWithProot({
    required String filename,
    required Uint8List modelBytes,
    required Map<String, dynamic> machineJson,
    required Map<String, dynamic> processJson,
    required Map<String, dynamic> filamentJson,
    void Function(String line)? onLog,
  }) async {
    final prootPath = await findProotBinary();
    if (prootPath == null) {
      throw StateError(
        'libproot.so is not bundled in this APK yet. Place libproot.so (+ libtalloc.so, libandroid-shmem.so) in android/app/src/main/jniLibs/arm64-v8a/, or configure a Remote Slice Server URL in Slice → Settings.',
      );
    }

    final rfs = await rootfsDir();
    if (!await File('${rfs.path}/bin/sh').exists()) {
      throw StateError(
        'Ubuntu ARM64 rootfs is not installed. Run setup in Printers → Dependencies & Updates.',
      );
    }

    final root = await envRoot();
    final appImage = await orcaAppImageFile();

    // Ensure +x permissions, DNS, xvfb/runtime libs, and extracted AppImage
    // even for rootfs directories created by earlier versions.
    await _ensureExecutableBits(rfs, appImage);
    await _ensureResolvConf(rfs);
    await _ensureRuntimeDeps(prootPath: prootPath, rfs: rfs, root: root, onLog: onLog);
    await _ensureAppImageExtracted(
      prootPath: prootPath,
      rfs: rfs,
      root: root,
      appImage: appImage,
      onLog: onLog,
    );

    final jobDir = Directory(
      '${root.path}/job_${DateTime.now().millisecondsSinceEpoch}',
    );
    await jobDir.create(recursive: true);
    try {
      final outDir = Directory('${jobDir.path}/out');
      await outDir.create(recursive: true);

      await File('${jobDir.path}/$filename').writeAsBytes(modelBytes);
      await File('${jobDir.path}/machine.json').writeAsString(jsonEncode(machineJson));
      await File('${jobDir.path}/process.json').writeAsString(jsonEncode(processJson));
      await File('${jobDir.path}/filament.json').writeAsString(jsonEncode(filamentJson));

      final hasExtracted = await File('${rfs.path}/opt/orcaslicer/AppRun').exists();
      final args = <String>[
        '--link2symlink',
        '-0',
        '-r',
        rfs.path,
        '-b',
        '/dev',
        '-b',
        '/proc',
        '-b',
        '/sys',
        '-b',
        '${jobDir.path}:/work',
        if (!hasExtracted && await appImage.exists()) ...[
          '-b',
          '${appImage.path}:/orca-slicer-aarch64.AppImage',
        ],
        '-w',
        '/work',
        '/usr/bin/env',
        '-i',
        'HOME=/root',
        'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
        'xvfb-run',
        '-a',
        hasExtracted ? '/opt/orcaslicer/AppRun' : '/orca-slicer-aarch64.AppImage',
        if (!hasExtracted) '--appimage-extract-and-run',
        '--arrange',
        '1',
        '--slice',
        '1',
        '--outputdir',
        '/work/out',
        '--load-settings',
        '/work/machine.json;/work/process.json',
        '--load-filaments',
        '/work/filament.json',
        '--allow-newer-file',
        '/work/$filename',
      ];

      final logs = StringBuffer();
      onLog?.call('Running OrcaSlicer inside proot…');
      final code = await _runProotCommand(
        prootPath: prootPath,
        root: root,
        args: args,
        onLog: (l) {
          logs.writeln(l);
          onLog?.call(l);
        },
      );

      if (code != 0) {
        throw Exception('proot OrcaSlicer exited with code $code.\n${logs.toString()}');
      }

      final gcodeFile = outDir
          .listSync(recursive: true)
          .whereType<File>()
          .firstWhere(
            (f) => f.path.toLowerCase().endsWith('.gcode'),
            orElse: () => throw Exception('No .gcode generated inside proot.'),
          );
      return await gcodeFile.readAsBytes();
    } finally {
      try {
        await jobDir.delete(recursive: true);
      } catch (_) {}
    }
  }
}
