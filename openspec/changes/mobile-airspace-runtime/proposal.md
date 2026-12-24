# Proposal

## Why

The mobile plugin does not run the Rust OpenAir evaluator today: its airspace method calls have no Android or iOS handler, and the Dart polygon fallback is not the specified 3D proximity and glide-path engine. `live-sensor-startup` creates trustworthy live and replay inputs; this change makes those inputs usable for offline mobile airspace warnings without delaying the sensor migration.

## What Changes

- Connect the existing Rust parser, index and evaluator to production Android and iOS builds. Load configured local OpenAir data without a network dependency or automatic test fixture.
- Consume the **Active telemetry handoff for airspace evaluation** from `live-sensor-startup`. Evaluate valid live and recorded-replay inputs without blocking cockpit rendering; discard obsolete results on source, session, mode, or availability transitions.
- Distinguish an unavailable evaluation from a valid clear result. When only projection inputs are missing, retain valid proximity results without fabricating a glide path.
- Verify the production path with shared synthetic telemetry sequences on both platforms before advertising mobile airspace warnings.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `openair-airspace-parser-3d-proximity`: Deliver offline mobile evaluation through the flight core, with explicit availability, projection gating, and validation of live/replay transitions.

## Impact

Touches Rust `crates/flight_core`, the mobile runtime/bindings and packaging, `AirspaceService`, the cockpit warning and profile consumers, and Android/iOS build verification. Evaluation and configured datasets stay on device. Commit only synthetic or redistributable test data. No network, new permissions, or private flight captures are required for evaluation or tests.

## Non-goals

- Replacing the airspace engine, redesigning the OpenAir import workflow, or adding a data provider.
- Changing sensor acquisition, reconnect rules, recording, or replay controls.
- Advertising new Bluetooth or phone sensor support; those hardware gates stay with `live-sensor-startup`.
