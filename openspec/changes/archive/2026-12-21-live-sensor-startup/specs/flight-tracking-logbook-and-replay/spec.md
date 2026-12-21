# Flight tracking and replay delta

## ADDED Requirements

### Requirement: Recorded flight replay is the only non-live cockpit mode
BrandyFly SHALL provide non-live cockpit telemetry only when the pilot explicitly starts replay of a recorded flight from Flights. App builds SHALL NOT expose a mock mode, synthetic controls, generated idle readings, or automatic replay. Missing native providers SHALL leave live instruments unavailable without preventing navigation to Flights and supported recorded-flight replay.

#### Scenario: Startup without native sensor plugins
- **WHEN** BrandyFly opens in a simulator, on web, or on another supported app target where native sensors are not accessible
- **THEN** it opens without a sensor-plugin startup error, shows unavailable live readings, and does not start generated telemetry or replay.

#### Scenario: Replay a sample flight offline
- **WHEN** the pilot opens Flights and taps Replay on the bundled sample or another locally stored flight without internet access
- **THEN** the Replay HUD and recorded telemetry appear
- **AND** replay samples are not written to live flight records or used for live sensor readiness.

## MODIFIED Requirements

### Requirement: Modular telemetry provider abstraction and hot switching
The telemetry subsystem SHALL support lifecycle management and hot switching of physical Bluetooth, internal sensor, and recorded replay providers. Switching between live sources SHALL retain the active tracking session. Deterministic automated fixtures SHALL remain isolated from app runtime providers.

#### Scenario: Hot-switching telemetry source during active tracking
- **WHEN** an active recording falls back from an external vario to eligible phone sensors
- **THEN** downstream KPIs continue to update from valid inputs
- **AND** the existing recording session continues without a reset or fabricated gap samples.

## REMOVED Requirements

### Requirement: Procedural synthetic paragliding flight generation
**Reason**: The app no longer exposes procedural test flights.
**Migration**: Use Flights → Replay for manual cockpit checks and retain isolated deterministic inputs for automated tests.

### Requirement: Automated web and unsupported platform fallback
**Reason**: Automatically populated instruments can be mistaken for live data.
**Migration**: Start with unavailable live instruments and explicitly select a recorded flight for replay.
