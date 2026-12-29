import 'dart:typed_data';

enum CatalogSource {
  builtin,
  thingiverse,
  myMiniFactory,
  manyfold,
  cults3d,
}

extension CatalogSourceLabel on CatalogSource {
  String get label {
    switch (this) {
      case CatalogSource.builtin:
        return 'Built-in';
      case CatalogSource.thingiverse:
        return 'Thingiverse';
      case CatalogSource.myMiniFactory:
        return 'MyMiniFactory';
      case CatalogSource.manyfold:
        return 'Manyfold';
      case CatalogSource.cults3d:
        return 'Cults3D';
    }
  }
}

/// Strips HTML tags, emojis, and special characters, keeping only plain ASCII
/// letters, digits, spaces, and basic punctuation, then caps at [maxLength].
String sanitizeCatalogText(String raw, {required int maxLength}) {
  var s = raw.replaceAll(RegExp(r'<[^>]*>'), ' ');
  s = s.replaceAll(RegExp(r'&nbsp;|&#160;', caseSensitive: false), ' ');
  s = s.replaceAll(RegExp(r'&amp;', caseSensitive: false), 'and');
  s = s.replaceAll(RegExp(r'&quot;|&apos;|&#39;|&lt;|&gt;', caseSensitive: false), ' ');
  // Keep only basic ASCII letters, digits, spaces, periods, commas, hyphens, parentheses.
  s = s.replaceAll(RegExp(r'[^a-zA-Z0-9\s.,\-()]'), '');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.length <= maxLength) return s;
  if (maxLength <= 3) return s.substring(0, maxLength);
  return '${s.substring(0, maxLength - 3).trimRight()}...';
}

class CatalogModelItem {
  final String id;
  final CatalogSource source;
  final String title;
  final String description;
  final String? thumbnailUrl;
  final String? thumbnailAsset;
  final String? pageUrl;
  final String? directDownloadUrl;
  final String fileName;
  final bool canDirectDownload;
  final bool isBuiltin;

  const CatalogModelItem({
    required this.id,
    required this.source,
    required this.title,
    required this.description,
    required this.fileName,
    this.thumbnailUrl,
    this.thumbnailAsset,
    this.pageUrl,
    this.directDownloadUrl,
    this.canDirectDownload = true,
    this.isBuiltin = false,
  });

  String get key => '${source.name}:$id';
}

class SavedCatalogModel {
  final CatalogModelItem item;
  final Uint8List bytes;
  final DateTime savedAt;

  const SavedCatalogModel({
    required this.item,
    required this.bytes,
    required this.savedAt,
  });
}
