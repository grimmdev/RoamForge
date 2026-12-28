import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models/gcode_script.dart';
import '../../core/models/printer_models.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  double _step = 10.0;
  int _speedPercent = 100;
  int _flowPercent = 100;
  final _cmdController = TextEditingController();

  @override
  void dispose() {
    _cmdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final driver = state.driver;
    final t = state.telemetry;
    final scheme = Theme.of(context).colorScheme;
    final connected = t.connection == ConnectionStateStatus.connected;

    return CustomScrollView(
      slivers: [
        const SliverAppBar(
          floating: true,
          title: Text('Control'),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
          sliver: SliverList.list(
            children: [
              // Jog & Home Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Motion & Homing',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const Spacer(),
                          Text(
                            'X:${t.posX.toStringAsFixed(1)} Y:${t.posY.toStringAsFixed(1)} Z:${t.posZ.toStringAsFixed(1)}',
                            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [0.1, 1.0, 10.0, 50.0].map((s) {
                          return ChoiceChip(
                            label: Text('${s == s.roundToDouble() ? s.round() : s} mm'),
                            selected: _step == s,
                            onSelected: (_) => setState(() => _step = s),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          // XY Pad
                          Column(
                            children: [
                              IconButton.filledTonal(
                                onPressed: connected ? () => driver?.jog(dy: _step) : null,
                                icon: const Icon(Icons.keyboard_arrow_up_rounded),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  IconButton.filledTonal(
                                    onPressed: connected ? () => driver?.jog(dx: -_step) : null,
                                    icon: const Icon(Icons.keyboard_arrow_left_rounded),
                                  ),
                                  const SizedBox(width: 6),
                                  IconButton.filled(
                                    tooltip: 'Home XY',
                                    onPressed: connected
                                        ? () => driver?.homeAxes(x: true, y: true, z: false)
                                        : null,
                                    icon: const Icon(Icons.home_rounded),
                                  ),
                                  const SizedBox(width: 6),
                                  IconButton.filledTonal(
                                    onPressed: connected ? () => driver?.jog(dx: _step) : null,
                                    icon: const Icon(Icons.keyboard_arrow_right_rounded),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              IconButton.filledTonal(
                                onPressed: connected ? () => driver?.jog(dy: -_step) : null,
                                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                              ),
                            ],
                          ),
                          // Z Column
                          Column(
                            children: [
                              IconButton.filledTonal(
                                onPressed: connected
                                    ? () => driver?.jog(dz: _step, feedrate: 1200)
                                    : null,
                                icon: const Icon(Icons.arrow_upward_rounded),
                              ),
                              const SizedBox(height: 6),
                              TextButton(
                                onPressed: connected
                                    ? () => driver?.homeAxes(x: false, y: false, z: true)
                                    : null,
                                child: const Text('Z Home'),
                              ),
                              const SizedBox(height: 6),
                              IconButton.filledTonal(
                                onPressed: connected
                                    ? () => driver?.jog(dz: -_step, feedrate: 1200)
                                    : null,
                                icon: const Icon(Icons.arrow_downward_rounded),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Fans Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.air_rounded, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            'Part Cooling Fan',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const Spacer(),
                          Text('${(t.partFanSpeed * 100).round()}%'),
                        ],
                      ),
                      Slider(
                        value: t.partFanSpeed.clamp(0.0, 1.0),
                        onChanged: connected ? (v) => driver?.setPartFan(v) : null,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Remote Printer Display Controls (mirrors GuppyScreen / touchscreen deck)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.touch_app_rounded, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            'Remote Display Deck',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Text('Speed'),
                          const Spacer(),
                          Text('$_speedPercent%'),
                        ],
                      ),
                      Slider(
                        min: 20,
                        max: 200,
                        divisions: 18,
                        value: _speedPercent.toDouble(),
                        onChanged: connected
                            ? (v) => setState(() => _speedPercent = v.round())
                            : null,
                        onChangeEnd: connected
                            ? (v) => driver?.setSpeedFactor(v.round())
                            : null,
                      ),
                      Row(
                        children: [
                          const Text('Flow'),
                          const Spacer(),
                          Text('$_flowPercent%'),
                        ],
                      ),
                      Slider(
                        min: 50,
                        max: 150,
                        divisions: 20,
                        value: _flowPercent.toDouble(),
                        onChanged: connected
                            ? (v) => setState(() => _flowPercent = v.round())
                            : null,
                        onChangeEnd: connected
                            ? (v) => driver?.setFlowFactor(v.round())
                            : null,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Z-Offset Babystep',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [-0.05, -0.01, 0.01, 0.05].map((delta) {
                          final label = '${delta > 0 ? '+' : ''}${delta.toStringAsFixed(2)} mm';
                          return ActionChip(
                            label: Text(label),
                            onPressed: connected
                                ? () => driver?.adjustZOffset(delta)
                                : null,
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: connected
                                  ? () => driver?.firmwareRestart()
                                  : null,
                              icon: const Icon(Icons.restart_alt_rounded),
                              label: const Text('Restart FW'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: scheme.error,
                                foregroundColor: scheme.onError,
                              ),
                              onPressed: connected
                                  ? () => driver?.emergencyStop()
                                  : null,
                              icon: const Icon(Icons.dangerous_rounded),
                              label: const Text('E-Stop'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Multi-Material / AFC Slots Card
              if (t.slots.isNotEmpty) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          driver?.supportsMacros == true
                              ? 'Multi-Material / AFC Lanes'
                              : 'Multi-Material Filament Slots',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Tap a lane to switch the active filament slot.',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: t.slots.map((slot) {
                            return ChoiceChip(
                              avatar: Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  color: Color(slot.colorHex),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              label: Text('${slot.label} • ${slot.material}'),
                              selected: slot.active,
                              onSelected: connected
                                  ? (_) => driver?.selectFilamentSlot(slot.index)
                                  : null,
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Klipper / Z-Mod Macros
              if (driver?.supportsMacros == true) ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Klipper / Z-Mod Macros',
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: (t.macros.isEmpty
                                  ? const ['COLOR', 'SAVE_CONFIG', 'G28', 'BED_MESH_CALIBRATE']
                                  : t.macros.take(16).toList())
                              .map((m) => ActionChip(
                                    label: Text(m),
                                    onPressed: connected ? () => driver?.sendGcode(m) : null,
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Custom G-Code Scripts Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.code_rounded, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            'Custom G-Code Scripts',
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const Spacer(),
                          IconButton.filledTonal(
                            tooltip: 'Add script',
                            onPressed: () => _showScriptEditor(context, state),
                            icon: const Icon(Icons.add_rounded, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Save reusable G-code scripts. Toggle Auto to run automatically on connect.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                      if (state.scripts.isEmpty) ...[
                        const SizedBox(height: 14),
                        Center(
                          child: OutlinedButton.icon(
                            onPressed: () => _showScriptEditor(context, state),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('New Script'),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 12),
                        ...state.scripts.map((script) {
                          final preview = script.gcode
                              .split('\n')
                              .map((l) => l.trim())
                              .firstWhere((l) => l.isNotEmpty, orElse: () => '');
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          script.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontWeight: FontWeight.w700),
                                        ),
                                        if (preview.isNotEmpty)
                                          Text(
                                            preview,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  FilterChip(
                                    label: const Text('Auto'),
                                    selected: script.autoExecute,
                                    onSelected: (_) =>
                                        state.toggleScriptAutoExecute(script.id),
                                  ),
                                  IconButton(
                                    tooltip: 'Run script',
                                    onPressed: connected
                                        ? () => state.runScript(script)
                                        : null,
                                    icon: const Icon(Icons.play_arrow_rounded),
                                  ),
                                  IconButton(
                                    tooltip: 'Edit script',
                                    onPressed: () => _showScriptEditor(
                                      context,
                                      state,
                                      existing: script,
                                    ),
                                    icon: const Icon(Icons.edit_outlined, size: 20),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete script',
                                    onPressed: () => state.deleteScript(script.id),
                                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Console Card
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'G-Code Console',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        height: 160,
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: state.consoleLogs.isEmpty
                            ? Center(
                                child: Text(
                                  connected
                                      ? 'No messages yet.'
                                      : 'Connect to send G-code commands.',
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              )
                            : ListView.builder(
                                reverse: true,
                                itemCount: state.consoleLogs.length,
                                itemBuilder: (ctx, i) {
                                  final entry =
                                      state.consoleLogs[state.consoleLogs.length - 1 - i];
                                  return Text(
                                    '${entry.isOutgoing ? "> " : ""}${entry.message}',
                                    style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 12,
                                      color: entry.isError
                                          ? scheme.error
                                          : entry.isOutgoing
                                              ? scheme.primary
                                              : scheme.onSurface,
                                    ),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _cmdController,
                              enabled: connected,
                              decoration: const InputDecoration(
                                hintText: 'Enter G-code (e.g. M105, G28)',
                              ),
                              onSubmitted: (_) => _sendCmd(driver),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            onPressed: connected ? () => _sendCmd(driver) : null,
                            icon: const Icon(Icons.send_rounded),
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

  void _sendCmd(dynamic driver) {
    final text = _cmdController.text.trim();
    if (text.isEmpty || driver == null) return;
    driver.sendGcode(text);
    _cmdController.clear();
  }

  Future<void> _showScriptEditor(
    BuildContext context,
    AppState state, {
    GcodeScript? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final gcodeCtrl = TextEditingController(text: existing?.gcode ?? '');
    var autoExecute = existing?.autoExecute ?? false;

    final saved = await showDialog<GcodeScript>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'New G-Code Script' : 'Edit Script'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Script Name',
                    hintText: 'e.g. Prime Nozzle',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: gcodeCtrl,
                  maxLines: 6,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'G-Code',
                    hintText: 'Enter one command per line',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-execute on connect'),
                  subtitle: const Text('Runs automatically when a printer connects'),
                  value: autoExecute,
                  onChanged: (v) => setDialogState(() => autoExecute = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final name = nameCtrl.text.trim();
                final gcode = gcodeCtrl.text.trim();
                if (name.isEmpty || gcode.isEmpty) return;
                Navigator.pop(
                  ctx,
                  GcodeScript(
                    id: existing?.id ?? 's-${DateTime.now().millisecondsSinceEpoch}',
                    name: name,
                    gcode: gcode,
                    autoExecute: autoExecute,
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
      await state.upsertScript(saved);
    }
  }
}
