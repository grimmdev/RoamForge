import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models/printer_models.dart';
import '../../core/models/temp_preset.dart';
import '../widgets/mjpeg_camera_view.dart';
import '../widgets/temp_history_chart.dart';
import 'settings_screen.dart';

class DashboardScreen extends StatefulWidget {
  final ValueChanged<int> onNavigate;

  const DashboardScreen({super.key, required this.onNavigate});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  String? _selectedPresetId;

  @override
  Widget build(BuildContext context) {
    final onNavigate = widget.onNavigate;
    final state = context.watch<AppState>();
    final printer = state.activePrinter;
    final t = state.telemetry;
    final scheme = Theme.of(context).colorScheme;
    final connected = t.connection == ConnectionStateStatus.connected;
    final hasCam = t.cameraStreamUrl != null && t.cameraStreamUrl!.isNotEmpty;
    final hasScreen = t.remoteScreenStreamUrl != null && t.remoteScreenStreamUrl!.isNotEmpty;

    final validPresetId = state.tempPresets.any((p) => p.id == _selectedPresetId)
        ? _selectedPresetId
        : (state.tempPresets.isNotEmpty ? state.tempPresets.first.id : null);

    final tempsRow = Row(
      children: [
        Expanded(
          child: _TempCard(
            icon: Icons.thermostat_rounded,
            label: 'Nozzle',
            connected: connected,
            current: t.nozzleTemp,
            target: t.nozzleTarget,
            accent: _colorForTemperature(
              t.nozzleTemp,
              isBed: false,
              connected: connected,
              scheme: scheme,
            ),
            onTap: connected
                ? () => _showTempDialog(
                      context,
                      title: 'Nozzle Temperature',
                      current: t.nozzleTarget,
                      isBed: false,
                      onSet: (v) => state.driver?.setNozzleTemp(v),
                    )
                : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _TempCard(
            icon: Icons.grid_on_rounded,
            label: 'Bed',
            connected: connected,
            current: t.bedTemp,
            target: t.bedTarget,
            accent: _colorForTemperature(
              t.bedTemp,
              isBed: true,
              connected: connected,
              scheme: scheme,
            ),
            onTap: connected
                ? () => _showTempDialog(
                      context,
                      title: 'Bed Temperature',
                      current: t.bedTarget,
                      isBed: true,
                      onSet: (v) => state.driver?.setBedTemp(v),
                    )
                : null,
          ),
        ),
      ],
    );

    final presetsCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.bookmarks_outlined, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Temperature Presets',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                IconButton.filledTonal(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Create preset',
                  onPressed: () => _showPresetEditor(context, state),
                  icon: const Icon(Icons.add_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (state.tempPresets.isEmpty)
              Text(
                'No saved presets yet. Tap + to create your own nozzle & bed preset.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              )
            else
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: validPresetId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                      items: state.tempPresets
                          .map(
                            (p) => DropdownMenuItem(
                              value: p.id,
                              child: Text(
                                '${p.name}  ${p.nozzleTemp.round()}° / ${p.bedTemp.round()}°',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _selectedPresetId = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: (connected && validPresetId != null)
                        ? () {
                            final p = state.tempPresets
                                .firstWhere((e) => e.id == validPresetId);
                            state.applyTempPreset(p);
                          }
                        : null,
                    child: const Text('Apply'),
                  ),
                  IconButton(
                    tooltip: 'Edit preset',
                    onPressed: validPresetId == null
                        ? null
                        : () {
                            final p = state.tempPresets
                                .firstWhere((e) => e.id == validPresetId);
                            _showPresetEditor(context, state, existing: p);
                          },
                    icon: const Icon(Icons.edit_outlined, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Delete preset',
                    onPressed: validPresetId == null
                        ? null
                        : () {
                            state.deleteTempPreset(validPresetId);
                            setState(() => _selectedPresetId = null);
                          },
                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  ),
                ],
              ),
          ],
        ),
      ),
    );

    final printJobCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Print Job',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    t.jobState.label,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (t.filename.isNotEmpty && t.jobThumbnailUrl != null) ...[
                  RepaintBoundary(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.network(
                        t.jobThumbnailUrl!,
                        width: 68,
                        height: 68,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => Container(
                          width: 68,
                          height: 68,
                          color: scheme.surfaceContainerHighest,
                          child: Icon(
                            Icons.view_in_ar_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.filename.isEmpty ? 'No active job' : t.filename,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: t.filename.isEmpty
                                  ? scheme.onSurfaceVariant
                                  : scheme.onSurface,
                            ),
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: t.progress.clamp(0.0, 1.0),
                          minHeight: 10,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${(t.progress * 100).toStringAsFixed(1)}%',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                Text(
                  t.totalLayers > 0
                      ? 'Layer ${t.currentLayer} / ${t.totalLayers}'
                      : _formatDuration(t.printDurationSeconds),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
            if (connected &&
                (t.jobState == PrintJobState.printing ||
                    t.jobState == PrintJobState.paused)) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: t.jobState == PrintJobState.printing
                          ? () async {
                              if (await _confirmAction(
                                context,
                                title: 'Pause print?',
                                message: 'The printer will pause the active job.',
                                confirmLabel: 'Pause',
                              )) {
                                await state.driver?.pausePrint();
                              }
                            }
                          : () async {
                              if (await _confirmAction(
                                context,
                                title: 'Resume print?',
                                message: 'The printer will resume the paused job.',
                                confirmLabel: 'Resume',
                              )) {
                                await state.driver?.resumePrint();
                              }
                            },
                      icon: Icon(t.jobState == PrintJobState.printing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded),
                      label: Text(
                          t.jobState == PrintJobState.printing ? 'Pause' : 'Resume'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      if (await _confirmAction(
                        context,
                        title: 'Cancel print?',
                        message: 'This stops the active print job and cannot be undone.',
                        confirmLabel: 'Cancel Print',
                        destructive: true,
                      )) {
                        await state.driver?.cancelPrint();
                      }
                    },
                    icon: Icon(Icons.stop_rounded, color: scheme.error),
                    label: Text('Cancel', style: TextStyle(color: scheme.error)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    final quickActionsSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quick Actions',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              avatar: const Icon(Icons.home_rounded, size: 18),
              label: const Text('Home All'),
              onPressed: connected ? () => state.driver?.homeAxes() : null,
            ),
            ActionChip(
              avatar: const Icon(Icons.local_fire_department_rounded, size: 18),
              label: const Text('Set Nozzle'),
              onPressed: connected
                  ? () => _showTempDialog(
                        context,
                        title: 'Nozzle Temperature',
                        current: t.nozzleTarget,
                        onSet: (v) => state.driver?.setNozzleTemp(v),
                      )
                  : null,
            ),
            ActionChip(
              avatar: const Icon(Icons.grid_on_rounded, size: 18),
              label: const Text('Set Bed'),
              onPressed: connected
                  ? () => _showTempDialog(
                        context,
                        title: 'Bed Temperature',
                        current: t.bedTarget,
                        isBed: true,
                        onSet: (v) => state.driver?.setBedTemp(v),
                      )
                  : null,
            ),
            ActionChip(
              avatar: const Icon(Icons.ac_unit_rounded, size: 18),
              label: const Text('Cool Down'),
              onPressed: connected
                  ? () {
                      state.driver?.setNozzleTemp(0);
                      state.driver?.setBedTemp(0);
                    }
                  : null,
            ),
            ActionChip(
              avatar: Icon(
                t.ledOn ? Icons.lightbulb_rounded : Icons.lightbulb_outline_rounded,
                size: 18,
              ),
              label: Text(t.ledOn ? 'LED Off' : 'LED On'),
              onPressed: connected ? () => state.driver?.setLed(!t.ledOn) : null,
            ),
          ],
        ),
      ],
    );

