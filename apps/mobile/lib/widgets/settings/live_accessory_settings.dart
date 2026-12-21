import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/material.dart';

import '../../services/telemetry/live_sensor_session.dart';

class LiveAccessorySettings extends StatelessWidget {
  const LiveAccessorySettings({super.key, required this.session});
  final LiveSensorSession session;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.bluetooth),
    title: const Text('Flight instruments'),
    subtitle: const Text('Phone sensors and external vario'),
    onTap: () => showDialog<void>(
      context: context,
      builder: (context) => AnimatedBuilder(
        animation: session.reconnect,
        builder: (context, _) {
          final reconnect = session.reconnect;
          final inventory = reconnect.inventory;
          final text = switch (inventory.status) {
            LiveAccessoryStatus.unsupported =>
              'SkyDrop 1 is not supported on this platform.',
            LiveAccessoryStatus.permissionDenied =>
              'Allow Nearby devices to see paired varios.',
            LiveAccessoryStatus.disabled => 'Bluetooth is turned off.',
            LiveAccessoryStatus.interrupted =>
              'Bluetooth is unavailable right now.',
            LiveAccessoryStatus.available =>
              inventory.devices.isEmpty
                  ? 'Pair your SkyDrop 1 in Bluetooth settings, then return here to select it.'
                  : 'Select a paired SkyDrop 1. This experimental connection does not replace unavailable phone readings unless the vario sends usable data.',
          };
          return AlertDialog(
            title: const Text('External vario'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text),
                for (final device in inventory.devices)
                  ListTile(
                    title: Text(device.name),
                    subtitle: Text(
                      [
                        if (reconnect.preferred == device.id) 'Preferred',
                        if (reconnect.connected == device.id) 'Receiving data',
                        if (reconnect.connecting == device.id)
                          'Waiting for data',
                      ].join(' · '),
                    ),
                    onTap: () => reconnect.select(device.id),
                  ),
                if (inventory.status ==
                    LiveAccessoryStatus.permissionDenied) ...[
                  TextButton(
                    onPressed: session.native.requestLiveAccessoryAccess,
                    child: const Text('Allow Nearby devices'),
                  ),
                  TextButton(
                    onPressed: () => session.native.openSensorSettings(),
                    child: const Text('App permissions'),
                  ),
                ],
                if (inventory.status == LiveAccessoryStatus.available ||
                    inventory.status == LiveAccessoryStatus.disabled)
                  TextButton(
                    onPressed: () =>
                        session.native.openSensorSettings(target: 'bluetooth'),
                    child: const Text('Bluetooth settings'),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    ),
  );
}
