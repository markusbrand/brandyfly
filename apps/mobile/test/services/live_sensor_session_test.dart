import 'dart:async';

import 'package:brandyfly/services/telemetry/accessory_reconnect.dart';
import 'package:brandyfly/services/telemetry/live_sensor_session.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

LiveSensorEvent _event(
  Duration time, {
  String domain = 'barometric',
  bool accessory = false,
  String status = 'sample',
  Map<String, double> values = const {
    'pressureHpa': 950,
    'baroAltitudeMeters': 540,
    'climbMps': -1,
  },
}) => LiveSensorEvent.decode({
  'capturedAtNanos': time.inMicroseconds * 1000,
  'domain': domain,
  'source': accessory ? 'accessory' : 'phone',
  'status': status,
  if (accessory) ...{'deviceId': 'vario', 'attemptId': 1},
  ...values,
}, Duration.zero)!;

class _Native extends BrandyflyNative {
  _Native(this.clock);
  final FakeAsync clock;
  final inputs = StreamController<LiveSensorEvent>(sync: true);
  final inventory = StreamController<LiveAccessoryInventory>(sync: true);
  final attempts = <(String, int)>[];
  @override
  Duration get liveSensorNow => clock.elapsed;
  @override
  Stream<LiveSensorEvent> liveSensorEvents({
    Duration freshness = const Duration(seconds: 5),
  }) => inputs.stream;
  @override
  Stream<LiveAccessoryInventory> liveAccessoryInventory() => inventory.stream;
  @override
  Future<bool> startLiveAccessory(String id, int attemptId) async {
    attempts.add((id, attemptId));
    return true;
  }

  @override
  Future<void> stopLiveAccessory() async {}
}

void main() {
  test(
    'phone fix arrives while history and then accessory samples are pending',
    () {
      fakeAsync((clock) {
        final native = _Native(clock);
        final history = Completer<AccessoryHistory>();
        final session = LiveSensorSession(
          native: native,
          loadHistory: () => history.future,
        );
        native.inventory.add(
          const LiveAccessoryInventory(LiveAccessoryStatus.available, [
            (id: 'vario', name: 'SkyDrop'),
          ]),
        );
        final fix = _event(
          clock.elapsed,
          domain: 'gnss',
          values: {'latitude': 0, 'longitude': 0},
        );
        native.inputs.add(fix);
        expect(session.selected.value.fix, same(fix));
        expect(native.attempts, isEmpty);
        history.complete(const AccessoryHistory(preferred: 'vario'));
        clock.flushMicrotasks();
        expect(native.attempts, [('vario', 1)]);
        native.inputs.add(_event(clock.elapsed));
        expect(
          session.selected.value.barometer?.source,
          LiveSensorSource.phone,
        );
        native.inputs.add(
          _event(clock.elapsed, accessory: true, values: {'climbMps': 1.5}),
        );
        expect(session.selected.value.fix, same(fix));
        expect(session.selected.value.barometer?.climbMps, 1.5);
        expect(session.selected.value.barometer?.pressureHpa, isNull);
        expect(session.selected.value.barometer?.baroAltitudeMeters, isNull);
        native.inputs.add(
          _event(clock.elapsed, accessory: true, status: 'interrupted'),
        );
        expect(session.selected.value.barometer?.climbMps, -1);
        expect(session.selected.value.barometer?.baroAltitudeMeters, 540);
        session.dispose();
        unawaited(native.inputs.close());
        unawaited(native.inventory.close());
      });
    },
  );

  test(
    'independent expiry, stale/out-of-order inputs, invalidation and full loss',
    () {
      fakeAsync((clock) {
        final selector = LiveSensorSelector(() => clock.elapsed);
        selector.accept(
          _event(
            clock.elapsed,
            domain: 'gnss',
            values: {'latitude': 1, 'longitude': 2},
          ),
        );
        clock.elapse(const Duration(seconds: 2));
        selector.accept(
          _event(clock.elapsed, accessory: true, values: {'climbMps': 2}),
        );
        clock.elapse(const Duration(seconds: 2));
        final phone = _event(clock.elapsed);
        selector.accept(phone);
        selector.accept(_event(Duration.zero, status: 'invalid'));
        expect(selector.value.barometer?.source, LiveSensorSource.accessory);
        clock.elapse(const Duration(seconds: 1));
        expect(selector.value.fix, isNull);
        expect(selector.value.gnssStatus, LiveSensorStatus.stale);
        selector.accept(
          _event(
            Duration.zero,
            domain: 'gnss',
            values: {'latitude': 1, 'longitude': 2},
          ),
        );
        expect(selector.value.fix, isNull);
        clock.elapse(const Duration(seconds: 1));
        selector.accept(
          _event(clock.elapsed, accessory: true, status: 'invalid'),
        );
        expect(selector.value.barometer, same(phone));
        clock.elapse(const Duration(seconds: 3));
        expect(selector.value.barometer, isNull);
        expect(selector.value.barometerStatus, LiveSensorStatus.stale);
        selector.dispose();
      });
    },
  );
}
