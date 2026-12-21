import 'dart:async';

import 'package:brandyfly/data/repositories/live_cockpit_feed.dart';
import 'package:brandyfly/domain/models/cockpit_telemetry.dart';
import 'package:brandyfly/models/flight_model.dart';
import 'package:brandyfly/services/flight_tracking_service.dart';
import 'package:brandyfly/services/telemetry/live_sensor_session.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter_test/flutter_test.dart';

LiveSensorEvent _event(
  String domain,
  int second,
  Map<String, Object> readings, {
  String? accessory,
  int attempt = 1,
}) => LiveSensorEvent.decode({
  'domain': domain,
  'source': accessory == null ? 'phone' : 'accessory',
  'status': 'sample',
  'capturedAtNanos': second * 1000000000,
  'deviceId': ?accessory,
  if (accessory != null) 'attemptId': attempt,
  ...readings,
}, Duration.zero)!;

LiveSensorEvent _fix(int second, {bool complete = true}) =>
    _event('gnss', second, {
      'latitude': 47.0 + second * 0.001,
      'longitude': 13.0,
      if (complete) ...{
        'gnssAltitudeMeters': 1500,
        'groundSpeedMps': 9,
        'courseDegrees': 42,
      },
    });

LiveSensorEvent _baro(
  int second,
  double altitude, {
  String? reference,
  String? accessory,
}) => _event('barometric', second, {
  'baroAltitudeMeters': altitude,
  'altitudeReference': ?reference,
  'climbMps': 1.0,
}, accessory: accessory);

void main() {
  late FlightTrackingService tracking;
  late CockpitTelemetry cockpit;
  late LiveCockpitFeed feed;
  late Completer<double?> pendingTerrain;
  late List<double?> tones;
  late StreamSubscription<double?> audio;

  setUp(() {
    tracking = FlightTrackingService()..startManualRecording();
    pendingTerrain = Completer<double?>();
    tones = [];
    audio = tracking.varioStream.listen(tones.add);
    feed = LiveCockpitFeed(
      epoch: DateTime.utc(2025),
      tracking: tracking,
      publish: (value) => cockpit = value,
      cachedElevation: (lat, _) => lat < 47.002 ? 1000 : null,
      loadElevation: (_, _) => pendingTerrain.future,
    );
  });

  tearDown(() async {
    feed.dispose();
    await audio.cancel();
    tracking.dispose();
  });

  test(
    'partial domain updates never create fabricated or duplicate track points',
    () async {
      final climbOnly = _event('barometric', 1, {'climbMps': 2.0});
      feed.accept(SelectedLiveSensors(barometer: climbOnly));
      expect(cockpit.pilotPosition, isNull);
      expect(cockpit.altitude, isNull);
      expect(cockpit.climb, 2);
      expect(cockpit.thermal.timestamp, isNull);
      expect(tracking.activeFlightPoints, isEmpty);

      final incomplete = _fix(2, complete: false);
      feed.accept(
        SelectedLiveSensors(fix: incomplete, barometer: _baro(2, 1300)),
      );
      expect(cockpit.pilotPosition, isNotNull);
      expect(cockpit.speed, isNull);
      expect(cockpit.glide, isNull);
      expect(cockpit.thermal.timestamp, isNull);
      expect(tracking.activeFlightPoints, isEmpty);

      final full = _fix(3);
      feed.accept(SelectedLiveSensors(fix: full, barometer: _baro(3, 1300)));
      feed.accept(SelectedLiveSensors(fix: full, barometer: _baro(4, 1301)));
      expect(tracking.activeFlightPoints, hasLength(1));
      expect(cockpit.thermal.timestamp, isNotNull);
      feed.accept(const SelectedLiveSensors());
      expect(cockpit.climb, isNull);
      expect(cockpit.averageClimb, isNull);
      expect(cockpit.thermal.timestamp, isNull);
      expect(tracking.state, FlightState.flying);
      await Future<void>.delayed(Duration.zero);
      expect(tones, [2, 1, 1, 1, null]);
    },
  );

  test(
    'handover fences terrain, preserves takeoff and resumes comparable guidance',
    () async {
      const knownReference = 'wgs84Ellipsoid';
      feed.accept(
        SelectedLiveSensors(
          fix: _fix(1),
          barometer: _baro(
            1,
            1500,
            reference: knownReference,
            accessory: 'verified-fixture',
          ),
        ),
      );
      final takeoff = tracking.takeoffPoint;
      expect(takeoff!.altitudeReference, LiveAltitudeReference.wgs84Ellipsoid);
      expect(cockpit.hag, 500);

      final fix2 = _fix(2);
      feed.accept(
        SelectedLiveSensors(
          fix: fix2,
          barometer: _baro(
            2,
            1600,
            reference: knownReference,
            accessory: 'verified-fixture',
          ),
        ),
      );
      expect(cockpit.rtlAltitudeMarginMeters, 100);
      expect(cockpit.rtlRequiredGlide, isPositive);
      expect(cockpit.hag, isNull); // New fix requires a new lookup.

      feed.accept(
        SelectedLiveSensors(
          fix: fix2,
          barometer: _baro(3, 1800, accessory: 'SkyDrop'),
        ),
      );
      expect(cockpit.rtlAltitudeMarginMeters, isNull);
      expect(cockpit.rtlRequiredGlide, isNull);
      expect(cockpit.rtlDistanceMeters, isPositive);
      expect(cockpit.rtlBearingDegrees, isNotNull);
      pendingTerrain.complete(1000);
      await Future<void>.delayed(Duration.zero);
      expect(cockpit.hag, isNull);
      expect(tracking.activeFlightPoints, hasLength(2));

      feed.accept(
        SelectedLiveSensors(
          fix: _fix(4),
          barometer: _baro(4, 970, reference: 'standardPressure'),
        ),
      );
      expect(cockpit.climb, 1);
      expect(cockpit.hag, isNull);
      expect(cockpit.rtlAltitudeMarginMeters, isNull);
      expect(tracking.takeoffPoint, same(takeoff));
      expect(
        tracking.activeFlightPoints.last.altitudeSource,
        LiveSensorSource.phone,
      );
      expect(tracking.activeFlightPoints.last.vario, 1);

      feed.accept(
        SelectedLiveSensors(
          fix: _fix(5),
          barometer: _baro(
            5,
            1700,
            reference: knownReference,
            accessory: 'verified-fixture',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(cockpit.hag, 700);
      expect(cockpit.rtlAltitudeMarginMeters, 200);
      expect(cockpit.rtlRequiredGlide, isPositive);
      expect(tracking.activeFlightPoints.map((point) => point.vario), [
        1,
        1,
        1,
        1,
      ]);
    },
  );
}
