import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/catalog_model.dart';
import 'builtin_models.dart';

class CatalogQueryResult {
  final List<CatalogModelItem> items;
  final List<String> errors;

  const CatalogQueryResult({
    required this.items,
    required this.errors,
  });
}

class CatalogConfig {
  final String thingiverseToken;
  final String myMiniFactoryKey;
  final String cultsUsername;
  final String cultsApiKey;
  final String manyfoldUrl;
  final String manyfoldToken;

  const CatalogConfig({
    this.thingiverseToken = '',
    this.myMiniFactoryKey = '',
    this.cultsUsername = '',
    this.cultsApiKey = '',
    this.manyfoldUrl = '',
    this.manyfoldToken = '',
  });

  bool get hasThingiverse => thingiverseToken.trim().isNotEmpty;
  bool get hasMyMiniFactory => myMiniFactoryKey.trim().isNotEmpty;
  bool get hasCults =>
      cultsUsername.trim().isNotEmpty && cultsApiKey.trim().isNotEmpty;
  bool get hasManyfold => manyfoldUrl.trim().isNotEmpty;
}

/// Searches all configured official 3D model APIs in parallel and merges
/// sanitized results into one unified list. No web page scraping is used.
class ModelCatalogService {
  static const _titleLimit = 48;
  static const _descLimit = 110;
  static const _timeout = Duration(seconds: 12);

  static Future<CatalogQueryResult> searchAll({
    required String query,
    required CatalogConfig config,
    CatalogSource? sourceFilter,
  }) async {
    final trimmed = query.trim();
    final errors = <String>[];
    final futures = <Future<List<CatalogModelItem>>>[];

    bool want(CatalogSource s) => sourceFilter == null || sourceFilter == s;

    if (want(CatalogSource.builtin)) {
      futures.add(Future.value(_searchBuiltin(trimmed)));
    }
    if (want(CatalogSource.thingiverse) && config.hasThingiverse) {
      futures.add(_safe(
        'Thingiverse',
        () => _searchThingiverse(trimmed, config.thingiverseToken.trim()),
        errors,
      ));
    }
    if (want(CatalogSource.myMiniFactory) && config.hasMyMiniFactory) {
      futures.add(_safe(
        'MyMiniFactory',
        () => _searchMyMiniFactory(trimmed, config.myMiniFactoryKey.trim()),
        errors,
      ));
    }
    if (want(CatalogSource.manyfold) && config.hasManyfold) {
      futures.add(_safe(
        'Manyfold',
        () => _searchManyfold(
          trimmed,
          config.manyfoldUrl.trim(),
          config.manyfoldToken.trim(),
        ),
        errors,
      ));
    }
    if (want(CatalogSource.cults3d) && config.hasCults) {
      futures.add(_safe(
        'Cults3D',
        () => _searchCults3d(
          trimmed,
          config.cultsUsername.trim(),
          config.cultsApiKey.trim(),
        ),
        errors,
      ));
    }

    final chunks = await Future.wait(futures);
    final merged = <CatalogModelItem>[];
    for (final c in chunks) {
      merged.addAll(c);
    }
    return CatalogQueryResult(items: merged, errors: errors);
  }

  static Future<List<CatalogModelItem>> _safe(
    String name,
    Future<List<CatalogModelItem>> Function() run,
    List<String> errors,
  ) async {
    try {
      return await run();
    } catch (e) {
      errors.add('$name: $e');
      return const [];
    }
  }

  static List<CatalogModelItem> _searchBuiltin(String query) {
    if (query.isEmpty) return BuiltinModels.items;
    final q = query.toLowerCase();
    return BuiltinModels.items
        .where(
          (i) =>
              i.title.toLowerCase().contains(q) ||
              i.description.toLowerCase().contains(q),
        )
        .toList();
  }

