import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../domain/models/cockpit_telemetry.dart';
import '../../../../domain/models/size_tier.dart';
import '../../../../domain/models/ui_config.dart';
import '../../../../domain/thermal_assistant/thermal_session_stats.dart';
import '../../../../services/airspace_service.dart';
import '../../../../widgets/flight/airspace_side_cut_widget.dart';
import '../../../core/rebuild_probe.dart';
import '../../../core/value_selector.dart';
import '../../instruments/views/altitude_sparkline_chart.dart';
import '../../instruments/views/flight_time_widget.dart';
import '../../instruments/views/return_glide_widget.dart';
import '../../instruments/views/numeric_text_widget.dart';
import '../../instruments/views/thermal_map_adapter.dart';
import '../../instruments/views/thermal_map_widget.dart';
import '../../instruments/views/thermal_stats_widget.dart';
import '../../instruments/views/vario_lift_sink_bar.dart';
import '../../instruments/views/wind_direction_widget.dart';
import '../../map/views/map_control_widgets.dart';
import '../../map/views/map_widget.dart';

/// Renders the content of one placed widget, subscribing only to the
/// telemetry fields it displays.
///
/// Numeric values are selected as rounded integers at display precision so a
/// telemetry tick neither allocates strings nor rebuilds unchanged widgets.
class FlightWidgetContent extends StatelessWidget {
  const FlightWidgetContent({
    super.key,
    required this.model,
    required this.telemetry,
    required this.tier,
    this.mapControlTarget,
    this.showBuiltInMapControls = true,
  });

  final WidgetPlacementModel model;
  final ValueListenable<CockpitTelemetry> telemetry;
  final SizeTier tier;

  /// Resolved target map id for map control widgets.
  final String? mapControlTarget;

  /// For map widgets: whether built-in HUD buttons are shown.
  final bool showBuiltInMapControls;

  String get _probeKey => 'instrument:${model.id}';

