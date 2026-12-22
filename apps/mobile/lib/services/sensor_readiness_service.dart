import 'dart:async';

import 'package:brandyfly_native/brandyfly_native.dart';
import 'package:flutter/foundation.dart';

import '../data/repositories/telemetry_repository.dart';
import '../domain/models/sensor_readiness.dart';
import 'telemetry/live_sensor_session.dart';
import 'telemetry/telemetry_types.dart';

/// Asynchronous native capability probe function (injectable for tests).
typedef SensorCapabilityProbe = Future<NativeSensorCapabilities> Function();

/// Evaluates and publishes live flight sensor readiness for the application shell.
///
/// The live path uses selected sensor inputs with independent freshness. The
/// legacy snapshot evaluator is retained for isolated legacy provider tests.
class SensorReadinessService extends ChangeNotifier {
  SensorReadinessService({
    required TelemetryRepository telemetryRepository,
    SensorCapabilityProbe? probeCapabilities,
    BrandyflyNative native = const BrandyflyNative(),
    ValueListenable<SelectedLiveSensors>? selectedSensors,
    this.stalenessThreshold =
        SensorReadinessEvaluator.defaultStalenessThreshold,
    DateTime Function()? clock,
    bool enableWatchdog = true,
  })  : _telemetryRepository = telemetryRepository,
        // Preserve the public named parameter while keeping the field private.
        // ignore: prefer_initializing_formals
        _selectedSensors = selectedSensors,
        _probeCapabilities =
            probeCapabilities ?? (() => native.getSensorCapabilities()),
        _clock = clock ?? DateTime.now {
    _input = LiveSensorInput(
      isReplayActive: telemetryRepository.isReplayActive,
    );
    _state = SensorReadinessEvaluator.evaluate(
      capabilities: _capabilities,
      input: _input,
      now: _clock(),
      stalenessThreshold: stalenessThreshold,
    );
    _telemetryRepository.replayActive.addListener(_onReplayChanged);
    if (_selectedSensors != null) {
      _selectedSensors.addListener(_reevaluate);
      _reevaluate();
    } else {
      _telemetryRepository.telemetry.addListener(_onTelemetryChanged);
      _onTelemetryChanged();
    }
    if (enableWatchdog && _selectedSensors == null) {
      _watchdogTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _reevaluate(),
      );
    }
  }

  final TelemetryRepository _telemetryRepository;
  final ValueListenable<SelectedLiveSensors>? _selectedSensors;
  final SensorCapabilityProbe _probeCapabilities;
  final Duration stalenessThreshold;
  final DateTime Function() _clock;

  SensorCapabilities _capabilities = SensorCapabilities.unknown;
  late LiveSensorInput _input;
  late SensorReadinessState _state;
  Timer? _watchdogTimer;
  bool _disposed = false;
  int _probeGeneration = 0;

  SensorReadinessState get state => _state;
  SensorCapabilities get capabilities => _capabilities;

  /// Probes device sensor hardware and OS permission capabilities.
  Future<void> refreshCapabilities() async {
    if (_disposed) return;
    final generation = ++_probeGeneration;
    try {
      final nativeCaps = await _probeCapabilities();
      if (_disposed || generation != _probeGeneration) return;
      _capabilities = SensorCapabilities(
        hasBarometer: nativeCaps.hasBarometer,
        hasGps: nativeCaps.hasGps,
        locationEnabled: nativeCaps.locationEnabled,
        locationPermissionGranted: nativeCaps.locationPermissionGranted,
        bluetoothAvailable: nativeCaps.bluetoothAvailable,
        isCapabilityKnown: nativeCaps.isCapabilityKnown,
      );
      _reevaluate();
    } catch (_) {
      // Preserve last known capabilities if a platform probe fails unexpectedly.
    }
  }

  /// Updates external Bluetooth vario connection status (e.g. SkyDrop 1 / BLE).
  void updateExternalVarioState(
    ExternalVarioConnectionState connectionState, {
    bool isExternalSource = true,
  }) {
    if (_disposed) return;
    final isDisconnected =
        connectionState == ExternalVarioConnectionState.disconnected ||
            connectionState == ExternalVarioConnectionState.reconnecting ||
            connectionState == ExternalVarioConnectionState.error;

    if (isDisconnected && isExternalSource) {
      _input = _input.copyWith(
        isExternalVarioSource: true,
        externalVarioState: connectionState,
        hasBaroSample: false,
        lastBaroSampleAt: null,
      );
    } else {
      _input = _input.copyWith(
        isExternalVarioSource: isExternalSource,
        externalVarioState: connectionState,
      );
    }
    _reevaluate();
  }

  /// Forces an immediate staleness & readiness check (useful in deterministic tests).
  @visibleForTesting
  void checkReadinessNow() => _reevaluate();

  void _onReplayChanged() {
    if (_disposed) return;
    final isReplay = _telemetryRepository.isReplayActive;
    if (_input.isReplayActive != isReplay) {
      _input = _input.copyWith(isReplayActive: isReplay);
      _reevaluate();
    }
  }

  void _onTelemetryChanged() {
    if (_disposed) return;
    final snap = _telemetryRepository.telemetry.value;
    final isReplay = _telemetryRepository.isReplayActive;

    if (isReplay) {
      _input = _input.copyWith(isReplayActive: isReplay);
      _reevaluate();
      return;
    }

    final sourceType = _telemetryRepository.attachedSourceType;
    final isExternal =
        sourceType == TelemetrySourceType.ble || _input.isExternalVarioSource;

    if (!snap.hasSource) {
      _input = _input.copyWith(
        isReplayActive: false,
        hasLiveSource: false,
        isExternalVarioSource: isExternal,
        hasBaroSample: false,
        lastBaroSampleAt: null,
        hasGpsSample: false,
        lastGpsSampleAt: null,
        isSampleValid: false,
        isSampleStale: false,
      );
      _reevaluate();
      return;
    }

    final now = _clock();
    final isValid = _telemetryRepository.latestSnapshotValid;
    final isFresh = isValid && !snap.isStale;
    final hasBaro = _telemetryRepository.latestPressureHpa != null ||
        sourceType == TelemetrySourceType.ble ||
        (sourceType == TelemetrySourceType.internalSensor &&
            _capabilities.hasBarometer);
    final hasGps =
        LiveSensorInput.isValidGpsCoordinates(snap.latitude, snap.longitude);

    final nextExtState = (sourceType == TelemetrySourceType.ble &&
            isFresh &&
            _input.externalVarioState == ExternalVarioConnectionState.none)
        ? ExternalVarioConnectionState.connected
        : _input.externalVarioState;

    _input = _input.copyWith(
      isReplayActive: false,
      hasLiveSource: true,
      isExternalVarioSource: isExternal,
      externalVarioState: nextExtState,
      hasBaroSample: isFresh ? hasBaro : _input.hasBaroSample,
      lastBaroSampleAt:
          (isFresh && hasBaro) ? now : _input.lastBaroSampleAt,
      hasGpsSample: isFresh ? hasGps : _input.hasGpsSample,
      lastGpsSampleAt: (isFresh && hasGps) ? now : _input.lastGpsSampleAt,
      isSampleValid: isValid,
      isSampleStale: snap.isStale,
    );
    _reevaluate();
  }

  SensorDomainStatus _selectedStatus({
    required LiveSensorStatus status,
    required bool reported,
    required bool isGps,
  }) {
    if (_capabilities.isCapabilityKnown &&
        (status == LiveSensorStatus.unsupported || (!reported && status == LiveSensorStatus.waiting))) {
      if (isGps) {
        if (!_capabilities.hasGps) return SensorDomainStatus.hardwareMissing;
        if (!_capabilities.locationEnabled) return SensorDomainStatus.disabled;
        if (!_capabilities.locationPermissionGranted) return SensorDomainStatus.permissionDenied;
      } else if (!_capabilities.hasBarometer) {
        return SensorDomainStatus.hardwareMissing;
      }
    }
    return switch (status) {
      LiveSensorStatus.sample => SensorDomainStatus.availableReady,
      LiveSensorStatus.waiting => SensorDomainStatus.waitingForFix,
      LiveSensorStatus.missingHardware => SensorDomainStatus.hardwareMissing,
      LiveSensorStatus.permissionDenied => SensorDomainStatus.permissionDenied,
      LiveSensorStatus.disabled => SensorDomainStatus.disabled,
      LiveSensorStatus.stale => SensorDomainStatus.stale,
      LiveSensorStatus.interrupted || LiveSensorStatus.invalid => SensorDomainStatus.interrupted,
      LiveSensorStatus.unsupported => SensorDomainStatus.unavailable,
    };
  }

  void _reevaluate() {
    if (_disposed) return;
    final selected = _selectedSensors?.value;
    final next = selected == null
        ? SensorReadinessEvaluator.evaluate(
            capabilities: _capabilities,
            input: _input,
            now: _clock(),
            stalenessThreshold: stalenessThreshold,
          )
        : SensorReadinessState(
            barometerStatus: _selectedStatus(
              status: selected.barometerStatus,
              reported: selected.barometerReported,
              isGps: false,
            ),
            gpsStatus: _selectedStatus(
              status: selected.gnssStatus,
              reported: selected.gnssReported,
              isGps: true,
            ),
            isReplayActive: _input.isReplayActive,
            externalVarioConnected: selected.fix?.source == LiveSensorSource.accessory ||
                selected.barometer?.source == LiveSensorSource.accessory,
          );
    if (next != _state) {
      _state = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _watchdogTimer?.cancel();
    _selectedSensors?.removeListener(_reevaluate);
    _telemetryRepository.telemetry.removeListener(_onTelemetryChanged);
    _telemetryRepository.replayActive.removeListener(_onReplayChanged);
    super.dispose();
  }
}