  static Future<List<CatalogModelItem>> _searchThingiverse(
    String query,
    String token,
  ) async {
    final term = query.isEmpty ? 'calibration' : query;
    final uri = Uri.parse(
      'https://api.thingiverse.com/search/${Uri.encodeComponent(term)}?type=things&per_page=10',
    );
    final resp = await http
        .get(uri, headers: {'Authorization': 'Bearer $token'})
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
    final hits = (jsonMap['hits'] as List<dynamic>? ?? const []);
    return hits.map((raw) {
      final m = raw as Map<String, dynamic>;
      final id = '${m['id']}';
      final name = sanitizeCatalogText(
        '${m['name'] ?? 'Thingiverse Model'}',
        maxLength: _titleLimit,
      );
      final creator = m['creator'] is Map
          ? sanitizeCatalogText('${m['creator']['name'] ?? ''}', maxLength: 32)
          : '';
      final descRaw = '${m['description'] ?? ''}';
      final desc = descRaw.trim().isNotEmpty
          ? sanitizeCatalogText(descRaw, maxLength: _descLimit)
          : (creator.isNotEmpty
              ? 'Published by $creator on Thingiverse.'
              : 'Model from Thingiverse.');
      final fileSlug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      return CatalogModelItem(
        id: id,
        source: CatalogSource.thingiverse,
        title: name.isEmpty ? 'Thingiverse Model' : name,
        description: desc,
        thumbnailUrl: m['thumbnail'] as String?,
        pageUrl: m['public_url'] as String? ?? 'https://www.thingiverse.com/thing:$id',
        fileName: '${fileSlug.isEmpty ? 'thing_$id' : fileSlug}.stl',
        canDirectDownload: true,
      );
    }).toList();
  }

  static Future<List<CatalogModelItem>> _searchMyMiniFactory(
    String query,
    String apiKey,
  ) async {
    final term = query.isEmpty ? 'calibration' : query;
    final uri = Uri.parse(
      'https://www.myminifactory.com/api/v2/search?q=${Uri.encodeComponent(term)}&per_page=10&key=${Uri.encodeComponent(apiKey)}',
    );
    final resp = await http.get(uri).timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
    final items = (jsonMap['items'] as List<dynamic>? ?? const []);
    return items.map((raw) {
      final m = raw as Map<String, dynamic>;
      final id = '${m['id']}';
      final name = sanitizeCatalogText(
        '${m['name'] ?? 'MyMiniFactory Model'}',
        maxLength: _titleLimit,
      );
      final desc = sanitizeCatalogText(
        '${m['description'] ?? 'Model from MyMiniFactory.'}',
        maxLength: _descLimit,
      );
      String? thumb;
      final images = m['images'] as List<dynamic>?;
      if (images != null && images.isNotEmpty && images.first is Map) {
        final img = images.first as Map<String, dynamic>;
        final small = img['thumbnail'];
        if (small is Map && small['url'] is String) {
          thumb = small['url'] as String;
        }
      }
      final fileSlug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      return CatalogModelItem(
        id: id,
        source: CatalogSource.myMiniFactory,
        title: name.isEmpty ? 'MyMiniFactory Model' : name,
        description: desc.isEmpty ? 'Model from MyMiniFactory.' : desc,
        thumbnailUrl: thumb,
        pageUrl: m['url'] as String?,
        fileName: '${fileSlug.isEmpty ? 'mmf_$id' : fileSlug}.stl',
        canDirectDownload: false,
      );
    }).toList();
  }

