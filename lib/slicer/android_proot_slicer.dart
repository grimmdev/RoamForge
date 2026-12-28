import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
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
  static const _ubuntuRootfsUrl =
      'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.1-base-arm64.tar.gz';
  static const _orcaApiUrl =
      'https://api.github.com/repos/OrcaSlicer/OrcaSlicer/releases/latest';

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
    final rootfs = await rootfsDir();
    final appImage = await orcaAppImageFile();
    return proot != null &&
        await File('${rootfs.path}/bin/sh').exists() &&
        (await File('${rootfs.path}/opt/orcaslicer/AppRun').exists() ||
            await appImage.exists());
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
      await _downloadToFile(
        _ubuntuRootfsUrl,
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
    }

    // Step 2: Official OrcaSlicer aarch64 AppImage
    onStatus?.call('Checking latest OrcaSlicer ARM64 release…');
    final asset = await fetchLatestArm64Asset();
    if (asset == null) {
      throw Exception('Could not find an aarch64 Linux AppImage in latest OrcaSlicer release.');
    }

    onStatus?.call('Downloading OrcaSlicer ${asset.tag} (ARM64)…');
    final appImage = await orcaAppImageFile();
    await _downloadToFile(
      asset.url,
      appImage,
      expectedBytes: asset.size,
      onProgress: (p) => onProgress?.call(0.45 + p * 0.55),
    );

    onStatus?.call('Downloaded OrcaSlicer ${asset.tag}');
    return asset.tag;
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
        'libproot.so is not bundled in this APK yet. Place libproot.so (+ libtalloc.so) in android/app/src/main/jniLibs/arm64-v8a/, or configure a Remote Slice Server URL in Slice → Settings.',
      );
    }

    final rfs = await rootfsDir();
    if (!await File('${rfs.path}/bin/sh').exists()) {
      throw StateError(
        'Ubuntu ARM64 rootfs is not installed. Run setup in Printers → Dependencies & Updates.',
      );
    }

    final root = await envRoot();
    final jobDir = Directory(
      '${root.path}/job_${DateTime.now().millisecondsSinceEpoch}',
    );
    await jobDir.create(recursive: true);
    final outDir = Directory('${jobDir.path}/out');
    await outDir.create(recursive: true);

    await File('${jobDir.path}/$filename').writeAsBytes(modelBytes);
    await File('${jobDir.path}/machine.json').writeAsString(jsonEncode(machineJson));
    await File('${jobDir.path}/process.json').writeAsString(jsonEncode(processJson));
    await File('${jobDir.path}/filament.json').writeAsString(jsonEncode(filamentJson));

    final orcaCmd = await File('${rfs.path}/opt/orcaslicer/AppRun').exists()
        ? '/opt/orcaslicer/AppRun'
        : '/orca-slicer-aarch64.AppImage';

    final appImage = await orcaAppImageFile();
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
      if (await appImage.exists()) ...['-b', '${appImage.path}:/orca-slicer-aarch64.AppImage'],
      '-w',
      '/work',
      '/usr/bin/env',
      '-i',
      'HOME=/root',
      'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
      'xvfb-run',
      '-a',
      orcaCmd,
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

    final prootDir = File(prootPath).parent.path;
    final tmpDir = Directory('${root.path}/tmp');
    if (!await tmpDir.exists()) await tmpDir.create(recursive: true);

    final logs = StringBuffer();
    onLog?.call('Running OrcaSlicer inside proot…');
    final proc = await Process.start(
      prootPath,
      args,
      environment: {
        'PROOT_TMP_DIR': tmpDir.path,
        'LD_LIBRARY_PATH': prootDir,
      },
    );

    final outSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
      logs.writeln(l);
      onLog?.call(l);
    });
    final errSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
      logs.writeln(l);
      onLog?.call(l);
    });

    final code = await proc.exitCode;
    await outSub.cancel();
    await errSub.cancel();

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
    final outBytes = await gcodeFile.readAsBytes();
    try {
      await jobDir.delete(recursive: true);
    } catch (_) {}
    return outBytes;
  }
}
