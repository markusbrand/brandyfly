# Tasks

## 1. Production evaluator boundary

- [x] 1.1 Extend the Rust boundary to load configured local OpenAir data, replace/clear datasets, and expose explicit availability, candidate identity, and optional projection. Verify valid, malformed, missing, and replaced datasets in Rust tests.
- [x] 1.2 Verify altitude-reference and QNH conversion, terrain presence (including valid zero elevation), unresolved terrain-dependent limits, and independent projection gating against deterministic Rust cases. Check that unresolved candidates do not produce a warning or a definitive clear result from fabricated inputs.
- [x] 1.3 Package the Rust evaluator in Android arm64/x86_64 builds and run open/load/evaluate/clear through the production Android boundary, including clean debug and release builds and failure when the evaluator or dataset is unavailable.
- [ ] 1.4 Package the evaluator in iOS device and Simulator builds and exercise the same production boundary with an unsigned build check and a running iOS target. Verify the app reports unavailable on evaluator initialization failure.

## 2. Integrate the active telemetry handoff

- [ ] 2.1 After `live-sensor-startup` lands, consume its canonical handoff without reading the raw sensor or recording streams. Use a serial worker and a latest-only pending input at 1–2 Hz; test burst input, bounded in-flight/pending work, and invalidation during a slow evaluation.
- [ ] 2.2 Route configured local OpenAir data to the real evaluator without requiring an import workflow redesign. Verify loading, replacement, clearing and rejected input offline; neither empty configuration nor an obsolete build flag shall load a fixture at startup.
- [ ] 2.3 Publish proximity and optional projection through the cockpit banner, audio and profile. Verify unavailable differs from clear, missing projection does not silence valid proximity, repeated alerts respect existing hysteresis rules, and profile updates do not re-run synchronous evaluation on UI frames.
- [ ] 2.4 Reuse the startup change's test-only source handover, missing altitude, stale position and replay-exit sequences through the real evaluator. Verify obsolete results cannot update cockpit output, and paused replay or a seek cannot falsely advance warning hysteresis or write replay data into live flight records.

## 3. Combined mobile release verification

- [ ] 3.1 With network disabled, exercise configured-dataset current warnings, forward intersection, missing inputs, and replay exit on Android and iOS via the production runtime. Record platform/build/target, inputs and observed output; record the exact gate if release device coverage is unavailable.
- [ ] 3.2 Measure actual evaluation cadence and queue bound with map rendering under a representative configured dataset on both platforms. Record UI frame timing and any evaluation-attributable dropped frames; keep the release gate open on failure or missing coverage. Run `openspec validate --all --strict` before archive.

## Workflow follow-up

- Archive after the startup contract has landed and verification is recorded. Do not claim production mobile airspace warnings until combined release verification passes. This gate does not certify phone sensors or SkyDrop hardware.