  static Future<List<CatalogModelItem>> _searchManyfold(
    String query,
    String baseUrl,
    String token,
  ) async {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    final qParam = query.isEmpty ? '' : '?q=${Uri.encodeComponent(query)}';
    final uri = Uri.parse('$cleanBase/models$qParam');
    final headers = <String, String>{
      'Accept': 'application/vnd.manyfold.v0+json, application/json;q=0.5',
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
    final resp = await http.get(uri, headers: headers).timeout(_timeout);
    if (resp.statusCode == 401) {
      throw Exception('API token required (add one in Sources)');
    }
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    final list = decoded is List
        ? decoded
        : (decoded is Map ? (decoded['items'] ?? decoded['models'] ?? const []) : const [])
            as List<dynamic>;
    return list.take(12).map((raw) {
      final m = raw as Map<String, dynamic>;
      final id = '${m['id'] ?? m['public_id'] ?? m['slug'] ?? ''}';
      final name = sanitizeCatalogText(
        '${m['name'] ?? 'Manyfold Model'}',
        maxLength: _titleLimit,
      );
      final desc = sanitizeCatalogText(
        '${m['notes'] ?? m['description'] ?? 'Self-hosted model from Manyfold.'}',
        maxLength: _descLimit,
      );
      final fileSlug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      return CatalogModelItem(
        id: id.isEmpty ? fileSlug : id,
        source: CatalogSource.manyfold,
        title: name.isEmpty ? 'Manyfold Model' : name,
        description: desc.isEmpty ? 'Self-hosted model from Manyfold.' : desc,
        pageUrl: '$cleanBase/models/$id',
        directDownloadUrl: m['download_url'] as String?,
        fileName: '${fileSlug.isEmpty ? 'manyfold_$id' : fileSlug}.stl',
        canDirectDownload: m['download_url'] is String,
      );
    }).toList();
  }

  static Future<List<CatalogModelItem>> _searchCults3d(
    String query,
    String username,
    String apiKey,
  ) async {
    final auth = base64Encode(utf8.encode('$username:$apiKey'));
    final gql = jsonEncode({
      'query':
          '{ creationsSearchBatch(limit: 10, query: ${jsonEncode(query.isEmpty ? 'calibration' : query)}) { results { id name description url illustrationImageUrl } } }',
    });
    final resp = await http
        .post(
          Uri.parse('https://cults3d.com/graphql'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Basic $auth',
          },
          body: gql,
        )
        .timeout(_timeout);
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final jsonMap = jsonDecode(resp.body) as Map<String, dynamic>;
    final batch = jsonMap['data']?['creationsSearchBatch'];
    final results = (batch is Map ? batch['results'] : null) as List<dynamic>? ?? const [];
    return results.map((raw) {
      final m = raw as Map<String, dynamic>;
      final id = '${m['id']}';
      final name = sanitizeCatalogText(
        '${m['name'] ?? 'Cults3D Model'}',
        maxLength: _titleLimit,
      );
      final desc = sanitizeCatalogText(
        '${m['description'] ?? 'Model from Cults3D.'}',
        maxLength: _descLimit,
      );
      final fileSlug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
      return CatalogModelItem(
        id: id,
        source: CatalogSource.cults3d,
        title: name.isEmpty ? 'Cults3D Model' : name,
        description: desc.isEmpty ? 'Model from Cults3D.' : desc,
        thumbnailUrl: m['illustrationImageUrl'] as String?,
        pageUrl: m['url'] as String?,
        fileName: '${fileSlug.isEmpty ? 'cults_$id' : fileSlug}.stl',
        canDirectDownload: false,
      );
    }).toList();
  }

  /// Downloads raw STL bytes for supported direct-download sources.
  static Future<Uint8List> downloadStl({
    required CatalogModelItem item,
    required CatalogConfig config,
  }) async {
    if (item.source == CatalogSource.builtin) {
      final bytes = await BuiltinModels.loadStl(item.id);
      if (bytes == null) throw Exception('Built-in model not found.');
      return bytes;
    }

    if (item.source == CatalogSource.thingiverse) {
      if (!config.hasThingiverse) {
        throw Exception('Thingiverse API token is not configured.');
      }
      final filesUri = Uri.parse(
        'https://api.thingiverse.com/things/${item.id}/files',
      );
      final filesResp = await http
          .get(
            filesUri,
            headers: {'Authorization': 'Bearer ${config.thingiverseToken.trim()}'},
          )
          .timeout(_timeout);
      if (filesResp.statusCode != 200) {
        throw Exception('Failed to list Thingiverse files (HTTP ${filesResp.statusCode}).');
      }
      final files = jsonDecode(filesResp.body) as List<dynamic>;
      final stlEntry = files.cast<Map<String, dynamic>>().firstWhere(
            (f) => '${f['name'] ?? ''}'.toLowerCase().endsWith('.stl'),
            orElse: () => throw Exception('No STL file found in this Thingiverse item.'),
          );
      final dlUrl = stlEntry['download_url'] as String?;
      if (dlUrl == null || dlUrl.isEmpty) {
        throw Exception('Missing Thingiverse download URL.');
      }
      final dlResp = await http
          .get(
            Uri.parse(dlUrl),
            headers: {'Authorization': 'Bearer ${config.thingiverseToken.trim()}'},
          )
          .timeout(const Duration(seconds: 30));
      if (dlResp.statusCode != 200) {
        throw Exception('Failed to download STL (HTTP ${dlResp.statusCode}).');
      }
      return dlResp.bodyBytes;
    }

    if (item.directDownloadUrl != null && item.directDownloadUrl!.isNotEmpty) {
      final headers = <String, String>{};
      if (item.source == CatalogSource.manyfold &&
          config.manyfoldToken.trim().isNotEmpty) {
        headers['Authorization'] = 'Bearer ${config.manyfoldToken.trim()}';
      }
      final resp = await http
          .get(Uri.parse(item.directDownloadUrl!), headers: headers)
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw Exception('Failed to download STL (HTTP ${resp.statusCode}).');
      }
      return resp.bodyBytes;
    }

    throw Exception('Direct download is not available for ${item.source.label}.');
  }
}
