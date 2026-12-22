import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models/cockpit_telemetry.dart';
import '../../domain/navigation/geodesic_navigation.dart';
import '../../domain/thermal_assistant/climb_averager.dart';
import '../../domain/thermal_assistant/glide_averager.dart';
import '../../domain/thermal_assistant/thermal_assistant_engine.dart';
import '../../models/flight_model.dart';
import '../../models/lat_lng.dart';
import '../../services/elevation_service.dart';
import '../../services/flight_replay_service.dart';
import '../../services/flight_tracking_service.dart';
import '../../services/telemetry/live_sensor_session.dart';
import '../../services/telemetry/telemetry_source.dart';
import '../../services/telemetry/telemetry_types.dart';
import 'live_cockpit_feed.dart';
import 'replay_thermal_tracker.dart';

/// Converts the app's telemetry sources (replay, attached live/synthetic
/// source, idle defaults) into one typed [CockpitTelemetry] stream for the UI.
///
/// Emits exactly one notification per source tick. Replay data passes through
/// unchanged so deterministic replay output is preserved.
class TelemetryRepository {
  TelemetryRepository({
    required this._replayService,
    this._trackingService,
    this.elevationService,
    CockpitTelemetry idleTelemetry = const CockpitTelemetry(),
    this.historyLength = 60,
  }) : _idle = idleTelemetry,
       _telemetry = ValueNotifier<CockpitTelemetry>(idleTelemetry) {
    _lastKnownTrackingState = _trackingService?.state;
    _lastKnownTakeoffPoint = _trackingService?.takeoffPoint;
    _replayService.addListener(_onReplayChanged);
    _trackingService?.addListener(_onTrackingChanged);
    _emitIdle();
  }

  final FlightReplayService _replayService;
  final FlightTrackingService? _trackingService;
  final ElevationService? elevationService;
  final CockpitTelemetry _idle;
  final int historyLength;
  final ValueNotifier<CockpitTelemetry> _telemetry;

  StreamSubscription<TelemetrySnapshot>? _sourceSub;
  ValueListenable<SelectedLiveSensors>? _selectedSensors;
  LiveCockpitFeed? _liveFeed;
  bool _routingLiveSensors = false;
  CockpitTelemetry? _liveSample;
  final List<double> _liveHistory = [];
  List<double> _liveHistorySnapshot = const [];
  DateTime? _lastHistorySample;

  double? _lastHag;
  int _elevationQuerySeq = 0;
  FlightState? _lastKnownTrackingState;
  FlightPoint? _lastKnownTakeoffPoint;

  /// On-device thermal assistant (circling, wind drift, thermal core).
  final ThermalAssistantEngine _thermalEngine = ThermalAssistantEngine();

  /// Rolling integrated climb rate averager (20s window).
  final ClimbAverager _climbAverager = ClimbAverager();

  /// Rolling integrated glide ratio (L/D) averager (15s window).
  final GlideAverager _glideAverager = GlideAverager();

  /// Replay thermal state: fed in order with checkpoints for cheap seeks.
  final ReplayThermalTracker _replayThermal = ReplayThermalTracker();

  /// Latest thermal assistant state (exposed for screen auto-switching).
  ThermalAssistantState get thermalState =>
      _replayActive ? _replayThermal.state : _liveFeed?.thermal.state ?? _thermalEngine.state;

  /// Altitude history is sampled at most once per [historyInterval] so a
  /// 10-50 Hz source does not allocate a new history list on every tick.
  static const Duration historyInterval = Duration(seconds: 1);
  bool _replayActive = false;
  final ValueNotifier<bool> _replayActiveNotifier = ValueNotifier<bool>(false);
  TelemetrySourceType? _attachedSourceType;
  double? _latestPressureHpa;
  bool _latestSnapshotValid = true;
  bool _disposed = false;

  ValueListenable<CockpitTelemetry> get telemetry => _telemetry;

  ValueListenable<bool> get replayActive => _replayActiveNotifier;

  bool get isReplayActive => _replayActive;

  TelemetrySourceType? get attachedSourceType => _attachedSourceType;

  double? get latestPressureHpa => _latestPressureHpa;

  bool get latestSnapshotValid => _latestSnapshotValid;

