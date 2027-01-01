import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/dependency_manager.dart';
import '../../core/models/printer_models.dart';
import '../../profiles/flashforge_presets.dart';
import '../../slicer/gcode_parser.dart';
import '../../slicer/slicer_service.dart';
import '../../slicer/stl_parser.dart';
import '../../slicer/wgpu_renderer.dart';
import '../widgets/animated_pill_tabs.dart';
import '../widgets/build_plate_viewport.dart';
import '../widgets/model_catalog_panel.dart';

StlMesh _parseStlInIsolate((Uint8List, String, bool) args) => args.$3
    ? StlParser.parseMetadata(args.$1, name: args.$2)
    : StlParser.parse(args.$1, name: args.$2);

GcodeToolpath _parseGcodeInIsolate((Uint8List, String) args) {
  final text = utf8.decode(args.$1, allowMalformed: true);
  return GcodeParser.parse(text, name: args.$2);
}

Future<StlMesh> _spawnStlParse(Uint8List bytes, String name) {
  final metadataOnly = WgpuRenderer.isSupported;
  return Isolate.run(() => _parseStlInIsolate((bytes, name, metadataOnly)));
}

Future<GcodeToolpath> _spawnGcodeParse(Uint8List bytes, String name) =>
    Isolate.run(() => _parseGcodeInIsolate((bytes, name)));

enum _SliceTab { plate, files, browse }

const _brimTypeLabels = <String, String>{
  'no_brim': 'No Brim',
  'outer_only': 'Outer Only',
  'inner_only': 'Inner Only',
  'outer_and_inner': 'Outer & Inner',
  'auto_brim': 'Auto Brim',
};

const _supportTypeLabels = <String, String>{
  'tree(auto)': 'Tree (Auto)',
  'normal(auto)': 'Normal (Auto)',
};

const _seamPositionLabels = <String, String>{
  'aligned': 'Aligned',
  'nearest': 'Nearest',
  'back': 'Back',
  'random': 'Random',
};

const _infillPatternLabels = <String, String>{
  'gyroid': 'Gyroid',
  'grid': 'Grid',
  'cubic': 'Cubic',
  'rectilinear': 'Rectilinear',
  'honeycomb': 'Honeycomb',
  'triangles': 'Triangles',
  'lightning': 'Lightning',
};

class FilesSliceScreen extends StatefulWidget {
  const FilesSliceScreen({super.key});

  @override
  State<FilesSliceScreen> createState() => _FilesSliceScreenState();
}

class _FilesSliceScreenState extends State<FilesSliceScreen> {
  _SliceTab _tab = _SliceTab.plate;
  bool _advancedSettings = false;
  bool _marketVisited = false;

  StlMesh? _mesh;
  Uint8List? _meshBytes;
  double _meshScale = 1.0;
  double _meshRotationZ = 0.0;
  bool _wireframe = false;

  GcodeToolpath? _toolpath;
  Uint8List? _gcodeBytes;
  int _maxVisibleLayer = 0;
  bool _showTravel = false;

  bool _slicing = false;
  bool _uploading = false;
  final List<String> _sliceLogs = [];
  String? _sliceError;

  final _remoteUrlCtrl = TextEditingController();
  bool _urlSeeded = false;
  DateTime? _lastFilesRefresh;

  @override
  void dispose() {
    _remoteUrlCtrl.dispose();
    super.dispose();
  }

  (double, double, double) _parseBuildVolume(String buildVolume) {
    final nums = RegExp(r'\d+')
        .allMatches(buildVolume)
        .map((m) => double.tryParse(m.group(0)!) ?? 220.0)
        .toList();
    if (nums.length >= 3) return (nums[0], nums[1], nums[2]);
    if (nums.length >= 2) return (nums[0], nums[1], 220.0);
    return (220.0, 220.0, 220.0);
  }

