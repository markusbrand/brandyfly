import 'dart:async';
import 'dart:io' show Directory, File, Platform;

import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'data/repositories/layout_repository.dart';
import 'data/repositories/telemetry_repository.dart';
import 'domain/models/cockpit_telemetry.dart';
import 'domain/models/sensor_readiness.dart';
import 'models/flight_model.dart';
import 'services/airspace_service.dart';
import 'services/audio_vario_service.dart';
import 'services/elevation_service.dart';
import 'services/flight_replay_service.dart';
import 'services/flight_storage_service.dart';
import 'services/flight_tracking_service.dart';
import 'services/maplibre_map_service.dart';
import 'services/region_manager_service.dart';
import 'services/screen_auto_switch_controller.dart';
import 'services/screen_manager_service.dart';
import 'services/sensor_readiness_service.dart';
import 'services/telemetry/live_sensor_session.dart';
import 'services/telemetry/active_airspace_telemetry.dart';
import 'services/ui_persistence_service.dart';
import 'services/thermal_prefetch_service.dart';
import 'services/xcontest_upload_service.dart';
import 'data/thermal/region_bounds_provider.dart';
import 'data/thermal/thermal_tile_store.dart';
import 'widgets/flight/flight_summary_sheet.dart';
import 'widgets/flight/flights_screen.dart';
import 'widgets/flight/recording_status_overlay.dart';
import 'widgets/flight/replay_control_overlay.dart';
import 'widgets/flight/sensor_alert_liner.dart';
import 'widgets/layout/layout_strategy_container.dart';
import 'widgets/navigation/top_nav_bar.dart';
import 'widgets/settings/pre_flight_coverage_prompt.dart';
import 'widgets/settings/ui_settings_panel.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  runApp(const BrandyFlyApp());
}

class BrandyFlyApp extends StatefulWidget {
  const BrandyFlyApp({
    super.key,
    this.native = const BrandyflyNative(),
    this.screenManager,
    this.storageService,
    this.trackingService,
    this.replayService,
    this.uploadService,
    this.mapService,
    this.elevationService,
    this.regionManagerService,
    this.thermalPrefetchService,
    this.audioVarioService,
    this.airspaceService,
    this.sensorCapabilityProbe,
    this.sensorReadinessService,
  });

  final BrandyflyNative native;
  final ScreenManagerService? screenManager;
  final FlightStorageService? storageService;
  final FlightTrackingService? trackingService;
  final FlightReplayService? replayService;
  final XContestUploadService? uploadService;
  final MapLibreMapService? mapService;
  final ElevationService? elevationService;
  final RegionManagerService? regionManagerService;
  final AirspaceService? airspaceService;
  final SensorCapabilityProbe? sensorCapabilityProbe;
  final SensorReadinessService? sensorReadinessService;

  /// KK7 thermal prefetch; created automatically on mobile/desktop when null
  /// (not in `flutter test` and not on the web).
  final ThermalPrefetchService? thermalPrefetchService;

  /// Acoustic vario sound synthesis service.
  final AudioVarioService? audioVarioService;

  @override
  State<BrandyFlyApp> createState() => _BrandyFlyAppState();
}

class _BrandyFlyAppState extends State<BrandyFlyApp> {
  String? _platformVersion;
  String? _startupError;
  bool _loading = true;

  late ScreenManagerService _screenManager;
  late FlightStorageService _storageService;
  late FlightTrackingService _trackingService;
  late FlightReplayService _replayService;
  late XContestUploadService _uploadService;
  late MapLibreMapService _mapService;
  late ElevationService _elevationService;
  late RegionManagerService _regionManagerService;
  late AudioVarioService _audioVarioService;
  late AirspaceService _airspaceService;
  late ActiveAirspaceTelemetry _airspaceTelemetry;
  StreamSubscription<AirspaceAlertLevel>? _airspaceAlertSub;
  late TelemetryRepository _telemetryRepository;
  late LiveSensorSession _liveSensors;
  late SensorReadinessService _sensorReadinessService;
  late ScreenAutoSwitchController _autoSwitch;
  LayoutRepository? _ownedLayoutRepository;
  ThermalPrefetchService? _thermalPrefetch;
  bool _ownsThermalPrefetch = false;
  AppLifecycleListener? _lifecycleListener;
  AppLifecycleListener? _sensorLifecycleListener;

  StreamSubscription<FlightModel>? _flightCompletedSub;

