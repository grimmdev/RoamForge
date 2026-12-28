import 'package:flutter/foundation.dart';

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
  final double progress;
  final String? errorMessage;

  const DependencyItem({
    required this.id,
    required this.title,
    required this.description,
    this.status = DependencyStatus.notApplicable,
    this.installedVersion,
    this.latestVersion,
    this.installPath,
    this.downloadUrl,
    this.expectedBytes,
    this.progress = 1.0,
    this.errorMessage,
  });
}

/// Web stub: slicing and profiles are already hosted on the RoamForge server.
class DependencyManager extends ChangeNotifier {
  final HybridEncryptedStore store;

  DependencyManager({required this.store});

  static const _fallbackItem = DependencyItem(
    id: DependencyId.orcaSlicerEngine,
    title: 'RoamForge Server Slicer',
    description: 'Hosted directly by this server.',
    status: DependencyStatus.installed,
  );

  bool get firstRunComplete => true;
  bool get checking => false;
  bool get hasMissing => false;
  bool get hasUpdates => false;
  bool get allReady => true;
  List<DependencyItem> get items => const [_fallbackItem];

  DependencyItem itemFor(DependencyId id) => _fallbackItem;

  Future<void> init({bool autoCheck = true}) async {}

  Future<void> markFirstRunComplete() async {}

  Future<void> checkAll() async {}

  Future<void> installOrUpdate(DependencyId id) async {}

  Future<void> installAllMissingOrOutdated() async {}
}