  Future<void> _pickStl() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['stl', 'STL'],
    );
    if (files.isEmpty) return;
    final picked = files.first;
    final bytes = await picked.xFile.readAsBytes();

    final parsed = await _spawnStlParse(bytes, picked.name);
    if (!mounted) return;
    setState(() {
      _mesh = parsed;
      _meshBytes = bytes;
      _meshScale = 1.0;
      _meshRotationZ = 0.0;
      _toolpath = null;
      _gcodeBytes = null;
      _sliceError = null;
    });
  }

  Future<void> _loadStlBytes(String name, Uint8List bytes) async {
    final parsed = await _spawnStlParse(bytes, name);
    if (!mounted) return;
    setState(() {
      _mesh = parsed;
      _meshBytes = bytes;
      _meshScale = 1.0;
      _meshRotationZ = 0.0;
      _toolpath = null;
      _gcodeBytes = null;
      _sliceError = null;
      _tab = _SliceTab.plate;
    });
  }

  Future<void> _pickGcode() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['gcode', 'gco', 'GCODE'],
    );
    if (files.isEmpty) return;
    final picked = files.first;
    final bytes = await picked.xFile.readAsBytes();

    final tp = await _spawnGcodeParse(bytes, picked.name);
    if (!mounted) return;
    setState(() {
      _toolpath = tp;
      _gcodeBytes = bytes;
      _maxVisibleLayer = tp.layers.isEmpty ? 0 : tp.layers.length - 1;
      _sliceError = null;
    });
  }

  Future<void> _runSlice(AppState state, DependencyManager deps) async {
    final mesh = _mesh;
    final bytes = _meshBytes;
    if (mesh == null || bytes == null) return;

    setState(() {
      _slicing = true;
      _sliceError = null;
      _sliceLogs.clear();
    });

    try {
      final selectedMachine =
          state.sliceMachineIndex.clamp(0, FlashForgePresets.machines.length - 1);
      final machine = FlashForgePresets.machines[selectedMachine];
      final (pw, pd, ph) = _parseBuildVolume(machine.buildVolume);
      final orcaItem = deps.itemFor(DependencyId.orcaSlicerEngine);
      final result = await SlicerService.sliceModel(
        filename: mesh.name,
        modelBytes: bytes,
        orcaExecutablePath: orcaItem.installPath,
        options: SliceJobOptions(
          layerHeight: state.sliceLayerHeight,
          initialLayerHeight: state.sliceInitialLayerHeight,
          seamPosition: state.sliceSeamPosition,
          wallLoops: state.sliceWallLoops,
          topShellLayers: state.sliceTopLayers,
          bottomShellLayers: state.sliceBottomLayers,
          infillPercent: state.sliceInfillPercent,
          infillPattern: state.sliceInfillPattern,
          outerWallSpeed: state.sliceOuterWallSpeed,
          innerWallSpeed: state.sliceInnerWallSpeed,
          infillSpeed: state.sliceInfillSpeed,
          travelSpeed: state.sliceTravelSpeed,
          enableSupports: state.sliceSupports,
          supportType: state.sliceSupportType,
          supportThresholdAngle: state.sliceSupportAngle,
          supportOnBuildPlateOnly: state.sliceSupportPlateOnly,
          brimType: state.sliceBrimType,
          brimWidth: state.sliceBrimWidth,
          skirtLoops: state.sliceSkirtLoops,
          nozzleTemp: state.sliceNozzleTemp,
          bedTemp: state.sliceBedTemp,
          fanMaxSpeed: state.sliceFanMaxSpeed,
          gcodeFlavor: machine.gcodeFlavor,
          plateWidth: pw,
          plateDepth: pd,
          plateHeight: ph,
          nozzleDiameter: machine.nozzleDiameter,
          startGcode: machine.startGcode,
          endGcode: machine.endGcode,
          scale: _meshScale,
          rotationZDeg: _meshRotationZ,
          remoteSlicerUrl: state.remoteSlicerUrl,
        ),
        onLog: (line) {
          if (mounted) {
            setState(() => _sliceLogs.add(line));
          }
        },
      );

      final parsed = await _spawnGcodeParse(
        result.gcodeBytes,
        result.gcodeFilename,
      );
      if (!mounted) return;
      setState(() {
        _toolpath = parsed;
        _gcodeBytes = result.gcodeBytes;
        _maxVisibleLayer = parsed.layers.isEmpty ? 0 : parsed.layers.length - 1;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _sliceError = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _slicing = false);
      }
    }
  }

  Future<void> _uploadGcode(AppState state, {required bool startPrint}) async {
    final bytes = _gcodeBytes;
    final tp = _toolpath;
    final driver = state.driver;
    if (bytes == null || tp == null || driver == null) return;

    setState(() => _uploading = true);
    try {
      await driver.uploadFile(
        tp.name,
        bytes,
        startAfterUpload: startPrint,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            startPrint
                ? 'Uploaded & started ${tp.name}'
                : 'Uploaded ${tp.name} to printer',
          ),
        ),
      );
      await state.refreshFiles();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Upload failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final deps = context.watch<DependencyManager>();
    final t = state.telemetry;
    final scheme = Theme.of(context).colorScheme;
    final connected = t.connection == ConnectionStateStatus.connected;

    if (!_urlSeeded) {
      _remoteUrlCtrl.text = state.remoteSlicerUrl;
      _urlSeeded = true;
    }

    final selectedMachine =
        state.sliceMachineIndex.clamp(0, FlashForgePresets.machines.length - 1);
    final selectedFilament =
        state.sliceFilamentIndex.clamp(0, FlashForgePresets.filaments.length - 1);
    final selectedProcess = (state.sliceProcess != null &&
            FlashForgePresets.processPresets.contains(state.sliceProcess))
        ? state.sliceProcess!
        : FlashForgePresets.processPresets[3];
    final machine = FlashForgePresets.machines[selectedMachine];
    final filament = FlashForgePresets.filaments[selectedFilament];
    final (plateW, plateD, _) = _parseBuildVolume(machine.buildVolume);

    final topActionBar = Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _pickStl,
                icon: const Icon(Icons.file_upload_outlined, size: 18),
                label: const Text(
                  'Import STL',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _pickGcode,
                icon: const Icon(Icons.route_rounded, size: 18),
                label: const Text(
                  'Preview G-Code',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final viewport = BuildPlateViewport(
      plateWidth: plateW,
      plateDepth: plateD,
      mesh: _mesh,
      meshBytes: _meshBytes,
      meshScale: _meshScale,
      meshRotationZDeg: _meshRotationZ,
      toolpath: _toolpath,
      maxVisibleLayer: _maxVisibleLayer,
      showTravelMoves: _showTravel,
      wireframe: _wireframe,
      onToggleWireframe: () => setState(() => _wireframe = !_wireframe),
      onToggleTravel: () => setState(() => _showTravel = !_showTravel),
    );

    final plateChildren = <Widget>[
                // Primary Slice & Export Actions (top of plate controls)
                if (_mesh != null || (_toolpath != null && _toolpath!.layers.isNotEmpty)) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: LayoutBuilder(
                        builder: (ctx, constraints) {
                          final hasTp =
                              _toolpath != null && _toolpath!.layers.isNotEmpty;
                          final compact = constraints.maxWidth < 460;
                          final sliceIcon = _slicing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.auto_fix_high_rounded);
                          final sliceLabel =
                              _slicing ? 'Slicing...' : 'Slice Model';
                          final buttons = compact
                              ? <Widget>[
                                  if (_mesh != null)
                                    Tooltip(
                                      message: sliceLabel,
                                      child: IconButton.filled(
                                        onPressed: _slicing
                                            ? null
                                            : () => _runSlice(state, deps),
                                        icon: sliceIcon,
                                        style: IconButton.styleFrom(
                                          minimumSize:
                                              const Size.fromHeight(44),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (hasTp) ...[
                                    Tooltip(
                                      message: 'Upload',
                                      child: IconButton.filledTonal(
                                        onPressed: (connected && !_uploading)
                                            ? () => _uploadGcode(
                                                  state,
                                                  startPrint: false,
                                                )
                                            : null,
                                        icon: const Icon(
                                            Icons.cloud_upload_outlined),
                                        style: IconButton.styleFrom(
                                          minimumSize:
                                              const Size.fromHeight(44),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Tooltip(
                                      message: 'Upload & Print',
                                      child: IconButton.filled(
                                        onPressed: (connected && !_uploading)
                                            ? () => _uploadGcode(
                                                  state,
                                                  startPrint: true,
                                                )
                                            : null,
                                        icon: const Icon(Icons.print_rounded),
                                        style: IconButton.styleFrom(
                                          minimumSize:
                                              const Size.fromHeight(44),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ]
                              : <Widget>[
                                  if (_mesh != null)
                                    FilledButton.icon(
                                      onPressed: _slicing
                                          ? null
                                          : () => _runSlice(state, deps),
                                      icon: sliceIcon,
                                      label: Text(
                                        sliceLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  if (hasTp) ...[
                                    FilledButton.tonalIcon(
                                      onPressed: (connected && !_uploading)
                                          ? () => _uploadGcode(
                                                state,
                                                startPrint: false,
                                              )
                                          : null,
                                      icon: const Icon(
                                          Icons.cloud_upload_outlined),
                                      label: const Text(
                                        'Upload',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    FilledButton.icon(
                                      onPressed: (connected && !_uploading)
                                          ? () => _uploadGcode(
                                                state,
                                                startPrint: true,
                                              )
                                          : null,
                                      icon: const Icon(Icons.print_rounded),
                                      label: const Text(
                                        'Upload & Print',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ];
                          return Row(
                            children: [
                              for (var i = 0; i < buttons.length; i++) ...[
                                if (i > 0) const SizedBox(width: 10),
                                Expanded(child: buttons[i]),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                // Layer Preview Slider (when G-code is loaded)
                if (_toolpath != null && _toolpath!.layers.isNotEmpty) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.layers_rounded, size: 18),
                              const SizedBox(width: 8),
                              Text(
                                'Layer ${_maxVisibleLayer + 1} / ${_toolpath!.layers.length}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(Icons.scale_rounded, size: 14),
                                label: Text('${_toolpath!.displayGrams.toStringAsFixed(1)} g'),
                              ),
                              Chip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(Icons.straighten_rounded, size: 14),
                                label: Text('${(_toolpath!.estimatedFilamentMm / 1000).toStringAsFixed(2)} m'),
                              ),
                              if (_toolpath!.estimatedPrintTime != null)
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(Icons.schedule_rounded, size: 14),
                                  label: Text(_toolpath!.estimatedPrintTime!),
                                ),
                              if (state.spools.isNotEmpty) ...[
                                Builder(
                                  builder: (ctx) {
                                    final activeSlot = state.telemetry.slots
                                        .where((s) => s.active)
                                        .firstOrNull;
                                    final spool = (activeSlot != null
                                            ? state.spoolForSlot(activeSlot.index)
                                            : null) ??
                                        state.spools.first;
                                    final needed = _toolpath!.displayGrams;
                                    final enough = spool.remainingGrams >= needed;
                                    return Chip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: Icon(
                                        enough
                                            ? Icons.check_circle_outline_rounded
                                            : Icons.warning_amber_rounded,
                                        size: 14,
                                        color: enough
                                            ? scheme.primary
                                            : scheme.error,
                                      ),
                                      label: Text(
                                        enough
                                            ? '${spool.name}: OK'
                                            : '${spool.name}: low (${spool.remainingGrams.round()}g left)',
                                      ),
                                    );
                                  },
                                ),
                                Builder(
                                  builder: (ctx) {
                                    final activeSlot = state.telemetry.slots
                                        .where((s) => s.active)
                                        .firstOrNull;
                                    final spool = (activeSlot != null
                                            ? state.spoolForSlot(activeSlot.index)
                                            : null) ??
                                        state.spools.first;
                                    if (spool.costPerKg <= 0 ||
                                        _toolpath!.displayGrams <= 0) {
                                      return const SizedBox.shrink();
                                    }
                                    final cost = (_toolpath!.displayGrams / 1000.0) *
                                        spool.costPerKg;
                                    return Chip(
                                      visualDensity: VisualDensity.compact,
                                      avatar: const Icon(
                                        Icons.attach_money_rounded,
                                        size: 14,
                                      ),
                                      label: Text(
                                        '\$${cost.toStringAsFixed(2)} est.',
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                          Slider(
                            min: 0,
                            max: (_toolpath!.layers.length - 1).toDouble().clamp(0, double.infinity),
                            value: _maxVisibleLayer
                                .toDouble()
                                .clamp(0, (_toolpath!.layers.length - 1).toDouble()),
                            onChanged: (v) => setState(() => _maxVisibleLayer = v.round()),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // STL Transform Tools (when STL is loaded)
                if (_mesh != null) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.transform_rounded, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Model Transform (${_mesh!.size.x.toStringAsFixed(1)} × ${_mesh!.size.y.toStringAsFixed(1)} × ${_mesh!.size.z.toStringAsFixed(1)} mm)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Text('Scale'),
                              const Spacer(),
                              Text('${(_meshScale * 100).round()}%'),
                            ],
                          ),
                          Slider(
                            min: 0.25,
                            max: 3.0,
                            value: _meshScale,
                            onChanged: (v) => setState(() => _meshScale = v),
                          ),
                          Row(
                            children: [
                              const Text('Rotate Z'),
                              const Spacer(),
                              Text('${_meshRotationZ.round()}°'),
                            ],
                          ),
                          Slider(
                            min: 0,
                            max: 360,
                            value: _meshRotationZ,
                            onChanged: (v) => setState(() => _meshRotationZ = v),
                          ),
                          if (_sliceError != null || _sliceLogs.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ExpansionTile(
                              tilePadding: EdgeInsets.zero,
                              title: Row(
                                children: [
                                  if (_sliceError != null) ...[
                                    Icon(
                                      Icons.error_outline_rounded,
                                      size: 18,
                                      color: scheme.error,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    _sliceError != null
                                        ? 'Slicer Log (Error)'
                                        : 'Slicer Log',
                                    style: _sliceError != null
                                        ? TextStyle(color: scheme.error)
                                        : null,
                                  ),
                                ],
                              ),
                              children: [
                                if (_sliceError != null) ...[
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(10),
                                    margin: const EdgeInsets.only(bottom: 8),
                                    decoration: BoxDecoration(
                                      color: scheme.errorContainer,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: SelectableText(
                                      _sliceError!,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: scheme.onErrorContainer,
                                          ),
                                    ),
                                  ),
                                ],
                                if (_sliceLogs.isNotEmpty)
                                  Container(
                                    height: 120,
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerLowest,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: SingleChildScrollView(
                                      child: SelectableText(
                                        _sliceLogs.join('\n'),
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
    ];

    final settingsChildren = <Widget>[
                // 1. Quality
                _SettingsSection(
                  title: 'Quality',
                  summary: '${state.sliceLayerHeight.toStringAsFixed(2)} mm',
                  initiallyExpanded: true,
                  children: [
                        _SliderRow(
                          label: 'Layer Height',
                          valueLabel: '${state.sliceLayerHeight.toStringAsFixed(2)} mm',
                          min: 0.08,
                          max: 0.32,
                          divisions: 6,
                          value: state.sliceLayerHeight.clamp(0.08, 0.32),
                          onChanged: state.setSliceLayerHeight,
                        ),
                        _SliderRow(
                          label: 'Initial Layer Height',
                          valueLabel: '${state.sliceInitialLayerHeight.toStringAsFixed(2)} mm',
                          min: 0.12,
                          max: 0.32,
                          divisions: 5,
                          value: state.sliceInitialLayerHeight.clamp(0.12, 0.32),
                          onChanged: state.setSliceInitialLayerHeight,
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: state.sliceSeamPosition,
                          decoration: const InputDecoration(labelText: 'Seam Position'),
                          items: _seamPositionLabels.entries
                              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) state.setSliceSeamPosition(v);
                          },
                        ),
                  ],
                ),
                const SizedBox(height: 10),

                // 2. Strength
                _SettingsSection(
                  title: 'Strength',
                  summary:
                      '${state.sliceWallLoops} walls • ${state.sliceInfillPercent}% ${_infillPatternLabels[state.sliceInfillPattern] ?? state.sliceInfillPattern}',
                  initiallyExpanded: true,
                  children: [
                        _SliderRow(
                          label: 'Wall Loops',
                          valueLabel: '${state.sliceWallLoops}',
                          min: 1,
                          max: 8,
                          divisions: 7,
                          value: state.sliceWallLoops.toDouble().clamp(1, 8),
                          onChanged: (v) => state.setSliceWallLoops(v.round()),
                        ),
                        _SliderRow(
                          label: 'Top Shell Layers',
                          valueLabel: '${state.sliceTopLayers}',
                          min: 0,
                          max: 10,
                          divisions: 10,
                          value: state.sliceTopLayers.toDouble().clamp(0, 10),
                          onChanged: (v) => state.setSliceTopLayers(v.round()),
                        ),
                        _SliderRow(
                          label: 'Bottom Shell Layers',
                          valueLabel: '${state.sliceBottomLayers}',
                          min: 0,
                          max: 10,
                          divisions: 10,
                          value: state.sliceBottomLayers.toDouble().clamp(0, 10),
                          onChanged: (v) => state.setSliceBottomLayers(v.round()),
                        ),
                        _SliderRow(
                          label: 'Infill Density',
                          valueLabel: '${state.sliceInfillPercent}%',
                          min: 0,
                          max: 100,
                          divisions: 20,
                          value: state.sliceInfillPercent.toDouble().clamp(0, 100),
                          onChanged: (v) => state.setSliceInfillPercent(v.round()),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          initialValue: state.sliceInfillPattern,
                          decoration: const InputDecoration(labelText: 'Infill Pattern'),
                          items: _infillPatternLabels.entries
                              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) state.setSliceInfillPattern(v);
                          },
                        ),
                  ],
                ),
                const SizedBox(height: 10),

                // 3. Support
                _SettingsSection(
                  title: 'Support',
                  summary: state.sliceSupports
                      ? '${_supportTypeLabels[state.sliceSupportType] ?? state.sliceSupportType} • ${state.sliceSupportAngle}°'
                      : 'Off',
                  initiallyExpanded: false,
                  children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Enable Supports'),
                          value: state.sliceSupports,
                          onChanged: state.setSliceSupports,
                        ),
                        if (state.sliceSupports) ...[
                          DropdownButtonFormField<String>(
                            initialValue: state.sliceSupportType,
                            decoration: const InputDecoration(labelText: 'Support Type'),
                            items: _supportTypeLabels.entries
                                .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) state.setSliceSupportType(v);
                            },
                          ),
                          const SizedBox(height: 10),
                          _SliderRow(
                            label: 'Threshold Angle',
                            valueLabel: '${state.sliceSupportAngle}°',
                            min: 10,
                            max: 80,
                            divisions: 14,
                            value: state.sliceSupportAngle.toDouble().clamp(10, 80),
                            onChanged: (v) => state.setSliceSupportAngle(v.round()),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('On Build Plate Only'),
                            value: state.sliceSupportPlateOnly,
                            onChanged: state.setSliceSupportPlateOnly,
                          ),
                        ],
                  ],
                ),
                const SizedBox(height: 10),

                // 4. Plate Adhesion
                _SettingsSection(
                  title: 'Plate Adhesion',
                  summary: _brimTypeLabels[state.sliceBrimType] ?? state.sliceBrimType,
                  initiallyExpanded: false,
                  children: [
                        DropdownButtonFormField<String>(
                          initialValue: state.sliceBrimType,
                          decoration: const InputDecoration(labelText: 'Brim Type'),
                          items: _brimTypeLabels.entries
                              .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) state.setSliceBrimType(v);
                          },
                        ),
                        if (state.sliceBrimType != 'no_brim') ...[
                          const SizedBox(height: 8),
                          _SliderRow(
                            label: 'Brim Width',
                            valueLabel: '${state.sliceBrimWidth.toStringAsFixed(1)} mm',
                            min: 1,
                            max: 15,
                            divisions: 14,
                            value: state.sliceBrimWidth.clamp(1, 15),
                            onChanged: state.setSliceBrimWidth,
                          ),
                        ],
                        _SliderRow(
                          label: 'Skirt Loops',
                          valueLabel: '${state.sliceSkirtLoops}',
                          min: 0,
                          max: 5,
                          divisions: 5,
                          value: state.sliceSkirtLoops.toDouble().clamp(0, 5),
                          onChanged: (v) => state.setSliceSkirtLoops(v.round()),
                        ),
                  ],
                ),
                const SizedBox(height: 10),

                // 5. Speed
                _SettingsSection(
                  title: 'Speed',
                  summary: '${state.sliceOuterWallSpeed} mm/s',
                  initiallyExpanded: false,
                  children: [
                        _SliderRow(
                          label: 'Outer Wall',
                          valueLabel: '${state.sliceOuterWallSpeed} mm/s',
                          min: 30,
                          max: 350,
                          divisions: 32,
                          value: state.sliceOuterWallSpeed.toDouble().clamp(30, 350),
                          onChanged: (v) => state.setSliceOuterWallSpeed(v.round()),
                        ),
                        _SliderRow(
                          label: 'Inner Wall',
                          valueLabel: '${state.sliceInnerWallSpeed} mm/s',
                          min: 30,
                          max: 400,
                          divisions: 37,
                          value: state.sliceInnerWallSpeed.toDouble().clamp(30, 400),
                          onChanged: (v) => state.setSliceInnerWallSpeed(v.round()),
                        ),
                        _SliderRow(
                          label: 'Sparse Infill',
                          valueLabel: '${state.sliceInfillSpeed} mm/s',
                          min: 40,
                          max: 500,
                          divisions: 46,
                          value: state.sliceInfillSpeed.toDouble().clamp(40, 500),
                          onChanged: (v) => state.setSliceInfillSpeed(v.round()),
                        ),
                        _SliderRow(
                          label: 'Travel',
                          valueLabel: '${state.sliceTravelSpeed} mm/s',
                          min: 100,
                          max: 600,
                          divisions: 50,
                          value: state.sliceTravelSpeed.toDouble().clamp(100, 600),
                          onChanged: (v) => state.setSliceTravelSpeed(v.round()),
                        ),
                  ],
                ),
                const SizedBox(height: 10),

                // 6. Filament & Cooling
                _SettingsSection(
                  title: 'Filament & Cooling',
                  summary: '${state.sliceNozzleTemp}° / ${state.sliceBedTemp}°',
                  initiallyExpanded: false,
                  children: [
                        _SliderRow(
                          label: 'Nozzle Temperature',
                          valueLabel: '${state.sliceNozzleTemp}°C',
                          min: 160,
                          max: 300,
                          divisions: 28,
                          value: state.sliceNozzleTemp.toDouble().clamp(160, 300),
                          onChanged: (v) => state.setSliceNozzleTemp(v.round()),
                        ),
                        _SliderRow(
                          label: 'Bed Temperature',
                          valueLabel: '${state.sliceBedTemp}°C',
                          min: 0,
                          max: 120,
                          divisions: 24,
                          value: state.sliceBedTemp.toDouble().clamp(0, 120),
                          onChanged: (v) => state.setSliceBedTemp(v.round()),
                        ),
                        _SliderRow(
                          label: 'Max Fan Speed',
                          valueLabel: '${state.sliceFanMaxSpeed}%',
                          min: 0,
                          max: 100,
                          divisions: 20,
                          value: state.sliceFanMaxSpeed.toDouble().clamp(0, 100),
                          onChanged: (v) => state.setSliceFanMaxSpeed(v.round()),
                        ),
                  ],
                ),
                const SizedBox(height: 10),

                // 7. Printer & Profile Presets
                _SettingsSection(
                  title: 'Machine & Profile',
                  summary: machine.name,
                  initiallyExpanded: false,
                  children: [
                        DropdownButtonFormField<int>(
                          initialValue: selectedMachine,
                          decoration: const InputDecoration(labelText: 'Printer Machine'),
                          items: [
                            for (var i = 0; i < FlashForgePresets.machines.length; i++)
                              DropdownMenuItem(
                                value: i,
                                child: Text(FlashForgePresets.machines[i].name),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) state.setSliceMachineIndex(v);
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          initialValue: selectedProcess,
                          decoration: const InputDecoration(labelText: 'Process Quality'),
                          items: FlashForgePresets.processPresets
                              .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) state.setSliceProcess(v);
                          },
                        ),
                        const SizedBox(height: 12),
                        DropdownButtonFormField<int>(
                          initialValue: selectedFilament,
                          decoration: const InputDecoration(labelText: 'Filament Preset'),
                          items: [
                            for (var i = 0; i < FlashForgePresets.filaments.length; i++)
                              DropdownMenuItem(
                                value: i,
                                child: Text(FlashForgePresets.filaments[i].name),
                              ),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              state.setSliceFilamentIndex(v);
                              final f = FlashForgePresets.filaments[v];
                              state.setSliceNozzleTemp(f.nozzleTemp);
                              state.setSliceBedTemp(f.bedTemp);
                            }
                          },
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Chip(label: Text(machine.buildVolume)),
                            Chip(label: Text('Flavor: ${machine.gcodeFlavor}')),
                            Chip(label: Text('PA: ${filament.pressureAdvance}')),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _remoteUrlCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Remote Slicer Worker URL (Android / LAN)',
                            hintText: 'Optional — leave blank to use local OrcaSlicer CLI',
                          ),
                          onChanged: state.setRemoteSlicerUrl,
                        ),
                        const SizedBox(height: 10),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('Start & End G-Code Template'),
                          children: [
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerLowest,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: SelectableText(
                                '; --- START G-CODE ---\n${machine.startGcode}\n\n; --- END G-CODE ---\n${machine.endGcode}',
                                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                  ],
                ),
    ];

    final filesChildren = <Widget>[
                // Remote Printer Files Tab
                if (state.loadingFiles && state.files.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: const LinearProgressIndicator(minHeight: 3),
                  ),
                  const SizedBox(height: 10),
                ],
                if (!connected)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Text(
                          'Connect to your printer to browse and start G-code files.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ),
                  )
                else if (state.loadingFiles && state.files.isEmpty)
                  ...List.generate(
                    4,
                    (_) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _FileLoadingPlaceholder(scheme: scheme),
                    ),
                  )
                else if (state.filesError != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'Could not load files: ${state.filesError}',
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                  )
                else if (state.files.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          const Text('No files loaded yet.'),
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              _lastFilesRefresh = DateTime.now();
                              state.refreshFiles();
                            },
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Load Files'),
                          ),
                        ],
                      ),
                    ),
                  ),
    ];

    final showLazyFiles =
        _tab == _SliceTab.files &&
        connected &&
        !(state.loadingFiles && state.files.isEmpty) &&
        state.filesError == null &&
        state.files.isNotEmpty;

    return CustomScrollView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(600),
      slivers: [
        SliverAppBar(
          floating: true,
          title: const Text('Slice Workspace'),
          actions: [
            if (_tab == _SliceTab.files)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: IconButton(
                  tooltip: 'Refresh printer files',
                  onPressed: (connected && !state.loadingFiles)
                      ? () => state.refreshFiles()
                      : null,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ),
          ],
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, showLazyFiles ? 0 : 100),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: _tab == _SliceTab.files ? 1000 : 1240,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Unified Workspace Switcher (Plate + Settings, Files, or Market)
                    AnimatedPillTabs(
                      labels: const ['Plate', 'Files', 'Market'],
                      selectedIndex: _tab.index,
                      maxWidth: 420,
                      onChanged: (i) {
                        final next = _SliceTab.values[i];
                        setState(() {
                          _tab = next;
                          if (next == _SliceTab.browse) _marketVisited = true;
                        });
                        if (next == _SliceTab.files &&
                            connected &&
                            !state.loadingFiles) {
                          final now = DateTime.now();
                          final stale = _lastFilesRefresh == null ||
                              now.difference(_lastFilesRefresh!).inSeconds >= 15;
                          if (state.files.isEmpty || stale) {
                            _lastFilesRefresh = now;
                            state.refreshFiles();
                          }
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Offstage(
                      offstage: _tab != _SliceTab.files,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: filesChildren,
                      ),
                    ),
                    if (_marketVisited)
                      Offstage(
                        offstage: _tab != _SliceTab.browse,
                        child: ModelCatalogPanel(onLoadStl: _loadStlBytes),
                      ),
                    Offstage(
                      offstage: _tab != _SliceTab.plate,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      RepaintBoundary(child: viewport),
                      const SizedBox(height: 12),
                      RepaintBoundary(child: topActionBar),
                      const SizedBox(height: 12),
                      for (final child in plateChildren)
                        RepaintBoundary(child: child),
                      const SizedBox(height: 14),
                      RepaintBoundary(
                        child: AnimatedPillTabs(
                          labels: const ['Simple', 'Advanced'],
                          selectedIndex: _advancedSettings ? 1 : 0,
                          height: 40,
                          maxWidth: 320,
                          onChanged: (i) =>
                              setState(() => _advancedSettings = i == 1),
                        ),
                      ),
                        const SizedBox(height: 12),
                        if (!_advancedSettings)
                          RepaintBoundary(
                            child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: LayoutBuilder(
                                builder: (ctx, c) {
                                  final wide = c.maxWidth >= 680;
                                  final left = Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _SliderRow(
                                        label: 'Layer Height',
                                        valueLabel:
                                            '${state.sliceLayerHeight.toStringAsFixed(2)} mm',
                                        min: 0.08,
                                        max: 0.32,
                                        divisions: 6,
                                        value: state.sliceLayerHeight
                                            .clamp(0.08, 0.32),
                                        onChanged: state.setSliceLayerHeight,
                                      ),
                                      _SliderRow(
                                        label: 'Infill Density',
                                        valueLabel:
                                            '${state.sliceInfillPercent}%',
                                        min: 0,
                                        max: 100,
                                        divisions: 20,
                                        value: state.sliceInfillPercent
                                            .toDouble()
                                            .clamp(0, 100),
                                        onChanged: (v) => state
                                            .setSliceInfillPercent(v.round()),
                                      ),
                                      const SizedBox(height: 8),
                                      DropdownButtonFormField<String>(
                                        initialValue: state.sliceInfillPattern,
                                        decoration: const InputDecoration(
                                            labelText: 'Infill Pattern'),
                                        items: _infillPatternLabels.entries
                                            .map((e) => DropdownMenuItem(
                                                value: e.key,
                                                child: Text(e.value)))
                                            .toList(),
                                        onChanged: (v) {
                                          if (v != null) {
                                            state.setSliceInfillPattern(v);
                                          }
                                        },
                                      ),
                                      const SizedBox(height: 10),
                                      DropdownButtonFormField<String>(
                                        initialValue: state.sliceBrimType,
                                        decoration: const InputDecoration(
                                            labelText: 'Brim'),
                                        items: _brimTypeLabels.entries
                                            .map((e) => DropdownMenuItem(
                                                value: e.key,
                                                child: Text(e.value)))
                                            .toList(),
                                        onChanged: (v) {
                                          if (v != null) {
                                            state.setSliceBrimType(v);
                                          }
                                        },
                                      ),
                                    ],
                                  );
                                  final right = Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text('Enable Supports'),
                                        value: state.sliceSupports,
                                        onChanged: state.setSliceSupports,
                                      ),
                                      if (state.sliceSupports) ...[
                                        DropdownButtonFormField<String>(
                                          initialValue: state.sliceSupportType,
                                          decoration: const InputDecoration(
                                              labelText: 'Support Type'),
                                          items: _supportTypeLabels.entries
                                              .map((e) => DropdownMenuItem(
                                                  value: e.key,
                                                  child: Text(e.value)))
                                              .toList(),
                                          onChanged: (v) {
                                            if (v != null) {
                                              state.setSliceSupportType(v);
                                            }
                                          },
                                        ),
                                        const SizedBox(height: 8),
                                      ],
                                      _SliderRow(
                                        label: 'Nozzle Temp',
                                        valueLabel: '${state.sliceNozzleTemp}°C',
                                        min: 160,
                                        max: 300,
                                        divisions: 28,
                                        value: state.sliceNozzleTemp
                                            .toDouble()
                                            .clamp(160, 300),
                                        onChanged: (v) => state
                                            .setSliceNozzleTemp(v.round()),
                                      ),
                                      _SliderRow(
                                        label: 'Bed Temp',
                                        valueLabel: '${state.sliceBedTemp}°C',
                                        min: 0,
                                        max: 120,
                                        divisions: 24,
                                        value: state.sliceBedTemp
                                            .toDouble()
                                            .clamp(0, 120),
                                        onChanged: (v) =>
                                            state.setSliceBedTemp(v.round()),
                                      ),
                                      const SizedBox(height: 8),
                                      DropdownButtonFormField<int>(
                                        initialValue: selectedFilament,
                                        decoration: const InputDecoration(
                                            labelText: 'Filament Preset'),
                                        items: [
                                          for (var i = 0;
                                              i <
                                                  FlashForgePresets
                                                      .filaments.length;
                                              i++)
                                            DropdownMenuItem(
                                              value: i,
                                              child: Text(FlashForgePresets
                                                  .filaments[i].name),
                                            ),
                                        ],
                                        onChanged: (v) {
                                          if (v != null) {
                                            state.setSliceFilamentIndex(v);
                                            final f =
                                                FlashForgePresets.filaments[v];
                                            state.setSliceNozzleTemp(
                                                f.nozzleTemp);
                                            state.setSliceBedTemp(f.bedTemp);
                                          }
                                        },
                                      ),
                                    ],
                                  );
                                  if (wide) {
                                    return Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(child: left),
                                        const SizedBox(width: 20),
                                        Expanded(child: right),
                                      ],
                                    );
                                  }
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      left,
                                      const SizedBox(height: 12),
                                      right,
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                          )
                        else
                        LayoutBuilder(
                          builder: (ctx, constraints) {
                            final cards = settingsChildren
                                .whereType<_SettingsSection>()
                                .toList();
                            if (constraints.maxWidth >= 760) {
                              final half = (cards.length + 1) ~/ 2;
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (var i = 0; i < half; i++) ...[
                                          if (i > 0) const SizedBox(height: 10),
                                          cards[i],
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        for (var i = half;
                                            i < cards.length;
                                            i++) ...[
                                          if (i > half)
                                            const SizedBox(height: 10),
                                          cards[i],
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: settingsChildren,
                            );
                          },
                        ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (showLazyFiles)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
            sliver: SliverList.builder(
              itemCount: state.files.length,
              itemBuilder: (ctx, index) {
                final file = state.files[index];
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1000),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Card(
                        key: ValueKey('${file.name}:${file.sizeBytes}'),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          leading: file.thumbnailUrl != null
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Image.network(
                                    file.thumbnailUrl!,
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: scheme.secondaryContainer,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        Icons.description_rounded,
                                        color: scheme.onSecondaryContainer,
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Icon(
                                    Icons.description_rounded,
                                    color: scheme.onSecondaryContainer,
                                  ),
                                ),
                          title: Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            [
                              file.formattedSize,
                              if (file.formattedDuration != null)
                                file.formattedDuration!,
                              if (file.filamentGrams != null &&
                                  file.filamentGrams! > 0)
                                '${file.filamentGrams!.toStringAsFixed(0)}g',
                            ].join(' • '),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton.filledTonal(
                                tooltip: 'Start print',
                                onPressed: () =>
                                    state.driver?.startPrint(file.name),
                                icon: const Icon(Icons.play_arrow_rounded),
                              ),
                              IconButton(
                                tooltip: 'Delete file',
                                onPressed: () async {
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (dialogContext) => AlertDialog(
                                      title: const Text('Delete file?'),
                                      content: Text(
                                        'Remove "${file.name}" from the printer? This cannot be undone.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(dialogContext, false),
                                          child: const Text('Cancel'),
                                        ),
                                        FilledButton(
                                          style: FilledButton.styleFrom(
                                            backgroundColor: Theme.of(dialogContext)
                                                .colorScheme
                                                .error,
                                            foregroundColor: Theme.of(dialogContext)
                                                .colorScheme
                                                .onError,
                                          ),
                                          onPressed: () =>
                                              Navigator.pop(dialogContext, true),
                                          child: const Text('Delete'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirmed != true) return;
                                  await state.driver?.deleteFile(file.name);
                                  await state.refreshFiles();
                                },
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _FileLoadingPlaceholder extends StatelessWidget {
  final ColorScheme scheme;

  const _FileLoadingPlaceholder({required this.scheme});

  @override
  Widget build(BuildContext context) {
    final shimmer = scheme.surfaceContainerHighest;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: shimmer,
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 13,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: shimmer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    height: 10,
                    width: 90,
                    decoration: BoxDecoration(
                      color: shimmer.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: shimmer.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  final String title;
  final String? summary;
  final bool initiallyExpanded;
  final List<Widget> children;

  const _SettingsSection({
    required this.title,
    this.summary,
    this.initiallyExpanded = false,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            if (summary != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  summary!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ),
            ],
          ],
        ),
        children: children,
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final String valueLabel;
  final double min;
  final double max;
  final int divisions;
  final double value;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.valueLabel,
    required this.min,
    required this.max,
    required this.divisions,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(label),
            const Spacer(),
            Text(
              valueLabel,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        Slider(
          min: min,
          max: max,
          divisions: divisions,
          value: value,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
