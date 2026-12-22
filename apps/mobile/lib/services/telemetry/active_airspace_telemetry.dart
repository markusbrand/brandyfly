import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/foundation.dart';

import '../../models/flight_model.dart';
import '../../models/lat_lng.dart';
import '../flight_replay_service.dart';
import 'live_sensor_session.dart';

enum AirspaceTelemetryMode { live, replay }

typedef AirspaceSensorIdentity = ({
  LiveSensorSource source,
  String? deviceId,
  int? attemptId,
});

/// The selected frame, not an instruction to run the legacy evaluator. Null
/// fields mean absent, not a measured zero or a default from the cockpit UI.
@immutable
class AirspaceTelemetryFrame {
  const AirspaceTelemetryFrame({
    required this.mode,
    required this.session,
    required this.generation,
    required this.sequence,
    this.recordedFlightId,
    this.recordedFrame,
    this.position,
    this.positionTime,
    this.positionSensor,
    this.positionMonotonic,
    this.altitudeMeters,
    this.altitudeReference,
    this.altitudeTime,
    this.altitudeSensor,
    this.altitudeMonotonic,
    this.trackDegrees,
    this.groundspeedMps,
    this.glideRatio,
  });

  final AirspaceTelemetryMode mode;
  final Object session;
  final int generation;
  final int sequence;
  final String? recordedFlightId;
  final int? recordedFrame;
  final LatLng? position;
  final DateTime? positionTime;
  final AirspaceSensorIdentity? positionSensor;
  final Duration? positionMonotonic;
  final double? altitudeMeters;
  final LiveAltitudeReference? altitudeReference;
  final DateTime? altitudeTime;
  final AirspaceSensorIdentity? altitudeSensor;
  final Duration? altitudeMonotonic;
  final double? trackDegrees;
  final double? groundspeedMps;
  final double? glideRatio;

  bool get hasRequiredInputs => position != null && altitudeMeters != null;
  bool get hasKnownAltitudeReference =>
      altitudeReference != null &&
      altitudeReference != LiveAltitudeReference.unknown;
}

