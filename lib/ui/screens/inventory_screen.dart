import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models/filament_spool.dart';

const _spoolMaterials = <String>[
  'PLA',
  'PLA+',
  'PLA-CF',
  'PETG',
  'PETG-CF',
  'ABS',
  'ASA',
  'TPU',
  'SILK',
  'PA',
  'PC',
  'Support',
];

const _spoolColors = <Color>[
  Color(0xFF1E1E1E),
  Color(0xFFFFFFFF),
  Color(0xFF9E9E9E),
  Color(0xFFE53935),
  Color(0xFFFB8C00),
  Color(0xFFFDD835),
  Color(0xFF43A047),
  Color(0xFF00ACC1),
  Color(0xFF1E88E5),
  Color(0xFF8E24AA),
  Color(0xFFD81B60),
  Color(0xFF6D4C41),
];

class InventoryScreen extends StatelessWidget {
  final bool showAppBar;

  const InventoryScreen({super.key, this.showAppBar = true});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final spools = state.spools;

    return CustomScrollView(
      slivers: [
        if (showAppBar)
          SliverAppBar(
            floating: true,
            title: const Text('Inventory'),
            actions: [
              IconButton.filledTonal(
                tooltip: 'Add spool',
                onPressed: () => _showSpoolEditor(context, state),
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
                constraints: const BoxConstraints(maxWidth: 1180),
                child: spools.isEmpty
                    ? Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 500),
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.inventory_2_outlined,
                                    size: 40,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No spools added yet',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Track filament colors, materials, remaining grams, and assign spools to printer slots.',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 14),
                                  FilledButton.tonalIcon(
                                    onPressed: () =>
                                        _showSpoolEditor(context, state),
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Add Spool'),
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
                              Row(
                                children: [
                                  Expanded(
                                    child: Card(
                                      margin: EdgeInsets.zero,
                                      child: SwitchListTile(
                                        dense: true,
                                        title: const Text(
                                          'Auto-deduct filament on complete',
                                          style: TextStyle(fontWeight: FontWeight.w600),
                                        ),
                                        subtitle: const Text(
                                          'Subtracts reported print grams from the active linked spool',
                                        ),
                                        value: state.autoDeductFilament,
                                        onChanged: state.setAutoDeductFilament,
                                      ),
                                    ),
                                  ),
                                  if (!showAppBar) ...[
                                    const SizedBox(width: 12),
                                    FilledButton.tonalIcon(
                                      onPressed: () =>
                                          _showSpoolEditor(context, state),
                                      icon: const Icon(Icons.add_rounded, size: 18),
                                      label: const Text('Add Spool'),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: gap,
                                runSpacing: gap,
                                children: spools.map((spool) {
                              final low = spool.remainingGrams < 150;
                              final remFrac = spool.totalGrams <= 0
                                  ? 0.0
                                  : (spool.remainingGrams / spool.totalGrams)
                                      .clamp(0.0, 1.0);
                              return SizedBox(
                                width: cardWidth,
                                child: Card(
                                  margin: EdgeInsets.zero,
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              width: 34,
                                              height: 34,
                                              decoration: BoxDecoration(
                                                color: Color(spool.colorHex),
                                                shape: BoxShape.circle,
                                                border: Border.all(
                                                  color: scheme.outlineVariant,
                                                  width: 1.5,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    spool.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .titleSmall
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                  ),
                                                  Text(
                                                    [
                                                      spool.material,
                                                      if (spool.brand.isNotEmpty)
                                                        spool.brand,
                                                    ].join(' • '),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall
                                                        ?.copyWith(
                                                          color: scheme
                                                              .onSurfaceVariant,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            IconButton(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              tooltip: 'Edit spool',
                                              onPressed: () => _showSpoolEditor(
                                                context,
                                                state,
                                                existing: spool,
                                              ),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 19,
                                              ),
                                            ),
                                            IconButton(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              tooltip: 'Delete spool',
                                              onPressed: () async {
                                                final confirmed = await showDialog<bool>(
                                                  context: context,
                                                  builder: (ctx) => AlertDialog(
                                                    title: const Text('Remove spool'),
                                                    content: Text('Remove "${spool.name}" from filament inventory?'),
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
                                                  state.deleteSpool(spool.id);
                                                }
                                              },
                                              icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                size: 19,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: LinearProgressIndicator(
                                            value: remFrac,
                                            minHeight: 7,
                                            color: low
                                                ? scheme.error
                                                : scheme.primary,
                                            backgroundColor:
                                                scheme.surfaceContainerHighest,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            Chip(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              label: Text(
                                                '${spool.remainingGrams.round()} / ${spool.totalGrams.round()} g',
                                                style: TextStyle(
                                                  color: low
                                                      ? scheme.error
                                                      : null,
                                                ),
                                              ),
                                            ),
                                            if (spool.assignedSlotIndex != null)
                                              Chip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  'Slot ${spool.assignedSlotIndex! + 1}',
                                                ),
                                              ),
                                            if (spool.costPerKg > 0)
                                              Chip(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                label: Text(
                                                  '\$${spool.estimatedCost.toStringAsFixed(2)} left',
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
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

  Future<void> _showSpoolEditor(
    BuildContext context,
    AppState state, {
    FilamentSpool? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final brandCtrl = TextEditingController(text: existing?.brand ?? '');
    final totalCtrl = TextEditingController(
      text: (existing?.totalGrams ?? 1000).round().toString(),
    );
    final remCtrl = TextEditingController(
      text: (existing?.remainingGrams ?? 1000).round().toString(),
    );
    final costCtrl = TextEditingController(
      text: existing != null && existing.costPerKg > 0
          ? existing.costPerKg.toStringAsFixed(0)
          : '',
    );
    var material =
        (existing != null && _spoolMaterials.contains(existing.material))
            ? existing.material
            : _spoolMaterials.first;
    var colorHex = existing?.colorHex ?? _spoolColors.first.toARGB32();
    final hexCtrl = TextEditingController(
      text: '#${(colorHex & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
    );
    int? assignedSlot = existing?.assignedSlotIndex;

    final slotOptions = state.telemetry.slots.isNotEmpty
        ? state.telemetry.slots.map((s) => s.index).toList()
        : const [0, 1, 2, 3];

    final saved = await showDialog<FilamentSpool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Add Spool' : 'Edit Spool'),
          content: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Spool Name',
                    hintText: 'e.g. Matte Black PLA',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: brandCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Brand',
                    hintText: 'Optional',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  menuMaxHeight: 320,
                  borderRadius: BorderRadius.circular(16),
                  initialValue: material,
                  decoration: const InputDecoration(labelText: 'Material'),
                  items: _spoolMaterials
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => material = v);
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: remCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Remaining',
                          suffixText: 'g',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: totalCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Total',
                          suffixText: 'g',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Cost per kg',
                    hintText: 'Optional',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int?>(
                  initialValue:
                      slotOptions.contains(assignedSlot) ? assignedSlot : null,
                  decoration: const InputDecoration(labelText: 'Assigned Slot'),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Unassigned'),
                    ),
                    ...slotOptions.map(
                      (i) => DropdownMenuItem<int?>(
                        value: i,
                        child: Text('Slot ${i + 1}'),
                      ),
                    ),
                  ],
                  onChanged: (v) => setDialogState(() => assignedSlot = v),
                ),
                const SizedBox(height: 12),
                Text(
                  'Color',
                  style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _spoolColors.map((c) {
                    final cVal = c.toARGB32();
                    final isSelected = colorHex == cVal;
                    return InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => setDialogState(() {
                        colorHex = cVal;
                        hexCtrl.text =
                            '#${(cVal & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
                      }),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? Theme.of(ctx).colorScheme.primary
                                : Theme.of(ctx).colorScheme.outlineVariant,
                            width: isSelected ? 3 : 1,
                          ),
                        ),
                        child: isSelected
                            ? Icon(
                                Icons.check_rounded,
                                size: 15,
                                color: c.computeLuminance() > 0.5
                                    ? Colors.black
                                    : Colors.white,
                              )
                            : null,
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: hexCtrl,
                  decoration: InputDecoration(
                    labelText: 'Custom Hex Color',
                    hintText: '#RRGGBB',
                    prefixIcon: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: Color(colorHex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Theme.of(ctx).colorScheme.outlineVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                  onChanged: (v) {
                    final clean = v.replaceAll('#', '').trim();
                    if (clean.length == 6) {
                      final parsed = int.tryParse('FF$clean', radix: 16);
                      if (parsed != null) {
                        setDialogState(() => colorHex = parsed);
                      }
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                if (name.isEmpty) return;
                final total = double.tryParse(totalCtrl.text.trim()) ?? 1000;
                final rem = double.tryParse(remCtrl.text.trim()) ?? total;
                final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
                Navigator.pop(
                  ctx,
                  FilamentSpool(
                    id: existing?.id ??
                        'sp-${DateTime.now().millisecondsSinceEpoch}',
                    name: name,
                    brand: brandCtrl.text.trim(),
                    material: material,
                    colorHex: colorHex,
                    totalGrams: total.clamp(1, 50000),
                    remainingGrams: rem.clamp(0, 50000),
                    costPerKg: cost.clamp(0, 10000),
                    assignedSlotIndex: assignedSlot,
                  ),
                );
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved != null) {
      await state.upsertSpool(saved);
    }
  }
}
