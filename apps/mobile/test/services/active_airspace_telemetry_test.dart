import 'package:brandyfly/services/airspace_service.dart';
import 'package:brandyfly/services/flight_replay_service.dart';
import 'package:brandyfly/services/igc_parser_service.dart';
import 'package:brandyfly/services/telemetry/active_airspace_telemetry.dart';
import 'package:brandyfly/services/telemetry/live_sensor_session.dart';
import 'package:brandyfly/widgets/flight/airspace_warning_banner_hud.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fixtures/active_airspace_sequences.dart';

const _warning = AirspaceProximityState(
  alertLevel: AirspaceAlertLevel.warning,
  airspaceName: 'Test only',
  airspaceClass: 'D',
  horizontalSeparationM: 0,
  verticalSeparationM: 5,
  total3dDistanceM: 5,
  isInsideHorizontal: true,
  isInsideVertical: false,
  floorMslM: 1500,
  ceilingMslM: 2000,
  forwardIntersectionDistanceM: -1,
  forwardIntersectionTimeS: -1,
  willPenetrateGlideSlope: false,
);

void main() {
  test(
    'selected handover, missing altitude and position expiry fence results',
    () {
      fakeAsync((clock) {
        final live = LiveSensorSelector(() => clock.elapsed);
        final replay = FlightReplayService();
        final handoff = ActiveAirspaceTelemetry(
          live: live,
          replay: replay,
          now: () => clock.elapsed,
          epoch: ActiveAirspaceSequence.epoch,
        );
        final service = AirspaceService()..attachActiveTelemetry(handoff);
        final alerts = <AirspaceAlertLevel>[];
        final subscription = service.alertStream.listen(alerts.add);
        clock.elapse(const Duration(seconds: 1));
        live.accept(ActiveAirspaceSequence.fix(1));
        live.accept(ActiveAirspaceSequence.knownAltitude(1));
        live.accept(ActiveAirspaceSequence.knownAltitude(1, accessory: true));
        final external = handoff.value;
        expect(external.positionSensor?.source, LiveSensorSource.phone);
        expect(external.altitudeSensor?.deviceId, 'fixture-vario');
        expect(external.trackDegrees, 0); // Measured north is not absent.
        expect(external.groundspeedMps, 9);
        expect(external.glideRatio, isNull);
        expect(
          external.positionTime,
          ActiveAirspaceSequence.epoch.add(const Duration(seconds: 1)),
        );
        expect(
          service.activeAlertLevel,
          AirspaceAlertLevel.unavailable,
        ); // No backend installed.

        live.clearAccessory();
        final fallback = handoff.value;
        expect(fallback.altitudeSensor?.source, LiveSensorSource.phone);
        expect(fallback.altitudeMeters, 1400);
        expect(service.publishActiveResult(external, _warning), isFalse);
        clock.elapse(const Duration(seconds: 1));
        expect(
          service.publishActiveResult(fallback, _warning),
          isTrue,
        ); // Exercise the fence with a test result.
        live.accept(ActiveAirspaceSequence.climbOnly(2));
        expect(handoff.value.altitudeMeters, isNull);
        expect(handoff.value.altitudeTime, isNull);
        expect(service.activeAlertLevel, AirspaceAlertLevel.unavailable);
        expect(service.publishActiveResult(fallback, _warning), isFalse);
        clock.flushMicrotasks();
        expect(alerts, isNot(contains(AirspaceAlertLevel.warning)));

        clock.elapse(const Duration(seconds: 2));
        live.accept(ActiveAirspaceSequence.knownAltitude(4));
        final lastValid = handoff.value;
        clock.elapse(const Duration(seconds: 2));
        expect(handoff.value.position, isNull);
        expect(handoff.value.altitudeMeters, 1400);
        expect(service.publishActiveResult(lastValid, _warning), isFalse);
        expect(service.latestProximity, AirspaceProximityState.unavailable);
        subscription.cancel();
        service.dispose();
        handoff.dispose();
        live.dispose();
        replay.dispose();
      });
    },
  );

  test(
    'paused replay uses frame time and replay exit immediately restores live input',
    () {
      fakeAsync((clock) {
        final live = LiveSensorSelector(() => clock.elapsed);
        final replay = FlightReplayService(
          flight: ActiveAirspaceSequence.recordedFlight(),
        );
        final handoff = ActiveAirspaceTelemetry(
          live: live,
          replay: replay,
          now: () => clock.elapsed,
        );
        final service = AirspaceService()..attachActiveTelemetry(handoff);
        handoff.setReplayActive(true);
        final frame = handoff.value;
        clock.elapse(const Duration(minutes: 5));
        expect(handoff.value, same(frame));
        expect(handoff.accepts(frame), isTrue);
        expect(frame.positionTime, ActiveAirspaceSequence.epoch);
        expect(frame.trackDegrees, isNull);
        expect(frame.groundspeedMps, isNull);
        expect(frame.glideRatio, isNull);
        replay.seekTo(1);
        expect(handoff.value.altitudeMeters, isNull);
        expect(service.publishActiveResult(frame, _warning), isFalse);
        replay.seekTo(0);
        final pending = handoff.value;
        live.accept(ActiveAirspaceSequence.fix(300));
        live.accept(ActiveAirspaceSequence.knownAltitude(300));
        expect(handoff.value, same(pending));
        handoff.setReplayActive(false);
        expect(handoff.value.mode, AirspaceTelemetryMode.live);
        expect(handoff.value.altitudeMeters, 1400);
        expect(service.publishActiveResult(pending, _warning), isFalse);
        expect(service.activeAlertLevel, AirspaceAlertLevel.unavailable);
        service.dispose();
        handoff.dispose();
        live.dispose();
        replay.dispose();
      });
    },
  );

  test('IGC replay metadata does not promote fallbacks to measurements', () {
    const parser = IGCParserService();
    final flight = parser.parseIgc(
      'HFDTE010125\nB0900004730000N01336000EA0000001600\n'
      'B0900014730100N01336000EV0150001600',
    );
    final first = flight.points.first;
    expect(first.recordedInputs?.positionValid, isTrue);
    expect(first.recordedInputs?.barometricAltitude, isNull);
    expect(first.recordedInputs?.trackDegrees, isNull);
    expect(first.recordedInputs?.groundspeedKmh, isNull);
    expect(flight.points.last.recordedInputs?.positionValid, isFalse);
    expect(flight.points.last.recordedInputs?.barometricAltitude, 1500);
  });

  testWidgets('unavailable status is not a warning banner or clear result', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AirspaceWarningBannerHUD(
            proximity: AirspaceProximityState.unavailable,
          ),
        ),
      ),
    );
    expect(find.text('Airspace evaluation unavailable'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber), findsNothing);
    expect(find.byIcon(Icons.dangerous), findsNothing);
  });
}