    final slotsPreviewSection = t.slots.isNotEmpty
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Multi-Material Slots',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => onNavigate(3),
                    child: const Text('Inventory'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (final slot in t.slots)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: slot == t.slots.last ? 0 : 8),
                        child: Builder(
                          builder: (ctx) {
                            final linked = state.spoolForSlot(slot.index);
                            final low = linked != null && linked.remainingGrams < 150;
                            return Material(
                              color: slot.active
                                  ? scheme.secondaryContainer
                                  : scheme.surfaceContainer,
                              borderRadius: BorderRadius.circular(18),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: connected
                                    ? () => state.driver?.selectFilamentSlot(slot.index)
                                    : null,
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(6, 8, 6, 10),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(18),
                                    border: slot.active
                                        ? Border.all(color: scheme.primary, width: 1.5)
                                        : null,
                                  ),
                                  child: Column(
                                    children: [
                                      Align(
                                        alignment: Alignment.topRight,
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(12),
                                          onTap: connected
                                              ? () => _showSlotEditor(context, state, slot)
                                              : null,
                                          child: Padding(
                                            padding: const EdgeInsets.all(2),
                                            child: Icon(
                                              Icons.edit_outlined,
                                              size: 14,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Container(
                                        width: 24,
                                        height: 24,
                                        decoration: BoxDecoration(
                                          color: Color(slot.colorHex),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: scheme.outlineVariant,
                                            width: 1,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        slot.label,
                                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        slot.material,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                              fontSize: 11,
                                            ),
                                      ),
                                      if (linked != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          '${linked.remainingGrams.round()}g',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                                fontSize: 10,
                                                color: low
                                                    ? scheme.error
                                                    : scheme.primary,
                                              ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ],
          )
        : null;

    final historyCard = Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.history_rounded, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Recent Prints',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                if (state.printHistory.isNotEmpty)
                  TextButton(
                    onPressed: () => _showHistoryDialog(context, state),
                    child: Text('All (${state.printHistory.length})'),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            if (state.printHistory.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  connected
                      ? 'No completed prints recorded yet.'
                      : 'Connect to load print history.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              )
            else
              for (final entry in state.printHistory.take(3))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        entry.outcome == 'complete'
                            ? Icons.check_circle_outline_rounded
                            : entry.outcome == 'cancelled'
                                ? Icons.cancel_outlined
                                : Icons.error_outline_rounded,
                        size: 16,
                        color: entry.outcome == 'complete'
                            ? scheme.primary
                            : entry.outcome == 'cancelled'
                                ? scheme.tertiary
                                : scheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.filename,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _formatDuration(entry.durationSeconds),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );

    return CustomScrollView(
      slivers: [
        SliverAppBar(
          floating: true,
          toolbarHeight: 64,
          title: const Text('RoamForge'),
          actions: [
            if (state.printers.isEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ActionChip(
                  avatar: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add Printer'),
                  onPressed: () => onNavigate(3),
                ),
              )
            else ...[
              for (final p in state.printers)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _PrinterHeaderIconButton(
                    printer: p,
                    isActive: printer?.id == p.id,
                    connection: state.connectionStateFor(p.id),
                    onTap: () => state.selectPrinter(p.id),
                  ),
                ),
              IconButton(
                tooltip: 'Manage printers',
                onPressed: () => onNavigate(3),
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
            if (MediaQuery.sizeOf(context).width < 720)
              IconButton(
                tooltip: 'Settings',
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  );
                },
                icon: const Icon(Icons.settings_outlined),
              ),
            const SizedBox(width: 4),
          ],
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1240),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (printer == null) ...[
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Row(
                            children: [
                              Icon(Icons.router_outlined, color: scheme.onSurfaceVariant, size: 28),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'No printer selected',
                                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Add a Moonraker (Z-Mod) or Stock FlashForge LAN printer to start.',
                                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: connected
                              ? scheme.primaryContainer.withValues(alpha: 0.45)
                              : scheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              printerIconForKey(printer.iconKey),
                              size: 20,
                              color: printer.colorValue != null
                                  ? Color(printer.colorValue!)
                                  : (connected ? scheme.primary : scheme.onSurfaceVariant),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    printer.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                  Text(
                                    '${printer.protocol.shortLabel} • ${printer.host}:${printer.port} • ${connected ? t.jobState.label : t.firmwareLabel}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              ),
                              onPressed: t.connection == ConnectionStateStatus.connecting
                                  ? null
                                  : connected
                                      ? state.disconnect
                                      : state.connect,
                              icon: Icon(
                                connected ? Icons.link_off_rounded : Icons.link_rounded,
                                size: 18,
                              ),
                              label: Text(
                                t.connection == ConnectionStateStatus.connecting
                                    ? 'Connecting…'
                                    : connected
                                        ? 'Disconnect'
                                        : 'Connect',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (t.statusMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: scheme.errorContainer.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded, size: 16, color: scheme.onErrorContainer),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                t.statusMessage!,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: scheme.onErrorContainer,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (connected && (hasCam || hasScreen)) ...[
                      LayoutBuilder(
                        builder: (ctx, constraints) {
                          final camWidget = hasCam
                              ? MjpegCameraView(
                                  key: ValueKey(t.cameraStreamUrl),
                                  streamUrl: t.cameraStreamUrl!,
                                  label: t.cameraName ?? 'Camera',
                                )
                              : null;
                          final screenWidget = hasScreen
                              ? MjpegCameraView(
                                  key: ValueKey(t.remoteScreenStreamUrl),
                                  streamUrl: t.remoteScreenStreamUrl!,
                                  label: t.remoteScreenName ?? 'Printer Screen',
                                  touchBaseUrl: t.remoteScreenTouchUrl,
                                  touchWidth: t.remoteScreenWidth,
                                  touchHeight: t.remoteScreenHeight,
                                )
                              : null;

                          if (camWidget != null && screenWidget != null) {
                            if (constraints.maxWidth >= 520) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: camWidget),
                                  const SizedBox(width: 12),
                                  Expanded(child: screenWidget),
                                ],
                              );
                            }
                            return Column(
                              children: [
                                camWidget,
                                const SizedBox(height: 12),
                                screenWidget,
                              ],
                            );
                          }
                          return Align(
                            alignment: Alignment.center,
                            child: camWidget ?? screenWidget!,
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                    ],
                    LayoutBuilder(
                      builder: (ctx, constraints) {
                        if (constraints.maxWidth >= 900) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 3,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    tempsRow,
                                    const SizedBox(height: 14),
                                    presetsCard,
                                    const SizedBox(height: 14),
                                    quickActionsSection,
                                  ],
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                flex: 2,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    printJobCard,
                                    const SizedBox(height: 14),
                                    historyCard,
                                    if (slotsPreviewSection != null) ...[
                                      const SizedBox(height: 14),
                                      slotsPreviewSection,
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            tempsRow,
                            const SizedBox(height: 14),
                            presetsCard,
                            const SizedBox(height: 14),
                            printJobCard,
                            const SizedBox(height: 14),
                            historyCard,
                            const SizedBox(height: 14),
                            quickActionsSection,
                            if (slotsPreviewSection != null) ...[
                              const SizedBox(height: 18),
                              slotsPreviewSection,
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _formatDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) return '${h}h ${m}m';
    return '${m}m ${s}s';
  }

  Future<bool> _confirmAction(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Going'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _showHistoryDialog(BuildContext context, AppState state) async {
    final totalGrams = state.printHistory.fold<double>(
      0,
      (sum, e) => sum + (e.filamentGrams ?? 0),
    );
    final totalCost = state.printHistory.fold<double>(
      0,
      (sum, e) => sum + (e.estimatedCost ?? 0),
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Print History'),
        content: SizedBox(
          width: 440,
          child: state.printHistory.isEmpty
              ? const Text('No observed prints yet.')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (totalGrams > 0 || totalCost > 0) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (totalGrams > 0)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.scale_rounded, size: 15),
                              label: Text('${totalGrams.toStringAsFixed(1)} g used'),
                            ),
                          if (totalCost > 0)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              avatar: const Icon(Icons.attach_money_rounded, size: 15),
                              label: Text('\$${totalCost.toStringAsFixed(2)} est.'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 360),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: state.printHistory.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (itemCtx, i) {
                          final entry = state.printHistory[i];
                          final scheme = Theme.of(itemCtx).colorScheme;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              entry.outcome == 'complete'
                                  ? Icons.check_circle_outline_rounded
                                  : entry.outcome == 'cancelled'
                                      ? Icons.cancel_outlined
                                      : Icons.error_outline_rounded,
                              color: entry.outcome == 'complete'
                                  ? scheme.primary
                                  : entry.outcome == 'cancelled'
                                      ? scheme.tertiary
                                      : scheme.error,
                            ),
                            title: Text(
                              entry.filename,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                entry.printerName,
                                _formatDuration(entry.durationSeconds),
                                if (entry.filamentGrams != null &&
                                    entry.filamentGrams! > 0)
                                  '${entry.filamentGrams!.toStringAsFixed(1)} g',
                                if (entry.estimatedCost != null &&
                                    entry.estimatedCost! > 0)
                                  '\$${entry.estimatedCost!.toStringAsFixed(2)}',
                              ].join(' • '),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
        ),
        actions: [
          if (state.printHistory.isNotEmpty)
            TextButton(
              onPressed: () {
                state.clearPrintHistory();
                Navigator.pop(ctx);
              },
              child: const Text('Clear'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showTempDialog(
    BuildContext context, {
    required String title,
    required double current,
    bool isBed = false,
    required ValueChanged<double> onSet,
  }) async {
    final controller = TextEditingController(text: current > 0 ? current.round().toString() : '');
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) {
        final live = ctx.watch<AppState>();
        final t = live.telemetry;
        final accent = _colorForTemperature(
          isBed ? t.bedTemp : t.nozzleTemp,
          isBed: isBed,
          connected: t.connection == ConnectionStateStatus.connected,
          scheme: Theme.of(ctx).colorScheme,
        );
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TempHistoryChart(
                  samples: live.tempHistory,
                  isBed: isBed,
                  accent: accent,
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  decoration: const InputDecoration(
                    suffixText: '°C',
                    hintText: 'Target temperature',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final parsed = double.tryParse(controller.text.trim());
                if (parsed != null && parsed >= 0) {
                  Navigator.pop(ctx, parsed);
                }
              },
              child: const Text('Set'),
            ),
          ],
        );
      },
    );
    if (value != null) onSet(value);
  }

  Future<void> _showPresetEditor(
    BuildContext context,
    AppState state, {
    TempPreset? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final nozzleCtrl = TextEditingController(
      text: existing != null ? existing.nozzleTemp.round().toString() : '',
    );
    final bedCtrl = TextEditingController(
      text: existing != null ? existing.bedTemp.round().toString() : '',
    );

    final saved = await showDialog<TempPreset>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'New Temperature Preset' : 'Edit Preset'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Preset Name',
                hintText: 'e.g. Matte PLA',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nozzleCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Nozzle Temperature',
                suffixText: '°C',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: bedCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Bed Temperature',
                suffixText: '°C',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              final nozzle = double.tryParse(nozzleCtrl.text.trim());
              final bed = double.tryParse(bedCtrl.text.trim());
              if (name.isEmpty || nozzle == null || bed == null) return;
              Navigator.pop(
                ctx,
                TempPreset(
                  id: existing?.id ?? 'tp-${DateTime.now().millisecondsSinceEpoch}',
                  name: name,
                  nozzleTemp: nozzle.clamp(0, 400),
                  bedTemp: bed.clamp(0, 200),
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved != null) {
      await state.upsertTempPreset(saved);
      if (mounted) {
        setState(() => _selectedPresetId = saved.id);
      }
    }
  }

  static const _slotMaterials = <String>[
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

  static const _slotColors = <Color>[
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

  Future<void> _showSlotEditor(
    BuildContext context,
    AppState state,
    FilamentSlot slot,
  ) async {
    var selectedMaterial = _slotMaterials.contains(slot.material)
        ? slot.material
        : _slotMaterials.first;
    var selectedColor = slot.colorHex;
    final hexCtrl = TextEditingController(
      text: '#${(selectedColor & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}',
    );
    String? linkedSpoolId = state.spoolForSlot(slot.index)?.id;

    final saved = await showDialog<
        ({String material, int colorHex, String? spoolId})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Edit ${slot.label}'),
          content: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  menuMaxHeight: 320,
                  borderRadius: BorderRadius.circular(16),
                  initialValue: selectedMaterial,
                  decoration: const InputDecoration(labelText: 'Material'),
                  items: _slotMaterials
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setDialogState(() => selectedMaterial = v);
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  menuMaxHeight: 320,
                  borderRadius: BorderRadius.circular(16),
                  initialValue: state.spools.any((s) => s.id == linkedSpoolId)
                      ? linkedSpoolId
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Linked Inventory Spool',
                    helperText: 'Optional, used for filament stock tracking',
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('None'),
                    ),
                    ...state.spools.map(
                      (s) => DropdownMenuItem<String?>(
                        value: s.id,
                        child: Text(
                          '${s.name} (${s.remainingGrams.round()}g)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) => setDialogState(() => linkedSpoolId = v),
                ),
                const SizedBox(height: 14),
                Text(
                  'Filament Color',
                  style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _slotColors.map((c) {
                    final cVal = c.toARGB32();
                    final isSelected = selectedColor == cVal;
                    return InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () => setDialogState(() {
                        selectedColor = cVal;
                        hexCtrl.text =
                            '#${(cVal & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
                      }),
                      child: Container(
                        width: 32,
                        height: 32,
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
                                size: 16,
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
                          color: Color(selectedColor),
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
                        setDialogState(() => selectedColor = parsed);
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
              onPressed: () => Navigator.pop(
                ctx,
                (
                  material: selectedMaterial,
                  colorHex: selectedColor,
                  spoolId: linkedSpoolId,
                ),
              ),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (saved != null) {
      await state.driver?.updateFilamentSlot(
        slotIndex: slot.index,
        material: saved.material,
        colorHex: saved.colorHex,
      );
      await state.linkSpoolToSlot(slot.index, saved.spoolId);
    }
  }
}

/// Maps nozzle or bed temperature to a smooth thermal color gradient:
/// cool blue → warm amber → ember orange → crimson red.
Color _colorForTemperature(
  double temp, {
  required bool isBed,
  required bool connected,
  required ColorScheme scheme,
}) {
  if (!connected) return scheme.onSurfaceVariant;

  const cool = Color(0xFF4F8CFF);
  const warm = Color(0xFFFFB020);
  const hot = Color(0xFFFF6D3F);
  const veryHot = Color(0xFFFF3B30);

  final warmAt = isBed ? 55.0 : 120.0;
  final hotAt = isBed ? 80.0 : 200.0;
  final maxAt = isBed ? 110.0 : 270.0;

  if (temp <= 35.0) return cool;
  if (temp <= warmAt) {
    return Color.lerp(cool, warm, (temp - 35.0) / (warmAt - 35.0))!;
  }
  if (temp <= hotAt) {
    return Color.lerp(warm, hot, (temp - warmAt) / (hotAt - warmAt))!;
  }
  final t = ((temp - hotAt) / (maxAt - hotAt)).clamp(0.0, 1.0);
  return Color.lerp(hot, veryHot, t)!;
}

/// Compact status-colored icon button displayed in the Dashboard header for
/// each saved printer. Background and icon fill reflect live connection status.
class _PrinterHeaderIconButton extends StatelessWidget {
  final PrinterConfig printer;
  final bool isActive;
  final ConnectionStateStatus connection;
  final VoidCallback onTap;

  const _PrinterHeaderIconButton({
    required this.printer,
    required this.isActive,
    required this.connection,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final connected = connection == ConnectionStateStatus.connected;
    final connecting = connection == ConnectionStateStatus.connecting;
    final hasError = connection == ConnectionStateStatus.error;

    final customColor = printer.colorValue != null ? Color(printer.colorValue!) : null;
    final bgColor = connected
        ? (customColor ?? scheme.primaryContainer)
        : connecting
            ? scheme.tertiaryContainer
            : hasError
                ? scheme.errorContainer
                : (customColor?.withValues(alpha: 0.18) ?? scheme.surfaceContainerHigh);

    final fgColor = connected
        ? (customColor != null ? Colors.white : scheme.onPrimaryContainer)
        : connecting
            ? scheme.onTertiaryContainer
            : hasError
                ? scheme.onErrorContainer
                : (customColor ?? scheme.onSurfaceVariant);

    return Tooltip(
      message: '${printer.name} (${printer.host})',
      child: Material(
        color: bgColor,
        shape: CircleBorder(
          side: isActive
              ? BorderSide(color: scheme.onSurface.withValues(alpha: 0.75), width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: connecting
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: fgColor,
                      ),
                    )
                  : Icon(
                      printerIconForKey(printer.iconKey),
                      size: 20,
                      color: fgColor,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TempCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool connected;
  final double current;
  final double target;
  final Color accent;
  final VoidCallback? onTap;

  const _TempCard({
    required this.icon,
    required this.label,
    required this.connected,
    required this.current,
    required this.target,
    required this.accent,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: accent, size: 18),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                connected ? '${current.toStringAsFixed(1)}°C' : '—',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
              ),
              const SizedBox(height: 2),
              Text(
                connected ? 'Target: ${target.round()}°C' : 'Not connected',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
