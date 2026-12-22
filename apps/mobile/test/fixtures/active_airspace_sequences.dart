// Deterministic contract inputs shared with the mobile-airspace-runtime tests.
// These synthetic measurements are never bundled with the app.
import 'package:brandyfly/models/flight_model.dart';
import 'package:brandyfly_native/brandyfly_native.dart';

final class ActiveAirspaceSequence {
  static const freshness = Duration(seconds: 5);
  static final epoch = DateTime.utc(2025, 1, 1, 9);

  static LiveSensorEvent _event(
    String domain,
    int second,
    Map<String, Object> readings, {
    bool accessory = false,
  }) => LiveSensorEvent.decode({
    'domain': domain,
    'source': accessory ? 'accessory' : 'phone',
    'status': 'sample',
    'capturedAtNanos': second * 1000000000,
    if (accessory) ...{'deviceId': 'fixture-vario', 'attemptId': 1},
    ...readings,
  }, Duration.zero)!;

  static LiveSensorEvent fix(int second) => _event('gnss', second, {
    'latitude': 47.5 + second * .001,
    'longitude': 13.6,
    'courseDegrees': 0,
    'groundSpeedMps': 9,
  });

  static LiveSensorEvent knownAltitude(int second, {bool accessory = false}) =>
      _event('barometric', second, {
        'baroAltitudeMeters': accessory ? 1600 : 1400,
        'altitudeReference': 'standardPressure',
        'climbMps': 1,
      }, accessory: accessory);

  static LiveSensorEvent climbOnly(int second) =>
      _event('barometric', second, {'climbMps': 1.5});

  static FlightModel recordedFlight() => FlightModel(
    id: 'contract-replay',
    title: 'Contract replay fixture',
    date: epoch,
    points: [
      FlightPoint(
        timestamp: epoch,
        latitude: 47.5,
        longitude: 13.6,
        altitude: 1600,
        altitudeReference: LiveAltitudeReference.standardPressure,
        recordedInputs: const RecordedInputs(
          positionValid: true,
          barometricAltitude: 1600,
        ),
      ),
      FlightPoint(
        timestamp: epoch.add(const Duration(seconds: 1)),
        latitude: 47.501,
        longitude: 13.6,
        altitude: 0, // A legacy replay-display fallback, not an altitude input.
        recordedInputs: const RecordedInputs(positionValid: true),
      ),
    ],
    statistics: FlightStatistics.empty(),
  );
}
