import 'package:brandyfly/main.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeBrandyflyNative extends BrandyflyNative {
  @override
  Future<String?> getPlatformVersion() async => 'TestOS 1.0';
}

class FakeBrandyflyNativeError extends BrandyflyNative {
  @override
  Future<String?> getPlatformVersion() async => throw PlatformException(
    code: 'TEST_ERROR',
    message: 'Simulated platform bootstrap error',
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('renders the live application shell', (tester) async {
    await tester.pumpWidget(BrandyFlyApp(native: FakeBrandyflyNative()));
    await tester.pumpAndSettle();
    expect(find.text('BrandyFly'), findsOneWidget);
    expect(find.textContaining('Running on:'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.byKey(const Key('sensor_alert_liner')), findsOneWidget);
    expect(find.byKey(const Key('replay_control_overlay_card')), findsNothing);
  });

  testWidgets('renders startup error view on platform exception', (tester) async {
    await tester.pumpWidget(BrandyFlyApp(native: FakeBrandyflyNativeError()));
    await tester.pumpAndSettle();
    expect(find.text('Simulated platform bootstrap error'), findsOneWidget);
  });
}
