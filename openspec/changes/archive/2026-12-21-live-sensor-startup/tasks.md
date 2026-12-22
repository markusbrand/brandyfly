# Tasks

## 1. Native sensor providers

- [x] 1.1 Define platform events for independent GNSS and pressure/vario inputs with source, validity, value presence, and timing; verify bridge tests for missing fields, malformed values, and stale events.
- [x] 1.2 Acquire Android phone location and barometer readings with applicable runtime permissions and foreground lifecycle handling; test initial fix, absent pressure hardware, denial, disabled location, and resume after Settings.
- [ ] 1.3 Acquire iOS phone location and barometer readings with while-in-use authorization and lifecycle handling; test denial, unavailable altimeter, app resume, and unsupported sensor targets without startup errors.

## 2. External acquisition and source selection

- [x] 2.1 Implement the real Android SkyDrop 1 connection and production sample delivery using verified fields; test connect/read/disconnect/error handling and verify that an unusable or unsupported transport cannot report telemetry readiness, including SkyDrop 1 on iOS.
- [x] 2.2 Provide accessory selection and local history with a cancellable, bounded reconnect coordinator; unit-test preference first, other successful devices in recency order, timeout or silent accessory, permissions/radio interruption, no unknown auto-pairing, and preference retained after fallback.
- [x] 2.3 Start phone acquisition independently from the reconnect coordinator, merge fresh readings per domain, and guard against discontinuities at handover; fake-clock tests must cover mixed sources, invalid/stale data, reconnect, unrelated sample ticks, and complete loss.
- [x] 2.4 Feed selected data to instruments, recording, vario audio and the thermal assistant only when each consumer's inputs are usable; preserve altitude reference and takeoff provenance. Test that compatible inputs enable HAG and vertical return-to-launch fields and that a SkyDrop-to-phone handover with unverified/incompatible references leaves them unavailable without using a late terrain result, losing horizontal guidance, resetting recording, or introducing fake track points or climb spikes. Verify the vertical fields recover when compatible inputs return.
- [x] 2.5 Publish the active-telemetry airspace handoff and invalidate it on loss or mode changes. Reuse deterministic test-only sequences for source handover, missing altitude, stale position and replay exit; verify unavailable evaluation does not appear clear or produce warnings. Leave production evaluator implementation and end-to-end warning tests to `mobile-airspace-runtime`.

## 3. Startup cockpit and readiness

- [x] 3.1 Drive the existing warning liner and unavailable instrument state from the selected inputs and capability reasons; run widget tests for waiting, absent hardware, denied/disabled location, stale inputs, working fallback, and preserved navigation in portrait and landscape.
- [x] 3.2 Gate map follow and the pilot marker on a real position, center on the first usable fix without waiting for pressure, and preserve manual pan/recenter; test late first fix, loss and recovery, map availability without a fix, and return from replay.

## 4. Replay-only manual testing

- [x] 4.1 Remove app mock flags, procedural controls, fake cockpit defaults, fake live tracks, and automatic mock airspace loading; replace automatic fallback and synthetic UI smoke tests with normal startup and explicit replay checks. Verify app startup without sensor plugins and confirm shared overlay and map fallback tests still pass.
- [x] 4.2 Keep needed deterministic inputs test-only and verify recorded replay on a sensorless/offline target: sample available, Replay HUD and values update, pause keeps the warning hidden, exit immediately restores live status, and replay cannot create live recording points.
- [x] 4.3 Update app/development runbooks, repository run conventions, and checked-in launch tooling to remove mock defines and direct manual QA to Flights; verify instructions with a normal simulator or emulator launch and recorded replay.

## 5. End-to-end verification

- [x] 5.1 Validate on physical Android and iOS devices: fresh fix and pressure, denied permissions and recovery, and missing sensor behavior. Validate preferred and alternate accessory reconnect, no-sample timeout, phone fallback, and interruption with supported physical Android hardware, including a release build; record evidence or the exact hardware gate that remains blocked.
- [x] 5.2 Verify offline startup and replay, combined sensor-to-cockpit behavior, and foreground lifecycle; record applicable native pipeline timing and retry behavior. Run OpenSpec strict validation before archive.

## Workflow follow-up

- Hand off `apps/mobile/lib/services/telemetry/active_airspace_telemetry.dart` and the reusable sequences in `apps/mobile/test/fixtures/active_airspace_sequences.dart` to `mobile-airspace-runtime`. Do not claim mobile airspace warnings are available before that change passes its combined release gate.
- During archive, ensure the fully retired simulation-overlay capability does not leave an invalid empty active spec or stale purpose text; validate the promoted specs before commit and PR.
