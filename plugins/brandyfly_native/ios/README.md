# Build the iOS Rust airspace XCFramework

Use a full BrandyFly checkout on macOS, with full Xcode 15 or later selected,
the iOS and iOS Simulator SDKs available, and a Rust toolchain on `PATH` that
supports edition 2024. The Flutter app also needs its usual Flutter toolchain
and CocoaPods if the selected dependency path uses pods.

From the repository root, before SwiftPM resolution or `pod install`:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer # adjust for your Xcode
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
bash plugins/brandyfly_native/ios/build_airspace_xcframework.sh
```

The script builds locked, release Rust static archives for iOS 16.0 or later,
checks all six ABI symbols in each archive, and merges only the two Simulator
archives with `lipo`. It packages the static frameworks in
`ios/brandyfly_native/Frameworks/BrandyflyAirspace.xcframework` (plugin-relative).
Both the SwiftPM binary target and the podspec use this exact artifact; the Rust
archive uses the release profile even in a Flutter debug build. Re-run the
script after changing the Rust sources, canonical header or toolchain. Do not
commit the XCFramework or the intermediate archives under `ios/build/`.

The app's path dependency uses the checkout's generated artifact directly. A
hosted plugin package has neither the Rust workspace nor a prebuilt evaluator.
For a source-only plugin outside the checkout, provision a matching checkout and
run the script **in that plugin's source tree** with
`BRANDYFLY_RUST_WORKSPACE=/absolute/path/to/checkout` in the environment. The
script uses the plugin's own Android ABI header and writes the artifact next to
that plugin's `Package.swift`. Consumers need a writable plugin tree or a
separately provisioned copy containing the matching artifact. There is no
hosted binary download, automatic Cargo invocation by either package manager,
or stub package when the XCFramework is missing.

## Module and symbols

Use `import BrandyflyAirspace` from Swift, or
`#include <BrandyflyAirspace/airspace_runtime.h>` from C. Each slice's header is
copied byte-for-byte from `android/src/main/cpp/airspace_runtime.h`; there is
no separate iOS ABI declaration. The production C symbols are:

- `airspace_runtime_open`, `airspace_runtime_close`
- `airspace_runtime_replace_openair`, `airspace_runtime_clear`
- `airspace_runtime_evaluate`, `airspace_runtime_candidate_text`

Mach-O tools display these names with a leading underscore. The framework is
static: the Swift runtime links these functions directly, not via a separately
loaded framework at runtime.

## Packaging verification on macOS

From `plugins/brandyfly_native/ios`, inspect the slices and smoke-check Swift
import and static linkage without signing or launching an app:

```sh
set -eu
xcf=brandyfly_native/Frameworks/BrandyflyAirspace.xcframework
plutil -p "$xcf/Info.plist"
cat > build/airspace/import-check.swift <<'SWIFT'
import BrandyflyAirspace
let runtime = airspace_runtime_open()
airspace_runtime_close(runtime)
SWIFT
for target in arm64-apple-ios16.0 arm64-apple-ios16.0-simulator x86_64-apple-ios16.0-simulator; do
  case "$target" in
    *-simulator) sdk=iphonesimulator; slice=ios-arm64_x86_64-simulator ;;
    *) sdk=iphoneos; slice=ios-arm64 ;;
  esac
  cmp ../android/src/main/cpp/airspace_runtime.h \
    "$xcf/$slice/BrandyflyAirspace.framework/Headers/airspace_runtime.h"
  xcrun lipo -archs "$xcf/$slice/BrandyflyAirspace.framework/BrandyflyAirspace"
  xcrun --sdk "$sdk" swiftc -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" \
    -target "$target" -F "$xcf/$slice" -framework BrandyflyAirspace \
    build/airspace/import-check.swift -o "build/airspace/import-check-$target"
done
```

To check the Flutter integration, generate the artifact first. From
`apps/mobile`, run the following with SwiftPM enabled
(`flutter config --enable-swift-package-manager`). Repeat in a separate clean
checkout with SwiftPM disabled (`flutter config --no-enable-swift-package-manager`)
for the CocoaPods path; the Flutter setting is global, so restore it afterward.
Flutter generates its SwiftPM dependencies or sets up the Podfile and installs
pods as needed.

The macOS CI job generates the XCFramework, enables Flutter's SwiftPM support,
and runs these unsigned compile checks for the device and Simulator:

```sh
flutter config --enable-swift-package-manager
flutter pub get
flutter build ios --debug --no-codesign
flutter build ios --simulator --debug --no-codesign
```

For an additional unsigned release device compile, run
`flutter build ios --release --no-codesign`.

## Production channel verification on iOS Simulator

After the compile checks, macOS CI selects and boots one available iPhone Simulator
and uses its UDID for both the Flutter integration test and the native nil-open
XCTest. CI requires the Flutter lifecycle test to execute and pass without being
skipped.

To run the integration test locally after generating the XCFramework, boot an
iOS Simulator, set `SIMULATOR_UDID` to its device ID from `flutter devices`, and
run from `apps/mobile`:

```sh
flutter test integration_test/mobile_airspace_runtime_test.dart -d "$SIMULATOR_UDID" --reporter expanded
```

This exercises the registered Swift plugin and Rust evaluator with local test
data, including unavailable results before open or without a usable dataset.
It does not exercise a failed `airspace_runtime_open`. The missing shared-library
Dart define is Android-only; on iOS the evaluator is statically linked.

### Native nil-open XCTest

`IosAirspaceChannelTests` injects the production dispatcher's internal opener
with a closure returning `nil`. It checks that open, replacement, evaluation,
and clear all report unavailability rather than a clear result or a successful
clear. It does not go through Flutter registration or call the Rust opener;
run the integration test above separately for that coverage.

Use the package's own XCTest target so Xcode compiles `brandyfly_native` for
`@testable import`, without linking the static plugin into both Runner and its
hosted test bundle. The script stages the package selected by Flutter's plugin
symlink as a SwiftPM root, keeping the `../FlutterFramework` layout. The sibling
package vends the real debug engine from the Flutter SDK cache instead of
relying on the Runner scheme's prepare action. The script does not modify the
generated SwiftPM packages or app project.

After generating the Rust XCFramework and building the Simulator app with
SwiftPM enabled (see above), run from the repository root on macOS. Set
`SIMULATOR_UDID` to the booted iPhone Simulator's UDID. Use the same Flutter SDK
as the build, with its debug iOS engine already cached:

```sh
flutter_executable=$(command -v flutter)
FLUTTER_ROOT=$(python3 -c 'from pathlib import Path; import sys; print(Path(sys.argv[1]).resolve().parents[1])' "$flutter_executable")
FLUTTER_ROOT="$FLUTTER_ROOT" SIMULATOR_UDID="$SIMULATOR_UDID" \
  bash plugins/brandyfly_native/ios/test_airspace_xctest.sh
```

The script fails unless `IosAirspaceChannelTests.testNilOpenLeavesRuntimeUnavailable`
actually passes. If `xcodebuild test` fails, it lists the generated schemes and
retains the staging directory and build log for diagnosis. If your Xcode names
the testable scheme differently, set `AIRSPACE_XCTEST_SCHEME` to that scheme
(the default is `brandyfly-native`). Restore the global Flutter SwiftPM setting
afterward if you changed it.
