#!/usr/bin/env bash
set -euo pipefail

fail() { printf 'BrandyFly iOS XCTest: %s\n' "$*" >&2; exit 1; }

[[ $# -eq 0 ]] || fail 'Usage: FLUTTER_ROOT=... SIMULATOR_UDID=... bash test_airspace_xctest.sh'
[[ $(uname -s) == Darwin ]] || fail 'Run this script on macOS with full Xcode selected.'
: "${FLUTTER_ROOT:?Set FLUTTER_ROOT to the SDK used to build the app}"
: "${SIMULATOR_UDID:?Set SIMULATOR_UDID to a booted iPhone Simulator}"

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
mobile_dir=$(cd -- ../../../apps/mobile && pwd -P)
package="$mobile_dir/ios/Flutter/ephemeral/Packages/.packages/brandyfly_native"
engine="$FLUTTER_ROOT/bin/cache/artifacts/engine/ios/Flutter.xcframework"
[[ -f "$package/Package.swift" ]] || fail 'Build the Simulator app with Flutter SwiftPM enabled first.'
[[ -f "$package/Frameworks/BrandyflyAirspace.xcframework/Info.plist" ]] ||
    fail 'Generate the Rust XCFramework before building the Simulator app.'
[[ -f "$engine/Info.plist" ]] || fail "Debug iOS engine not found at $engine. Check FLUTTER_ROOT and the iOS engine cache."

mkdir -p "$mobile_dir/build"
stage=$(mktemp -d "$mobile_dir/build/native-airspace-xctest.XXXXXX")
printf 'Staging XCTest package in %s\n' "$stage"
ditto "$(cd -- "$package" && pwd -P)" "$stage/brandyfly_native"
mkdir "$stage/FlutterFramework"
ditto "$engine" "$stage/FlutterFramework/Flutter.xcframework"
cat > "$stage/FlutterFramework/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FlutterFramework",
    products: [.library(name: "FlutterFramework", targets: ["Flutter"])],
    targets: [.binaryTarget(name: "Flutter", path: "Flutter.xcframework")]
)
SWIFT

cd -- "$stage/brandyfly_native"
scheme=${AIRSPACE_XCTEST_SCHEME:-brandyfly-native}
if ! xcodebuild test -scheme "$scheme" -configuration Debug \
    -destination "platform=iOS Simulator,id=$SIMULATOR_UDID" \
    -derivedDataPath "$stage/DerivedData" -resultBundlePath "$stage/TestResults.xcresult" \
    -parallel-testing-enabled NO \
    -only-testing:BrandyflyNativeTests/IosAirspaceChannelTests/testNilOpenLeavesRuntimeUnavailable \
    2>&1 | tee "$stage/xcodebuild.log"; then
    printf 'xcodebuild test failed; listing schemes in the staged package:\n' >&2
    xcodebuild -list >&2 || true
    fail "Scheme '$scheme' did not complete successfully. See $stage/xcodebuild.log."
fi

# Xcode can exit successfully even if the scheme/filter selects no tests.
grep -Eq "Test Case '-\[([^]]*\.)?IosAirspaceChannelTests testNilOpenLeavesRuntimeUnavailable\]' passed" \
    "$stage/xcodebuild.log" || fail "No passing nil-open XCTest recorded. See $stage/xcodebuild.log."
cd -- "$mobile_dir"
rm -rf -- "$stage"