  @override
  void initState() {
    super.initState();
    _liveSensors = LiveSensorSession(native: widget.native);
    _screenManager = widget.screenManager ?? ScreenManagerService();
    _trackingService = widget.trackingService ?? FlightTrackingService();
    _replayService = widget.replayService ?? FlightReplayService();
    _regionManagerService =
        widget.regionManagerService ?? RegionManagerService();
    _audioVarioService =
        widget.audioVarioService ??
        AudioVarioService(initialSettings: _trackingService.settings);
    _audioVarioService.attachTrackingService(_trackingService);
    unawaited(_audioVarioService.start());
    _mapService =
        widget.mapService ??
        MapLibreMapService(regionManagerService: _regionManagerService);
    _elevationService = widget.elevationService ?? ElevationService();
    _airspaceService = widget.airspaceService ??
        AirspaceService(
          nativeClient: widget.native,
          elevationService: _elevationService,
        );
    _telemetryRepository = TelemetryRepository(
      replayService: _replayService,
      trackingService: _trackingService,
      elevationService: _elevationService,
    )..attachLiveSensors(_liveSensors.selected, widget.native.liveSensorNow);
    _airspaceTelemetry = ActiveAirspaceTelemetry(
      live: _liveSensors.selected,
      replay: _replayService,
      now: () => widget.native.liveSensorNow,
      liveGlide: () => _telemetryRepository.isReplayActive
          ? null : _telemetryRepository.telemetry.value.glide,
      freshness: _liveSensors.freshness,
    );
    _airspaceService.attachActiveTelemetry(_airspaceTelemetry);
    _airspaceAlertSub = _airspaceService.alertStream.listen((level) {
      if (level == AirspaceAlertLevel.warning ||
          level == AirspaceAlertLevel.violation) {
        _audioVarioService.playAirspaceAlert(level);
      }
    });
    _sensorReadinessService = widget.sensorReadinessService ??
        SensorReadinessService(
          telemetryRepository: _telemetryRepository,
          probeCapabilities: widget.sensorCapabilityProbe,
          native: widget.native,
          selectedSensors: _liveSensors.selected,
        );
    _sensorLifecycleListener = AppLifecycleListener(
      onResume: () {
        unawaited(_sensorReadinessService.refreshCapabilities());
      },
    );
    _screenManager.addListener(_syncReplayTelemetry);
    _autoSwitch = ScreenAutoSwitchController(
      screens: () => _screenManager,
      telemetry: _telemetryRepository.telemetry,
    )..start();
    _bootstrap();
  }

  void _syncReplayTelemetry() {
    _telemetryRepository.setReplayActive(_screenManager.isReplayActive);
    _airspaceTelemetry.setReplayActive(_screenManager.isReplayActive);
  }

  Future<void> _openSensorSettings(SensorReadinessState readiness) async {
    final gps = readiness.gpsStatus;
    if (gps == SensorDomainStatus.disabled || gps == SensorDomainStatus.permissionDenied ||
        readiness.barometerStatus == SensorDomainStatus.permissionDenied) {
      var opened = false;
      try {
        opened = await widget.native.openSensorSettings(
          target: gps == SensorDomainStatus.disabled ? 'location' : 'app',
        );
      } catch (_) {
        // Missing or unavailable platform settings must not block navigation.
      }
      if (opened || !mounted) return;
    }
    _screenManager.toggleFlightsScreen(false);
    _screenManager.toggleNavBar(false);
    _screenManager.toggleSettingsPanel(true);
  }

