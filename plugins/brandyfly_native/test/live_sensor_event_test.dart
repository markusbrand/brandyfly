import 'dart:async';

import 'package:brandyfly_native/brandyfly_native_method_channel.dart';
import 'package:brandyfly_native/live_sensor_event.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _fix = <String, Object>{
  'domain': 'gnss',
  'source': 'phone',
  'status': 'sample',
  'capturedAtNanos': 10000000000,
  'latitude': 0,
  'longitude': 0,
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const offset = Duration(seconds: -8);

  test('a valid zero position does not imply speed, course or altitude', () {
    final event = LiveSensorEvent.decode(_fix, offset)!;
    expect(event.latitude, 0);
    expect(event.longitude, 0);
    expect(event.groundSpeedMps, isNull);
    expect(event.courseDegrees, isNull);
    expect(event.gnssAltitudeMeters, isNull);
  });

  test('missing required fields and malformed values are rejected', () {
    for (final (key, value) in <(String, Object?)>[
      ('domain', null),
      ('source', 'unknown'),
      ('source', 'accessory'), // missing identity/attempt
      ('status', null),
      ('capturedAtNanos', 10.1),
      ('latitude', null),
      ('latitude', 91),
      ('longitude', double.nan),
      ('longitude', '0'),
      ('groundSpeedMps', -1),
      ('gnssAltitudeMeters', double.infinity),
    ]) {
      expect(
        LiveSensorEvent.decode({..._fix, key: value}, offset),
        isNull,
        reason: '$key=$value',
      );
    }
  });

  test('climb-only accessory readings and explicit unavailable statuses', () {
    final payload = {
      'domain': 'barometric',
      'source': 'accessory',
      'deviceId': 'accessory',
      'attemptId': 2,
      'status': 'sample',
      'capturedAtNanos': 10000000000,
    };
    expect(LiveSensorEvent.decode(payload, offset), isNull);
    final climb = LiveSensorEvent.decode({...payload, 'climbMps': -1}, offset)!;
    expect(climb.climbMps, -1);
    expect(climb.pressureHpa, isNull);
    expect(climb.baroAltitudeMeters, isNull);
    expect(climb.latitude, isNull);
    expect(climb.attemptId, 2);
    final status = LiveSensorEvent.decode({
      ...payload,
      'status': 'interrupted',
    }, offset)!;
    expect(status.isSample, isFalse);
    expect(status.status, LiveSensorStatus.interrupted);
  });

  test('freshness uses monotonic capture time, not other domain events', () {
    final event = LiveSensorEvent.decode(_fix, offset)!;
    const limit = Duration(seconds: 5);
    expect(event.isFreshAt(const Duration(seconds: 1), limit), isFalse);
    expect(event.isFreshAt(const Duration(seconds: 6), limit), isTrue);
    expect(event.isFreshAt(const Duration(seconds: 7), limit), isFalse);
  });

  test(
    'bridge ignores stale and malformed events and delivers fresh samples',
    () async {
      final bridge = MethodChannelBrandyflyNative();
      final messenger = binding.defaultBinaryMessenger;
      const channel = MethodChannel('brandyfly_native/live_sensors');
      final listening = Completer<void>();
      messenger.setMockMethodCallHandler(bridge.methodChannel, (call) async {
        expect(call.method, 'getLiveSensorClockNanos');
        return 10000000000;
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'listen') listening.complete();
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(bridge.methodChannel, null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      final first = bridge
          .liveSensorEvents(freshness: const Duration(seconds: 5))
          .first;
      await listening.future;
      for (final payload in [
        {..._fix, 'capturedAtNanos': 4000000000, 'latitude': 40},
        {..._fix, 'longitude': false, 'latitude': 50},
        _fix,
      ]) {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeSuccessEnvelope(payload),
          (_) {},
        );
      }
      expect((await first).latitude, 0);
    },
  );

  test(
    'unsupported SkyDrop platform cannot establish a live connection',
    () async {
      final bridge = MethodChannelBrandyflyNative();
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(bridge.methodChannel, (call) async {
        switch (call.method) {
          case 'supportsLiveAccessories':
          case 'startLiveAccessory':
            return false;
          default:
            throw MissingPluginException();
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(bridge.methodChannel, null),
      );
      expect(
        (await bridge.liveAccessoryInventory().single).status.name,
        'unsupported',
      );
      expect(await bridge.startLiveAccessory('accessory', 1), isFalse);
    },
  );

  test('unsupported target ends the stream without a plugin error', () async {
    expect(
      await MethodChannelBrandyflyNative()
          .liveSensorEvents(freshness: const Duration(seconds: 5))
          .toList(),
      isEmpty,
    );
  });
}
