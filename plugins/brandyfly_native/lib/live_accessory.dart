enum LiveAccessoryStatus {
  available,
  permissionDenied,
  disabled,
  unsupported,
  interrupted,
}

/// A supported, already bonded accessory exposed for explicit selection.
typedef LiveAccessory = ({String id, String name});

class LiveAccessoryInventory {
  const LiveAccessoryInventory(this.status, [this.devices = const []]);

  final LiveAccessoryStatus status;
  final List<LiveAccessory> devices;

  factory LiveAccessoryInventory.decode(Object? payload) {
    if (payload is! Map) {
      return const LiveAccessoryInventory(LiveAccessoryStatus.interrupted);
    }
    final status =
        LiveAccessoryStatus.values.asNameMap()[payload['status']] ??
        LiveAccessoryStatus.interrupted;
    final entries = payload['devices'];
    final devices = <LiveAccessory>[];
    if (status == LiveAccessoryStatus.available && entries is List) {
      for (final entry in entries.whereType<Map>()) {
        final id = entry['id'];
        final name = entry['name'];
        if (id is String &&
            id.isNotEmpty &&
            name is String &&
            name.isNotEmpty) {
          devices.add((id: id, name: name));
        }
      }
    }
    return LiveAccessoryInventory(status, List.unmodifiable(devices));
  }
}
