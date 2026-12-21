import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'airspace_models.dart';
import 'audio_vario_models.dart';
import 'brandyfly_native_method_channel.dart';
import 'live_accessory.dart';
import 'live_sensor_event.dart';
import 'sensor_capability_models.dart';

abstract class BrandyflyNativePlatform extends PlatformInterface {
  /// Constructs a BrandyflyNativePlatform.
  BrandyflyNativePlatform() : super(token: _token);

  static final Object _token = Object();

  static BrandyflyNativePlatform _instance = MethodChannelBrandyflyNative();

  /// The default instance of [BrandyflyNativePlatform] to use.
  ///
  /// Defaults to [MethodChannelBrandyflyNative].
  static BrandyflyNativePlatform get instance => _instance;

  /// Platform-specific implementations should set this with their own
  /// platform-specific class that extends [BrandyflyNativePlatform] when
  /// they register themselves.
  static set instance(BrandyflyNativePlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  Duration get liveSensorNow => Duration.zero;

  Stream<LiveSensorEvent> liveSensorEvents({required Duration freshness}) =>
      const Stream.empty();

  Future<bool> openSensorSettings(String target) async => false;

  Stream<LiveAccessoryInventory> liveAccessoryInventory() => Stream.value(
    const LiveAccessoryInventory(LiveAccessoryStatus.unsupported),
  );

  Future<void> requestLiveAccessoryAccess() async {}
  Future<bool> startLiveAccessory(String id, int attemptId) async => false;
  Future<void> stopLiveAccessory() async {}

  Future<String?> getPlatformVersion() {
    throw UnimplementedError('platformVersion() has not been implemented.');
  }

  Future<int?> getMonotonicTimeNanos() {
    throw UnimplementedError(
      'getMonotonicTimeNanos() has not been implemented.',
    );
  }

  Future<Map<String, Object?>?> runNativeBenchmark() {
    throw UnimplementedError(
      'runNativeBenchmark() has not been implemented.',
    );
  }

  Future<bool> startSkyDrop1Transport({
    bool developerModeOnly = true,
    String? deviceAddress,
  }) {
    throw UnimplementedError(
      'startSkyDrop1Transport() has not been implemented.',
    );
  }

  Future<void> stopSkyDrop1Transport() {
    throw UnimplementedError(
      'stopSkyDrop1Transport() has not been implemented.',
    );
  }

  Future<Map<String, Object?>?> runSkyDrop1HardwareBenchmark() {
    throw UnimplementedError(
      'runSkyDrop1HardwareBenchmark() has not been implemented.',
    );
  }

  Future<int> airspaceInitStore() {
    throw UnimplementedError('airspaceInitStore() has not been implemented.');
  }

  Future<int> airspaceLoadOpenAir(String openAirText) {
    throw UnimplementedError(
      'airspaceLoadOpenAir() has not been implemented.',
    );
  }

  Future<int> airspaceLoadDachFixture() {
    throw UnimplementedError(
      'airspaceLoadDachFixture() has not been implemented.',
    );
  }

  Future<int> airspaceClearStore() {
    throw UnimplementedError('airspaceClearStore() has not been implemented.');
  }

  Future<int> airspaceCount() {
    throw UnimplementedError('airspaceCount() has not been implemented.');
  }

  Future<NativeAirspaceEvaluationOutput> airspaceEvaluate(
    NativeAirspaceEvaluationInput input,
  ) {
    throw UnimplementedError('airspaceEvaluate() has not been implemented.');
  }

  Future<bool> audioVarioStart() {
    throw UnimplementedError('audioVarioStart() has not been implemented.');
  }

  Future<bool> audioVarioStop() {
    throw UnimplementedError('audioVarioStop() has not been implemented.');
  }

  Future<bool> audioVarioUpdateTone(AudioToneCommand command) {
    throw UnimplementedError('audioVarioUpdateTone() has not been implemented.');
  }

  Future<bool> audioVarioSetVolume(double volume) {
    throw UnimplementedError('audioVarioSetVolume() has not been implemented.');
  }

  Future<bool> audioVarioSetMuted(bool isMuted) {
    throw UnimplementedError('audioVarioSetMuted() has not been implemented.');
  }

  Future<NativeSensorCapabilities> getSensorCapabilities() {
    throw UnimplementedError(
      'getSensorCapabilities() has not been implemented.',
    );
  }
}
