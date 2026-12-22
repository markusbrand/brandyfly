# BrandyFly Local Run Guidelines

Always follow these guidelines when asked to start the paragliding vario application locally.

## Starting the Mobile App

Run the paragliding vario application on authentic target environments (Android Emulator or physical device on Linux, iOS Simulator on macOS):

- **Command (Android Emulator / Device)**: `flutter run -d <android-device-id>`
  - If the emulator is not already running, launch it with: `~/Android/Sdk/emulator/emulator -avd brandyfly_test_device -gpu host -no-snapshot` (detached when started from a script). Never use `-gpu swiftshader_indirect` (map labels render pink/green/red or not at all) and do not restore the quick-boot snapshot (crashes with host GPU). See `docs/development.md` → "Emulator GPU and snapshot pitfalls".
- **Default on MacBook / macOS devices**: It is always recommended to clone the repository locally and run the app locally in the iOS Simulator.
- **Command (iOS Simulator on macOS)**: `flutter run -d iPhone` (or specify `-d "iPhone 17"`)
  - **Simulator window visibility**: On macOS (Xcode 16+ / 27+), standalone `Simulator.app` is superseded by **Device Hub** (`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`). Starting the simulator via CLI or Flutter boots it headless in the background. To ensure the emulator window is visible:
    1. If not already booted: `xcrun simctl boot "iPhone 17"` (install platform runtime via `xcodebuild -downloadPlatform iOS` if needed).
    2. Open and focus Device Hub: `open "/Applications/Xcode.app/Contents/Applications/DeviceHub.app"` and `osascript -e 'tell application "DeviceHub" to activate'` (or fallback to `open -a Simulator`).
- **Cockpit QA**: The app starts live. For a repeatable or sensorless check, open **Flights** and tap **Replay Flight** on a local recording such as the bundled Krippenstein – Bad Aussee sample. Pause and close replay to check the return to live sensor status.
- **Working Directory**: `apps/mobile` (`/Users/mbrandstaetter/Projects/private/brandyfly/apps/mobile` on macOS, `/home/markus/Projects/private/brandyfly/apps/mobile` on Linux)
- **Tool Options**:
  - `IsDaemon: true`
  - `RunPersistent: true`
  - `WaitMsBeforeAsync: 10000`

## Active Window / Process Behavior

- If the user actively closes the application window or emulator, the command execution task will finish.
- **DO NOT** restart the application automatically upon window closure/exit unless explicitly requested by the user.

## OpenSpec Workflow Guidelines

In this repository, follow the standard OpenSpec specification-driven change management workflow:

- Use `openspec` / `npx openspec` CLI for managing changes and specifications under `openspec/changes/<change-name>/`.
- Create and validate planning artifacts (`proposal.md`, `specs/`, `design.md`, `tasks.md`) before implementation.
- Validate specs and changes with `npx openspec validate --all --strict`.
- Archive completed changes with `npx openspec archive <change-name>`.

