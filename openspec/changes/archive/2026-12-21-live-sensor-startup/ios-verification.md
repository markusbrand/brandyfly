# iOS verification handoff (Mac with Xcode)

Owner: the tester with access to Xcode and a physical iPhone. This is a standalone runbook for `live-sensor-startup`, not a second definition of the requirements. Track native simulator coverage in task 1.3 and physical-device coverage in task 5.1. Both are still open. The Bosgame Linux host could run the Dart bridge tests but could not build or exercise the Swift adapter.

## Setup

1. Check out `feature/live-sensor-startup` at the revision under test. Record the commit SHA, Xcode and Flutter versions, and iOS version and device model (no serial numbers).
2. Open the iOS Simulator through Xcode Device Hub on current Xcode, or use `open -a Simulator` where available. Confirm the target appears in `flutter devices`.
3. From `plugins/brandyfly_native/example`, run `flutter pub get`, then `flutter run -d <device-id> -t integration_test/phone_sensor_probe.dart`. The diagnostic reports domain/status changes without printing coordinates or pressure readings. It does not depend on cockpit integration, map data, or Bluetooth.

## Simulator — task 1.3

| Check | Expected result |
| --- | --- |
| Clean install, start the probe | Launch succeeds and requests while-in-use location. An unavailable altimeter reports `barometric: missingHardware` without stopping GNSS. |
| Deny location | GNSS reports `permissionDenied`; the probe remains responsive. |
| Enable precise while-in-use location in Settings and return to the same process, then inject a new simulator location | GNSS goes from `waiting` to `sample` without restarting the app. A fix from before the resumed acquisition does not count. |
| Send the app to the background, then resume and inject a fresh fix | Active acquisition is interrupted in the background and starts again on resume; a new fix reports `sample`. |

## Physical iPhone — task 5.1 (iOS portion)

- On a barometer-equipped iPhone, verify independent fresh GNSS and pressure samples on a clean startup, including with internet access disabled. Repeat location denial, recovery via Settings, and background/resume. Where Core Motion permission controls are exposed, verify denial leaves GNSS working and granting access resumes pressure.
- If a physical target without an altimeter is available, check that its missing-hardware result does not block GNSS. Otherwise record that hardware case as unavailable and keep the simulator result distinct.
- Once live cockpit integration is available, repeat with the normal BrandyFly build: the first real fix centers the map without waiting for pressure, missing readings stay unavailable, and explicit recorded replay from Flights works without contributing live samples. SkyDrop 1 is unsupported on iOS; do not treat simulator or phone sensor results as accessory validation.

## Evidence and closeout

Record each case as pass, fail, or blocked in [`native-verification.md`](native-verification.md), with the target and observed status transitions. Do not include private location data. Close task 1.3 only after running the native simulator checks; a Dart bridge test does not substitute for them. The physical iPhone results cover only the iOS portion of task 5.1; Android phone and physical SkyDrop/release checks remain separate.
