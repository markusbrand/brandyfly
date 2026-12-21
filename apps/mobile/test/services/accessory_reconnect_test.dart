import 'package:brandyfly/services/telemetry/accessory_reconnect.dart';
import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _devices = LiveAccessoryInventory(LiveAccessoryStatus.available, [
  (id: 'p', name: 'Preferred'),
  (id: 'b', name: 'Older'),
  (id: 'a', name: 'Recent'),
  (id: 'unknown', name: 'Other paired'),
]);

class _Rig {
  _Rig(this.clock) {
    service = AccessoryReconnect(
      start: (id, attempt) async {
        calls.add((id, attempt));
        return true;
      },
      stop: () async {
        stopped++;
      },
      now: () => clock.elapsed,
      clearAccessory: () {
        cleared++;
      },
      save: (history) async {
        saved = history;
      },
    );
    service.updateInventory(_devices);
  }
  final FakeAsync clock;
  late final AccessoryReconnect service;
  final calls = <(String, int)>[];
  List<String> get order => calls.map((attempt) => attempt.$1).toList();
  int stopped = 0;
  int cleared = 0;
  AccessoryHistory? saved;

  bool event((String, int) attempt, {String status = 'sample', Duration? at}) =>
      service.accept(
        LiveSensorEvent.decode({
          'source': 'accessory',
          'domain': 'barometric',
          'status': status,
          'deviceId': attempt.$1,
          'attemptId': attempt.$2,
          'climbMps': 1.0,
          'capturedAtNanos': (at ?? clock.elapsed).inMicroseconds * 1000,
        }, Duration.zero)!,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('explicit preference and successful history are stored separately', () async {
    SharedPreferences.setMockInitialValues({});
    final empty = await LocalAccessoryHistory.load();
    expect(empty.preferred, isNull);
    expect(empty.recent, isEmpty);
    await LocalAccessoryHistory.save(const AccessoryHistory(preferred: 'p', recent: ['b', 'a']));
    final restored = await LocalAccessoryHistory.load();
    expect(restored.preferred, 'p');
    expect(restored.recent, ['b', 'a']);
  });

  test(
    'preferred first; bounded silent attempts; fallback retains preference',
    () {
      fakeAsync((clock) {
        final rig = _Rig(clock);
        rig.service.restore(
          const AccessoryHistory(preferred: 'p', recent: ['a', 'b']),
        );
        expect(rig.order, ['p']);
        expect(rig.service.connected, isNull);
        final obsolete = rig.calls.last;
        clock.elapse(const Duration(seconds: 8));
        expect(rig.order, ['p', 'a']);
        expect(rig.event(obsolete), isFalse);
        clock.elapse(const Duration(seconds: 8));
        expect(rig.order, ['p', 'a', 'b']);
        expect(rig.event(rig.calls.last), isTrue);
        expect(rig.saved!.preferred, 'p');
        expect(rig.saved!.recent, ['b', 'a']);
        expect(rig.service.connected, 'b');
        expect(rig.stopped, 2);
        clock.elapse(const Duration(seconds: 4));
        expect(rig.order.last, 'b');
        clock.elapse(const Duration(seconds: 1));
        expect(rig.order, ['p', 'a', 'b', 'p']);
        rig.service.dispose();
      });
    },
  );

  test('unknown devices are never attempted until explicitly selected', () {
    fakeAsync((clock) {
      final rig = _Rig(clock);
      rig.service.restore(const AccessoryHistory());
      clock.elapse(const Duration(minutes: 5));
      expect(rig.order, isEmpty);
      rig.service.select('unbonded');
      expect(rig.order, isEmpty);
      rig.service.select('unknown');
      expect(rig.order, ['unknown']);
      expect(rig.saved!.preferred, 'unknown');
      clock.elapse(const Duration(seconds: 23));
      expect(rig.order, ['unknown', 'unknown']);
      rig.service.dispose();
    });
  });

  test(
    'radio, permission or foreground interruption cancels without busy retries',
    () {
      fakeAsync((clock) {
        final rig = _Rig(clock);
        rig.service.restore(
          const AccessoryHistory(preferred: 'p', recent: ['a']),
        );
        final obsolete = rig.calls.last;
        for (final status in [
          LiveAccessoryStatus.disabled,
          LiveAccessoryStatus.permissionDenied,
          LiveAccessoryStatus.interrupted,
        ]) {
          rig.service.updateInventory(LiveAccessoryInventory(status));
          clock.elapse(const Duration(minutes: 5));
          expect(rig.order, ['p']);
          expect(rig.event(obsolete), isFalse);
        }
        rig.service.updateInventory(_devices);
        expect(rig.order, ['p', 'p']);
        final renewed = rig.calls.last;
        expect(rig.event(renewed, at: const Duration(seconds: 1)), isFalse);
        expect(rig.event(renewed), isTrue);
        expect(rig.event(renewed, status: 'interrupted'), isFalse);
        expect(rig.order, ['p', 'p', 'p']);
        expect(rig.service.connected, isNull);
        rig.service.dispose();
      });
    },
  );
}
