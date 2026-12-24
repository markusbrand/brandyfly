# Design

## Context

`crates/flight_core/src/airspace/ffi.rs` already defines `AirspaceStore`, OpenAir parsing and evaluation, and C-compatible input/output structs. The Rust fixture entry point is not a production text-loading bridge. The Flutter method channel currently falls back to counting OpenAir records and returning clear, while `AirspaceService` can run a limited polygon check in Dart. Neither mobile plugin handles those production channel calls today. The side-cut profile also has its own Dart ray-marching path; it must not become the hot path for evaluation or be driven by substituted telemetry.

## Goals / Non-Goals

**Goals:** One production evaluator shared by Android and iOS, explicit missing-data semantics, bounded offline evaluation, and test coverage across the actual mobile bridge.

**Non-Goals:** A second airspace engine, a new airspace data provider or importer redesign, a second telemetry source selector, or changes to sensor and replay lifecycles.

## Decisions

1. **Own the boundary once.** Consume the `Active telemetry handoff for airspace evaluation` requirement in `openair-airspace-parser-3d-proximity`, introduced by `live-sensor-startup`. Do not define another telemetry contract or listen to recording points as a proxy for sensor freshness. Use the existing eligibility decisions. Add configured dataset generation and consumer-side mode/session/source generation to each evaluation; discard results if those generations change or the original input has become unusable. Do not publish a replay result to the live cockpit. Use recorded time for replay hysteresis; reset state on seek/discontinuity, and do not advance it while paused.
2. **Use the flight core on a serial worker.** Extend the Rust boundary to load configured OpenAir text, handle explicit input presence and output validity, and return the identity of the evaluated candidate. Wrap that boundary for Kotlin and Swift and package it for Android arm64/x86_64 and iOS device/simulator builds. Keep platform channel work limited to orchestration and small results; load/index datasets and evaluate on a serial native worker. A worker-owned store prevents multiple sessions from accidentally sharing hysteresis or partially loaded data. Rejected alternative: enhance the Dart fallback, which would duplicate geometry and vertical-reference decisions and leave mobile behavior inconsistent with Rust.
3. **Run latest-only work at a bounded cadence.** Hold at most one in-flight evaluation and one replaceable eligible input, cadence target 1–2 Hz under the measured reference workload. Invalidation on loss, seek, dataset change or mode/session handover is immediate; it does not wait for a tick. Feed the warning banner, audio, and cached profile data from validated results; do not run synchronous polygon ray-marching on each UI frame. Rejected alternative: schedule one evaluation per sensor event, which can build a backlog of stale results.
4. **Separate unavailable, clear, and projection state.** Normalize barometric altitude exactly once using its declared reference and applicable QNH. Preserve explicit terrain presence; a resolved zero elevation differs from unknown terrain. An unknown terrain-dependent candidate cannot produce an alert or an all-clear based on zero; valid alerts from other applicable candidates still surface. Suppress optional forward projection when track, speed or glide is absent without discarding valid 3D proximity. Do not treat legacy defaults or a channel response with no valid result as a clear assessment. Rejected alternative: keep old numeric defaults to avoid changing the bridge payload, which can create a false warning or false clear.
5. **Use configured local data only.** Connect the existing OpenAir load path to explicitly configured local data and safely replace the active dataset only through the evaluator lifecycle. A missing or rejected selection is unavailable. Test fixture loading remains test-only; there is no startup fallback dataset. No external service is required. Rejected alternative: silently load DACH to provide an apparent working demo, which presents test airspace as operational data.

## Risks / Trade-offs

- **Native packaging differs by target.** Add real artifact load and evaluation checks on Android arm64/x86_64 and iOS device/simulator builds. A Dart mock or successful compilation alone is not bridge evidence.
- **A late evaluation could surface an unsafe warning.** Fence mode, session, source, dataset and eligibility transitions; reuse the startup change's handover, missing-altitude, stale-position and replay-exit fixtures through the real runtime.
- **Terrain, altitude reference, and glide are not interchangeable.** Keep presence explicit and verify MSL, FL/QNH and terrain-dependent behavior with known offline inputs. Report unresolved data rather than manufacturing a clear or a path.
- **Local evaluation has a cost.** Measure cadence, queue bound and UI frames with a representative configured dataset while rendering the map; record platform, build mode, device and workload. Release-mode tests gate support claims.

## Migration Plan

Land and verify `live-sensor-startup`'s selected telemetry contract and shared test sequences first. Bridge packaging and Rust work may be developed independently; rebase on the landed contract before integrating the consumer. Promote each change's distinct requirements into `openspec/specs/openair-airspace-parser-3d-proximity/spec.md` in that order. Keep the mobile evaluator explicitly unavailable where production support is not verified; do not restore the Dart fallback or startup test fixture as a rollback. Release claims about mobile airspace warnings require this change's combined verification, not the startup change's emulator results.
