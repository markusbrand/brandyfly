// Manual native lifecycle probe: flutter run -d <device> -t
// integration_test/phone_sensor_probe.dart. Runs only in the plugin example.
import 'dart:async';

import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/material.dart';

void main() => runApp(const MaterialApp(home: _PhoneSensorProbe()));

class _PhoneSensorProbe extends StatefulWidget {
  const _PhoneSensorProbe();

  @override
  State<_PhoneSensorProbe> createState() => _PhoneSensorProbeState();
}

class _PhoneSensorProbeState extends State<_PhoneSensorProbe> {
  final _statuses = <LiveSensorDomain, LiveSensorStatus>{};
  late final StreamSubscription<LiveSensorEvent> _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = const BrandyflyNative().liveSensorEvents().listen((event) {
      if (event.source != LiveSensorSource.phone ||
          _statuses[event.domain] == event.status) {
        return;
      }
      debugPrint('PhoneSensorProbe ${event.domain.name}: ${event.status.name}');
      setState(() => _statuses[event.domain] = event.status);
    });
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Text(
        [
          for (final domain in LiveSensorDomain.values)
            '${domain.name}: ${_statuses[domain]?.name ?? 'unavailable'}',
        ].join('\n'),
      ),
    ),
  );
}
