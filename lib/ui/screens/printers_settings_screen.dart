import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models/printer_models.dart';

const _flashforgeModels = <String>[
  'Adventurer 3 Series',
  'Adventurer 5M',
  'Adventurer 5M Pro',
  'Adventurer A5',
  'AD5X',
  'Creator 5',
  'Creator 5 Pro',
  'Guider 2s',
  'Guider 3 Ultra',
  'Guider 4',
  'Guider 4 Pro',
  'Other / Custom',
];

class PrintersSettingsScreen extends StatelessWidget {
  final bool showAppBar;

  const PrintersSettingsScreen({super.key, this.showAppBar = true});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final activeId = state.activePrinter?.id;

    return CustomScrollView(
      slivers: [
        if (showAppBar)
          SliverAppBar(
            floating: true,
            title: const Text('Printers'),
            actions: [
              IconButton.filledTonal(
                tooltip: 'Add printer',
                onPressed: () => _showPrinterEditor(context, state),
                icon: const Icon(Icons.add_rounded),
              ),
              const SizedBox(width: 12),
            ],
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: state.printers.isEmpty
                    ? Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.router_outlined,
                                    size: 36,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No printers added yet',
                                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Add a Klipper / Moonraker or Stock FlashForge LAN printer to get started.',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 14),
                                  FilledButton.tonalIcon(
                                    onPressed: () => _showPrinterEditor(context, state),
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Add Printer'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (ctx, constraints) {
                          final w = constraints.maxWidth;
                          final cols = w >= 1060
                              ? 3
                              : w >= 680
                                  ? 2
                                  : 1;
                          const gap = 12.0;
                          final cardWidth = cols == 1
                              ? w
                              : (w - gap * (cols - 1)) / cols;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!showAppBar) ...[
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FilledButton.tonalIcon(
                                    onPressed: () =>
                                        _showPrinterEditor(context, state),
                                    icon: const Icon(Icons.add_rounded, size: 18),
                                    label: const Text('Add Printer'),
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              Wrap(
                                spacing: gap,
                                runSpacing: gap,
                                children: state.printers.map((p) {
                              final isActive = p.id == activeId;
                              return SizedBox(
                                width: cardWidth,
                                child: Card(
                                  margin: EdgeInsets.zero,
                                  color: isActive
                                      ? scheme.primaryContainer.withValues(alpha: 0.4)
                                      : scheme.surfaceContainer,
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => state.selectPrinter(p.id),
                                    child: Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 44,
                                            height: 44,
                                            decoration: BoxDecoration(
                                              color: p.colorValue != null
                                                  ? Color(p.colorValue!)
                                                  : (isActive
                                                      ? scheme.primary
                                                      : scheme.surfaceContainerHighest),
                                              borderRadius: BorderRadius.circular(14),
                                            ),
                                            child: Icon(
                                              printerIconForKey(p.iconKey),
                                              color: p.colorValue != null
                                                  ? Colors.white
                                                  : (isActive
                                                      ? scheme.onPrimary
                                                      : scheme.onSurfaceVariant),
                                            ),
                                          ),
                                          const SizedBox(width: 14),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  p.name,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .titleSmall
                                                      ?.copyWith(
                                                        fontWeight: FontWeight.w700,
                                                      ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '${p.protocol.label} • ${p.host}:${p.port}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: scheme.onSurfaceVariant,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Edit printer',
                                            onPressed: () => _showPrinterEditor(
                                              context,
                                              state,
                                              existing: p,
                                            ),
                                            icon: const Icon(Icons.edit_outlined),
                                          ),
                                          IconButton(
                                            tooltip: 'Delete printer',
                                            onPressed: () async {
                                              final confirmed = await showDialog<bool>(
                                                context: context,
                                                builder: (ctx) => AlertDialog(
                                                  title: const Text('Remove printer'),
                                                  content: Text('Remove "${p.name}" from saved printers?'),
                                                  actions: [
                                                    TextButton(
                                                      onPressed: () => Navigator.of(ctx).pop(false),
                                                      child: const Text('Cancel'),
                                                    ),
                                                    FilledButton(
                                                      style: FilledButton.styleFrom(
                                                        backgroundColor: Theme.of(ctx).colorScheme.error,
                                                        foregroundColor: Theme.of(ctx).colorScheme.onError,
                                                      ),
                                                      onPressed: () => Navigator.of(ctx).pop(true),
                                                      child: const Text('Remove'),
                                                    ),
                                                  ],
                                                ),
                                              );
                                              if (confirmed == true) {
                                                state.deletePrinter(p.id);
                                              }
                                            },
                                            icon: const Icon(Icons.delete_outline_rounded),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                              ),
                            ],
                          );
                        },
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _showPrinterEditor(
    BuildContext context,
    AppState state, {
    PrinterConfig? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final hostCtrl = TextEditingController(text: existing?.host ?? '');
    final portCtrl = TextEditingController(text: (existing?.port ?? 7125).toString());
    final serialCtrl = TextEditingController(text: existing?.serialNumber ?? '');
    final checkCtrl = TextEditingController(text: existing?.checkCode ?? '');
    final cameraCtrl = TextEditingController(text: existing?.cameraUrl ?? '');
    var selectedModel = _flashforgeModels.contains(existing?.model)
        ? existing!.model
        : _flashforgeModels.first;
    var protocol = existing?.protocol ?? PrinterProtocol.moonraker;
    var hasIfs = existing?.hasIfs ?? false;
    var iconKey = existing?.iconKey ?? 'view_in_ar';
    int? colorValue = existing?.colorValue;

    final saved = await showDialog<PrinterConfig>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Printer' : 'Edit Printer'),
          content: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<PrinterProtocol>(
                  isExpanded: true,
                  menuMaxHeight: 320,
                  borderRadius: BorderRadius.circular(16),
                  initialValue: protocol,
                  decoration: const InputDecoration(labelText: 'Firmware Protocol'),
                  items: PrinterProtocol.values
                      .map((p) => DropdownMenuItem(value: p, child: Text(p.label)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setDialogState(() {
                        protocol = v;
                        portCtrl.text = v.defaultPort.toString();
                      });
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Display Name'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  menuMaxHeight: 320,
                  borderRadius: BorderRadius.circular(16),
                  initialValue: selectedModel,
                  decoration: const InputDecoration(labelText: 'Printer Model'),
                  items: _flashforgeModels
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedModel = v);
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: hostCtrl,
                  decoration: const InputDecoration(
                    labelText: 'IP / Host',
                    hintText: 'e.g. 192.168.1.50',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: portCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Port'),
                ),
                if (protocol == PrinterProtocol.flashforgeLan) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: serialCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Serial Number',
                      helperText: 'Found on printer under Settings > Network > LAN Only Mode',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: checkCtrl,
                    decoration: const InputDecoration(labelText: 'CheckCode'),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: cameraCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Camera Stream URL',
                    hintText: 'Leave blank to auto-detect from printer',
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Printer Icon',
                    style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kPrinterIconOptions.entries.map((entry) {
                    final selected = entry.key == iconKey;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setDialogState(() => iconKey = entry.key),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: selected
                              ? Theme.of(ctx).colorScheme.primary
                              : Theme.of(ctx).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          entry.value,
                          size: 20,
                          color: selected
                              ? Theme.of(ctx).colorScheme.onPrimary
                              : Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Printer Color',
                    style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kPrinterColorOptions.map((c) {
                    final selected = colorValue == c.toARGB32();
                    return InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => setDialogState(() => colorValue = c.toARGB32()),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: selected
                              ? Border.all(
                                  color: Theme.of(ctx).colorScheme.onSurface,
                                  width: 2.5,
                                )
                              : null,
                        ),
                        child: selected
                            ? const Icon(Icons.check_rounded, color: Colors.white, size: 18)
                            : null,
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Multi-material / IFS support'),
                  value: hasIfs,
                  onChanged: (v) => setDialogState(() => hasIfs = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final host = hostCtrl.text.trim();
                if (host.isEmpty) return;
                final cfg = PrinterConfig(
                  id: existing?.id ?? 'p-${DateTime.now().millisecondsSinceEpoch}',
                  name: nameCtrl.text.trim().isEmpty
                      ? host
                      : nameCtrl.text.trim(),
                  model: selectedModel,
                  host: host,
                  port: int.tryParse(portCtrl.text.trim()) ?? protocol.defaultPort,
                  protocol: protocol,
                  serialNumber: serialCtrl.text.trim(),
                  checkCode: checkCtrl.text.trim(),
                  cameraUrl: cameraCtrl.text.trim(),
                  hasIfs: hasIfs,
                  iconKey: iconKey,
                  colorValue: colorValue,
                );
                Navigator.pop(ctx, cfg);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved != null) {
      await state.upsertPrinter(saved, makeActive: existing == null);
    }
  }
}
