import 'dart:async';

import 'package:brandyfly_native/brandyfly_native.dart';

import '../../domain/models/cockpit_telemetry.dart';
import '../../domain/navigation/geodesic_navigation.dart';
import '../../domain/thermal_assistant/climb_averager.dart';
import '../../domain/thermal_assistant/glide_averager.dart';
import '../../domain/thermal_assistant/thermal_assistant_engine.dart';
import '../../models/flight_model.dart';
import '../../models/lat_lng.dart';
import '../../services/flight_tracking_service.dart';
import '../../services/telemetry/live_sensor_session.dart';

/// Routes independent selected samples to live consumers, without routing
/// partial data through the legacy all-fields telemetry snapshot.
class LiveCockpitFeed {
  LiveCockpitFeed({
    required this.epoch,
    required this.publish,
    this.tracking,
    this.cachedElevation,
    this.loadElevation,
    this.historyLength = 60,
  });

  /// Wall-clock equivalent of monotonic zero, anchored once for this session.
  final DateTime epoch;
  final FlightTrackingService? tracking;
  final double? Function(double, double)? cachedElevation;
  final Future<double?> Function(double, double)? loadElevation;
  final void Function(CockpitTelemetry) publish;
  final int historyLength;

  final thermal = ThermalAssistantEngine();
  final _climb = ClimbAverager();
  final _glide = GlideAverager();
  List<double> _history = const [];
  Duration? _historyTime;
  LiveSensorEvent? _fix;
  LiveSensorEvent? _barometer;
  Duration? _lastTrackFix;
  Duration? _lastClimb;
  Duration? _lastGlide;
  Duration? _lastThermal;
  double? _ground;
  int _terrainGeneration = 0;
  bool _replaying = false;
  bool _disposed = false;

  void setReplayActive(bool active) {
    if (_replaying == active) return;
    _replaying = active;
    tracking?.interruptLivePoints();
    // Never replay the last climb sample into the audio path on a mode change.
    tracking?.publishVario(null);
  }

  void accept(SelectedLiveSensors sensors) {
    final fix = sensors.fix;
    final baro = sensors.barometer;
    final newFix = !identical(fix, _fix);
    final newBaro = !identical(baro, _barometer);
    final oldBaro = _barometer;
    final sourceChanged =
        !_sameSource(oldBaro, baro) ||
        oldBaro?.altitudeReference != baro?.altitudeReference;
    final fixSourceChanged = !_sameSource(_fix, fix);
    final oldTerrainEligible = _terrainEligible;
    _fix = fix;
    _barometer = baro;

    final climb = baro?.climbMps;
    final altitude = baro?.baroAltitudeMeters;
    final speedMps = fix?.groundSpeedMps;
    final speed = speedMps == null ? null : speedMps * 3.6;
    final course = fix?.courseDegrees;
    final gnssAltitude = fix?.gnssAltitudeMeters;
    if (sourceChanged || altitude == null) {
      _history = const [];
      _historyTime = null;
    }
    if (sourceChanged || climb == null) {
      _climb.reset();
      _lastClimb = null;
    }
    if (sourceChanged || fixSourceChanged || speed == null || climb == null) {
      _glide.reset();
      _lastGlide = null;
    }
    if (sourceChanged ||
        fixSourceChanged ||
        course == null ||
        altitude == null ||
        climb == null) {
      if (_lastThermal != null) thermal.reset();
      _lastThermal = null;
    }
    if (sourceChanged || fixSourceChanged) tracking?.interruptLivePoints();

    if (baro != null &&
        altitude != null &&
        newBaro &&
        (_historyTime == null ||
            baro.capturedAt - _historyTime! >= const Duration(seconds: 1))) {
      _historyTime = baro.capturedAt;
      _history = List.unmodifiable([
        ..._history.skip(_history.length >= historyLength ? 1 : 0),
        altitude,
      ]);
    }
    if (newBaro) {
      if (!_replaying) tracking?.publishVario(climb);
      if (baro != null &&
          climb != null &&
          (_lastClimb == null || baro.capturedAt > _lastClimb!)) {
        _lastClimb = baro.capturedAt;
        _climb.addSample(baro.capturedAt.inMilliseconds, climb);
      }
    }
    if (newBaro &&
        baro != null &&
        speed != null &&
        climb != null &&
        (_lastGlide == null || baro.capturedAt > _lastGlide!)) {
      _lastGlide = baro.capturedAt;
      _glide.addSample(baro.capturedAt.inMilliseconds, speed, climb);
    }
    if (newFix &&
        fix != null &&
        course != null &&
        climb != null &&
        altitude != null &&
        (_lastThermal == null || fix.capturedAt > _lastThermal!)) {
      _lastThermal = fix.capturedAt;
      thermal.update(
        ThermalSample(
          timestampMs: epoch.add(fix.capturedAt).millisecondsSinceEpoch,
          position: GeoPosition(fix.latitude!, fix.longitude!),
          headingDeg: course,
          climbRateMs: climb,
          altitudeM: altitude,
        ),
      );
    }

    if (newFix || sourceChanged || oldTerrainEligible != _terrainEligible) {
      _refreshTerrain();
    }
    // FlightPoint and IGC require a position and both altitudes. Do not write
    // a duplicate fix on pressure-only updates, or fill absent slots with zero.
    if (fix == null ||
        altitude == null ||
        gnssAltitude == null ||
        climb == null ||
        speed == null ||
        course == null) {
      tracking?.interruptLivePoints();
    } else if (newFix &&
        !_replaying &&
        (_lastTrackFix == null || fix.capturedAt > _lastTrackFix!)) {
      _lastTrackFix = fix.capturedAt;
      tracking?.processPoint(
        FlightPoint(
          timestamp: epoch.add(fix.capturedAt),
          latitude: fix.latitude!,
          longitude: fix.longitude!,
          altitude: altitude,
          gnssAltitude: gnssAltitude,
          altitudeReference: baro!.altitudeReference,
          altitudeSource: baro.source,
          recordedInputs: RecordedInputs(
            positionValid: true,
            barometricAltitude: altitude,
            groundspeedKmh: speed,
            trackDegrees: course,
          ),
          speed: speed,
          heading: course,
          vario: climb,
          hag: _hag,
        ),
        publishAudio: false,
      );
    }
    refreshCockpit();
  }

