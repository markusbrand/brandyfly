/// One independent sensor domain. A vario-only accessory need not send GNSS.
enum LiveSensorDomain { gnss, barometric }

enum LiveSensorSource { phone, accessory }

/// Only use a known reference for comparisons; an unverified accessory can
/// report an altitude without identifying its reference.
enum LiveAltitudeReference { standardPressure, wgs84Ellipsoid, unknown }

enum LiveSensorStatus {
  sample,
  waiting,
  missingHardware,
  permissionDenied,
  disabled,
  interrupted,
  stale,
  unsupported,
  invalid,
}

/// Validated platform event. Null readings were not measured; in particular a
/// climb reading does not imply pressure or altitude, and (0, 0) is a real fix.
class LiveSensorEvent {
  const LiveSensorEvent._({
    required this.domain,
    required this.source,
    required this.status,
    required this.capturedAt,
    this.deviceId,
    this.attemptId,
    this.latitude,
    this.longitude,
    this.gnssAltitudeMeters,
    this.groundSpeedMps,
    this.courseDegrees,
    this.pressureHpa,
    this.baroAltitudeMeters,
    this.altitudeReference,
    this.climbMps,
  });

  final LiveSensorDomain domain;
  final LiveSensorSource source;
  final LiveSensorStatus status;

  /// On the same monotonic clock as BrandyflyNative.liveSensorNow.
  final Duration capturedAt;
  final String? deviceId;
  final int? attemptId;
  final double? latitude;
  final double? longitude;
  final double? gnssAltitudeMeters;
  final double? groundSpeedMps;
  final double? courseDegrees;
  final double? pressureHpa;
  final double? baroAltitudeMeters;
  final LiveAltitudeReference? altitudeReference;
  final double? climbMps;

  bool get isSample => status == LiveSensorStatus.sample;
  bool isFreshAt(Duration now, Duration limit) =>
      capturedAt <= now && now - capturedAt < limit;

  /// Decode StandardMessageCodec payloads. [clockOffset] translates native
  /// nanoseconds (truncated to microseconds) onto the consumer's clock.
  static LiveSensorEvent? decode(Object? payload, Duration clockOffset) {
    if (payload is! Map) return null;
    final domain = _parseEnum(LiveSensorDomain.values, payload['domain']);
    final source = _parseEnum(LiveSensorSource.values, payload['source']);
    final status = _parseEnum(LiveSensorStatus.values, payload['status']);
    final nanos = payload['capturedAtNanos'];
    if (domain == null ||
        source == null ||
        status == null ||
        nanos is! int ||
        nanos < 0) {
      return null;
    }
    final deviceId = payload['deviceId'];
    final attemptId = payload['attemptId'];
    if (source == LiveSensorSource.accessory &&
        (deviceId is! String ||
            deviceId.isEmpty ||
            attemptId is! int ||
            attemptId < 0)) {
      return null;
    }
    if (source == LiveSensorSource.phone &&
        (deviceId != null || attemptId != null)) {
      return null;
    }
    final capturedAt = Duration(microseconds: nanos ~/ 1000) + clockOffset;
    try {
      double? read(String key, {double? min, double? max}) {
        final value = payload[key];
        if (value == null) return null;
        if (value is! num ||
            !value.isFinite ||
            (min != null && value < min) ||
            (max != null && value > max)) {
          throw const FormatException('Invalid sensor value');
        }
        return value.toDouble();
      }

      final gnss =
          status == LiveSensorStatus.sample && domain == LiveSensorDomain.gnss;
      final baro =
          status == LiveSensorStatus.sample &&
          domain == LiveSensorDomain.barometric;
      final latitude = gnss ? read('latitude', min: -90, max: 90) : null;
      final longitude = gnss ? read('longitude', min: -180, max: 180) : null;
      final pressure = baro ? read('pressureHpa', min: 300, max: 1200) : null;
      final altitude = baro
          ? read('baroAltitudeMeters', min: source == LiveSensorSource.phone ? -2000 : -500, max: 15000)
          : null;
      final climb = baro ? read('climbMps', min: -50, max: 50) : null;
      if ((gnss && (latitude == null || longitude == null)) ||
          (baro && pressure == null && altitude == null && climb == null)) {
        return null;
      }
      return LiveSensorEvent._(
        domain: domain,
        source: source,
        status: status,
        capturedAt: capturedAt,
        deviceId: deviceId as String?,
        attemptId: attemptId as int?,
        latitude: latitude,
        longitude: longitude,
        gnssAltitudeMeters: gnss ? read('gnssAltitudeMeters') : null,
        groundSpeedMps: gnss ? read('groundSpeedMps', min: 0) : null,
        courseDegrees: gnss ? read('courseDegrees', min: 0, max: 360) : null,
        pressureHpa: pressure,
        baroAltitudeMeters: altitude,
        altitudeReference: altitude == null
            ? null
            : _parseEnum(
                    LiveAltitudeReference.values, payload['altitudeReference']) ??
                LiveAltitudeReference.unknown,
        climbMps: climb,
      );
    } on FormatException {
      return null;
    }
  }
}

T? _parseEnum<T extends Enum>(List<T> values, Object? name) {
  for (final value in values) {
    if (value.name == name) return value;
  }
  return null;
}
