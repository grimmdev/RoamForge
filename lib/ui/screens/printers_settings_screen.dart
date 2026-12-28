import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/app_updater.dart';
import '../../core/dependency_manager.dart';
import '../../core/models/printer_models.dart';
import '../../mcp/mcp_server.dart';
import '../../theme/roamforge_theme.dart';
import 'bootstrap_screen.dart';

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
  const PrintersSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final activeId = state.activePrinter?.id;

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          floating: true,
          title: const Text('Printers & Theme'),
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
          sliver: SliverList.list(
            children: [
              Text(
                'Saved Printers',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 10),
              if (state.printers.isEmpty)
                Card(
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
                          'Add a Moonraker (Z-Mod) or Stock FlashForge LAN printer to get started.',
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
              ...state.printers.map((p) {
                final isActive = p.id == activeId;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Card(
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
                                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${p.protocol.label} • ${p.host}:${p.port}',
                                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Edit printer',
                              onPressed: () => _showPrinterEditor(context, state, existing: p),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: 'Delete printer',
                              onPressed: () => state.deletePrinter(p.id),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
              const SizedBox(height: 18),

              // Appearance Settings
              Text(
                'Appearance',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 10),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Theme Mode',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: LayoutBuilder(
                          builder: (ctx, constraints) {
                            final compact = constraints.maxWidth < 360;
                            return SegmentedButton<ThemeMode>(
                              showSelectedIcon: false,
                              segments: [
                                ButtonSegment(
                                  value: ThemeMode.system,
                                  label: const Text('System', maxLines: 1, softWrap: false),
                                  icon: compact ? null : const Icon(Icons.brightness_auto_rounded, size: 18),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.light,
                                  label: const Text('Light', maxLines: 1, softWrap: false),
                                  icon: compact ? null : const Icon(Icons.light_mode_rounded, size: 18),
                                ),
                                ButtonSegment(
                                  value: ThemeMode.dark,
                                  label: const Text('Dark', maxLines: 1, softWrap: false),
                                  icon: compact ? null : const Icon(Icons.dark_mode_rounded, size: 18),
                                ),
                              ],
                              selected: {state.themeMode},
                              onSelectionChanged: (sel) => state.setThemeMode(sel.first),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('AMOLED'),
                        subtitle: const Text('True black surfaces in dark mode'),
                        value: state.pureBlack,
                        onChanged: state.setPureBlack,
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Dynamic Color'),
                        subtitle: const Text('Use wallpaper palette when available'),
                        value: state.useDynamicColor,
                        onChanged: state.setUseDynamicColor,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Accent Seed Color',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: RoamForgeTheme.seedPresets.map((color) {
                          final selected =
                              state.seedColor.toARGB32() == color.toARGB32();
                          return InkWell(
                            onTap: () => state.setSeedColor(color),
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: selected
                                    ? Border.all(color: scheme.onSurface, width: 3)
                                    : null,
                              ),
                              child: selected
                                  ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
                                  : null,
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Dependencies & Updates
              Text(
                'Dependencies & Updates',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 10),
              Consumer<DependencyManager>(
                builder: (ctx, deps, _) => Card(
                  child: ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                    leading: Icon(
                      deps.hasUpdates
                          ? Icons.system_update_rounded
                          : deps.hasMissing
                              ? Icons.download_for_offline_outlined
                              : Icons.verified_rounded,
                      color: deps.hasUpdates
                          ? scheme.tertiary
                          : deps.hasMissing
                              ? scheme.error
                              : scheme.primary,
                    ),
                    title: const Text(
                      'Profiles & Slicer Engine',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      deps.hasUpdates
                          ? 'Updates available — tap to review'
                          : deps.hasMissing
                              ? 'Some components are not installed yet'
                              : 'Manage downloaded FlashForge profiles and slicer',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (routeCtx) => BootstrapScreen(
                            onContinue: () => Navigator.of(routeCtx).pop(),
                          ),
                        ),
                      );
                      deps.checkAll();
                    },
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Desktop MCP Server (AI Connector)
              if (Platform.isWindows || Platform.isLinux) ...[
                Text(
                  'MCP Server',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable MCP Server'),
                          subtitle: Text(
                            state.mcpRunning
                                ? 'Running at ${state.mcpEndpointUrl}'
                                : 'Off',
                          ),
                          value: state.mcpEnabled,
                          onChanged: state.setMcpEnabled,
                        ),
                        if (state.mcpError != null) ...[
                          Text(
                            state.mcpError!,
                            style: TextStyle(color: scheme.error, fontSize: 12),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (state.mcpRunning) ...[
                          Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  state.mcpEndpointUrl,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Copy MCP endpoint URL',
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: state.mcpEndpointUrl),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Copied MCP URL to clipboard'),
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.copy_rounded, size: 18),
                              ),
                            ],
                          ),
                        ],
                        const Divider(height: 20),
                        Text(
                          'Allowed AI Tools',
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 4),
                        ...kMcpTools.map(
                          (tool) => SwitchListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(tool.label),
                            subtitle: Text(
                              tool.description,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                            ),
                            value: state.isMcpToolEnabled(tool.name),
                            onChanged: (v) => state.toggleMcpTool(tool.name, v),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
              ],

              // About Section
              Text(
                'About',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 10),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.asset(
                              'assets/roamforge_icon.png',
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'RoamForge',
                                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w800,
                                      ),
                                ),
                                FutureBuilder<String>(
                                  future: AppUpdater.getCurrentVersion(),
                                  builder: (ctx, snap) => Text(
                                    'Version ${snap.data ?? "1.0.0"}',
                                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Cross-platform controller and slicer frontend for FlashForge printers on Android, Windows, and Linux.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => AppUpdater.checkAndPrompt(
                              context,
                              notifyIfUpToDate: true,
                              notifyOnError: true,
                            ),
                            icon: const Icon(Icons.system_update_rounded, size: 18),
                            label: const Text('Check for Updates'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => AppUpdater.openUrl(AppUpdater.repoUrl),
                            icon: const Icon(Icons.code_rounded, size: 18),
                            label: const Text('GitHub'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<PrinterProtocol>(
                  isExpanded: true,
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
