import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_state.dart';
import '../../core/catalog/builtin_models.dart';
import '../../core/catalog/model_catalog_service.dart';
import '../../core/models/catalog_model.dart';
import '../../slicer/stl_parser.dart';
import '../screens/settings_screen.dart';

/// Unified model browser combining all configured official APIs and a local
/// saved models list into one searchable, sanitized card grid.
class ModelCatalogPanel extends StatefulWidget {
  final void Function(String fileName, Uint8List bytes) onLoadStl;

  const ModelCatalogPanel({
    super.key,
    required this.onLoadStl,
  });

  @override
  State<ModelCatalogPanel> createState() => _ModelCatalogPanelState();
}

class _ModelCatalogPanelState extends State<ModelCatalogPanel> {
  final _searchCtrl = TextEditingController();
  CatalogSource? _sourceFilter;
  bool _showSavedOnly = false;
  bool _loading = false;
  String? _downloadingKey;
  List<CatalogModelItem> _items = const [];
  List<String> _errors = const [];
  bool _initialized = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _runSearch();
    }
  }

  Future<void> _runSearch() async {
    final state = context.read<AppState>();
    setState(() {
      _loading = true;
      _errors = const [];
    });
    final res = await ModelCatalogService.searchAll(
      query: _searchCtrl.text,
      config: state.catalogConfig,
      sourceFilter: _sourceFilter,
    );
    if (!mounted) return;
    setState(() {
      _items = res.items;
      _errors = res.errors;
      _loading = false;
    });
  }

  Future<void> _handleDownload(CatalogModelItem item) async {
    final state = context.read<AppState>();
    if (!item.canDirectDownload) {
      if (item.pageUrl != null && item.pageUrl!.isNotEmpty) {
        final uri = Uri.tryParse(item.pageUrl!);
        if (uri != null) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      }
      return;
    }

    setState(() => _downloadingKey = item.key);
    try {
      final bytes = await ModelCatalogService.downloadStl(
        item: item,
        config: state.catalogConfig,
      );
      if (!mounted) return;
      state.saveCatalogModel(item, bytes);
      widget.onLoadStl(item.fileName, bytes);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Download failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _downloadingKey = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cfg = state.catalogConfig;
    final saved = state.savedCatalogModels;
    final scheme = Theme.of(context).colorScheme;

    final hasAnyRemote = cfg.hasThingiverse ||
        cfg.hasMyMiniFactory ||
        cfg.hasManyfold ||
        cfg.hasCults;

    bool isConfigured(CatalogSource s) {
      switch (s) {
        case CatalogSource.builtin:
          return true;
        case CatalogSource.thingiverse:
          return cfg.hasThingiverse;
        case CatalogSource.myMiniFactory:
          return cfg.hasMyMiniFactory;
        case CatalogSource.manyfold:
          return cfg.hasManyfold;
        case CatalogSource.cults3d:
          return cfg.hasCults;
      }
    }

    final selectedUnconfigured = _sourceFilter != null &&
        !_showSavedOnly &&
        !isConfigured(_sourceFilter!);

    final displaySaved = _showSavedOnly
        ? saved
        : const <SavedCatalogModel>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) {
                          setState(() => _showSavedOnly = false);
                          _runSearch();
                        },
                        decoration: InputDecoration(
                          hintText: 'Search models...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          isDense: true,
                          suffixIcon: _searchCtrl.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {});
                                    _runSearch();
                                  },
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Search',
                      onPressed: _loading
                          ? null
                          : () {
                              setState(() => _showSavedOnly = false);
                              _runSearch();
                            },
                      icon: const Icon(Icons.search_rounded, size: 20),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Configure sources',
                      onPressed: () =>
                          SettingsScreen.showCatalogDialog(context, state),
                      icon: const Icon(Icons.tune_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: !_showSavedOnly && _sourceFilter == null,
                      onSelected: (_) {
                        setState(() {
                          _showSavedOnly = false;
                          _sourceFilter = null;
                        });
                        _runSearch();
                      },
                    ),
                    for (final s in CatalogSource.values)
                      ChoiceChip(
                        avatar: isConfigured(s)
                            ? null
                            : Icon(
                                Icons.lock_outline_rounded,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                        label: Text(s.label),
                        selected: !_showSavedOnly && _sourceFilter == s,
                        onSelected: (_) {
                          setState(() {
                            _showSavedOnly = false;
                            _sourceFilter = s;
                          });
                          if (isConfigured(s)) {
                            _runSearch();
                          }
                        },
                      ),
                    ChoiceChip(
                      label: Text('Saved (${saved.length})'),
                      selected: _showSavedOnly,
                      onSelected: (_) {
                        setState(() => _showSavedOnly = true);
                      },
                    ),
                  ],
                ),
                if (!hasAnyRemote) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Showing built-in models. Add free API keys to search Thingiverse, MyMiniFactory, Manyfold, or Cults3D.',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () =>
                            SettingsScreen.showCatalogDialog(context, state),
                        icon: const Icon(Icons.key_rounded, size: 16),
                        label: const Text('Sources'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_errors.isNotEmpty && !_showSavedOnly) ...[
          const SizedBox(height: 8),
          Card(
            color: scheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _errors.join(' | '),
                style: TextStyle(color: scheme.onErrorContainer, fontSize: 12),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (selectedUnconfigured)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(Icons.key_rounded, size: 36, color: scheme.outline),
                  const SizedBox(height: 8),
                  Text(
                    '${_sourceFilter!.label} is not configured',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Add your official API credentials to search ${_sourceFilter!.label} directly inside Market.',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () =>
                        SettingsScreen.showCatalogDialog(context, state),
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: const Text('Configure Sources'),
                  ),
                ],
              ),
            ),
          )
        else if (_loading && !_showSavedOnly)
          LayoutBuilder(
            builder: (ctx, c) {
              final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
              const spacing = 10.0;
              final itemW = (c.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (var i = 0; i < cols * 2; i++)
                    SizedBox(
                      width: itemW,
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            AspectRatio(
                              aspectRatio: 16 / 9,
                              child: ColoredBox(
                                color: scheme.surfaceContainerHighest,
                                child: const Center(
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    height: 16,
                                    width: 68,
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Container(
                                    height: 14,
                                    width: double.infinity,
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    height: 12,
                                    width: itemW * 0.7,
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Container(
                                    height: 36,
                                    width: double.infinity,
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          )
        else if (_showSavedOnly && displaySaved.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(Icons.folder_open_rounded, size: 36, color: scheme.outline),
                  const SizedBox(height: 8),
                  const Text(
                    'No downloaded models yet',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Models you download or load from Market appear here.',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                  ),
                ],
              ),
            ),
          )
        else if (!_showSavedOnly && _items.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(Icons.search_off_rounded, size: 36, color: scheme.outline),
                  const SizedBox(height: 8),
                  const Text(
                    'No matching models found',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Try another query or add API keys in Settings > Model Catalog Sources.',
                    style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          )
        else
          LayoutBuilder(
            builder: (ctx, c) {
              final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
              const spacing = 10.0;
              final itemW = (c.maxWidth - spacing * (cols - 1)) / cols;
              if (_showSavedOnly) {
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final s in displaySaved)
                      SizedBox(
                        width: itemW,
                        child: _CatalogCard(
                          item: s.item,
                          busy: false,
                          actionLabel: 'Load',
                          onAction: () =>
                              widget.onLoadStl(s.item.fileName, s.bytes),
                          onDelete: () =>
                              state.deleteSavedCatalogModel(s.item.key),
                        ),
                      ),
                  ],
                );
              }
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (final item in _items)
                    SizedBox(
                      width: itemW,
                      child: _CatalogCard(
                        item: item,
                        busy: _downloadingKey == item.key,
                        actionLabel: item.isBuiltin
                            ? 'Load'
                            : (item.canDirectDownload ? 'Download' : 'Open'),
                        onAction: () => _handleDownload(item),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _CatalogCard extends StatelessWidget {
  final CatalogModelItem item;
  final bool busy;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback? onDelete;

  const _CatalogCard({
    required this.item,
    required this.busy,
    required this.actionLabel,
    required this.onAction,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasThumb =
        item.thumbnailUrl != null && item.thumbnailUrl!.isNotEmpty;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              color: scheme.surfaceContainerHighest,
              child: item.thumbnailAsset != null
                  ? Image.asset(
                      item.thumbnailAsset!,
                      fit: BoxFit.cover,
                    )
                  : item.isBuiltin
                      ? _BuiltinMeshThumbnail(
                          modelId: item.id,
                          fileName: item.fileName,
                        )
                  : hasThumb
                      ? Image.network(
                          item.thumbnailUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Center(
                            child: Icon(
                              Icons.view_in_ar_rounded,
                              size: 36,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : Center(
                          child: Icon(
                            Icons.view_in_ar_rounded,
                            size: 36,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    item.source.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: busy ? null : onAction,
                        icon: busy
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Icon(
                                item.isBuiltin
                                    ? Icons.play_arrow_rounded
                                    : (item.canDirectDownload
                                        ? Icons.download_rounded
                                        : Icons.open_in_new_rounded),
                                size: 16,
                              ),
                        label: Text(actionLabel),
                      ),
                    ),
                    if (onDelete != null) ...[
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: 'Remove saved model',
                        onPressed: onDelete,
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BuiltinMeshThumbnail extends StatefulWidget {
  final String modelId;
  final String fileName;

  const _BuiltinMeshThumbnail({
    required this.modelId,
    required this.fileName,
  });

  @override
  State<_BuiltinMeshThumbnail> createState() => _BuiltinMeshThumbnailState();
}

class _BuiltinMeshThumbnailState extends State<_BuiltinMeshThumbnail> {
  static final Map<String, StlMesh> _cache = {};
  StlMesh? _mesh;

  @override
  void initState() {
    super.initState();
    final cached = _cache[widget.modelId];
    if (cached != null) {
      _mesh = cached;
    } else {
      BuiltinModels.loadStl(widget.modelId).then((bytes) {
        if (bytes == null) return;
        final parsed = StlParser.parse(bytes, name: widget.fileName);
        _cache[widget.modelId] = parsed;
        if (mounted) {
          setState(() => _mesh = parsed);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mesh = _mesh;
    if (mesh == null) {
      return Icon(Icons.view_in_ar_rounded, size: 36, color: scheme.onSurfaceVariant);
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: _IsoMeshPainter(
          mesh: mesh,
          baseColor: scheme.primary,
          strokeColor: scheme.onPrimaryContainer.withValues(alpha: 0.25),
          gridColor: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _IsoMeshPainter extends CustomPainter {
  final StlMesh mesh;
  final Color baseColor;
  final Color strokeColor;
  final Color gridColor;

  const _IsoMeshPainter({
    required this.mesh,
    required this.baseColor,
    required this.strokeColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 8;
    const yaw = 0.62;
    const pitch = 0.48;
    final cosY = math.cos(yaw);
    final sinY = math.sin(yaw);
    final cosP = math.cos(pitch);
    final sinP = math.sin(pitch);

    Offset project(double x, double y, double z, double scale) {
      final rx = x * cosY - y * sinY;
      final ry = x * sinY + y * cosY;
      final sy = ry * sinP - z * cosP;
      return Offset(cx + rx * scale, cy + sy * scale);
    }

    final spanX = (mesh.max.x - mesh.min.x).abs();
    final spanY = (mesh.max.y - mesh.min.y).abs();
    final spanZ = (mesh.max.z - mesh.min.z).abs();
    final maxSpan = math.max(1.0, math.max(spanX, math.max(spanY, spanZ)));
    final scale = math.min(size.width, size.height) * 0.68 / maxSpan;
    final midX = (mesh.min.x + mesh.max.x) / 2;
    final midY = (mesh.min.y + mesh.max.y) / 2;
    final midZ = (mesh.min.z + mesh.max.z) / 2;

    // Subtle build-plate diamond under the model
    final pad = maxSpan * 0.65;
    final platePath = Path()
      ..moveTo(project(-pad, -pad, -midZ, scale).dx, project(-pad, -pad, -midZ, scale).dy)
      ..lineTo(project(pad, -pad, -midZ, scale).dx, project(pad, -pad, -midZ, scale).dy)
      ..lineTo(project(pad, pad, -midZ, scale).dx, project(pad, pad, -midZ, scale).dy)
      ..lineTo(project(-pad, pad, -midZ, scale).dx, project(-pad, pad, -midZ, scale).dy)
      ..close();
    canvas.drawPath(platePath, Paint()..color = gridColor.withValues(alpha: 0.16));
    canvas.drawPath(
      platePath,
      Paint()
        ..color = gridColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    final faces = <({Path path, double depth, double shade})>[];
    final total = mesh.triangles.length;
    final step = total > 2800 ? (total / 2800).ceil() : 1;
    for (var i = 0; i < total; i += step) {
      final t = mesh.triangles[i];
      final ax = t.a.x - midX, ay = t.a.y - midY, az = t.a.z - midZ;
      final bx = t.b.x - midX, by = t.b.y - midY, bz = t.b.z - midZ;
      final cx3 = t.c.x - midX, cy3 = t.c.y - midY, cz3 = t.c.z - midZ;

      final ux = bx - ax, uy = by - ay, uz = bz - az;
      final vx = cx3 - ax, vy = cy3 - ay, vz = cz3 - az;
      final nx = uy * vz - uz * vy;
      final ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
      final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen <= 1e-6) continue;
      final nnx = nx / nLen, nny = ny / nLen, nnz = nz / nLen;

      final depth = ((ay + by + cy3) / 3) * cosP + ((az + bz + cz3) / 3) * sinP;
      final light = (nnx * 0.45 + nny * -0.35 + nnz * 0.82).clamp(-1.0, 1.0);
      final shade = 0.52 + 0.48 * light.clamp(0.0, 1.0);

      final p1 = project(ax, ay, az, scale);
      final p2 = project(bx, by, bz, scale);
      final p3 = project(cx3, cy3, cz3, scale);
      faces.add((
        path: Path()
          ..moveTo(p1.dx, p1.dy)
          ..lineTo(p2.dx, p2.dy)
          ..lineTo(p3.dx, p3.dy)
          ..close(),
        depth: depth,
        shade: shade,
      ));
    }

    faces.sort((a, b) => a.depth.compareTo(b.depth));
    final fillPaint = Paint()..style = PaintingStyle.fill;
    final edgePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..color = strokeColor;

    for (final f in faces) {
      final c = Color.lerp(Colors.black, baseColor, f.shade)!;
      fillPaint.color = c;
      canvas.drawPath(f.path, fillPaint);
      canvas.drawPath(f.path, edgePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _IsoMeshPainter oldDelegate) =>
      oldDelegate.mesh != mesh || oldDelegate.baseColor != baseColor;
}