  static bool _sameSource(LiveSensorEvent? a, LiveSensorEvent? b) =>
      a?.source == b?.source &&
      a?.deviceId == b?.deviceId &&
      a?.attemptId == b?.attemptId;

  // The terrain provider contract currently declares WGS84 ellipsoidal height.
  bool get _terrainEligible =>
      _fix != null &&
      _barometer?.altitudeReference == LiveAltitudeReference.wgs84Ellipsoid;

  double? get _hag => _terrainEligible && _ground != null
      ? _barometer!.baroAltitudeMeters! - _ground!
      : null;

  void _refreshTerrain() {
    final generation = ++_terrainGeneration;
    _ground = null;
    if (!_terrainEligible) return;
    final lat = _fix!.latitude!;
    final lon = _fix!.longitude!;
    _ground = cachedElevation?.call(lat, lon);
    final load = loadElevation;
    if (_ground == null && load != null) {
      unawaited(
        Future.sync(() => load(lat, lon)).then((ground) {
          if (_disposed || generation != _terrainGeneration) return;
          _ground = ground;
          refreshCockpit();
        }, onError: (Object _) {}),
      );
    }
  }

  void refreshCockpit() {
    if (_disposed) return;
    final fix = _fix;
    final baro = _barometer;
    final latest =
        fix == null || (baro != null && baro.capturedAt > fix.capturedAt)
        ? baro
        : fix;
    final takeoff = tracking?.takeoffPoint;
    final reference = baro?.altitudeReference;
    final compatible =
        reference != null &&
        reference != LiveAltitudeReference.unknown &&
        reference == takeoff?.altitudeReference;
    final altitude = baro?.baroAltitudeMeters;
    final margin = compatible && altitude != null
        ? altitude - takeoff!.altitude
        : null;
    double? distance;
    double? bearing;
    if (fix != null && takeoff != null) {
      distance = GeodesicNavigation.distanceMeters(
        fix.latitude!,
        fix.longitude!,
        takeoff.latitude,
        takeoff.longitude,
      );
      if (distance <= 15) {
        distance = 0;
      } else {
        bearing = GeodesicNavigation.bearingDegrees(
          fix.latitude!,
          fix.longitude!,
          takeoff.latitude,
          takeoff.longitude,
        );
      }
    }
    final glide = _glide.calculateGlide(fallbackGlide: double.nan);
    final speed = fix?.groundSpeedMps;
    final wind = thermal.state.wind;
    publish(
      CockpitTelemetry(
        altitude: altitude,
        speed: speed == null ? null : speed * 3.6,
        climb: baro?.climbMps,
        glide: glide.isFinite ? glide : null,
        hag: _hag,
        averageClimb: _climb.sampleCount == 0
            ? null
            : _climb.calculateAverage(),
        latitude: fix?.latitude,
        longitude: fix?.longitude,
        positionCapturedAt: fix?.capturedAt,
        heading: fix?.courseDegrees,
        windDir: wind?.directionDeg,
        windSpeed: wind?.speedKmh,
        windStale: wind?.isStale ?? false,
        history: _history,
        thermal: thermal.state,
        thermalSession: thermal.state.session,
        hasSource:
            true, // A live feed, even when every measurement is unavailable.
        isStale: latest == null,
        takeoffTime: takeoff?.timestamp,
        flightDuration: takeoff == null || latest == null
            ? null
            : epoch.add(latest.capturedAt).difference(takeoff.timestamp),
        takeoffLocation: takeoff == null
            ? null
            : LatLng(takeoff.latitude, takeoff.longitude),
        takeoffAltitude: takeoff?.altitude,
        rtlDistanceMeters: distance,
        rtlBearingDegrees: bearing,
        rtlAltitudeMarginMeters: margin,
        rtlRequiredGlide: distance == null || margin == null
            ? null
            : GeodesicNavigation.requiredGlide(distance, margin),
      ),
    );
  }

  void dispose() => _disposed = true;
}
