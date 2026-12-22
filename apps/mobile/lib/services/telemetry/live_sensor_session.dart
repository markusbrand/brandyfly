import 'dart:async';

import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/foundation.dart';

import 'accessory_reconnect.dart';

/// The selected data shared by every live consumer. The original domain event
/// remains identifiable so an update from another domain is not a new sample.
class SelectedLiveSensors {
  const SelectedLiveSensors({
    this.fix,
    this.barometer,
    this.gnssStatus = LiveSensorStatus.waiting,
    this.barometerStatus = LiveSensorStatus.waiting,
    this.gnssReported = false,
    this.barometerReported = false,
  });

  final LiveSensorEvent? fix;
  final LiveSensorEvent? barometer;
  final LiveSensorStatus gnssStatus;
  final LiveSensorStatus barometerStatus;
  final bool gnssReported;
  final bool barometerReported;
}

class LiveSensorSelector extends ValueNotifier<SelectedLiveSensors> {
  LiveSensorSelector(this.now, {this.freshness = const Duration(seconds: 5)})
    : super(const SelectedLiveSensors());

  final Duration Function() now;
  final Duration freshness;
  final _phone = <LiveSensorDomain, LiveSensorEvent>{};
  final _accessory = <LiveSensorDomain, LiveSensorEvent>{};
  final _interruptedAccessory = <LiveSensorDomain>{};
  Timer? _timer;

  void accept(LiveSensorEvent event) {
    if (!event.isFreshAt(now(), freshness)) return;
    final slot = event.source == LiveSensorSource.phone ? _phone : _accessory;
    final previous = slot[event.domain];
    if (previous != null && event.capturedAt < previous.capturedAt) return;
    slot[event.domain] = event;
    if (event.isSample) _interruptedAccessory.remove(event.domain);
    _publish();
  }

  void clearAccessory() {
    _interruptedAccessory.addAll(_accessory.keys);
    _accessory.clear();
    _publish();
  }

  void phoneUnavailable(LiveSensorStatus status) {
    _phone.clear();
    _publish(defaultStatus: status);
  }

  LiveSensorStatus _defaultStatus = LiveSensorStatus.waiting;

  void _publish({LiveSensorStatus? defaultStatus}) {
    if (defaultStatus != null) _defaultStatus = defaultStatus;
    final time = now();
    Duration? next;
    LiveSensorEvent? fresh(LiveSensorEvent? e) {
      if (e == null || !e.isSample || !e.isFreshAt(time, freshness)) {
        return null;
      }
      final expiry = e.capturedAt + freshness;
      if (next == null || expiry < next!) next = expiry;
      return e;
    }

    LiveSensorEvent? choose(LiveSensorDomain domain) {
      final accessory = fresh(_accessory[domain]);
      final phone = fresh(_phone[domain]);
      return accessory ?? phone;
    }

    LiveSensorStatus reason(
      LiveSensorDomain domain,
      LiveSensorEvent? selected,
    ) {
      if (selected != null) return LiveSensorStatus.sample;
      final status = _phone[domain]?.status ?? _defaultStatus;
      if (status == LiveSensorStatus.sample) return LiveSensorStatus.stale;
      if (status == LiveSensorStatus.waiting) {
        if (_accessory[domain]?.isSample == true) return LiveSensorStatus.stale;
        if (_interruptedAccessory.contains(domain)) {
          return LiveSensorStatus.interrupted;
        }
      }
      return status;
    }

    final fix = choose(LiveSensorDomain.gnss);
    final baro = choose(LiveSensorDomain.barometric);
    final gpsStatus = reason(LiveSensorDomain.gnss, fix);
    final baroStatus = reason(LiveSensorDomain.barometric, baro);
    final gnssReported = _phone.containsKey(LiveSensorDomain.gnss);
    final barometerReported = _phone.containsKey(LiveSensorDomain.barometric);
    if (!identical(value.fix, fix) ||
        !identical(value.barometer, baro) ||
        value.gnssStatus != gpsStatus ||
        value.barometerStatus != baroStatus ||
        value.gnssReported != gnssReported ||
        value.barometerReported != barometerReported) {
      value = SelectedLiveSensors(
        fix: fix,
        barometer: baro,
        gnssStatus: gpsStatus,
        barometerStatus: baroStatus,
        gnssReported: gnssReported,
        barometerReported: barometerReported,
      );
    }
    _timer?.cancel();
    if (next != null) _timer = Timer(next! - time, _publish);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Single owner of native subscriptions. Phone acquisition is subscribed
/// immediately, before reading device history or listening for Bluetooth.
class LiveSensorSession {
  LiveSensorSession({
    this.native = const BrandyflyNative(),
    this.freshness = const Duration(seconds: 5),
    Future<AccessoryHistory> Function() loadHistory =
        LocalAccessoryHistory.load,
  }) {
    selected = LiveSensorSelector(
      () => native.liveSensorNow,
      freshness: freshness,
    );
    reconnect = AccessoryReconnect(
      start: native.startLiveAccessory,
      stop: native.stopLiveAccessory,
      now: () => native.liveSensorNow,
      clearAccessory: selected.clearAccessory,
      freshness: freshness,
    );
    _sensorSub = native
        .liveSensorEvents(freshness: freshness)
        .listen(
          (event) {
            if (_disposed) return;
            if (event.source == LiveSensorSource.phone ||
                reconnect.accept(event)) {
              selected.accept(event);
            }
          },
          onError: (Object _) {
            if (!_disposed) {
              selected.phoneUnavailable(LiveSensorStatus.interrupted);
            }
          },
          onDone: () {
            if (!_disposed) {
              selected.phoneUnavailable(LiveSensorStatus.unsupported);
              reconnect.updateInventory(
                const LiveAccessoryInventory(LiveAccessoryStatus.interrupted),
              );
            }
          },
        );
    _inventorySub = native.liveAccessoryInventory().listen(
      reconnect.updateInventory,
      onError: (Object _) => reconnect.updateInventory(
        const LiveAccessoryInventory(LiveAccessoryStatus.interrupted),
      ),
    );
    unawaited(
      Future.sync(loadHistory).then(
        reconnect.restore,
        onError: (Object _) {
          reconnect.restore(const AccessoryHistory());
        },
      ),
    );
  }

  final BrandyflyNative native;
  final Duration freshness;
  late final LiveSensorSelector selected;
  late final AccessoryReconnect reconnect;
  late final StreamSubscription<LiveSensorEvent> _sensorSub;
  late final StreamSubscription<LiveAccessoryInventory> _inventorySub;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
    unawaited(_sensorSub.cancel());
    unawaited(_inventorySub.cancel());
    reconnect.dispose();
    selected.dispose();
  }
}