  /// Switches between replay telemetry and live/idle telemetry.
  void setReplayActive(bool active) {
    if (_replayActive == active) return;
    _replayActive = active;
    _liveFeed?.setReplayActive(active);
    _replayActiveNotifier.value = active;
    if (active) {
      _onReplayChanged();
    } else {
      _emitLiveOrIdle();
    }
  }

  void attachLiveSensors(ValueListenable<SelectedLiveSensors> selected, Duration now) {
    detachSource();
    _selectedSensors = selected;
    _liveFeed = LiveCockpitFeed(
      epoch: DateTime.now().subtract(now),
      tracking: _trackingService,
      cachedElevation: elevationService?.getCachedElevation,
      loadElevation: elevationService?.getElevation,
      historyLength: historyLength,
      publish: (sample) {
        _liveSample = sample;
        if (!_replayActive) _emitLiveOrIdle();
      },
    )..setReplayActive(_replayActive);
    selected.addListener(_onLiveSensorsChanged);
    _onLiveSensorsChanged();
  }

  void _onLiveSensorsChanged() {
    final sensors = _selectedSensors!.value;
    _latestPressureHpa = sensors.barometer?.pressureHpa;
    _routingLiveSensors = true;
    try {
      _liveFeed!.accept(sensors);
    } finally {
      _routingLiveSensors = false;
    }
  }

  void _detachLiveSensors() {
    _selectedSensors?.removeListener(_onLiveSensorsChanged);
    _selectedSensors = null;
    _liveFeed?.dispose();
    _liveFeed = null;
  }

  /// Uses [source] (synthetic, BLE, internal sensors) for live telemetry.
  void attachSource(ITelemetrySource source) {
    _detachLiveSensors();
    _sourceSub?.cancel();
    TelemetrySourceType? sourceType;
    try {
      sourceType = source.sourceType;
    } on NoSuchMethodError {
      sourceType = null;
    }
    _attachedSourceType = sourceType;
    _latestPressureHpa = null;
    _latestSnapshotValid = true;
    _thermalEngine.reset();
    _sourceSub = source.telemetryStream.listen(onSnapshot);
  }

  void detachSource() {
    _detachLiveSensors();
    _sourceSub?.cancel();
    _sourceSub = null;
    _attachedSourceType = null;
    _latestPressureHpa = null;
    _latestSnapshotValid = true;
    _liveSample = null;
    _liveHistory.clear();
    _liveHistorySnapshot = const [];
    _lastHistorySample = null;
    _lastHag = null;
    _elevationQuerySeq++;
    _climbAverager.reset();
    _glideAverager.reset();
    _thermalEngine.reset();
    _emitLiveOrIdle();
  }

