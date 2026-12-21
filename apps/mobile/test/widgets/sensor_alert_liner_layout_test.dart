import 'dart:async';

import 'package:brandyfly/data/repositories/telemetry_repository.dart';
import 'package:brandyfly/domain/models/sensor_readiness.dart';
import 'package:brandyfly/main.dart';
import 'package:brandyfly/services/airspace_service.dart';
import 'package:brandyfly/services/sensor_readiness_service.dart';
import 'package:brandyfly/services/flight_replay_service.dart';
import 'package:brandyfly/services/telemetry/live_sensor_session.dart';
import 'package:brandyfly/widgets/flight/airspace_warning_banner_hud.dart';
import 'package:brandyfly/widgets/flight/sensor_alert_liner.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

LiveSensorEvent _event(
  Duration now,
  String domain,
  String status, {
  bool accessory = false,
  Map<String, Object> values = const {},
}) => LiveSensorEvent.decode({
  'domain': domain,
  'source': accessory ? 'accessory' : 'phone',
  if (accessory) ...{'deviceId': 'test-vario', 'attemptId': 1},
  'status': status,
  'capturedAtNanos': now.inMicroseconds * 1000,
  ...values,
}, Duration.zero)!;

class _FakeNativeNoBaro extends BrandyflyNative {
  final events = StreamController<LiveSensorEvent>.broadcast(sync: true);
  final settingsTargets = <String>[];
  Duration now = Duration.zero;

  @override
  Duration get liveSensorNow => now;

  @override
  Stream<LiveSensorEvent> liveSensorEvents({
    Duration freshness = const Duration(seconds: 5),
  }) => events.stream;

  @override
  Future<bool> openSensorSettings({String target = 'app'}) async {
    settingsTargets.add(target);
    return true;
  }

  @override
  Future<String?> getPlatformVersion() async => 'Android 14';

  @override
  Future<NativeSensorCapabilities> getSensorCapabilities() async =>
      const NativeSensorCapabilities(
        hasBarometer: false,
        hasGps: true,
        locationEnabled: true,
        locationPermissionGranted: true,
        bluetoothAvailable: true,
      );
}

