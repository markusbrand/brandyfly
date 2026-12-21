# Proposal

## Why

BrandyFly should open as a live flight instrument, but debug startup forces simulated flight and the live idle cockpit can show plausible placeholder values. Pilots need to see their actual position and instruments, or know exactly what data is unavailable.

## What Changes

- Start phone sensor acquisition on launch, independently of Bluetooth; center the map on the first valid, fresh location fix.
- Reconnect to the last explicitly selected supported vario first, then to other previously successful BrandyFly connections in recency order. Prefer fresh external readings per sensor domain, using the phone for any domain the vario cannot supply.
- Use the existing non-blocking warning liner to distinguish missing, waiting, denied, and stale sensor data. Show unavailable values as unavailable, not fabricated readings. Gate live height above ground and vertical return-to-launch estimates on known, compatible altitude references without suppressing valid position, measured climb, or horizontal guidance.
- **BREAKING**: Remove app-accessible mock flight, the build flag, synthetic controls, fake cockpit data, and automatic simulation or replay fallback. For a cockpit demonstration, explicitly replay a recorded flight from Flights, including the bundled sample. Keep isolated automated fixtures.

## Capabilities

### New Capabilities

- `live-sensor-acquisition`: Foreground live startup, known-vario reconnection, and freshness-based source selection.

### Modified Capabilities

- `sensor-readiness-alert`: Actionable domain-specific status, honest unavailable values, and suppression only during replay.
- `hag-widget-display`: Require compatible pilot and terrain altitude references for live height above ground.
- `flight-time-and-rtl-instruments`: Require comparable current and takeoff altitudes for vertical return-to-launch guidance; preserve independent distance and bearing.
- `center-glider-map-with-auto-recenter`: First valid fix drives initial centering; unavailable position is not fabricated.
- `flight-tracking-logbook-and-replay`: Recorded-flight replay is explicit and the only user-facing non-live telemetry; retain modular providers and isolated test fixtures.
- `simulation-overlay-control`: Retire the simulation-only overlay requirements; keep replay and recording controls under their existing requirements.
- `headless-device-workflows`: Launch the simulator normally and replay a recorded flight explicitly for cockpit testing.
- `openair-airspace-parser-3d-proximity`: Remove startup test data, define the shared active-telemetry handoff, and keep unavailable airspace evaluation distinct from a clear result.
- `offline-vector-map-rendering`: Keep map fallbacks independent of mock flight.
- `live-thermal-assistant`: Scope procedural wind inputs to automated tests.

## Impact

- Flutter app startup, instrument/map presentation, telemetry providers, Flights replay integration, and native Android/iOS sensor adapters and permissions. Reuse verified SkyDrop 1 protocol and Android hardware evidence, but wire a real production connection: the checked-in developer adapter marks itself connected without opening a socket. iOS remains unsupported for that accessory.
- Device history stays local; request while-in-use location and Bluetooth access as needed. No new telemetry upload or network dependency for acquisition, readiness, or local replay.
- Missing inputs must not masquerade as real flight data or feed consumers that require them. Validate mobile behavior on physical hardware before claiming support; retain the existing sample and use only redistributable fixtures.

## Non-goals

- New accessory protocols, automatic pairing with unknown devices, or bringing SkyDrop 1 support to iOS.
- New background collection guarantees, changes to takeoff or landing thresholds, or changing the replay format and controls.
- Removing deterministic inputs from CI or unrelated map/airspace test infrastructure.
- Building the production mobile airspace bridge or claiming that airspace warnings are available. `mobile-airspace-runtime` owns that implementation and the combined release gate. Live sensor and replay work can be verified independently.