  /// Feeds one live sensor snapshot (exposed for tests and native bridges).
  @visibleForTesting
  void onSnapshot(TelemetrySnapshot s) {
    if (_disposed) return;
    _latestPressureHpa = s.pressureHpa;
    _latestSnapshotValid = s.isValid;
    final last = _lastHistorySample;
    if (last == null || s.timestamp.difference(last) >= historyInterval) {
      _lastHistorySample = s.timestamp;
      _liveHistory.add(s.altitude);
      if (_liveHistory.length > historyLength) _liveHistory.removeAt(0);
      _liveHistorySnapshot = List<double>.unmodifiable(_liveHistory);
    }

    double? hag = s.hag;
    if (hag != null) {
      _lastHag = hag;
    } else if (elevationService != null) {
      // 1. Immediate synchronous cache lookup (< 1ms)
      final cachedGroundElev = elevationService!.getCachedElevation(s.latitude, s.longitude);
      if (cachedGroundElev != null) {
        _lastHag = s.altitude - cachedGroundElev;
        hag = _lastHag;
      } else {
        // 2. Cache miss: hold previous HAG to avoid flickering (Task 18)
        hag = _lastHag;
        final querySeq = ++_elevationQuerySeq;
        final alt = s.altitude;
        elevationService!.getElevation(s.latitude, s.longitude).then((groundElev) {
          if (_disposed || querySeq != _elevationQuerySeq) return;
          if (groundElev != null) {
            _lastHag = alt - groundElev;
          } else {
            _lastHag = null;
          }
          if (_liveSample != null && !_replayActive) {
            _liveSample = _liveSample!.copyWith(hag: _lastHag);
            _emitLiveOrIdle();
          }
        });
      }
    } else {
      hag = _lastHag;
    }

    final timestampMs = s.timestamp.millisecondsSinceEpoch;
    _climbAverager.addSample(
      timestampMs,
      s.vario,
    );
    _glideAverager.addSample(
      timestampMs,
      s.speed,
      s.vario,
    );

    final thermal = _thermalEngine.update(
      ThermalSample(
        timestampMs: timestampMs,
        position: GeoPosition(s.latitude, s.longitude),
        headingDeg: s.heading,
        climbRateMs: s.vario,
        altitudeM: s.altitude,
        stale: s.isStale || !s.isValid,
      ),
    );
    // Wind only from an explicitly declared external source or the thermal
    // assistant estimate - never fabricated.
    final externalWind = s.windDirectionDeg != null && s.windSpeedKmh != null;
    final wind = thermal.wind;

    final takeoff = _trackingService?.takeoffPoint;
    _lastKnownTrackingState = _trackingService?.state;
    _lastKnownTakeoffPoint = takeoff;
    final DateTime? takeoffTime;
    final Duration? flightDuration;
    final LatLng? takeoffLocation;
    final double? takeoffAltitude;
    double? rtlDistance;
    double? rtlBearing;
    double? rtlGlide;
    double? rtlMargin;

    if (takeoff != null) {
      takeoffTime = takeoff.timestamp;
      flightDuration = s.timestamp.difference(takeoffTime);
      takeoffLocation = LatLng(takeoff.latitude, takeoff.longitude);
      takeoffAltitude = takeoff.altitude;

      var dist = GeodesicNavigation.distanceMeters(
        s.latitude,
        s.longitude,
        takeoff.latitude,
        takeoff.longitude,
      );
      if (dist <= 15.0) {
        dist = 0.0;
      }
      rtlDistance = dist;
      rtlBearing = GeodesicNavigation.bearingDegrees(
        s.latitude,
        s.longitude,
        takeoff.latitude,
        takeoff.longitude,
      );
      rtlMargin = s.altitude - takeoff.altitude;
      rtlGlide = GeodesicNavigation.requiredGlide(dist, rtlMargin);
    } else {
      takeoffTime = null;
      flightDuration = null;
      takeoffLocation = null;
      takeoffAltitude = null;
    }

    final glide = _glideAverager.calculateGlide(fallbackGlide: _idle.glide ?? double.nan);
    _liveSample = CockpitTelemetry(
      altitude: s.altitude,
      speed: s.speed,
      glide: glide.isFinite ? glide : null,
      hag: hag,
      climb: s.vario,
      averageClimb: _climbAverager.calculateAverage(),
      windDir: externalWind ? s.windDirectionDeg : wind?.directionDeg,
      windSpeed: externalWind ? s.windSpeedKmh : wind?.speedKmh,
      windStale: !externalWind && (wind?.isStale ?? false),
      latitude: s.latitude,
      longitude: s.longitude,
      heading: s.heading,
      history: _liveHistorySnapshot,
      isStale: s.isStale || !s.isValid,
      thermal: thermal,
      thermalSession: thermal.session,
      hasSource: true,
      takeoffTime: takeoffTime,
      flightDuration: flightDuration,
      takeoffLocation: takeoffLocation,
      takeoffAltitude: takeoffAltitude,
      rtlDistanceMeters: rtlDistance,
      rtlBearingDegrees: rtlBearing,
      rtlRequiredGlide: rtlGlide,
      rtlAltitudeMarginMeters: rtlMargin,
    );
    if (!_replayActive) _emitLiveOrIdle();
  }

