import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../drivers/flashforge_lan_driver.dart';
import '../drivers/moonraker_driver.dart';
import '../drivers/printer_driver.dart';
import '../mcp/mcp_server.dart';
import '../theme/roamforge_theme.dart';
import 'catalog/model_catalog_service.dart';
import 'models/catalog_model.dart';
import 'models/filament_spool.dart';
import 'models/gcode_script.dart';
import 'models/print_history_entry.dart';
import 'models/printer_models.dart';
import 'models/temp_preset.dart';
import 'notifications/alert_dispatcher.dart';
import 'notifications/notification_service.dart';
import 'security/hybrid_encrypted_store.dart';

class AppState extends ChangeNotifier {
  static const _kPrintersKey = 'rf_printers_v1';
  static const _kActivePrinterIdKey = 'rf_active_printer_id';
  static const _kScriptsKey = 'rf_gcode_scripts_v1';
  static const _kTempPresetsKey = 'rf_temp_presets_v1';
  static const _kThemeModeKey = 'rf_theme_mode';
  static const _kPureBlackKey = 'rf_pure_black';
  static const _kUseDynamicColorKey = 'rf_dynamic_color';
  static const _kSeedColorKey = 'rf_seed_color';
  static const _kSliceMachineIdxKey = 'rf_slice_machine_idx';
  static const _kSliceFilamentIdxKey = 'rf_slice_filament_idx';
  static const _kSliceProcessKey = 'rf_slice_process';
  static const _kRemoteSlicerUrlKey = 'rf_remote_slicer_url';
  static const _kSliceLayerHeightKey = 'rf_slice_layer_height';
  static const _kSliceInitialLayerKey = 'rf_slice_initial_layer';
  static const _kSliceSeamKey = 'rf_slice_seam';
  static const _kSliceInfillKey = 'rf_slice_infill';
  static const _kSliceInfillPatternKey = 'rf_slice_infill_pattern';
  static const _kSliceWallLoopsKey = 'rf_slice_wall_loops';
  static const _kSliceTopLayersKey = 'rf_slice_top_layers';
  static const _kSliceBottomLayersKey = 'rf_slice_bottom_layers';
  static const _kSliceOuterSpeedKey = 'rf_slice_outer_speed';
  static const _kSliceInnerSpeedKey = 'rf_slice_inner_speed';
  static const _kSliceInfillSpeedKey = 'rf_slice_infill_speed';
  static const _kSliceTravelSpeedKey = 'rf_slice_travel_speed';
  static const _kSliceSupportsKey = 'rf_slice_supports';
  static const _kSliceSupportTypeKey = 'rf_slice_support_type';
  static const _kSliceSupportAngleKey = 'rf_slice_support_angle';
  static const _kSliceSupportPlateOnlyKey = 'rf_slice_support_plate_only';
  static const _kSliceBrimTypeKey = 'rf_slice_brim_type';
  static const _kSliceBrimWidthKey = 'rf_slice_brim_width';
  static const _kSliceSkirtLoopsKey = 'rf_slice_skirt_loops';
  static const _kSliceNozzleTempKey = 'rf_slice_nozzle_temp';
  static const _kSliceBedTempKey = 'rf_slice_bed_temp';
  static const _kSliceFanMaxKey = 'rf_slice_fan_max';
  static const _kMcpEnabledKey = 'rf_mcp_enabled';
  static const _kMcpPortKey = 'rf_mcp_port';
  static const _kMcpApiKeyKey = 'rf_mcp_api_key';
  static const _kMcpToolsKey = 'rf_mcp_tools';
  static const _kSpoolsKey = 'rf_spools_v1';
  static const _kPrintHistoryKey = 'rf_print_history_v1';
  static const _kNotificationsEnabledKey = 'rf_notifications_enabled';
  static const _kWebhookUrlKey = 'rf_webhook_url';
  static const _kEmailEnabledKey = 'rf_email_enabled';
  static const _kSmtpHostKey = 'rf_smtp_host';
  static const _kSmtpPortKey = 'rf_smtp_port';
  static const _kSmtpUserKey = 'rf_smtp_user';
  static const _kSmtpPassKey = 'rf_smtp_pass';
  static const _kEmailToKey = 'rf_email_to';
  static const _kAutoDeductFilamentKey = 'rf_auto_deduct_filament';
  static const _kCatalogThingiverseKey = 'rf_cat_thingiverse_token';
  static const _kCatalogMmfKey = 'rf_cat_mmf_key';
  static const _kCatalogCultsUserKey = 'rf_cat_cults_user';
  static const _kCatalogCultsKey = 'rf_cat_cults_key';
  static const _kCatalogManyfoldUrlKey = 'rf_cat_manyfold_url';
  static const _kCatalogManyfoldTokenKey = 'rf_cat_manyfold_token';

  final HybridEncryptedStore _store;

  AppState({HybridEncryptedStore? store})
      : _store = store ?? HybridEncryptedStore();

  List<PrinterConfig> _printers = [];
  String? _activePrinterId;
  PrinterDriver? _driver;
  StreamSubscription<PrinterTelemetry>? _telemetrySub;
  StreamSubscription<ConsoleEntry>? _consoleSub;

  PrinterTelemetry _telemetry = const PrinterTelemetry();
  ConnectionStateStatus _lastConnection = ConnectionStateStatus.disconnected;
  final List<ConsoleEntry> _consoleLogs = [];
  List<RemoteGcodeFile> _files = [];
  final Map<String, List<RemoteGcodeFile>> _filesCache = {};
  List<GcodeScript> _scripts = [];
  List<TempPreset> _tempPresets = [];
  List<FilamentSpool> _spools = [];
  List<PrintHistoryEntry> _printHistory = [];
  final List<TempSample> _tempHistory = [];
  final Map<String, Timer> _writeTimers = {};
  PrintJobState _lastJobState = PrintJobState.standby;
  bool _notificationsEnabled = true;
  String _webhookUrl = '';
  bool _emailEnabled = false;
  String _smtpHost = '';
  int _smtpPort = 465;
  String _smtpUser = '';
  String _smtpPass = '';
  String _emailTo = '';
  bool _autoDeductFilament = false;
  String _thingiverseToken = '';
  String _myMiniFactoryKey = '';
  String _cultsUsername = '';
  String _cultsApiKey = '';
  String _manyfoldUrl = '';
  String _manyfoldToken = '';
  final List<SavedCatalogModel> _savedCatalogModels = [];
  final Map<String, ConnectionStateStatus> _printerConnections = {};
  Timer? _bgStatusTimer;
  bool _loadingFiles = false;
  String? _filesError;

  ThemeMode _themeMode = ThemeMode.dark;
  bool _pureBlack = false;
  bool _useDynamicColor = false;
  Color _seedColor = RoamForgeTheme.defaultSeed;
  int _sliceMachineIndex = 0;
  int _sliceFilamentIndex = 0;
  String? _sliceProcess;
  String _remoteSlicerUrl = '';
  double _sliceLayerHeight = 0.20;
  double _sliceInitialLayerHeight = 0.20;
  String _sliceSeamPosition = 'aligned';
  int _sliceInfillPercent = 15;
  String _sliceInfillPattern = 'gyroid';
  int _sliceWallLoops = 3;
  int _sliceTopLayers = 4;
  int _sliceBottomLayers = 3;
  int _sliceOuterWallSpeed = 120;
  int _sliceInnerWallSpeed = 200;
  int _sliceInfillSpeed = 250;
  int _sliceTravelSpeed = 400;
  bool _sliceSupports = false;
  String _sliceSupportType = 'tree(auto)';
  int _sliceSupportAngle = 30;
  bool _sliceSupportPlateOnly = false;
  String _sliceBrimType = 'no_brim';
  double _sliceBrimWidth = 5.0;
  int _sliceSkirtLoops = 1;
  int _sliceNozzleTemp = 210;
  int _sliceBedTemp = 60;
  int _sliceFanMaxSpeed = 100;

