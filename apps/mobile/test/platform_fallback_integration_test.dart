import 'package:brandyfly/data/repositories/telemetry_repository.dart';
import 'package:brandyfly/main.dart';
import 'package:brandyfly/services/airspace_service.dart';
import 'package:brandyfly/services/flight_replay_service.dart';
import 'package:brandyfly/services/flight_storage_service.dart';
import 'package:brandyfly/services/flight_tracking_service.dart';
import 'package:brandyfly/services/screen_manager_service.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeMissingPluginNative extends BrandyflyNative {
  @override
  Future<String?> getPlatformVersion() async => throw MissingPluginException();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('without native plugins, startup is live and recorded replay is explicit', (tester) async {
    final storage = FlightStorageService();
    final screens = ScreenManagerService();
    final replay = FlightReplayService();
    final tracking = FlightTrackingService()..startManualRecording();
    await tester.runAsync(() async {
      final asset = await rootBundle.loadString(FlightStorageService.sampleFlightAssetPath);
      await storage.initializeSampleFlight(assetIgcContent: asset);
    });

    await tester.pumpWidget(BrandyFlyApp(
      native: FakeMissingPluginNative(),
      screenManager: screens,
      storageService: storage,
      replayService: replay,
      trackingService: tracking,
    ));
    await tester.pumpAndSettle();
    final liner = find.byKey(const Key('sensor_alert_liner'));
    final hud = find.byKey(const Key('replay_control_overlay_card'));
    final ctx = tester.element(find.byKey(const Key('flight_canvas')));
    final telemetry = ctx.read<TelemetryRepository>().telemetry;
    final airspace = ctx.read<AirspaceService>();
    expect(find.textContaining('Running on: Platform Fallback'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(liner, findsOneWidget);
    expect(hud, findsNothing);
    expect(replay.flight, isNull);
    expect(telemetry.value.altitude, isNull);
    expect(telemetry.value.speed, isNull);
    expect(telemetry.value.climb, isNull);
    expect(telemetry.value.pilotPosition, isNull);
    expect(telemetry.value.history, isEmpty);
    expect(airspace.loadedAirspaces, isEmpty);
    expect(airspace.activeAlertLevel, AirspaceAlertLevel.unavailable);

    screens.toggleFlightsScreen(true);
    await tester.pumpAndSettle();
    expect(find.textContaining('Krippenstein'), findsWidgets);
    final launch = find.text('Replay Flight').first;
    await tester.ensureVisible(launch);
    await tester.tap(launch);
    await tester.pump();
    expect(hud, findsOneWidget);
    expect(liner, findsNothing);
    expect(telemetry.value.isReplay, isTrue);
    expect(telemetry.value.altitude, replay.currentPoint!.altitude);
    await tester.pump(const Duration(seconds: 3));
    expect(replay.currentIndex, greaterThan(0));
    expect(telemetry.value.pilotPosition?.latitude, replay.currentPoint!.latitude);
    expect(telemetry.value.altitude, replay.currentPoint!.altitude);

    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    final paused = replay.currentIndex;
    await tester.pump(const Duration(seconds: 6));
    expect(replay.currentIndex, paused);
    expect(liner, findsNothing);
    await tester.tap(find.byTooltip('Close Replay'));
    await tester.pump();
    expect(hud, findsNothing);
    expect(liner, findsOneWidget);
    expect(telemetry.value.altitude, isNull);
    expect(telemetry.value.pilotPosition, isNull);
    expect(tracking.activeFlightPoints, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
