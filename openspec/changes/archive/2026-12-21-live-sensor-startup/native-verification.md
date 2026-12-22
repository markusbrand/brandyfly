# Native provider verification

Run the diagnostic app (not the BrandyFly cockpit) from `plugins/brandyfly_native/example`:

```sh
flutter run -d <device> -t integration_test/phone_sensor_probe.dart
```

The probe displays and logs domain/status changes, not coordinates or pressure readings.

## Android — API 34 x86_64 emulators

- Fresh install: the location prompt appeared. Denying it left GNSS at `permissionDenied`; the emulated pressure domain reached `sample` independently.
- Opened the example's App Info and granted coarse and fine location through `adb shell pm grant` while it was in Settings. Returning to the *same process* produced GNSS `waiting` and resumed pressure samples. Turning system location off and on produced `disabled` then `waiting`; `adb emu geo fix` subsequently produced `sample`.
- In a second AVD with `hw.sensors.pressure=no`, the probe reported `barometric: missingHardware` while GNSS went from `waiting` to `sample` after an injected fix.
- Plugin and example debug builds succeeded. The plugin Dart suite passed (23 tests), including malformed/missing fields, stale samples, and a missing native plugin.

## iOS — native verification pending (task 1.3)

The Linux host has no Xcode, Apple SDK, or iOS target. The Swift provider has not been built or exercised on iOS. See the [standalone Mac verification handoff](ios-verification.md) for the simulator and physical-iPhone checks. The Dart plugin suite passed on Linux, including a missing native plugin; this is not native iOS evidence.

## Android SkyDrop 1 and live selection — automated verification

- The Android adapter uses a bonded Bluetooth Classic RFCOMM socket, publishing only verified LK8EX1 measurements. The focused Kotlin tests passed split/trailing frames and EOF, no-sample connections, malformed/unverified frames, connect/read failure, and closing an in-flight attempt. The phone-pressure test checked warm-up, gap, and discontinuity handling. The full Kotlin suite also hit the existing `AudioTrack.getMinBufferSize not mocked` error in the audio test.
- The Flutter tests passed local preference/history storage, reconnect order, silent-accessory timeout and backoff, Bluetooth/permission/foreground interruption, stale attempt rejection, independent domain expiry, and fallback to warm phone data. The bridge tests passed the unsupported accessory path (including the result returned by the iOS adapter).
- The accessory picker is marked experimental. Selected native data is wired to the cockpit, recording, and eligible telemetry consumers.

## Offline Android cockpit and replay — tasks 4.1–4.3

- Launched the standard debug app with no mock flags on a fresh API 34 x86_64 AVD with GPS and pressure disabled, Android location off, airplane mode on, and Wi-Fi and mobile data off. The app opened in LIVE/STANDBY with no pilot marker, unavailable instruments, and a liner identifying both missing barometer and disabled GPS.
- Opened **Flights → Krippenstein - Bad Aussee (Sample) → Replay Flight**. The HUD advanced from `00:02` to `00:13` and the displayed speed changed from `8.1` to `4.5 km/h`. The live liner stayed hidden on pause. Closing replay immediately restored LIVE/STANDBY, the sensor liner, and unavailable readings.
- The missing-plugin widget test (`apps/mobile/test/platform_fallback_integration_test.dart`) covers the same replay lifecycle and confirms that replay adds no points even with live recording manually armed. The complete mobile Flutter suite passed (808 passed, 1 skipped), and the native plugin Dart suite passed (22 after obsolete mock-channel tests were removed).

## Combined live pipeline and foreground lifecycle — task 5.2

- `apps/mobile/test/live_sensor_cockpit_integration_test.dart` drives the full `BrandyFlyApp` with a fake native provider. Independent phone pressure and GNSS samples enable instruments, vario audio, thermal assistant state, and recording only once their inputs are usable. A foreground interruption clears live readings and shows the sensor liner without resetting recording or fabricating a track point. Resume refreshes capabilities; fresh samples hide the liner and continue recording. A SkyDrop-style unknown-reference altitude handover clears vertical RTL fields, keeps horizontal guidance and measured climb, and compatible phone samples restore vertical fields after the accessory interrupts.
- On the API 34 x86_64 emulator, the normal Android debug build started offline in live mode without mock flags. Pressure acquisition reached `sample` 113 ms after app start (probe log timestamps). The first simulated GPS fix was delivered by the emulator provider about 4.4 s after `adb emu geo fix` (subsequent fixes at 1 s intervals); the native callback reached the Dart probe 3 ms after delivery. Sending the app to the background emitted `interrupted` for both domains and hid the pilot marker; resuming showed `Waiting for GPS fix` with speed unavailable and pressure still usable. A fresh injected fix hid the liner, restored the pilot marker, and returned the app to live use. The emulator pressure sensor reads 1013.25 hPa, so its standard-pressure altitude is 0 m; no terrain-relative or calibrated altitude was inferred.
- Retry and expiry behavior is exercised with fake clocks: 5 s freshness per domain, 8 s bounded accessory attempt timeout, 15 s backoff after exhausting eligible devices, cancellation on radio/permission/foreground loss, and immediate phone fallback. See `accessory_reconnect_test.dart`, `live_sensor_session_test.dart`, and `live_cockpit_feed_test.dart`.

## Physical and release hardware gates — task 5.1

Task 5.1 is closed with the following hardware gates recorded as blocked on Bosgame:

- No physical Android device was visible to `adb`; only emulators were attached. Real GNSS/pressure hardware sampling, actual permission/Settings recovery, and a phone without a barometer remain unverified on physical hardware. The API 34 emulator instead covered both sensors, the missing-barometer AVD, permission denial/recovery, and screen-off/foreground behavior; emulator timing is not a release-hardware measurement.
- A physical Android test setup with a preferred and an alternate supported bonded SkyDrop 1 is needed to verify real reconnect, no-sample timeout, warm phone fallback, and radio/permission interruptions in a release build. Fake-clock and emulator results do not close this gate.
- Physical iPhone and iOS simulator checks require an iPhone and the Mac/Xcode handoff linked above. Native iOS verification remains deferred in task 1.3; this Linux host cannot build or run the Swift provider.