void main() {
  const viewports = [
    Size(390, 844), // Portrait phone
    Size(844, 390), // Landscape phone
    Size(1280, 800), // Tablet
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SensorAlertLiner Layout & Stacking Tests', () {
    for (final viewport in viewports) {
      testWidgets(
        'renders without overflow or overlap on ${viewport.width.toInt()}x${viewport.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final native = _FakeNativeNoBaro();
          addTearDown(native.events.close);
          await tester.pumpWidget(
            BrandyFlyApp(
              native: native,
            ),
          );

          await tester.pump();
          await tester.pump();
          await tester.pump();

          final linerFinder = find.byKey(const Key('sensor_alert_liner'));
          expect(linerFinder, findsOneWidget);
          expect(find.textContaining('No barometer'), findsOneWidget);
          expect(find.textContaining('Waiting for GPS fix'), findsOneWidget);

          final grabHandleFinder = find.byKey(const Key('top_nav_grab_handle'));
          expect(grabHandleFinder, findsOneWidget);

          final linerRect = tester.getRect(linerFinder);
          final grabRect = tester.getRect(grabHandleFinder);
          expect(linerRect.bottom, lessThanOrEqualTo(grabRect.top + 0.01));

          // Settings quick action on the liner remains tappable and opens Settings
          final settingsBtn = find.byKey(
            const Key('sensor_alert_liner_settings_btn'),
          );
          expect(settingsBtn, findsOneWidget);
          await tester.tap(settingsBtn);
          await tester.pumpAndSettle();
          expect(find.text('Application Settings'), findsOneWidget);
          // Liner stays visible even on Settings until sensors are ready
          expect(linerFinder, findsOneWidget);
        },
      );
    }

    testWidgets(
      'stacks cleanly above AirspaceWarningBannerHUD without overlap',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(390, 844),
                padding: EdgeInsets.only(top: 24),
              ),
              child: Builder(
                builder: (context) => Column(
                  children: [
                    const SensorAlertLiner(
                      state: SensorReadinessState(
                        barometerStatus: SensorDomainStatus.hardwareMissing,
                        gpsStatus: SensorDomainStatus.waitingForFix,
                      ),
                    ),
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: const Scaffold(
                          body: Stack(
                            children: [
                              Positioned(
                                top: 8,
                                left: 16,
                                right: 16,
                                child: AirspaceWarningBannerHUD(
                                  proximity: AirspaceProximityState(
                                    alertLevel: AirspaceAlertLevel.warning,
                                    airspaceName: 'INNSBRUCK CTR',
                                    airspaceClass: 'CTR',
                                    horizontalSeparationM: 250,
                                    verticalSeparationM: 40,
                                    total3dDistanceM: 253,
                                    isInsideHorizontal: false,
                                    isInsideVertical: false,
                                    floorMslM: 600,
                                    ceilingMslM: 2000,
                                    forwardIntersectionDistanceM: 800,
                                    forwardIntersectionTimeS: 60,
                                    willPenetrateGlideSlope: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        final linerRect = tester.getRect(
          find.byKey(const Key('sensor_alert_liner')),
        );
        final airspaceRect = tester.getRect(
          find.byType(AirspaceWarningBannerHUD),
        );
        expect(linerRect.bottom, lessThanOrEqualTo(airspaceRect.top));
      },
    );

    testWidgets('a fresh phone fallback keeps the liner hidden', (
      tester,
    ) async {
      var time = Duration.zero;
      final selected = LiveSensorSelector(() => time);
      final replay = FlightReplayService();
      final repository = TelemetryRepository(replayService: replay)
        ..attachLiveSensors(selected, time);
      final readiness = SensorReadinessService(
        telemetryRepository: repository,
        selectedSensors: selected,
      );
      addTearDown(() {
        readiness.dispose();
        repository.dispose();
        selected.dispose();
        replay.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: AnimatedBuilder(
            animation: readiness,
            builder: (_, _) => SensorAlertLiner(state: readiness.state),
          ),
        ),
      );
      final liner = find.byKey(const Key('sensor_alert_liner'));
      selected.accept(
        _event(time, 'gnss', 'sample', values: {'latitude': 1, 'longitude': 2}),
      );
      await tester.pump();
      expect(liner, findsOneWidget);
      selected.accept(
        _event(
          time,
          'barometric',
          'sample',
          accessory: true,
          values: {'climbMps': 2},
        ),
      );
      selected.accept(
        _event(time, 'barometric', 'sample', values: {'climbMps': 1}),
      );
      await tester.pump();
      expect(liner, findsNothing);
      expect(repository.telemetry.value.climb, 2);
      expect(repository.telemetry.value.altitude, isNull);
      selected.clearAccessory();
      await tester.pump();
      expect(liner, findsNothing);
      expect(repository.telemetry.value.climb, 1);
      time += const Duration(seconds: 5);
      await tester.pump(const Duration(seconds: 5));
      expect(liner, findsOneWidget);
      expect(find.textContaining('Barometer signal stale'), findsOneWidget);
      expect(repository.telemetry.value.climb, isNull);
    });

    testWidgets(
      'native statuses drive the liner and open the correct system settings',
      (tester) async {
        final native = _FakeNativeNoBaro();
        addTearDown(native.events.close);
        await tester.pumpWidget(
          BrandyFlyApp(
            native: native,
          ),
        );

        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(find.byKey(const Key('sensor_alert_liner')), findsOneWidget);

        final settings = find.byKey(
          const Key('sensor_alert_liner_settings_btn'),
        );
        native.events.add(_event(native.now, 'gnss', 'permissionDenied'));
        native.events.add(
          _event(native.now, 'barometric', 'sample', values: {'climbMps': 1.4}),
        );
        await tester.pump();
        expect(find.textContaining('GPS permission required'), findsOneWidget);
        expect(find.textContaining('No barometer'), findsNothing);
        await tester.tap(settings);
        expect(native.settingsTargets, ['app']);

        native.events.add(_event(native.now, 'gnss', 'disabled'));
        await tester.pump();
        expect(find.textContaining('GPS disabled'), findsOneWidget);
        await tester.tap(settings);
        expect(native.settingsTargets, ['app', 'location']);

        native.events.add(
          _event(
            native.now,
            'gnss',
            'sample',
            values: {'latitude': 0, 'longitude': 0},
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('sensor_alert_liner')), findsNothing);

        native.now += const Duration(seconds: 3);
        await tester.pump(const Duration(seconds: 3));
        native.events.add(
          _event(native.now, 'barometric', 'sample', values: {'climbMps': 1.5}),
        );
        await tester.pump();
        native.now += const Duration(seconds: 2);
        await tester.pump(const Duration(seconds: 2));
        expect(find.textContaining('GPS signal stale'), findsOneWidget);
        expect(find.textContaining('Barometer signal stale'), findsNothing);
      },
    );
  });
}