/// Single selection point for the future native evaluator. Generation changes
/// fence results across mode, source, loss and replay-frame boundaries, while
/// same-source live updates can arrive faster than an evaluation completes.
class ActiveAirspaceTelemetry extends ChangeNotifier
    implements ValueListenable<AirspaceTelemetryFrame> {
  ActiveAirspaceTelemetry({
    required this.live,
    required this.replay,
    required this.now,
    DateTime? epoch,
    this.liveGlide,
    this.freshness = const Duration(seconds: 5),
  }) : _epoch = epoch ?? DateTime.now().subtract(now()) {
    live.addListener(_onLiveChanged);
    replay.addListener(_onReplayChanged);
    _publishLive();
  }

  final ValueListenable<SelectedLiveSensors> live;
  final FlightReplayService replay;
  final Duration Function() now;
  final double? Function()? liveGlide;
  final Duration freshness;
  final DateTime _epoch;
  late AirspaceTelemetryFrame _value;
  bool _isReplay = false;
  FlightModel? _lastReplay;
  int? _lastFrame;
  Object _session = Object();
  int _generation = 0;
  int _sequence = 0;

  @override
  AirspaceTelemetryFrame get value => _value;

  void setReplayActive(bool active) {
    if (_isReplay == active) return;
    _isReplay = active;
    _session = Object();
    _generation++;
    _lastReplay = null;
    _lastFrame = null;
    if (active) {
      _publishReplay();
    } else {
      _publishLive();
    }
  }

  void _onLiveChanged() {
    if (!_isReplay) _publishLive();
  }

  void _onReplayChanged() {
    if (_isReplay) _publishReplay();
  }

  static AirspaceSensorIdentity? _identity(LiveSensorEvent? event) =>
      event == null
      ? null
      : (
          source: event.source,
          deviceId: event.deviceId,
          attemptId: event.attemptId,
        );

  void _publishLive() {
    final sensor = live.value;
    final clock = now();
    final fix = sensor.fix?.isFreshAt(clock, freshness) == true
        ? sensor.fix
        : null;
    final baro =
        sensor.barometer?.isFreshAt(clock, freshness) == true &&
            sensor.barometer?.baroAltitudeMeters != null
        ? sensor.barometer
        : null;
    final fixSource = _identity(fix);
    final altitudeSource = _identity(baro);
    if (_sequence > 0 &&
        (value.positionSensor != fixSource ||
            value.altitudeSensor != altitudeSource ||
            value.altitudeReference != baro?.altitudeReference)) {
      _generation++;
    }
    _value = AirspaceTelemetryFrame(
      mode: AirspaceTelemetryMode.live,
      session: _session,
      generation: _generation,
      sequence: ++_sequence,
      position: fix == null ? null : LatLng(fix.latitude!, fix.longitude!),
      positionTime: fix == null ? null : _epoch.add(fix.capturedAt),
      positionMonotonic: fix?.capturedAt,
      positionSensor: fixSource,
      altitudeMeters: baro?.baroAltitudeMeters,
      altitudeReference: baro?.altitudeReference,
      altitudeTime: baro == null ? null : _epoch.add(baro.capturedAt),
      altitudeMonotonic: baro?.capturedAt,
      altitudeSensor: altitudeSource,
      trackDegrees: fix?.courseDegrees,
      groundspeedMps: fix?.groundSpeedMps,
      glideRatio: fix == null ? null : liveGlide?.call(),
    );
    notifyListeners();
  }

  void _publishReplay() {
    final flight = replay.flight;
    final frame = replay.currentIndex;
    if (_lastFrame == frame && identical(_lastReplay, flight)) return;
    if (!identical(_lastReplay, flight)) _session = Object();
    _lastFrame = frame;
    _lastReplay = flight;
    final point = replay.currentPoint;
    final inputs = point?.recordedInputs;
    final altitude = inputs?.barometricAltitude;
    final speed = inputs?.groundspeedKmh;
    final track = inputs?.trackDegrees;
    final position =
        point != null &&
            inputs?.positionValid == true &&
            point.latitude.abs() <= 90 &&
            point.longitude.abs() <= 180
        ? LatLng(point.latitude, point.longitude)
        : null;
    _value = AirspaceTelemetryFrame(
      mode: AirspaceTelemetryMode.replay,
      session: _session,
      generation: ++_generation,
      sequence: ++_sequence,
      recordedFlightId: flight?.id,
      recordedFrame: point == null ? null : frame,
      position: position,
      positionTime: position == null ? null : point?.timestamp,
      altitudeMeters: altitude?.isFinite == true ? altitude : null,
      altitudeReference: altitude?.isFinite != true
          ? null
          : point?.altitudeReference ?? LiveAltitudeReference.unknown,
      altitudeTime: altitude?.isFinite == true ? point?.timestamp : null,
      altitudeSensor: point?.altitudeSource == null
          ? null
          : (source: point!.altitudeSource!, deviceId: null, attemptId: null),
      trackDegrees: track != null && track >= 0 && track <= 360 ? track : null,
      groundspeedMps: speed != null && speed.isFinite && speed >= 0
          ? speed / 3.6
          : null,
    );
    notifyListeners();
  }

  /// Check again at result delivery, not just at evaluation submission. This
  /// also catches an expired live frame before the watchdog callback runs.
  bool accepts(AirspaceTelemetryFrame frame) {
    final current = value;
    if (!identical(frame.session, current.session) ||
        frame.generation != current.generation ||
        !frame.hasRequiredInputs ||
        !frame.hasKnownAltitudeReference ||
        !current.hasRequiredInputs ||
        !current.hasKnownAltitudeReference) {
      return false;
    }
    if (frame.mode == AirspaceTelemetryMode.replay) return true;
    final clock = now();
    bool fresh(Duration? stamp) =>
        stamp != null && stamp <= clock && clock - stamp < freshness;
    return fresh(frame.positionMonotonic) && fresh(frame.altitudeMonotonic);
  }

  @override
  void dispose() {
    live.removeListener(_onLiveChanged);
    replay.removeListener(_onReplayChanged);
    super.dispose();
  }
}
