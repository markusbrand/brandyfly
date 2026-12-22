import 'dart:async';

import 'package:brandyfly/data/repositories/telemetry_repository.dart';
import 'package:brandyfly/main.dart';
import 'package:brandyfly/services/audio/audio_vario_engine.dart';
import 'package:brandyfly/services/audio_vario_service.dart';
import 'package:brandyfly/services/flight_replay_service.dart';
import 'package:brandyfly/services/flight_storage_service.dart';
import 'package:brandyfly/services/flight_tracking_service.dart';
import 'package:brandyfly/services/screen_manager_service.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAudioEngine implements AudioVarioEngine {
  var running = false;

  @override
  Future<bool> start() async {
    running = true;
    return true;
  }

  @override
  Future<bool> stop() async {
    running = false;
    return true;
  }

  @override
  Future<bool> updateTone(AudioToneCommand command) async => running;

  @override
  Future<bool> setVolume(double volume) async => running;

  @override
  Future<bool> setMuted(bool isMuted) async => running;

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  void dispose() {}
}

class _FakeNative extends BrandyflyNative {
  Duration now = Duration.zero;
  var capabilityProbes = 0;
  var capability = const NativeSensorCapabilities(
    hasBarometer: true,
    hasGps: true,
    locationEnabled: true,
    locationPermissionGranted: true,
    bluetoothAvailable: true,
  );
  final events = StreamController<LiveSensorEvent>(sync: true);
  final attempts = <(String, int)>[];
  int? currentAttempt;

  @override
  Duration get liveSensorNow => now;

  @override
  Future<String?> getPlatformVersion() async => 'TestOS';

  @override
  Future<NativeSensorCapabilities> getSensorCapabilities() async {
    capabilityProbes++;
    return capability;
  }

  @override
  Stream<LiveSensorEvent> liveSensorEvents({
    Duration freshness = const Duration(seconds: 5),
  }) => events.stream;

  @override
  Stream<LiveAccessoryInventory> liveAccessoryInventory() => Stream.value(
    const LiveAccessoryInventory(LiveAccessoryStatus.available, [
      (id: 'vario', name: 'SkyDrop'),
    ]),
  );

  @override
  Future<bool> startLiveAccessory(String id, int attemptId) async {
    attempts.add((id, attemptId));
    currentAttempt = attemptId;
    return true;
  }

  @override
  Future<void> stopLiveAccessory() async {
    currentAttempt = null;
  }

  @override
  Future<bool> audioVarioStart() async => true;

  @override
  Future<bool> audioVarioStop() async => true;

  @override
  Future<bool> audioVarioUpdateTone(AudioToneCommand command) async => true;

  @override
  Future<bool> audioVarioSetVolume(double volume) async => true;

  @override
  Future<bool> audioVarioSetMuted(bool isMuted) async => true;

  LiveSensorEvent event(
    String domain,
    String status, {
    Map<String, Object?> readings = const {},
    String? accessory,
  }) {
    final attemptId = accessory == null ? null : currentAttempt;
    return LiveSensorEvent.decode({
      'domain': domain,
      'source': accessory == null ? 'phone' : 'accessory',
      'status': status,
      'capturedAtNanos': now.inMicroseconds * 1000,
      'deviceId': ?accessory,
      'attemptId': ?attemptId,
      ...readings,
    }, Duration.zero)!;
  }

  void phoneBaro(double altitude, double climb, {required Duration at}) {
    now = at;
    events.add(
      event(
        'barometric',
        'sample',
        readings: {
          'pressureHpa': 950,
          'baroAltitudeMeters': altitude,
          'altitudeReference': 'standardPressure',
          'climbMps': climb,
        },
      ),
    );
  }

  void phoneFix(double latitude, {required Duration at}) {
    now = at;
    events.add(
      event(
        'gnss',
        'sample',
        readings: {
          'latitude': latitude,
          'longitude': 13.0,
          'gnssAltitudeMeters': 1550,
          'groundSpeedMps': 10.0,
          'courseDegrees': 90.0,
        },
      ),
    );
  }