  Future<void> _bootstrap() async {
    try {
      if (widget.screenManager == null) {
        final persistence = await UIPersistenceService.init();
        final repository = LayoutRepository.load(persistence);
        _ownedLayoutRepository = repository;
        _screenManager.removeListener(_syncReplayTelemetry);
        _screenManager.dispose();
        _screenManager = ScreenManagerService(repository: repository);
        _screenManager.addListener(_syncReplayTelemetry);
      }

      _storageService = widget.storageService ?? FlightStorageService();
      if (widget.storageService == null) {
        _storageService.initializeSampleFlight().catchError((_) {});
      }

      _uploadService =
          widget.uploadService ??
          XContestUploadService(
            storageService: _storageService,
            settings: _trackingService.settings,
          );

      unawaited(
        _regionManagerService.fetchCatalog().catchError((Object e) {
          debugPrint('[BrandyFlyApp] catalog fetch error: $e');
          return null;
        }),
      );

      _startThermalPrefetch();
      _discoverTerrainSources();

      _flightCompletedSub = _trackingService.flightCompletedStream.listen((
        flight,
      ) {
        _onFlightCompleted(flight);
      });

      final isNativeSupported = !kIsWeb;
      if (isNativeSupported) {
        try {
          _platformVersion = await widget.native.getPlatformVersion() ??
              'Unknown platform version';
        } on MissingPluginException {
          _platformVersion = 'Platform Fallback';
        }
      } else {
        _platformVersion = 'Flutter Web';
      }

      unawaited(_sensorReadinessService.refreshCapabilities());
    } on PlatformException catch (error) {
      _startupError = error.message ?? error.code;
    } catch (error) {
      _startupError = error.toString();
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _loading = false;
    });
  }

  /// Starts on-device KK7 thermal prefetch for downloaded map regions and
  /// re-checks on app resume (new regions, season window changes).
  void _startThermalPrefetch() {
    var service = widget.thermalPrefetchService;
    if (service == null) {
      final isTest =
          !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
      if (kIsWeb || isTest) return;
      final store = ThermalTileStore();
      service = ThermalPrefetchService(
        store: store,
        regions: RegionBoundsProvider(
          regionsBasePath: store.regionsBasePath,
          catalogBounds: (id) =>
              _regionManagerService.catalog?.findRegion(id)?.bounds,
        ),
        autoPrefetchEnabled: () => _screenManager.config.thermalAutoPrefetch,
      );
      _ownsThermalPrefetch = true;
    }
    _thermalPrefetch = service;
    _lifecycleListener = AppLifecycleListener(
      onPause: () {
        _audioVarioService.handleAppLifecycleState(AppLifecycleState.paused);
      },
      onResume: () {
        _audioVarioService.handleAppLifecycleState(AppLifecycleState.resumed);
        _thermalPrefetch?.notifyRegionsChanged();
        final lastPoint = _trackingService.activeFlightPoints.lastOrNull;
        if (lastPoint != null) {
          _checkPreFlightCoverage(lastPoint.latitude, lastPoint.longitude);
        }
      },
    );
    unawaited(
      service.start().catchError((Object e) {
        debugPrint('[BrandyFlyApp] thermal prefetch start failed: $e');
      }),
    );
  }

  bool _coverageCheckInProgress = false;

  void _checkPreFlightCoverage(double lat, double lon) async {
    if (!mounted || _coverageCheckInProgress) return;
    if (lat == 0.0 && lon == 0.0) return;
    if (_screenManager.isSettingsVisible ||
        _screenManager.isFlightsScreenVisible) {
      return;
    }

    _coverageCheckInProgress = true;
    try {
      final shouldShow =
          await _regionManagerService.shouldShowPreFlightPrompt(lat, lon);
      if (shouldShow && mounted) {
        await PreFlightCoveragePrompt.show(
          context: context,
          latitude: lat,
          longitude: lon,
          regionManager: _regionManagerService,
          onManageRegions: () {
            _screenManager.toggleSettingsPanel(true);
          },
        );
      }
    } finally {
      _coverageCheckInProgress = false;
    }
  }

  void _discoverTerrainSources() async {
    final isTest = !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');
    if (kIsWeb || isTest) return;
    try {
      final store = ThermalTileStore();
      final regionsDir = Directory(await store.regionsBasePath());
      if (!await regionsDir.exists()) return;
      await for (final entry in regionsDir.list(followLinks: false)) {
        if (entry is! Directory) continue;
        final terrainFile = File('${entry.path}/terrain.pmtiles');
        if (await terrainFile.exists() && await terrainFile.length() >= 127) {
          final id = entry.path.split(Platform.pathSeparator).last;
          await _elevationService.addTerrainSource(id, terrainFile.path);
        }
      }
    } catch (e) {
      debugPrint('[BrandyFlyApp] terrain sources discovery failed: $e');
    }
  }

  void _onFlightCompleted(FlightModel flight) async {
    await _storageService.saveFlight(flight);
    if (_trackingService.settings.autoUploadToXContest) {
      _uploadService.uploadFlight(flight);
    }
    if (mounted) {
      FlightSummarySheet.show(
        context,
        flight: flight,
        storageService: _storageService,
        uploadService: _uploadService,
        onViewInLogbook: () {
          _screenManager.toggleFlightsScreen(true);
        },
      );
    }
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    _sensorLifecycleListener?.dispose();
    _airspaceAlertSub?.cancel();
    _airspaceService.dispose();
    _airspaceTelemetry.dispose();
    _audioVarioService.dispose();
    if (_ownsThermalPrefetch) _thermalPrefetch?.dispose();
    _flightCompletedSub?.cancel();
    _screenManager.removeListener(_syncReplayTelemetry);
    _screenManager.dispose();
    _ownedLayoutRepository?.dispose();
    _autoSwitch.dispose();
    if (widget.sensorReadinessService == null) {
      _sensorReadinessService.dispose();
    }
    _telemetryRepository.dispose();
    _liveSensors.dispose();
    _trackingService.dispose();
    _replayService.dispose();
    if (widget.mapService == null) {
      _mapService.dispose();
    }
    if (widget.elevationService == null) {
      _elevationService.dispose();
    }
    super.dispose();
  }

  void _startReplay(FlightModel flight) {
    _replayService.loadFlight(flight);
    _telemetryRepository.setReplayActive(true);
    _airspaceTelemetry.setReplayActive(true);
    _replayService.play();
    _screenManager.toggleFlightsScreen(false);
    _screenManager.toggleReplayMode(true);
  }

  void _exitReplay() {
    _replayService.pause();
    _screenManager.toggleReplayMode(false);
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ScreenManagerService>.value(
          value: _screenManager,
        ),
        Provider<TelemetryRepository>.value(value: _telemetryRepository),
        ChangeNotifierProvider<FlightReplayService>.value(
          value: _replayService,
        ),
        ChangeNotifierProvider<FlightTrackingService>.value(
          value: _trackingService,
        ),
        ChangeNotifierProvider<MapLibreMapService>.value(value: _mapService),
        Provider<ElevationService>.value(value: _elevationService),
        ChangeNotifierProvider<RegionManagerService>.value(
          value: _regionManagerService,
        ),
        ChangeNotifierProvider<AudioVarioService>.value(
          value: _audioVarioService,
        ),
        ChangeNotifierProvider<AirspaceService>.value(
          value: _airspaceService,
        ),
        ChangeNotifierProvider<SensorReadinessService>.value(
          value: _sensorReadinessService,
        ),
      ],
      child: _buildApp(context),
    );
  }

  Widget _buildApp(BuildContext context) {
    return MaterialApp(
      title: 'BrandyFly',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blue,
          brightness: Brightness.dark,
        ),
      ),
      themeMode: ThemeMode.dark,
      home: AnimatedBuilder(
        animation: _screenManager,
        builder: (context, _) {
          if (_startupError != null) {
            return _StartupErrorView(message: _startupError!);
          }
          if (_loading) {
            return const _LoadingView();
          }

          final Widget activeBody = _screenManager.isFlightsScreenVisible
              ? FlightsScreen(
                  storageService: _storageService,
                  uploadService: _uploadService,
                  onStartReplay: _startReplay,
                  onClose: () => _screenManager.toggleFlightsScreen(false),
                )
              : Stack(
                  children: [
                    TopNavBarOverlay(
                      screenManager: _screenManager,
                      audioVarioService: _audioVarioService,
                      child: _screenManager.isSettingsVisible
                          ? UISettingsPanel(
                              screenManager: _screenManager,
                              trackingService: _trackingService,
                              uploadService: _uploadService,
                              thermalPrefetchService: _thermalPrefetch,
                              regionManagerService: _regionManagerService,
                              audioVarioService: _audioVarioService,
                              liveSensors: _liveSensors,
                            )
                          : _LiveFlightView(
                              platformVersion: _platformVersion ?? 'Unknown',
                              screenManager: _screenManager,
                              telemetry: _telemetryRepository.telemetry,
                              trackingService: _trackingService,
                            ),
                    ),

                    // Floating Replay HUD when Replay Mode is active
                    if (_screenManager.isReplayActive)
                      ReplayControlOverlay(
                        replayService: _replayService,
                        onExit: _exitReplay,
                      ),

                  ],
                );

          return AnimatedBuilder(
            animation: _sensorReadinessService,
            child: activeBody,
            builder: (context, child) {
              final readiness = _sensorReadinessService.state;
              final showLiner = readiness.shouldShowBanner;
              return Column(
                children: [
                  if (showLiner)
                    SensorAlertLiner(
                      state: readiness,
                      onOpenSettings: _screenManager.isSettingsVisible
                          ? null
                          : () => unawaited(_openSensorSettings(readiness)),
                    ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: showLiner,
                      child: child!,
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class _StartupErrorView extends StatelessWidget {
  const _StartupErrorView({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('BrandyFly')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}

class _LiveFlightView extends StatelessWidget {
  const _LiveFlightView({
    required this.platformVersion,
    required this.screenManager,
    required this.telemetry,
    this.trackingService,
  });

  final String platformVersion;
  final ScreenManagerService screenManager;
  final ValueListenable<CockpitTelemetry> telemetry;
  final FlightTrackingService? trackingService;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // Full-screen Flight Screen & Instrument Layout
          Positioned.fill(
            child: LayoutStrategyContainer(
              screenManager: screenManager,
              telemetry: telemetry,
            ),
          ),

          // Floating Top-Right Mode & Recording Status Overlay
          RecordingStatusOverlay(
            platformVersion: platformVersion,
            screenManager: screenManager,
            trackingService: trackingService,
          ),
        ],
      ),
    );
  }
}
