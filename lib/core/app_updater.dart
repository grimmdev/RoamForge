import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String releaseUrl;
  final String? downloadUrl;
  final String? assetName;
  final String notes;
  final bool hasUpdate;

  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseUrl,
    this.downloadUrl,
    this.assetName,
    this.notes = '',
    required this.hasUpdate,
  });
}

/// Checks GitHub Releases for `grimmdev/RoamForge` and displays an update
/// modal linking straight to the matching platform binary (Android / Desktop).
class AppUpdater {
  static const String repoUrl = 'https://github.com/grimmdev/RoamForge';
  static const String _latestReleaseApi =
      'https://api.github.com/repos/grimmdev/RoamForge/releases/latest';

  static Future<String> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return '1.0.0';
    }
  }

  /// Compares two semantic version strings (ignoring leading `v` and build metadata).
  static bool isNewerVersion(String latest, String current) {
    List<int> parseParts(String v) {
      final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
      return clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    }

    final a = parseParts(latest);
    final b = parseParts(current);
    final maxLen = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < maxLen; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av > bv) return true;
      if (av < bv) return false;
    }
    return false;
  }

  static ({String? url, String? name}) _pickPlatformAsset(List<dynamic> assets) {
    for (final raw in assets) {
      final a = raw as Map<String, dynamic>;
      final name = (a['name'] as String? ?? '');
      final lower = name.toLowerCase();
      final url = a['browser_download_url'] as String?;
      if (url == null) continue;

      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          lower.endsWith('.apk')) {
        return (url: url, name: name);
      }
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.windows &&
          lower.contains('windows') &&
          lower.endsWith('.zip')) {
        return (url: url, name: name);
      }
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.linux &&
          lower.contains('linux') &&
          lower.endsWith('.tar.gz')) {
        return (url: url, name: name);
      }
    }
    return (url: null, name: null);
  }

  static Future<AppUpdateInfo?> checkForUpdate() async {
    final current = await getCurrentVersion();
    final res = await http
        .get(
          Uri.parse(_latestReleaseApi),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'RoamForge-App',
          },
        )
        .timeout(const Duration(seconds: 8));

    if (res.statusCode != 200) return null;

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final tag = (data['tag_name'] as String? ?? '').trim();
    if (tag.isEmpty) return null;

    final releaseUrl = data['html_url'] as String? ?? '$repoUrl/releases/latest';
    final notes = (data['body'] as String? ?? '').trim();
    final picked = _pickPlatformAsset(data['assets'] as List<dynamic>? ?? const []);

    return AppUpdateInfo(
      currentVersion: current,
      latestVersion: tag,
      releaseUrl: releaseUrl,
      downloadUrl: picked.url,
      assetName: picked.name,
      notes: notes,
      hasUpdate: isNewerVersion(tag, current),
    );
  }

  static Future<void> openUrl(String url) async {
    final uri = Uri.parse(url);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  static Future<void> checkAndPrompt(
    BuildContext context, {
    bool notifyIfUpToDate = false,
    bool notifyOnError = false,
  }) async {
    try {
      final info = await checkForUpdate();
      if (!context.mounted) return;

      if (info == null) {
        if (notifyOnError) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No published releases found yet.')),
          );
        }
        return;
      }

      if (!info.hasUpdate) {
        if (notifyIfUpToDate) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('RoamForge ${info.currentVersion} is up to date.')),
          );
        }
        return;
      }

      await showDialog<void>(
        context: context,
        builder: (ctx) {
          final scheme = Theme.of(ctx).colorScheme;
          return AlertDialog(
            icon: Icon(Icons.system_update_rounded, color: scheme.primary, size: 30),
            title: const Text('Update Available'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A new version of RoamForge is ready: ${info.latestVersion} (you have v${info.currentVersion}).',
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                  if (info.assetName != null) ...[
                    const SizedBox(height: 10),
                    Chip(
                      avatar: const Icon(Icons.download_rounded, size: 16),
                      label: Text(info.assetName!),
                    ),
                  ],
                  if (info.notes.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(maxHeight: 160),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SingleChildScrollView(
                        child: Text(
                          info.notes,
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Later'),
              ),
              OutlinedButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openUrl(info.releaseUrl);
                },
                child: const Text('Release Notes'),
              ),
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  openUrl(info.downloadUrl ?? info.releaseUrl);
                },
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download'),
              ),
            ],
          );
        },
      );
    } catch (e) {
      if (notifyOnError && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not check for updates: $e')),
        );
      }
    }
  }
}