  bool _mcpEnabled = false;
  int _mcpPort = 8765;
  String _mcpApiKey = '';
  Set<String> _mcpEnabledTools =
      kMcpTools.where((t) => t.defaultEnabled).map((t) => t.name).toSet();
  late final RoamForgeMcpServer _mcpServer = RoamForgeMcpServer(this);
  String? _mcpError;

  bool _initialized = false;

  bool get initialized => _initialized;
  List<PrinterConfig> get printers => List.unmodifiable(_printers);
  PrinterConfig? get activePrinter {
    if (_printers.isEmpty) return null;
    return _printers.firstWhere(
      (p) => p.id == _activePrinterId,
      orElse: () => _printers.first,
    );
  }

  PrinterDriver? get driver => _driver;
  PrinterTelemetry get telemetry => _telemetry;
  List<ConsoleEntry> get consoleLogs => List.unmodifiable(_consoleLogs);
  List<RemoteGcodeFile> get files => List.unmodifiable(_files);
  List<GcodeScript> get scripts => List.unmodifiable(_scripts);
  List<TempPreset> get tempPresets => List.unmodifiable(_tempPresets);
  List<FilamentSpool> get spools => List.unmodifiable(_spools);
  List<PrintHistoryEntry> get printHistory => List.unmodifiable(_printHistory);
  List<TempSample> get tempHistory => List.unmodifiable(_tempHistory);
  bool get notificationsEnabled => _notificationsEnabled;
  String get webhookUrl => _webhookUrl;
  bool get emailEnabled => _emailEnabled;
  String get smtpHost => _smtpHost;
  int get smtpPort => _smtpPort;
  String get smtpUser => _smtpUser;
  String get smtpPass => _smtpPass;
  String get emailTo => _emailTo;
  bool get autoDeductFilament => _autoDeductFilament;

  ConnectionStateStatus connectionStateFor(String printerId) {
    if (printerId == _activePrinterId) return _telemetry.connection;
    return _printerConnections[printerId] ?? ConnectionStateStatus.disconnected;
  }
  FilamentSpool? spoolForSlot(int slotIndex) {
    for (final s in _spools) {
      if (s.assignedSlotIndex == slotIndex) return s;
    }
    return null;
  }
  bool get loadingFiles => _loadingFiles;
  String? get filesError => _filesError;

  ThemeMode get themeMode => _themeMode;
  bool get pureBlack => _pureBlack;
  bool get useDynamicColor => _useDynamicColor;
  Color get seedColor => _seedColor;
  int get sliceMachineIndex => _sliceMachineIndex;
  int get sliceFilamentIndex => _sliceFilamentIndex;
  String? get sliceProcess => _sliceProcess;
  String get remoteSlicerUrl => _remoteSlicerUrl;
  double get sliceLayerHeight => _sliceLayerHeight;
  double get sliceInitialLayerHeight => _sliceInitialLayerHeight;
  String get sliceSeamPosition => _sliceSeamPosition;
  int get sliceInfillPercent => _sliceInfillPercent;
  String get sliceInfillPattern => _sliceInfillPattern;
  int get sliceWallLoops => _sliceWallLoops;
  int get sliceTopLayers => _sliceTopLayers;
  int get sliceBottomLayers => _sliceBottomLayers;
  int get sliceOuterWallSpeed => _sliceOuterWallSpeed;
  int get sliceInnerWallSpeed => _sliceInnerWallSpeed;
  int get sliceInfillSpeed => _sliceInfillSpeed;
  int get sliceTravelSpeed => _sliceTravelSpeed;
  bool get sliceSupports => _sliceSupports;
  String get sliceSupportType => _sliceSupportType;
  int get sliceSupportAngle => _sliceSupportAngle;
  bool get sliceSupportPlateOnly => _sliceSupportPlateOnly;
  String get sliceBrimType => _sliceBrimType;
  double get sliceBrimWidth => _sliceBrimWidth;
  int get sliceSkirtLoops => _sliceSkirtLoops;
  int get sliceNozzleTemp => _sliceNozzleTemp;
  int get sliceBedTemp => _sliceBedTemp;
  int get sliceFanMaxSpeed => _sliceFanMaxSpeed;