  void _onReplayChanged() {
    if (_disposed || !_replayActive) return;
    final points = _replayService.flight?.points;
    if (points == null || points.isEmpty) {
      _replayThermal.clear();
      _telemetry.value = const CockpitTelemetry(
        altitude: null, speed: null, climb: null, glide: null, hag: null,
        history: [], hasSource: true, isReplay: true,
      );
      return;
    }
    final base = CockpitTelemetry.fromMap(_replayService.currentTelemetry).copyWith(isReplay: true);

    final firstPoint = points.first;
    final takeoffTime = firstPoint.timestamp;
    final flightDuration = _replayService.elapsedDuration;
    final takeoffLocation = LatLng(firstPoint.latitude, firstPoint.longitude);
    final takeoffAltitude = firstPoint.altitude;

    final curPt = _replayService.currentPoint ?? firstPoint;
    var dist = GeodesicNavigation.distanceMeters(
      curPt.latitude,
      curPt.longitude,
      firstPoint.latitude,
      firstPoint.longitude,
    );
    if (dist <= 15.0) {
      dist = 0.0;
    }
    final rtlDistance = dist;
    final rtlBearing = GeodesicNavigation.bearingDegrees(
      curPt.latitude,
      curPt.longitude,
      firstPoint.latitude,
      firstPoint.longitude,
    );
    final rtlMargin = curPt.altitude - firstPoint.altitude;
    final rtlGlide = GeodesicNavigation.requiredGlide(dist, rtlMargin);

    // Thermal state is derived solely from recorded points (deterministic).
    final thermal = _replayThermal.advanceTo(
      points,
      _replayService.currentIndex,
    );
    final wind = thermal.wind;
    _telemetry.value = base.copyWith(
      windDir: wind?.directionDeg,
      windSpeed: wind?.speedKmh,
      windStale: wind?.isStale ?? false,
      thermal: thermal,
      thermalSession: thermal.session,
      hasSource: true,
      takeoffTime: takeoffTime,
      flightDuration: flightDuration,
      takeoffLocation: takeoffLocation,
      takeoffAltitude: takeoffAltitude,
      rtlDistanceMeters: rtlDistance,
      rtlBearingDegrees: rtlBearing,
      rtlRequiredGlide: rtlGlide,
      rtlAltitudeMarginMeters: rtlMargin,
    );
  }

  void _onTrackingChanged() {
    if (_disposed || _replayActive) return;
    final currentState = _trackingService?.state;
    final takeoff = _trackingService?.takeoffPoint;
    if (currentState == _lastKnownTrackingState &&
        identical(takeoff, _lastKnownTakeoffPoint)) {
      return;
    }
    _lastKnownTrackingState = currentState;
    _lastKnownTakeoffPoint = takeoff;
    final liveFeed = _liveFeed;
    if (liveFeed != null) {
      if (!_routingLiveSensors) liveFeed.refreshCockpit();
      return;
    }
    if (_liveSample != null) {
      if (takeoff != null) {
        final lat = _liveSample!.latitude ?? takeoff.latitude;
        final lon = _liveSample!.longitude ?? takeoff.longitude;
        var dist = GeodesicNavigation.distanceMeters(
          lat,
          lon,
          takeoff.latitude,
          takeoff.longitude,
        );
        if (dist <= 15.0) dist = 0.0;
        final altitude = _liveSample!.altitude;
        final margin = altitude == null ? null : altitude - takeoff.altitude;
        _liveSample = _liveSample!.copyWith(
          takeoffTime: takeoff.timestamp,
          flightDuration: _liveSample!.flightDuration ?? Duration.zero,
          takeoffLocation: LatLng(takeoff.latitude, takeoff.longitude),
          takeoffAltitude: takeoff.altitude,
          rtlDistanceMeters: dist,
          rtlBearingDegrees: GeodesicNavigation.bearingDegrees(
            lat,
            lon,
            takeoff.latitude,
            takeoff.longitude,
          ),
          rtlRequiredGlide: margin == null ? null : GeodesicNavigation.requiredGlide(dist, margin),
          rtlAltitudeMarginMeters: margin,
        );
      } else {
        _liveSample = _liveSample!.copyWith(
          takeoffTime: null,
          flightDuration: null,
          takeoffLocation: null,
          takeoffAltitude: null,
          rtlDistanceMeters: null,
          rtlBearingDegrees: null,
          rtlRequiredGlide: null,
          rtlAltitudeMarginMeters: null,
        );
      }
    }
    _emitLiveOrIdle();
  }

  void _emitLiveOrIdle() {
    if (_disposed) return;
    final live = _liveSample;
    final flightPoints = _activeFlightPoints;
    _telemetry.value = live != null
        ? live.copyWith(flightPoints: flightPoints)
        : _idle.copyWith(flightPoints: flightPoints);
  }

  void _emitIdle() => _emitLiveOrIdle();

  List<FlightPoint>? get _activeFlightPoints =>
      _trackingService?.activeFlightPoints;

  void dispose() {
    _disposed = true;
    _detachLiveSensors();
    _sourceSub?.cancel();
    _replayService.removeListener(_onReplayChanged);
    _trackingService?.removeListener(_onTrackingChanged);
    _replayActiveNotifier.dispose();
    _telemetry.dispose();
  }
}
