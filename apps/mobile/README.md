# BrandyFly mobile

Flutter flight computer for Android and iOS, with desktop and web targets for UI development. The app always starts in live mode.

## Running the app

The default container for running the app is the **Android emulator**. The map
rendering (MapLibre) is not supported on the Linux desktop target, so always run
on an Android emulator (or a physical Android/iOS device) for an authentic
environment.

From this directory:

```sh
flutter pub get
~/Android/Sdk/emulator/emulator -avd brandyfly_test_device -gpu host -no-snapshot
flutter run -d android
```

Use host GPU rendering and a cold boot: with `-gpu swiftshader_indirect` the map
labels render in pink/green/red or not at all, and restoring the quick-boot
snapshot with host GPU crashes the emulator. Details in
[`docs/development.md`](../../docs/development.md#emulator-gpu-and-snapshot-pitfalls).

## Cockpit QA with recorded flights

Wait for a live fix or check that the sensor liner identifies missing inputs. On a simulator or to demonstrate the cockpit offline, open **Flights** and tap **Replay Flight** for **Krippenstein - Bad Aussee (Sample)** or another local recording. The replay HUD updates as playback advances. Pause to check that the live sensor liner remains hidden; close replay to return immediately to the current live sensor status. No build flags are needed.

## Non-map previews

A raw UI preview without map support can be run on the Linux desktop:

```sh
flutter run -d linux
```

But note MapLibre is not supported on this platform, so the map area of the
flight screen will throw `UnsupportedError: MapLibre is not supported on this
platform.` Use the Android emulator instead.

For a browser preview:

```sh
flutter run -d web-server --web-port 8080
```

On preview targets without native sensor plugins, live readings are unavailable. Use the same Flights replay workflow to exercise supported cockpit UI.
