import 'dart:async';

import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AccessoryHistory {
  const AccessoryHistory({this.preferred, this.recent = const []});
  final String? preferred;
  final List<String> recent;
}

class LocalAccessoryHistory {
  static const _key = 'live_skydrop_connections';

  static Future<AccessoryHistory> load() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getStringList(_key);
    if (stored == null || stored.isEmpty) return const AccessoryHistory();
    return AccessoryHistory(
      preferred: stored.first.isEmpty ? null : stored.first,
      recent: stored.skip(1).where((id) => id.isNotEmpty).toList(),
    );
  }

  static Future<void> save(AccessoryHistory value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, [value.preferred ?? '', ...value.recent]);
  }
}

/// One cancellable attempt at a time. Only fresh samples (never bonding or a
/// socket acknowledgment) establish success. The caller owns the sensor stream
/// and can keep consuming phone samples even while this state machine waits.
class AccessoryReconnect extends ChangeNotifier {
  AccessoryReconnect({
    required this.start,
    required this.stop,
    required this.now,
    required this.clearAccessory,
    this.save = LocalAccessoryHistory.save,
    this.freshness = const Duration(seconds: 5),
    this.attemptTimeout = const Duration(seconds: 8),
    this.backoff = const Duration(seconds: 15),
  });

  final Future<bool> Function(String id, int attemptId) start;
  final Future<void> Function() stop;
  final Duration Function() now;
  final VoidCallback clearAccessory;
  final Future<void> Function(AccessoryHistory) save;
  final Duration freshness;
  final Duration attemptTimeout;
  final Duration backoff;

  LiveAccessoryInventory _inventory = const LiveAccessoryInventory(
    LiveAccessoryStatus.interrupted,
  );
  LiveAccessoryInventory get inventory => _inventory;
  AccessoryHistory? _history;
  String? get preferred => _history?.preferred;
  String? _current;
  String? get connected => _usable.isEmpty ? null : _current;
  String? get connecting => _usable.isEmpty ? _current : null;
  int _generation = 0;
  final _tried = <String>{};
  final _usable = <LiveSensorDomain, Duration>{};
  Timer? _timer;
  bool _disposed = false;

  void restore(AccessoryHistory history) {
    if (_disposed || _history != null) return;
    _history = history;
    _advance();
  }

  void updateInventory(LiveAccessoryInventory value) {
    if (_disposed) return;
    final old = _inventory;
    if (old.status == value.status && listEquals(old.devices, value.devices)) {
      return;
    }
    _inventory = value;
    if (value.status != LiveAccessoryStatus.available ||
        (_current != null && !value.devices.any((d) => d.id == _current))) {
      _cancel();
      _tried.clear();
    } else if (_current == null && !listEquals(old.devices, value.devices)) {
      _timer?.cancel();
      _timer = null;
      _tried.clear();
    }
    _advance();
  }

  void select(String id) {
    if (_disposed ||
        _inventory.status != LiveAccessoryStatus.available ||
        !_inventory.devices.any((device) => device.id == id)) {
      return;
    }
    final value = AccessoryHistory(
      preferred: id,
      recent: _history?.recent ?? const [],
    );
    _history = value;
    _persist(value);
    if (_current == id) {
      notifyListeners();
      return;
    }
    _cancel();
    _tried.clear();
    _advance();
  }

  /// Returns true if this event belongs to the current attempt and can be
  /// offered to arbitration. A late callback from an old socket cannot win.
  bool accept(LiveSensorEvent event) {
    if (_disposed ||
        _current == null ||
        event.source != LiveSensorSource.accessory ||
        event.deviceId != _current ||
        event.attemptId != _generation ||
        !event.isFreshAt(now(), freshness)) {
      return false;
    }
    if (!event.isSample) {
      if (event.status == LiveSensorStatus.interrupted) {
        final wasWorking = _usable.isNotEmpty;
        _cancel();
        if (wasWorking) _tried.clear();
        _advance();
        return false;
      }
      if (_usable.remove(event.domain) != null) _scheduleExpiry();
      return _current != null;
    }
    final expiry = event.capturedAt + freshness;
    final previous = _usable[event.domain];
    if (previous != null && expiry <= previous) return false;
    final newConnection = _usable.isEmpty;
    _usable[event.domain] = expiry;
    if (newConnection) {
      final value = AccessoryHistory(
        preferred: preferred,
        recent: [
          _current!,
          ..._history!.recent.where((id) => id != _current),
        ].take(24).toList(),
      );
      _history = value;
      _persist(value);
      notifyListeners();
    }
    _scheduleExpiry();
    return true;
  }

  void _scheduleExpiry() {
    _timer?.cancel();
    final remaining = _usable.values.reduceOrNull((a, b) => a > b ? a : b);
    if (remaining == null || remaining <= now()) {
      _cancel();
      _tried.clear();
      _advance();
      return;
    }
    // Reconnect only when *all* accessory domains have stopped. The selector
    // expires each independently, so a working domain is never interrupted.
    _timer = Timer(remaining - now(), _scheduleExpiry);
  }

  void _advance() {
    if (_disposed) return;
    if (_current == null &&
        _timer == null &&
        _history != null &&
        _inventory.status == LiveAccessoryStatus.available) {
      final devices = _inventory.devices.map((d) => d.id).toSet();
      final eligible = {
        ?preferred,
        ..._history!.recent,
      }.where(devices.contains).toList();
      final next = eligible.where((id) => !_tried.contains(id)).firstOrNull;
      if (next != null) {
        _tried.add(next);
        _current = next;
        final attempt = ++_generation;
        _timer = Timer(attemptTimeout, () => _fail(attempt));
        unawaited(_open(next, attempt));
      } else if (eligible.isNotEmpty) {
        _timer = Timer(backoff, () {
          _timer = null;
          _tried.clear();
          _advance();
        });
      }
    }
    notifyListeners();
  }

  Future<void> _open(String id, int attempt) async {
    try {
      if (!await start(id, attempt)) _fail(attempt);
    } catch (_) {
      _fail(attempt);
    }
  }

  void _fail(int attempt) {
    if (_disposed ||
        attempt != _generation ||
        _current == null ||
        _usable.isNotEmpty) {
      return;
    }
    _cancel();
    _advance();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    if (_current == null) return;
    _generation++;
    _current = null;
    _usable.clear();
    clearAccessory();
    // Command order is stop -> next start on the same platform channel. Do
    // not block the phone pipeline on a platform acknowledgment.
    unawaited(Future.sync(stop).catchError((Object _) {}));
  }

  void _persist(AccessoryHistory history) {
    unawaited(Future.sync(() => save(history)).catchError((Object _) {}));
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    super.dispose();
  }
}

extension<T> on Iterable<T> {
  T? reduceOrNull(T Function(T, T) combine) {
    final it = iterator;
    if (!it.moveNext()) return null;
    var result = it.current;
    while (it.moveNext()) {
      result = combine(result, it.current);
    }
    return result;
  }
}
