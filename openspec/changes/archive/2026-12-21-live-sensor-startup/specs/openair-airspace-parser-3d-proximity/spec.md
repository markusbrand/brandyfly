# Airspace telemetry delta

## ADDED Requirements

### Requirement: Active telemetry handoff for airspace evaluation
The cockpit SHALL expose a single selected live or explicit recorded-replay input to airspace evaluation. It SHALL preserve the mode, session and source identity, capture timing and freshness of required inputs, position, barometric altitude and its reference, and the presence of track, groundspeed, and glide inputs. Missing measurements SHALL remain absent. Replay freshness SHALL follow the selected recorded frame, not the live watchdog.

#### Scenario: Airspace receives selected data across a source handover
- **WHEN** a fallback sensor supplies a usable replacement for a live position or barometric altitude input
- **THEN** the handoff supplies the selected replacement and its provenance without combining it with an expired reading or inventing a missing measurement.

#### Scenario: Missing position or altitude invalidates evaluation
- **WHEN** the current mode loses usable position or barometric altitude
- **THEN** airspace evaluation is unavailable, not clear
- **AND** no late result from before the loss produces a current warning.

#### Scenario: Replay exit invalidates pending replay results
- **WHEN** the pilot exits recorded replay with an airspace evaluation still in progress
- **THEN** the handoff immediately reflects current live inputs
- **AND** the replay result cannot replace the current live or unavailable state.

#### Scenario: Evaluation backend is unavailable
- **WHEN** the target cannot run the production evaluator
- **THEN** the cockpit does not represent that condition as a successful clear evaluation or emit a warning from fabricated data.

### Requirement: Runtime Proximity Evaluation Uses Configured Airspace Data
The airspace evaluation subsystem SHALL bind directly to the active flight telemetry stream, evaluating 3D proximity and projected glide slope intersections at a rate between 1 Hz and 2 Hz while maintaining zero UI thread frame drops. It SHALL NOT load test airspace data on app startup.

#### Scenario: Periodic proximity evaluation from live telemetry
- **WHEN** eligible telemetry updates are received during active flight or replay and the production evaluator has configured airspace data
- **THEN** the system evaluates horizontal and vertical distance to nearby airspaces using active position, barometric altitude, and ground elevation
- **AND** updates proximity state without blocking the UI isolate.

#### Scenario: Startup does not load test airspace
- **WHEN** the app opens without configured airspace data, even if an old build invocation supplies the retired mock-flight flag
- **THEN** the airspace engine does not populate its index with the DACH test fixture.

## REMOVED Requirements

### Requirement: Runtime Telemetry Stream Binding & Proximity Evaluation
**Reason**: The old requirement includes automatic DACH fixture loading in a retired mock flight mode.
**Migration**: Use `Runtime Proximity Evaluation Uses Configured Airspace Data`, which preserves live and replay evaluation without automatic test data. `mobile-airspace-runtime` owns implementation and combined verification of the production mobile evaluator.