  void interrupted() {
    for (final domain in ['gnss', 'barometric']) {
      events.add(event(domain, 'interrupted'));
    }
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'live_skydrop_connections': ['vario', ''],
    });
  });

  testWidgets(
    'combined live inputs reach consumers and recover across foreground and handover',
    (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final native = _FakeNative();
      final tracking = FlightTrackingService()..startManualRecording();
      final audio = AudioVarioService(
        engine: _FakeAudioEngine(),
        initialSettings: tracking.settings,
      );
      final tones = <double?>[];
      final toneSub = tracking.varioStream.listen(tones.add);
      addTearDown(() async {
        await toneSub.cancel();
        await native.events.close();
      });

      await tester.pumpWidget(
        BrandyFlyApp(
          native: native,
          screenManager: ScreenManagerService(),
          storageService: FlightStorageService(),
          replayService: FlightReplayService(),
          trackingService: tracking,
          audioVarioService: audio,
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byKey(const Key('flight_canvas')));
      final telemetry = context.read<TelemetryRepository>();
      final liner = find.byKey(const Key('sensor_alert_liner'));

      expect(liner, findsOneWidget);
      expect(telemetry.telemetry.value.altitude, isNull);
      expect(tracking.activeFlightPoints, isEmpty);
      expect(native.attempts, isNotEmpty);

      native.phoneBaro(1500, 2.0, at: const Duration(seconds: 1));
      await tester.pump();
      expect(telemetry.telemetry.value.altitude, 1500);
      expect(telemetry.telemetry.value.climb, 2.0);
      expect(telemetry.telemetry.value.speed, isNull);
      expect(liner, findsOneWidget);
      expect(tracking.activeFlightPoints, isEmpty);

      native.phoneFix(47.0, at: const Duration(seconds: 1));
      await tester.pump();
      expect(telemetry.telemetry.value.speed, 36.0);
      expect(telemetry.telemetry.value.pilotPosition, isNotNull);
      expect(telemetry.telemetry.value.thermal.timestamp, isNotNull);
      expect(tones.last, 2.0);
      expect(audio.currentTone.state, AudioVarioToneState.climb);
      expect(liner, findsNothing);
      expect(tracking.activeFlightPoints, hasLength(1));

      // Android reports loss of the foreground subscription as interrupted.
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      native.interrupted();
      final probesBeforeResume = native.capabilityProbes;
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
      expect(native.capabilityProbes, greaterThan(probesBeforeResume));
      expect(liner, findsOneWidget);
      expect(telemetry.telemetry.value.altitude, isNull);
      expect(telemetry.telemetry.value.speed, isNull);
      expect(telemetry.telemetry.value.pilotPosition, isNull);
      expect(tones.last, isNull);
      expect(tracking.activeFlightPoints, hasLength(1));
      native.phoneBaro(1510, 1.5, at: const Duration(seconds: 2));
      native.phoneFix(47.001, at: const Duration(seconds: 2));
      await tester.pump();
      expect(liner, findsNothing);
      expect(telemetry.telemetry.value.altitude, 1510);
      expect(telemetry.telemetry.value.rtlAltitudeMarginMeters, 10);
      expect(tracking.activeFlightPoints, hasLength(2));

      // An unknown-reference accessory replaces the altitude measurement.
      native.now = const Duration(seconds: 3);
      native.events.add(
        native.event(
          'barometric',
          'sample',
          accessory: 'vario',
          readings: {
            'baroAltitudeMeters': 1700,
            'climbMps': 2.5,
            'altitudeReference': 'unknown',
          },
        ),
      );
      await tester.pump();
      expect(telemetry.telemetry.value.altitude, 1700);
      expect(telemetry.telemetry.value.rtlAltitudeMarginMeters, isNull);
      expect(telemetry.telemetry.value.rtlRequiredGlide, isNull);
      expect(telemetry.telemetry.value.rtlDistanceMeters, isPositive);
      expect(tones.last, 2.5);
      expect(tracking.activeFlightPoints, hasLength(2));

      native.phoneBaro(1520, 1.0, at: const Duration(seconds: 4));
      native.events.add(
        native.event('barometric', 'interrupted', accessory: 'vario'),
      );
      native.phoneFix(47.002, at: const Duration(seconds: 4));
      await tester.pump();
      expect(telemetry.telemetry.value.altitude, 1520);
      expect(telemetry.telemetry.value.rtlAltitudeMarginMeters, 20);
      expect(tracking.activeFlightPoints, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );
}
