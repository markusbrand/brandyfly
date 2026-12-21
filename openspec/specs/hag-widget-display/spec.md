# hag-widget-display Specification

## Purpose
Displays live pilot height above ground (HAG) in meters by subtracting terrain DEM ground elevation from barometric altitude, with graceful fallback when outside coverage.

## Requirements

### Requirement: Live HAG display
The HAG widget SHALL compute live height above ground from fresh pilot barometric altitude minus terrain elevation at a fresh pilot position only when both altitudes have known, compatible vertical references. If any required input or reference is missing, stale, or incompatible, the widget SHALL display unavailable instead of a numeric value.

#### Scenario: HAG during flight
- **WHEN** fresh flight telemetry provides a fix and a barometric altitude comparable to the ground elevation returned for that fix
- **THEN** the HAG widget displays `barometric_altitude - ground_elevation` in meters, updated at telemetry rate.

#### Scenario: No ground elevation available
- **WHEN** the elevation service returns null outside downloaded regions
- **THEN** the HAG widget displays `---` instead of a numeric value.

#### Scenario: Pilot altitude cannot be compared to terrain elevation
- **WHEN** terrain elevation is available but the selected pilot altitude is uncorrected standard pressure altitude or has an unverified reference
- **THEN** the HAG widget displays `---` without suppressing valid position or measured climb.

#### Scenario: Source handover invalidates a previous height above ground
- **WHEN** the selected altitude changes from a terrain-compatible source to one with an unknown or incompatible reference
- **THEN** the HAG widget immediately displays `---` and a late terrain result from before the handover cannot restore the old number.