  Widget _numeric<T>({
    required T Function(CockpitTelemetry t) select,
    required String Function(T v) format,
    required String label,
    required String unit,
  }) {
    return ValueSelector<CockpitTelemetry, T>(
      listenable: telemetry,
      select: select,
      builder: (context, v) {
        RebuildProbe.tick(_probeKey);
        return NumericTextWidget(
          label: label,
          value: format(v),
          unit: unit,
          style: model.effectiveNumericStyle,
          tier: tier,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (model.type) {
      case WidgetType.altitude:
        return _numeric<int?>(
          select: (t) => t.altitude?.round(),
          format: (v) => v == null ? '---' : '$v',
          label: 'Altitude',
          unit: 'm',
        );
      case WidgetType.speed:
        return _numeric<int?>(
          select: (t) => _tenths(t.speed),
          format: (v) => v == null ? '---' : (v / 10).toStringAsFixed(1),
          label: 'Speed',
          unit: 'km/h',
        );
      case WidgetType.glide:
        return _numeric<int?>(
          select: (t) => _tenths(t.glide),
          format: (v) => v == null ? '---' : (v / 10).toStringAsFixed(1),
          label: 'Glide',
          unit: 'L/D',
        );
      case WidgetType.hag:
        return _numeric<int?>(
          select: (t) => t.hag?.round(),
          format: (v) => v != null ? '$v' : '---',
          label: 'HAG',
          unit: 'm AGL',
        );
      case WidgetType.windDirection:
        return ValueSelector<CockpitTelemetry, (int?, int?, bool)>(
          listenable: telemetry,
          select: (t) => (
            t.windDir?.round(),
            t.windSpeed == null ? null : (t.windSpeed! * 10).round(),
            t.windStale,
          ),
          builder: (context, v) {
            RebuildProbe.tick(_probeKey);
            return WindDirectionWidget(
              directionDegrees: v.$1?.toDouble(),
              speedKmH: v.$2 == null ? null : v.$2! / 10,
              isStale: v.$3,
              style: model.effectiveWindStyle,
              tier: tier,
            );
          },
        );
      case WidgetType.varioBar:
        return ValueSelector<CockpitTelemetry, (int?, int?)>(
          listenable: telemetry,
          select: (t) => (_tenths(t.climb), _tenths(t.averageClimb)),
          builder: (context, v) {
            RebuildProbe.tick(_probeKey);
            final climb = v.$1;
            if (climb == null) return const Center(child: Text('---'));
            return VarioLiftSinkBar(
              climbRateMs: climb / 10,
              averageClimbMs: v.$2 != null ? v.$2! / 10 : null,
              showAverager: model.effectiveVarioShowAverager,
              style: model.effectiveVarioStyle,
              tier: tier,
            );
          },
        );
      case WidgetType.altitudeChart:
        return ValueSelector<CockpitTelemetry, List<double>>(
          listenable: telemetry,
          select: (t) => t.history,
          equals: identical,
          builder: (context, history) {
            RebuildProbe.tick(_probeKey);
            return AltitudeSparklineChart(
              history: history,
              style: model.effectiveAltitudeChartStyle,
              tier: tier,
            );
          },
        );
      case WidgetType.map:
        // The map subscribes to telemetry itself (motion loop, native track
        // layers, HUD text); it is not rebuilt on every telemetry tick.
        RebuildProbe.tick(_probeKey);
        return MapWidget(
          key: ValueKey('map_widget_${model.id}'),
          cameraId: model.id,
          showBuiltInControls: showBuiltInMapControls,
          style: model.effectiveMapStyle,
          orientation: model.effectiveMapOrientation,
          showAirspace: model.effectiveMapShowAirspace,
          showThermals: model.effectiveMapShowThermals,
          thermalSeason: model.effectiveMapThermalSeason,
          thermalTimeOfDay: model.effectiveMapThermalTimeOfDay,
          thermalOpacity: model.effectiveMapThermalOpacity,
          showTrack: model.effectiveMapShowTrack,
          showContours: model.effectiveMapShowContours,
          initialZoom: model.effectiveMapZoomLevel,
          telemetry: telemetry,
          mapTrackHistoryMinutes: model.effectiveMapTrackHistoryMinutes,
          mapTrackShowOlderTail: model.effectiveMapTrackShowOlderTail,
        );
      case WidgetType.thermalMap:
        return ValueSelector<CockpitTelemetry, (int, int?, int?, int?, int, bool)>(
          listenable: telemetry,
          select: (t) => (
            t.thermal.revision,
            t.altitude?.round(),
            _tenths(t.speed),
            _tenths(t.climb),
            t.effectiveHeading.round(),
            t.hasSource,
          ),
          builder: (context, v) {
            RebuildProbe.tick(_probeKey);
            return _LiveThermalMap(model: model, telemetry: telemetry.value);
          },
        );
      case WidgetType.airspaceSideCut:
        return ValueSelector<
          CockpitTelemetry,
          (int, int, int, int, int, int, int)?
        >(
          listenable: telemetry,
          select: (t) {
            final alt = t.altitude;
            final speed = _tenths(t.speed);
            final glide = t.glide;
            final position = t.pilotPosition;
            final heading = t.heading;
            final hag = t.hag;
            if (alt == null || speed == null || glide == null ||
                position == null || heading == null || hag == null) {
              return null;
            }
            return (
              (position.latitude * 4000).round(),
              (position.longitude * 4000).round(),
              alt.round(), speed, heading.round(),
              (glide.clamp(1.0, 30.0) * 10).round(),
              hag.round(),
            );
          },
          builder: (context, v) {
            RebuildProbe.tick(_probeKey);
            if (v == null) return const Center(child: Text('Airspace profile unavailable'));
            final t = telemetry.value;
            final airspaceService = Provider.of<AirspaceService?>(context);
            if (airspaceService?.activeAlertLevel == AirspaceAlertLevel.unavailable) {
              return const Center(child: Text('Airspace profile unavailable'));
            }
            final lat = t.latitude!;
            final lon = t.longitude!;
            final clampedGlide = v.$6 / 10.0;
            final alt = v.$3.toDouble();
            final heading = v.$5.toDouble();
            final forwardBlocks = airspaceService?.getForwardAirspaces(
                  lat: lat,
                  lon: lon,
                  altitudeMsl: alt,
                  headingDeg: heading,
                  glideRatio: clampedGlide,
                ) ??
                const [];
            final hag = v.$7.toDouble();
            return AirspaceSideCutWidget(
              aircraftAltitudeMsl: alt,
              groundspeedMps: (v.$4 / 10.0) / 3.6,
              headingDeg: heading,
              glideRatio: clampedGlide,
              terrainElevationMsl: (alt - hag).clamp(0.0, 6000.0),
              forwardBlocks: forwardBlocks,
            );
          },
        );
      case WidgetType.thermalStats:
        return ValueSelector<CockpitTelemetry, ThermalSessionStats?>(
          listenable: telemetry,
          select: (t) => t.effectiveThermalSession,
          builder: (context, session) {
            RebuildProbe.tick(_probeKey);
            return ThermalStatsWidget(
              stats: session,
              tier: tier,
            );
          },
        );
      case WidgetType.flightTime:
        return ValueSelector<CockpitTelemetry, (int?, int?, bool, bool)>(
          listenable: telemetry,
          select: (t) => (
            t.flightDuration?.inSeconds,
            t.takeoffTime?.millisecondsSinceEpoch,
            t.isStale,
            t.hasSource,
          ),
          builder: (context, v) {
            RebuildProbe.tick(_probeKey);
            final t = telemetry.value;
            return FlightTimeWidget(
              flightDuration: t.flightDuration,
              takeoffTime: t.takeoffTime,
              localTime: t.takeoffTime != null && t.flightDuration != null
                  ? t.takeoffTime!.add(t.flightDuration!)
                  : null,
              isStale: v.$3,
              tier: tier,
            );
          },
        );
      case WidgetType.returnGlide:
        return ValueSelector<
          CockpitTelemetry,
          (int?, int?, int?, int?, int?, bool, bool)
        >(
          listenable: telemetry,
          select: (t) => (
            t.rtlDistanceMeters?.round(),
            t.rtlRequiredGlide != null
                ? (t.rtlRequiredGlide! * 10).round()
                : null,
            t.rtlAltitudeMarginMeters?.round(),
            t.rtlBearingDegrees?.round(),
            t.effectiveHeading.round(),
            t.isStale,
            t.hasSource,
          ),
          builder: (context, v) {
            RebuildProbe.tick(_probeKey);
            final t = telemetry.value;
            return ReturnGlideWidget(
              requiredGlide: t.rtlRequiredGlide,
              distanceMeters: t.rtlDistanceMeters,
              altitudeMarginMeters: t.rtlAltitudeMarginMeters,
              bearingDegrees: t.rtlBearingDegrees,
              gliderHeadingDegrees: t.effectiveHeading,
              isStale: v.$6,
              tier: tier,
            );
          },
        );
      case WidgetType.mapZoomIn:
      case WidgetType.mapZoomOut:
      case WidgetType.mapZoomRocker:
      case WidgetType.mapRecenter:
        return MapControlWidget(
          placementId: model.id,
          type: model.type,
          targetMapId: mapControlTarget,
        );
    }
  }
}

int? _tenths(double? value) => value == null ? null : (value * 10).round();

/// Thermal map fed by the live thermal assistant state. Holds the projection
/// adapter so unchanged track data is not re-projected on every rebuild.
class _LiveThermalMap extends StatefulWidget {
  const _LiveThermalMap({required this.model, required this.telemetry});

  final WidgetPlacementModel model;
  final CockpitTelemetry telemetry;

  @override
  State<_LiveThermalMap> createState() => _LiveThermalMapState();
}

class _LiveThermalMapState extends State<_LiveThermalMap> {
  final ThermalMapAdapter _adapter = ThermalMapAdapter();

  @override
  Widget build(BuildContext context) {
    final t = widget.telemetry;
    final model = widget.model;
    final altitude = t.altitude;
    final speed = t.speed;
    final climb = t.climb;
    if (altitude == null || speed == null || climb == null) {
      return const Center(child: Text('Thermal data unavailable'));
    }
    _adapter.update(
      t.thermal,
      pilotLat: t.latitude,
      pilotLon: t.longitude,
      historySeconds: model.effectiveThermalMapHistorySeconds,
    );
    return ThermalMapWidget(
      style: model.effectiveThermalMapStyle,
      showCore: model.effectiveThermalMapShowCore,
      historySeconds: model.effectiveThermalMapHistorySeconds,
      altitudeM: altitude,
      speedKmh: speed,
      climbRateMs: climb,
      headingDeg: t.effectiveHeading,
      windDirDeg: t.windDir,
      windSpeedKmh: t.windSpeed,
      trackPoints: _adapter.points,
      coreOffset: _adapter.core,
      referenceTime: t.thermal.timestamp,
    );
  }
}