  bool get mcpEnabled => _mcpEnabled;
  bool get isDesktopMcpSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);
  int get mcpPort => _mcpPort;
  String get mcpApiKey => _mcpApiKey;
  Set<String> get mcpEnabledTools => Set.unmodifiable(_mcpEnabledTools);
  bool get mcpRunning => _mcpServer.isRunning;
  String get mcpEndpointUrl => _mcpServer.endpointUrl;
  String? get mcpError => _mcpError;
  bool isMcpToolEnabled(String toolName) => _mcpEnabledTools.contains(toolName);
  CatalogConfig get catalogConfig => CatalogConfig(
        thingiverseToken: _thingiverseToken,
        myMiniFactoryKey: _myMiniFactoryKey,
        cultsUsername: _cultsUsername,
        cultsApiKey: _cultsApiKey,
        manyfoldUrl: _manyfoldUrl,
        manyfoldToken: _manyfoldToken,
      );
  List<SavedCatalogModel> get savedCatalogModels =>
      List.unmodifiable(_savedCatalogModels);

  Future<void> init() async {
    if (!_store.isInitialized) {
      await _store.init();
    }

    final rawPrinters = await _store.readString(_kPrintersKey);
    if (rawPrinters != null && rawPrinters.isNotEmpty) {
      try {
        _printers = PrinterConfig.decodeList(rawPrinters);
      } catch (_) {
        _printers = [];
      }
    } else {
      _printers = [];
    }

    final savedActive = await _store.readString(_kActivePrinterIdKey);
    _activePrinterId =
        _printers.any((p) => p.id == savedActive) ? savedActive : (_printers.isNotEmpty ? _printers.first.id : null);
    final themeIdx = await _store.readInt(_kThemeModeKey);
    _themeMode = ThemeMode.values[themeIdx ?? ThemeMode.dark.index];
    _pureBlack = await _store.readBool(_kPureBlackKey) ?? false;
    _useDynamicColor = await _store.readBool(_kUseDynamicColorKey) ?? false;
    final seedVal = await _store.readInt(_kSeedColorKey);
    if (seedVal != null) _seedColor = Color(seedVal);
    _sliceMachineIndex = await _store.readInt(_kSliceMachineIdxKey) ?? 0;
    _sliceFilamentIndex = await _store.readInt(_kSliceFilamentIdxKey) ?? 0;
    _sliceProcess = await _store.readString(_kSliceProcessKey);
    _remoteSlicerUrl = await _store.readString(_kRemoteSlicerUrlKey) ?? '';
    final lh = await _store.readString(_kSliceLayerHeightKey);
    _sliceLayerHeight = double.tryParse(lh ?? '') ?? 0.20;
    final ilh = await _store.readString(_kSliceInitialLayerKey);
    _sliceInitialLayerHeight = double.tryParse(ilh ?? '') ?? 0.20;
    _sliceSeamPosition = await _store.readString(_kSliceSeamKey) ?? 'aligned';
    _sliceInfillPercent = await _store.readInt(_kSliceInfillKey) ?? 15;
    _sliceInfillPattern = await _store.readString(_kSliceInfillPatternKey) ?? 'gyroid';
    _sliceWallLoops = await _store.readInt(_kSliceWallLoopsKey) ?? 3;
    _sliceTopLayers = await _store.readInt(_kSliceTopLayersKey) ?? 4;
    _sliceBottomLayers = await _store.readInt(_kSliceBottomLayersKey) ?? 3;
    _sliceOuterWallSpeed = await _store.readInt(_kSliceOuterSpeedKey) ?? 120;
    _sliceInnerWallSpeed = await _store.readInt(_kSliceInnerSpeedKey) ?? 200;
    _sliceInfillSpeed = await _store.readInt(_kSliceInfillSpeedKey) ?? 250;
    _sliceTravelSpeed = await _store.readInt(_kSliceTravelSpeedKey) ?? 400;
    _sliceSupports = await _store.readBool(_kSliceSupportsKey) ?? false;
    _sliceSupportType = await _store.readString(_kSliceSupportTypeKey) ?? 'tree(auto)';
    _sliceSupportAngle = await _store.readInt(_kSliceSupportAngleKey) ?? 30;
    _sliceSupportPlateOnly = await _store.readBool(_kSliceSupportPlateOnlyKey) ?? false;
    _sliceBrimType = await _store.readString(_kSliceBrimTypeKey) ?? 'no_brim';
    final bw = await _store.readString(_kSliceBrimWidthKey);
    _sliceBrimWidth = double.tryParse(bw ?? '') ?? 5.0;
    _sliceSkirtLoops = await _store.readInt(_kSliceSkirtLoopsKey) ?? 1;
    _sliceNozzleTemp = await _store.readInt(_kSliceNozzleTempKey) ?? 210;
    _sliceBedTemp = await _store.readInt(_kSliceBedTempKey) ?? 60;
    _sliceFanMaxSpeed = await _store.readInt(_kSliceFanMaxKey) ?? 100;

    final rawScripts = await _store.readString(_kScriptsKey);
    if (rawScripts != null && rawScripts.isNotEmpty) {
      try {
        _scripts = GcodeScript.decodeList(rawScripts);
      } catch (_) {
        _scripts = [];
      }
    }

    final rawTempPresets = await _store.readString(_kTempPresetsKey);
    if (rawTempPresets != null && rawTempPresets.isNotEmpty) {
      try {
        _tempPresets = TempPreset.decodeList(rawTempPresets);
      } catch (_) {
        _tempPresets = [];
      }
    }

    _mcpEnabled = await _store.readBool(_kMcpEnabledKey) ?? false;
    _notificationsEnabled =
        await _store.readBool(_kNotificationsEnabledKey) ?? true;
    _webhookUrl = await _store.readString(_kWebhookUrlKey) ?? '';
    _emailEnabled = await _store.readBool(_kEmailEnabledKey) ?? false;
    _smtpHost = await _store.readString(_kSmtpHostKey) ?? '';
    _smtpPort = await _store.readInt(_kSmtpPortKey) ?? 465;
    _smtpUser = await _store.readString(_kSmtpUserKey) ?? '';
    _smtpPass = await _store.readString(_kSmtpPassKey) ?? '';
    _emailTo = await _store.readString(_kEmailToKey) ?? '';
    _autoDeductFilament =
        await _store.readBool(_kAutoDeductFilamentKey) ?? false;
    _thingiverseToken = await _store.readString(_kCatalogThingiverseKey) ?? '';
    _myMiniFactoryKey = await _store.readString(_kCatalogMmfKey) ?? '';
    _cultsUsername = await _store.readString(_kCatalogCultsUserKey) ?? '';
    _cultsApiKey = await _store.readString(_kCatalogCultsKey) ?? '';
    _manyfoldUrl = await _store.readString(_kCatalogManyfoldUrlKey) ?? '';
    _manyfoldToken = await _store.readString(_kCatalogManyfoldTokenKey) ?? '';
    unawaited(NotificationService.instance.init());
    _startBackgroundPrinterPolling();
    _mcpPort = await _store.readInt(_kMcpPortKey) ?? 8765;
    _mcpApiKey = await _store.readString(_kMcpApiKeyKey) ?? '';
    final rawMcpTools = await _store.readString(_kMcpToolsKey);
    if (rawMcpTools != null && rawMcpTools.isNotEmpty) {
      try {
        _mcpEnabledTools = (jsonDecode(rawMcpTools) as List<dynamic>)
            .map((e) => e.toString())
            .toSet();
      } catch (_) {}
    }

    final rawSpools = await _store.readString(_kSpoolsKey);
    if (rawSpools != null && rawSpools.isNotEmpty) {
      try {
        _spools = (jsonDecode(rawSpools) as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .map(FilamentSpool.fromJson)
            .toList();
      } catch (_) {}
    }

    final rawHistory = await _store.readString(_kPrintHistoryKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      try {
        _printHistory = (jsonDecode(rawHistory) as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .map(PrintHistoryEntry.fromJson)
            .toList();
      } catch (_) {}
    }

    if (kIsWeb && _remoteSlicerUrl.isEmpty) {
      _remoteSlicerUrl = Uri.base.origin;
    }
    if (kIsWeb) {
      await _loadStateFromServer();
    }

    if (_mcpEnabled && isDesktopMcpSupported) {
      try {
        await _mcpServer.start(port: _mcpPort);
        _mcpError = null;
      } catch (e) {
        _mcpError = e.toString();
      }
    }

    _initialized = true;
    _bindDriver(autoConnect: false);
    notifyListeners();
  }

  PrinterDriver _createDriver(PrinterConfig cfg) {
    return switch (cfg.protocol) {
      PrinterProtocol.moonraker => MoonrakerDriver(cfg),
      PrinterProtocol.flashforgeLan => FlashforgeLanDriver(cfg),
    };
  }

  void _bindDriver({bool autoConnect = false}) {
    _telemetrySub?.cancel();
    _consoleSub?.cancel();
    _driver?.dispose();
    _driver = null;

    final cfg = activePrinter;
    if (cfg == null) return;

    _driver = _createDriver(cfg);
    _telemetry = _driver!.currentTelemetry;
    _lastConnection = _telemetry.connection;
    _lastJobState = _telemetry.jobState;
    _telemetrySub = _driver!.telemetryStream.listen((t) {
      final justConnected = _lastConnection != ConnectionStateStatus.connected &&
          t.connection == ConnectionStateStatus.connected;
      final prevJob = _lastJobState;
      _lastConnection = t.connection;
      _lastJobState = t.jobState;
      _telemetry = t;

      // Record rolling 15-minute temperature history (throttled to ~2s).
      if (t.connection == ConnectionStateStatus.connected) {
        final now = DateTime.now();
        final shouldAdd = _tempHistory.isEmpty ||
            now.difference(_tempHistory.last.timestamp).inSeconds >= 2;
        if (shouldAdd) {
          _tempHistory.add(TempSample(
            timestamp: now,
            nozzleTemp: t.nozzleTemp,
            nozzleTarget: t.nozzleTarget,
            bedTemp: t.bedTemp,
            bedTarget: t.bedTarget,
          ));
          final cutoff = now.subtract(const Duration(minutes: 15));
          _tempHistory.removeWhere((s) => s.timestamp.isBefore(cutoff));
        }
      }

      // Record observed print completion / cancel / error into history.
      final wasActive =
          prevJob == PrintJobState.printing || prevJob == PrintJobState.paused;
      final isTerminal = t.jobState == PrintJobState.complete ||
          t.jobState == PrintJobState.cancelled ||
          t.jobState == PrintJobState.error;
      if (wasActive && isTerminal) {
        final outcome = switch (t.jobState) {
          PrintJobState.complete => 'complete',
          PrintJobState.cancelled => 'cancelled',
          _ => 'error',
        };
        final jobName = t.filename.isNotEmpty ? t.filename : 'Untitled print';
        final pName = activePrinter?.name ?? 'Printer';
        final matchedFile =
            _files.where((f) => f.name == t.filename).firstOrNull;
        final usedGrams = matchedFile?.filamentGrams;
        final activeSlot = t.slots.where((s) => s.active).firstOrNull;
        final linkedSpool =
            activeSlot != null ? spoolForSlot(activeSlot.index) : null;
        final estCost = (usedGrams != null &&
                linkedSpool != null &&
                linkedSpool.costPerKg > 0)
            ? (usedGrams / 1000.0) * linkedSpool.costPerKg
            : null;
        if (_autoDeductFilament &&
            t.jobState == PrintJobState.complete &&
            usedGrams != null &&
            usedGrams > 0 &&
            linkedSpool != null) {
          final updatedRemaining =
              (linkedSpool.remainingGrams - usedGrams).clamp(0.0, 50000.0);
          unawaited(upsertSpool(
            linkedSpool.copyWith(remainingGrams: updatedRemaining),
          ));
        }
        unawaited(_addPrintHistory(PrintHistoryEntry(
          id: 'h-${DateTime.now().millisecondsSinceEpoch}',
          filename: jobName,
          printerName: pName,
          outcome: outcome,
          durationSeconds: t.printDurationSeconds,
          finishedAt: DateTime.now(),
          filamentGrams: usedGrams,
          estimatedCost: estCost,
        )));
        if (_notificationsEnabled) {
          final title = switch (t.jobState) {
            PrintJobState.complete => 'Print complete',
            PrintJobState.cancelled => 'Print cancelled',
            _ => 'Print error',
          };
          unawaited(NotificationService.instance.show(
            title: title,
            body: '$jobName on $pName',
          ));
          unawaited(AlertDispatcher.dispatchAll(
            title: title,
            body: '$jobName on $pName',
            event: outcome,
            printerName: pName,
            webhookUrl: _webhookUrl,
            emailEnabled: _emailEnabled,
            smtpHost: _smtpHost,
            smtpPort: _smtpPort,
            smtpUser: _smtpUser,
            smtpPass: _smtpPass,
            emailTo: _emailTo,
          ));
        }
      } else if (_notificationsEnabled &&
          prevJob == PrintJobState.printing &&
          t.jobState == PrintJobState.paused) {
        final jobName = t.filename.isNotEmpty ? t.filename : 'Active print';
        final pName = activePrinter?.name ?? 'Printer';
        unawaited(NotificationService.instance.show(
          title: 'Print paused',
          body: '$jobName on $pName',
        ));
        unawaited(AlertDispatcher.dispatchAll(
          title: 'Print paused',
          body: '$jobName on $pName',
          event: 'paused',
          printerName: pName,
          webhookUrl: _webhookUrl,
          emailEnabled: _emailEnabled,
          smtpHost: _smtpHost,
          smtpPort: _smtpPort,
          smtpUser: _smtpUser,
          smtpPass: _smtpPass,
          emailTo: _emailTo,
        ));
      }

      notifyListeners();
      if (justConnected) {
        unawaited(_runAutoExecuteScripts());
        unawaited(refreshFiles());
        unawaited(refreshPrintHistory());
      }
    });
    _consoleSub = _driver!.consoleStream.listen((entry) {
      _consoleLogs.add(entry);
      if (_consoleLogs.length > 200) {
        _consoleLogs.removeRange(0, _consoleLogs.length - 200);
      }
      notifyListeners();
    });

    if (autoConnect) {
      unawaited(connect());
    }
  }

  bool _serverStateAvailable = false;
  Timer? _serverSyncTimer;

  Map<String, String> _serverStateHeaders() {
    final headers = <String, String>{'Content-Type': 'application/json'};
    final key = _mcpApiKey.trim();
    if (key.isNotEmpty) {
      headers['X-API-Key'] = key;
    }
    return headers;
  }

  Future<void> _loadStateFromServer() async {
    if (!kIsWeb) return;
    final base = _remoteSlicerUrl.isNotEmpty ? _remoteSlicerUrl : Uri.base.origin;
    try {
      final resp = await http
          .get(Uri.parse('$base/state'), headers: _serverStateHeaders())
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) return;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) return;
      _serverStateAvailable = true;
      final extra = decoded['extra'];
      final webState = extra is Map<String, dynamic> ? extra['rf_web_state'] : null;
      if (webState is Map<String, dynamic>) {
        final rawPrinters = webState['printers'];
        if (rawPrinters is List && rawPrinters.isNotEmpty) {
          _printers = rawPrinters
              .whereType<Map<String, dynamic>>()
              .map(PrinterConfig.fromJson)
              .toList();
          final apId = webState['active_printer_id'] as String?;
          _activePrinterId =
              (apId != null && _printers.any((p) => p.id == apId))
                  ? apId
                  : _printers.first.id;
        }
        final rawSpools = webState['spools'];
        if (rawSpools is List) {
          _spools = rawSpools
              .whereType<Map<String, dynamic>>()
              .map(FilamentSpool.fromJson)
              .toList();
        }
        final rawPresets = webState['temp_presets'];
        if (rawPresets is List) {
          _tempPresets = rawPresets
              .whereType<Map<String, dynamic>>()
              .map(TempPreset.fromJson)
              .toList();
        }
        final rawScripts = webState['scripts'];
        if (rawScripts is List) {
          _scripts = rawScripts
              .whereType<Map<String, dynamic>>()
              .map(GcodeScript.fromJson)
              .toList();
        }
        final rawHistory = webState['print_history'];
        if (rawHistory is List) {
          _printHistory = rawHistory
              .whereType<Map<String, dynamic>>()
              .map(PrintHistoryEntry.fromJson)
              .toList();
        }
        final autoDeduct = webState['auto_deduct_filament'];
        if (autoDeduct is bool) _autoDeductFilament = autoDeduct;
        final ss = webState['slice_settings'];
        if (ss is Map<String, dynamic>) {
          if (ss['machine_idx'] is int) _sliceMachineIndex = ss['machine_idx'] as int;
          if (ss['filament_idx'] is int) _sliceFilamentIndex = ss['filament_idx'] as int;
          if (ss['process'] is String || ss['process'] == null) _sliceProcess = ss['process'] as String?;
          if (ss['layer_height'] is num) _sliceLayerHeight = (ss['layer_height'] as num).toDouble();
          if (ss['initial_layer_height'] is num) _sliceInitialLayerHeight = (ss['initial_layer_height'] as num).toDouble();
          if (ss['seam_position'] is String) _sliceSeamPosition = ss['seam_position'] as String;
          if (ss['infill_percent'] is int) _sliceInfillPercent = ss['infill_percent'] as int;
          if (ss['infill_pattern'] is String) _sliceInfillPattern = ss['infill_pattern'] as String;
          if (ss['wall_loops'] is int) _sliceWallLoops = ss['wall_loops'] as int;
          if (ss['top_layers'] is int) _sliceTopLayers = ss['top_layers'] as int;
          if (ss['bottom_layers'] is int) _sliceBottomLayers = ss['bottom_layers'] as int;
          if (ss['outer_wall_speed'] is int) _sliceOuterWallSpeed = ss['outer_wall_speed'] as int;
          if (ss['inner_wall_speed'] is int) _sliceInnerWallSpeed = ss['inner_wall_speed'] as int;
          if (ss['infill_speed'] is int) _sliceInfillSpeed = ss['infill_speed'] as int;
          if (ss['travel_speed'] is int) _sliceTravelSpeed = ss['travel_speed'] as int;
          if (ss['supports'] is bool) _sliceSupports = ss['supports'] as bool;
          if (ss['support_type'] is String) _sliceSupportType = ss['support_type'] as String;
          if (ss['support_angle'] is int) _sliceSupportAngle = ss['support_angle'] as int;
          if (ss['support_plate_only'] is bool) _sliceSupportPlateOnly = ss['support_plate_only'] as bool;
          if (ss['brim_type'] is String) _sliceBrimType = ss['brim_type'] as String;
          if (ss['brim_width'] is num) _sliceBrimWidth = (ss['brim_width'] as num).toDouble();
          if (ss['skirt_loops'] is int) _sliceSkirtLoops = ss['skirt_loops'] as int;
          if (ss['nozzle_temp'] is int) _sliceNozzleTemp = ss['nozzle_temp'] as int;
          if (ss['bed_temp'] is int) _sliceBedTemp = ss['bed_temp'] as int;
          if (ss['fan_max_speed'] is int) _sliceFanMaxSpeed = ss['fan_max_speed'] as int;
        }
        final ns = webState['notifications'];
        if (ns is Map<String, dynamic>) {
          if (ns['enabled'] is bool) _notificationsEnabled = ns['enabled'] as bool;
          if (ns['webhook_url'] is String) _webhookUrl = ns['webhook_url'] as String;
          if (ns['email_enabled'] is bool) _emailEnabled = ns['email_enabled'] as bool;
          if (ns['smtp_host'] is String) _smtpHost = ns['smtp_host'] as String;
          if (ns['smtp_port'] is int) _smtpPort = ns['smtp_port'] as int;
          if (ns['smtp_user'] is String) _smtpUser = ns['smtp_user'] as String;
          if (ns['smtp_pass'] is String) _smtpPass = ns['smtp_pass'] as String;
          if (ns['email_to'] is String) _emailTo = ns['email_to'] as String;
        }
        final cs = webState['catalog'];
        if (cs is Map<String, dynamic>) {
          if (cs['thingiverse_token'] is String) _thingiverseToken = cs['thingiverse_token'] as String;
          if (cs['mmf_key'] is String) _myMiniFactoryKey = cs['mmf_key'] as String;
          if (cs['cults_user'] is String) _cultsUsername = cs['cults_user'] as String;
          if (cs['cults_key'] is String) _cultsApiKey = cs['cults_key'] as String;
          if (cs['manyfold_url'] is String) _manyfoldUrl = cs['manyfold_url'] as String;
          if (cs['manyfold_token'] is String) _manyfoldToken = cs['manyfold_token'] as String;
        }
        final ms = webState['mcp'];
        if (ms is Map<String, dynamic>) {
          if (ms['enabled'] is bool) _mcpEnabled = ms['enabled'] as bool;
          if (ms['port'] is int) _mcpPort = (ms['port'] as int).clamp(1024, 65535);
          if (ms['api_key'] is String) _mcpApiKey = ms['api_key'] as String;
          if (ms['tools'] is List) {
            _mcpEnabledTools = (ms['tools'] as List).map((e) => e.toString()).toSet();
          }
        }
      }
    } catch (_) {
      // Static web hosting (e.g. GitHub Pages) has no /state endpoint; keep browser storage.
    }
  }

  void _syncStateToServer() {
    if (!kIsWeb || !_serverStateAvailable) return;
    _serverSyncTimer?.cancel();
    _serverSyncTimer = Timer(const Duration(milliseconds: 250), () {
      _pushStateToServer();
    });
  }

  void _pushStateToServer() {
    if (!kIsWeb || !_serverStateAvailable) return;
    final base = _remoteSlicerUrl.isNotEmpty ? _remoteSlicerUrl : Uri.base.origin;
    final body = jsonEncode({
      'printers': _printers.map((p) => p.toJson()).toList(),
      'active_printer_id': _activePrinterId,
      'extra': {
        'rf_web_state': {
          'printers': _printers.map((p) => p.toJson()).toList(),
          'active_printer_id': _activePrinterId,
          'spools': _spools.map((s) => s.toJson()).toList(),
          'temp_presets': _tempPresets.map((p) => p.toJson()).toList(),
          'scripts': _scripts.map((s) => s.toJson()).toList(),
          'print_history': _printHistory.map((h) => h.toJson()).toList(),
          'auto_deduct_filament': _autoDeductFilament,
          'slice_settings': {
            'machine_idx': _sliceMachineIndex,
            'filament_idx': _sliceFilamentIndex,
            'process': _sliceProcess,
            'layer_height': _sliceLayerHeight,
            'initial_layer_height': _sliceInitialLayerHeight,
            'seam_position': _sliceSeamPosition,
            'infill_percent': _sliceInfillPercent,
            'infill_pattern': _sliceInfillPattern,
            'wall_loops': _sliceWallLoops,
            'top_layers': _sliceTopLayers,
            'bottom_layers': _sliceBottomLayers,
            'outer_wall_speed': _sliceOuterWallSpeed,
            'inner_wall_speed': _sliceInnerWallSpeed,
            'infill_speed': _sliceInfillSpeed,
            'travel_speed': _sliceTravelSpeed,
            'supports': _sliceSupports,
            'support_type': _sliceSupportType,
            'support_angle': _sliceSupportAngle,
            'support_plate_only': _sliceSupportPlateOnly,
            'brim_type': _sliceBrimType,
            'brim_width': _sliceBrimWidth,
            'skirt_loops': _sliceSkirtLoops,
            'nozzle_temp': _sliceNozzleTemp,
            'bed_temp': _sliceBedTemp,
            'fan_max_speed': _sliceFanMaxSpeed,
          },
          'notifications': {
            'enabled': _notificationsEnabled,
            'webhook_url': _webhookUrl,
            'email_enabled': _emailEnabled,
            'smtp_host': _smtpHost,
            'smtp_port': _smtpPort,
            'smtp_user': _smtpUser,
            'smtp_pass': _smtpPass,
            'email_to': _emailTo,
          },
          'catalog': {
            'thingiverse_token': _thingiverseToken,
            'mmf_key': _myMiniFactoryKey,
            'cults_user': _cultsUsername,
            'cults_key': _cultsApiKey,
            'manyfold_url': _manyfoldUrl,
            'manyfold_token': _manyfoldToken,
          },
          'mcp': {
            'enabled': _mcpEnabled,
            'port': _mcpPort,
            'api_key': _mcpApiKey,
            'tools': _mcpEnabledTools.toList()..sort(),
          },
        },
      },
    });
    unawaited(
      http
          .put(
            Uri.parse('$base/state'),
            headers: _serverStateHeaders(),
            body: body,
          )
          .timeout(const Duration(seconds: 5))
          .catchError((_) => http.Response('', 500)),
    );
  }

  Future<void> _savePrinters() async {
    await _store.writeString(_kPrintersKey, PrinterConfig.encodeList(_printers));
    if (_activePrinterId != null) {
      await _store.writeString(_kActivePrinterIdKey, _activePrinterId!);
    } else {
      await _store.delete(_kActivePrinterIdKey);
    }
    _syncStateToServer();
  }

  Future<void> selectPrinter(String id, {bool autoConnect = false}) async {
    if (_activePrinterId == id) return;
    _activePrinterId = id;
    _files = List.of(_filesCache[id] ?? const []);
    _filesError = null;
    _consoleLogs.clear();
    _tempHistory.clear();
    _bindDriver(autoConnect: autoConnect);
    await _savePrinters();
    notifyListeners();
  }

  Future<void> upsertPrinter(PrinterConfig config, {bool makeActive = false}) async {
    final idx = _printers.indexWhere((p) => p.id == config.id);
    if (idx >= 0) {
      _printers[idx] = config;
    } else {
      _printers.add(config);
    }
    if (makeActive || _activePrinterId == config.id) {
      _activePrinterId = config.id;
      _bindDriver(autoConnect: false);
    }
    await _savePrinters();
    notifyListeners();
  }

  Future<void> deletePrinter(String id) async {
    _printers.removeWhere((p) => p.id == id);
    if (_activePrinterId == id) {
      _activePrinterId = _printers.isNotEmpty ? _printers.first.id : null;
      _telemetry = const PrinterTelemetry();
      _files = [];
      _filesError = null;
      _consoleLogs.clear();
      _bindDriver(autoConnect: false);
    }
    await _savePrinters();
    notifyListeners();
  }

  Future<void> connect() async {
    await _driver?.connect();
  }

  Future<void> disconnect() async {
    await _driver?.disconnect();
  }

  bool _fileListsEqual(List<RemoteGcodeFile> a, List<RemoteGcodeFile> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name ||
          a[i].sizeBytes != b[i].sizeBytes ||
          a[i].modified != b[i].modified) {
        return false;
      }
    }
    return true;
  }

  /// Fetches remote printer files with smart diffing so unchanged lists
  /// avoid triggering full rebuilds. Cached per printer in memory.
  Future<void> refreshFiles() async {
    final d = _driver;
    final printerId = _activePrinterId;
    if (d == null || printerId == null || _loadingFiles) return;

    _loadingFiles = true;
    _filesError = null;
    notifyListeners();

    var changed = false;
    try {
      final fetched = await d.listFiles();
      if (!_fileListsEqual(_files, fetched)) {
        _files = fetched;
        _filesCache[printerId] = List.of(fetched);
        changed = true;
      }
    } catch (e) {
      _filesError = e.toString();
      changed = true;
    } finally {
      _loadingFiles = false;
      if (changed || _files.isEmpty || _filesError != null) {
        notifyListeners();
      } else {
        // Still clear the loading indicator without replacing the file list.
        notifyListeners();
      }
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    await _store.writeInt(_kThemeModeKey, mode.index);
  }

  Future<void> setPureBlack(bool value) async {
    _pureBlack = value;
    notifyListeners();
    await _store.writeBool(_kPureBlackKey, value);
  }

  Future<void> setUseDynamicColor(bool value) async {
    _useDynamicColor = value;
    notifyListeners();
    await _store.writeBool(_kUseDynamicColorKey, value);
  }

  Future<void> setSeedColor(Color color) async {
    _seedColor = color;
    _useDynamicColor = false;
    notifyListeners();
    await _store.writeInt(_kSeedColorKey, color.toARGB32());
    await _store.writeBool(_kUseDynamicColorKey, false);
  }

  Future<void> setSliceMachineIndex(int index) async {
    _sliceMachineIndex = index;
    notifyListeners();
    await _store.writeInt(_kSliceMachineIdxKey, index);
    _syncStateToServer();
  }

  Future<void> setSliceFilamentIndex(int index) async {
    _sliceFilamentIndex = index;
    notifyListeners();
    await _store.writeInt(_kSliceFilamentIdxKey, index);
    _syncStateToServer();
  }

  Future<void> setSliceProcess(String process) async {
    _sliceProcess = process;
    notifyListeners();
    await _store.writeString(_kSliceProcessKey, process);
    _syncStateToServer();
  }

  Future<void> setRemoteSlicerUrl(String url) async {
    _remoteSlicerUrl = url.trim();
    notifyListeners();
    await _store.writeString(_kRemoteSlicerUrlKey, _remoteSlicerUrl);
  }

  void _scheduleWrite(String key, Future<void> Function() writeFn) {
    _writeTimers.remove(key)?.cancel();
    _writeTimers[key] = Timer(const Duration(milliseconds: 250), () {
      _writeTimers.remove(key);
      unawaited(writeFn());
    });
  }

  Future<void> setSliceLayerHeight(double value) async {
    _sliceLayerHeight = value;
    notifyListeners();
    _scheduleWrite(
      _kSliceLayerHeightKey,
      () => _store.writeString(_kSliceLayerHeightKey, value.toStringAsFixed(2)),
    );
  }

  Future<void> setSliceInitialLayerHeight(double value) async {
    _sliceInitialLayerHeight = value;
    notifyListeners();
    _scheduleWrite(
      _kSliceInitialLayerKey,
      () => _store.writeString(_kSliceInitialLayerKey, value.toStringAsFixed(2)),
    );
  }

  Future<void> setSliceSeamPosition(String value) async {
    _sliceSeamPosition = value;
    notifyListeners();
    await _store.writeString(_kSliceSeamKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceInfillPercent(int value) async {
    _sliceInfillPercent = value;
    notifyListeners();
    _scheduleWrite(_kSliceInfillKey, () => _store.writeInt(_kSliceInfillKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceInfillPattern(String value) async {
    _sliceInfillPattern = value;
    notifyListeners();
    await _store.writeString(_kSliceInfillPatternKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceWallLoops(int value) async {
    _sliceWallLoops = value;
    notifyListeners();
    await _store.writeInt(_kSliceWallLoopsKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceTopLayers(int value) async {
    _sliceTopLayers = value;
    notifyListeners();
    await _store.writeInt(_kSliceTopLayersKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceBottomLayers(int value) async {
    _sliceBottomLayers = value;
    notifyListeners();
    await _store.writeInt(_kSliceBottomLayersKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceOuterWallSpeed(int value) async {
    _sliceOuterWallSpeed = value;
    notifyListeners();
    _scheduleWrite(_kSliceOuterSpeedKey, () => _store.writeInt(_kSliceOuterSpeedKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceInnerWallSpeed(int value) async {
    _sliceInnerWallSpeed = value;
    notifyListeners();
    _scheduleWrite(_kSliceInnerSpeedKey, () => _store.writeInt(_kSliceInnerSpeedKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceInfillSpeed(int value) async {
    _sliceInfillSpeed = value;
    notifyListeners();
    _scheduleWrite(_kSliceInfillSpeedKey, () => _store.writeInt(_kSliceInfillSpeedKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceTravelSpeed(int value) async {
    _sliceTravelSpeed = value;
    notifyListeners();
    _scheduleWrite(_kSliceTravelSpeedKey, () => _store.writeInt(_kSliceTravelSpeedKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceSupports(bool value) async {
    _sliceSupports = value;
    notifyListeners();
    await _store.writeBool(_kSliceSupportsKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceSupportType(String value) async {
    _sliceSupportType = value;
    notifyListeners();
    await _store.writeString(_kSliceSupportTypeKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceSupportAngle(int value) async {
    _sliceSupportAngle = value;
    notifyListeners();
    await _store.writeInt(_kSliceSupportAngleKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceSupportPlateOnly(bool value) async {
    _sliceSupportPlateOnly = value;
    notifyListeners();
    await _store.writeBool(_kSliceSupportPlateOnlyKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceBrimType(String value) async {
    _sliceBrimType = value;
    notifyListeners();
    await _store.writeString(_kSliceBrimTypeKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceBrimWidth(double value) async {
    _sliceBrimWidth = value;
    notifyListeners();
    _scheduleWrite(
      _kSliceBrimWidthKey,
      () => _store.writeString(_kSliceBrimWidthKey, value.toStringAsFixed(1)),
    );
  }

  Future<void> setSliceSkirtLoops(int value) async {
    _sliceSkirtLoops = value;
    notifyListeners();
    _scheduleWrite(_kSliceSkirtLoopsKey, () => _store.writeInt(_kSliceSkirtLoopsKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceNozzleTemp(int value) async {
    _sliceNozzleTemp = value;
    notifyListeners();
    _scheduleWrite(_kSliceNozzleTempKey, () => _store.writeInt(_kSliceNozzleTempKey, value));
    _syncStateToServer();
  }

  Future<void> setSliceBedTemp(int value) async {
    _sliceBedTemp = value;
    notifyListeners();
    await _store.writeInt(_kSliceBedTempKey, value);
    _syncStateToServer();
  }

  Future<void> setSliceFanMaxSpeed(int value) async {
    _sliceFanMaxSpeed = value;
    notifyListeners();
    await _store.writeInt(_kSliceFanMaxKey, value);
    _syncStateToServer();
  }

  Future<void> _saveTempPresets() async {
    await _store.writeString(_kTempPresetsKey, TempPreset.encodeList(_tempPresets));
    _syncStateToServer();
  }

  Future<void> upsertTempPreset(TempPreset preset) async {
    final idx = _tempPresets.indexWhere((p) => p.id == preset.id);
    if (idx >= 0) {
      _tempPresets[idx] = preset;
    } else {
      _tempPresets.add(preset);
    }
    notifyListeners();
    await _saveTempPresets();
  }

  Future<void> deleteTempPreset(String id) async {
    _tempPresets.removeWhere((p) => p.id == id);
    notifyListeners();
    await _saveTempPresets();
  }

  Future<void> applyTempPreset(TempPreset preset) async {
    final d = _driver;
    if (d == null) return;
    await d.setNozzleTemp(preset.nozzleTemp);
    await d.setBedTemp(preset.bedTemp);
  }

  Future<void> _saveScripts() async {
    await _store.writeString(_kScriptsKey, GcodeScript.encodeList(_scripts));
    _syncStateToServer();
  }

  Future<void> upsertScript(GcodeScript script) async {
    final idx = _scripts.indexWhere((s) => s.id == script.id);
    if (idx >= 0) {
      _scripts[idx] = script;
    } else {
      _scripts.add(script);
    }
    notifyListeners();
    await _saveScripts();
  }

  Future<void> deleteScript(String id) async {
    _scripts.removeWhere((s) => s.id == id);
    notifyListeners();
    await _saveScripts();
  }

  Future<void> toggleScriptAutoExecute(String id) async {
    final idx = _scripts.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    _scripts[idx] = _scripts[idx].copyWith(autoExecute: !_scripts[idx].autoExecute);
    notifyListeners();
    await _saveScripts();
  }

  Future<void> runScript(GcodeScript script) async {
    final d = _driver;
    if (d == null || script.gcode.trim().isEmpty) return;
    await d.sendGcode(script.gcode.trim());
  }

  Future<void> _runAutoExecuteScripts() async {
    final autoScripts = _scripts.where((s) => s.autoExecute).toList();
    for (final script in autoScripts) {
      _consoleLogs.add(ConsoleEntry(
        timestamp: DateTime.now(),
        message: 'Auto-executing script: ${script.name}',
        isOutgoing: true,
      ));
      notifyListeners();
      await runScript(script);
    }
  }

  Future<void> setMcpEnabled(bool enabled) async {
    _mcpEnabled = enabled;
    _mcpError = null;
    if (enabled && isDesktopMcpSupported) {
      try {
        await _mcpServer.start(port: _mcpPort);
      } catch (e) {
        _mcpError = e.toString();
        _mcpEnabled = false;
      }
    } else {
      await _mcpServer.stop();
    }
    notifyListeners();
    await _store.writeBool(_kMcpEnabledKey, _mcpEnabled);
    _syncStateToServer();
  }

  Future<void> setMcpPort(int port) async {
    _mcpPort = port.clamp(1024, 65535);
    _mcpError = null;
    if (_mcpEnabled && isDesktopMcpSupported) {
      try {
        await _mcpServer.start(port: _mcpPort);
      } catch (e) {
        _mcpError = e.toString();
      }
    }
    notifyListeners();
    await _store.writeInt(_kMcpPortKey, _mcpPort);
    _syncStateToServer();
  }

  Future<void> setMcpApiKey(String key) async {
    _mcpApiKey = key.trim();
    notifyListeners();
    await _store.writeString(_kMcpApiKeyKey, _mcpApiKey);
    _syncStateToServer();
  }

  Future<void> toggleMcpTool(String toolName, bool enabled) async {
    if (enabled) {
      _mcpEnabledTools.add(toolName);
    } else {
      _mcpEnabledTools.remove(toolName);
    }
    notifyListeners();
    await _store.writeString(
      _kMcpToolsKey,
      jsonEncode(_mcpEnabledTools.toList()..sort()),
    );
  }

  Future<void> upsertSpool(FilamentSpool spool) async {
    final next = <FilamentSpool>[];
    var replaced = false;
    for (final existing in _spools) {
      if (existing.id == spool.id) {
        next.add(spool);
        replaced = true;
      } else if (spool.assignedSlotIndex != null &&
          existing.assignedSlotIndex == spool.assignedSlotIndex) {
        next.add(existing.copyWith(clearSlot: true));
      } else {
        next.add(existing);
      }
    }
    if (!replaced) next.add(spool);
    _spools = next;
    notifyListeners();
    await _store.writeString(
      _kSpoolsKey,
      jsonEncode(_spools.map((s) => s.toJson()).toList()),
    );
    _syncStateToServer();
  }

  Future<void> deleteSpool(String id) async {
    _spools = _spools.where((s) => s.id != id).toList();
    notifyListeners();
    await _store.writeString(
      _kSpoolsKey,
      jsonEncode(_spools.map((s) => s.toJson()).toList()),
    );
    _syncStateToServer();
  }

  /// Optionally links an Inventory spool to a printer slot (or clears the link).
  Future<void> linkSpoolToSlot(int slotIndex, String? spoolId) async {
    _spools = _spools.map((s) {
      if (spoolId != null && s.id == spoolId) {
        return s.copyWith(assignedSlotIndex: slotIndex);
      }
      if (s.assignedSlotIndex == slotIndex) {
        return s.copyWith(clearSlot: true);
      }
      return s;
    }).toList();
    notifyListeners();
    await _store.writeString(
      _kSpoolsKey,
      jsonEncode(_spools.map((s) => s.toJson()).toList()),
    );
    _syncStateToServer();
  }

  Future<void> _addPrintHistory(PrintHistoryEntry entry) async {
    _printHistory = [entry, ..._printHistory];
    if (_printHistory.length > 200) {
      _printHistory = _printHistory.sublist(0, 200);
    }
    notifyListeners();
    await _store.writeString(
      _kPrintHistoryKey,
      jsonEncode(_printHistory.map((e) => e.toJson()).toList()),
    );
    _syncStateToServer();
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    _notificationsEnabled = enabled;
    notifyListeners();
    await _store.writeBool(_kNotificationsEnabledKey, enabled);
    _syncStateToServer();
    if (enabled) {
      await NotificationService.instance.requestPermission();
    }
  }

  void _startBackgroundPrinterPolling() {
    _bgStatusTimer?.cancel();
    if (_printers.length <= 1) return;
    _bgStatusTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_pollInactivePrinters()),
    );
    unawaited(_pollInactivePrinters());
  }

  Future<void> _pollInactivePrinters() async {
    var changed = false;
    for (final p in _printers) {
      if (p.id == _activePrinterId) continue;
      ConnectionStateStatus next = ConnectionStateStatus.disconnected;
      try {
        if (p.protocol == PrinterProtocol.moonraker) {
          final uri = Uri.parse('http://${p.host}:${p.port}/printer/info');
          final res = await http.get(uri).timeout(const Duration(seconds: 3));
          if (res.statusCode == 200) {
            next = ConnectionStateStatus.connected;
          }
        } else {
          final uri = Uri.parse('http://${p.host}:${p.port}/detail');
          final res = await http
              .post(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'serialNumber': p.serialNumber,
                  'checkCode': p.checkCode,
                }),
              )
              .timeout(const Duration(seconds: 3));
          if (res.statusCode == 200) {
            next = ConnectionStateStatus.connected;
          }
        }
      } catch (_) {
        next = ConnectionStateStatus.disconnected;
      }
      if (_printerConnections[p.id] != next) {
        _printerConnections[p.id] = next;
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> setAutoDeductFilament(bool enabled) async {
    _autoDeductFilament = enabled;
    notifyListeners();
    await _store.writeBool(_kAutoDeductFilamentKey, enabled);
    _syncStateToServer();
  }

  Future<void> saveAlertSettings({
    required String webhookUrl,
    required bool emailEnabled,
    required String smtpHost,
    required int smtpPort,
    required String smtpUser,
    required String smtpPass,
    required String emailTo,
  }) async {
    _webhookUrl = webhookUrl.trim();
    _emailEnabled = emailEnabled;
    _smtpHost = smtpHost.trim();
    _smtpPort = smtpPort.clamp(1, 65535);
    _smtpUser = smtpUser.trim();
    _smtpPass = smtpPass;
    _emailTo = emailTo.trim();
    notifyListeners();
    await _store.writeString(_kWebhookUrlKey, _webhookUrl);
    _syncStateToServer();
    await _store.writeBool(_kEmailEnabledKey, _emailEnabled);
    _syncStateToServer();
    await _store.writeString(_kSmtpHostKey, _smtpHost);
    _syncStateToServer();
    await _store.writeInt(_kSmtpPortKey, _smtpPort);
    _syncStateToServer();
    await _store.writeString(_kSmtpUserKey, _smtpUser);
    _syncStateToServer();
    await _store.writeString(_kSmtpPassKey, _smtpPass);
    _syncStateToServer();
    await _store.writeString(_kEmailToKey, _emailTo);
    _syncStateToServer();
  }

  Future<void> updateCatalogConfig({
    required String thingiverseToken,
    required String myMiniFactoryKey,
    required String cultsUsername,
    required String cultsApiKey,
    required String manyfoldUrl,
    required String manyfoldToken,
  }) async {
    _thingiverseToken = thingiverseToken.trim();
    _myMiniFactoryKey = myMiniFactoryKey.trim();
    _cultsUsername = cultsUsername.trim();
    _cultsApiKey = cultsApiKey.trim();
    _manyfoldUrl = manyfoldUrl.trim();
    _manyfoldToken = manyfoldToken.trim();
    notifyListeners();
    await _store.writeString(_kCatalogThingiverseKey, _thingiverseToken);
    _syncStateToServer();
    await _store.writeString(_kCatalogMmfKey, _myMiniFactoryKey);
    _syncStateToServer();
    await _store.writeString(_kCatalogCultsUserKey, _cultsUsername);
    _syncStateToServer();
    await _store.writeString(_kCatalogCultsKey, _cultsApiKey);
    _syncStateToServer();
    await _store.writeString(_kCatalogManyfoldUrlKey, _manyfoldUrl);
    _syncStateToServer();
    await _store.writeString(_kCatalogManyfoldTokenKey, _manyfoldToken);
    _syncStateToServer();
  }

  void saveCatalogModel(CatalogModelItem item, Uint8List bytes) {
    _savedCatalogModels.removeWhere((e) => e.item.key == item.key);
    _savedCatalogModels.insert(
      0,
      SavedCatalogModel(item: item, bytes: bytes, savedAt: DateTime.now()),
    );
    notifyListeners();
  }

  void deleteSavedCatalogModel(String key) {
    _savedCatalogModels.removeWhere((e) => e.item.key == key);
    notifyListeners();
  }

  Future<void> refreshPrintHistory() async {
    final d = _driver;
    if (d is! MoonrakerDriver) return;
    try {
      final remote = await d.fetchHistory(limit: 50);
      if (remote.isEmpty) return;
      final existingIds = _printHistory.map((e) => e.id).toSet();
      final merged = [..._printHistory];
      var added = false;
      for (final item in remote) {
        if (existingIds.add(item.id)) {
          merged.add(item);
          added = true;
        }
      }
      if (added) {
        merged.sort((a, b) => b.finishedAt.compareTo(a.finishedAt));
        _printHistory =
            merged.length > 200 ? merged.sublist(0, 200) : merged;
        notifyListeners();
        await _store.writeString(
          _kPrintHistoryKey,
          jsonEncode(_printHistory.map((e) => e.toJson()).toList()),
        );
      }
    } catch (_) {}
  }

  Future<void> clearPrintHistory() async {
    _printHistory = [];
    notifyListeners();
    await _store.delete(_kPrintHistoryKey);
  }

  @override
  void dispose() {
    _bgStatusTimer?.cancel();
    for (final timer in _writeTimers.values) {
      timer.cancel();
    }
    _writeTimers.clear();
    unawaited(_mcpServer.stop());
    _telemetrySub?.cancel();
    _consoleSub?.cancel();
    _driver?.dispose();
    super.dispose();
  }
}
