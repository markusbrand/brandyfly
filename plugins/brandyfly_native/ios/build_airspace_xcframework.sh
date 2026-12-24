#!/usr/bin/env bash
set -euo pipefail

fail() { printf 'BrandyFly iOS: %s\n' "$*" >&2; exit 1; }

[[ $# -eq 0 ]] || fail 'Usage: bash build_airspace_xcframework.sh (optionally set BRANDYFLY_RUST_WORKSPACE)'
[[ $(uname -s) == Darwin ]] || fail 'Run this script on macOS with full Xcode selected.'
command -v cargo >/dev/null || fail 'Put Cargo on PATH and install the iOS Rust targets listed in README.md.'

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
ios_dir=$(pwd -P)
workspace=${BRANDYFLY_RUST_WORKSPACE:-"$ios_dir/../../.."}
[[ -f "$workspace/Cargo.toml" && -f "$workspace/Cargo.lock" &&
   -f "$workspace/crates/flight_core/Cargo.toml" && -f "$workspace/packages/contracts/Cargo.toml" ]] ||
    fail 'Use the full checkout or set BRANDYFLY_RUST_WORKSPACE to the matching checkout root.'
workspace=$(cd -- "$workspace" && pwd -P)
# Use the Android JNI header verbatim; no source-tree symlinks in the artifact.
header="$ios_dir/../android/src/main/cpp/airspace_runtime.h"
[[ -f "$header" ]] || fail 'The canonical C header is missing from this plugin source tree.'

device_sdk=$(xcrun --sdk iphoneos --show-sdk-path)
simulator_sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
min_ios=16.0 # Match Package.swift and the podspec.
module=BrandyflyAirspace
build_dir="$ios_dir/build/airspace"
cargo_dir="$build_dir/cargo-target"
output_dir="$ios_dir/brandyfly_native/Frameworks"
mkdir -p "$build_dir" "$output_dir"
stage=$(mktemp -d "$build_dir/stage.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT

build_archive() {
    local target=$1 sdk=$2
    (
        cd -- "$workspace"
        SDKROOT="$sdk" IPHONEOS_DEPLOYMENT_TARGET="$min_ios" \
            cargo rustc --locked --release --package flight_core --lib --crate-type staticlib \
                --target "$target" --target-dir "$cargo_dir"
    )

    # Check every thin archive before merging so a missing ABI in one slice fails packaging.
    xcrun nm -gjU "$cargo_dir/$target/release/libflight_core.a" > "$stage/symbols"
    local name
    for name in open close replace_openair clear evaluate candidate_text; do
        grep -Fxq "_airspace_runtime_$name" "$stage/symbols" ||
            fail "$target archive does not define airspace_runtime_$name."
    done
}

make_framework() {
    local framework=$1
    mkdir -p "$framework/Headers" "$framework/Modules"
    cp "$header" "$framework/Headers/airspace_runtime.h"
    cat > "$framework/Modules/module.modulemap" <<EOF
framework module $module {
    umbrella header "airspace_runtime.h"
    export *
}
EOF
    cat > "$framework/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$module</string>
    <key>CFBundleIdentifier</key><string>rocks.brandstaetter.brandyfly.airspace</string>
    <key>CFBundleName</key><string>$module</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>MinimumOSVersion</key><string>$min_ios</string>
</dict>
</plist>
EOF
}

build_archive aarch64-apple-ios "$device_sdk"
build_archive aarch64-apple-ios-sim "$simulator_sdk"
build_archive x86_64-apple-ios "$simulator_sdk"

device_framework="$stage/device/$module.framework"
simulator_framework="$stage/simulator/$module.framework"
make_framework "$device_framework"
make_framework "$simulator_framework"
cp "$cargo_dir/aarch64-apple-ios/release/libflight_core.a" "$device_framework/$module"
xcrun lipo -create \
    "$cargo_dir/aarch64-apple-ios-sim/release/libflight_core.a" \
    "$cargo_dir/x86_64-apple-ios/release/libflight_core.a" \
    -output "$simulator_framework/$module"

# Static framework slices provide the same Clang module lookup in SwiftPM and CocoaPods.
xcframework="$module.xcframework"
xcodebuild -create-xcframework -framework "$device_framework" -framework "$simulator_framework" \
    -output "$stage/$xcframework"
rm -rf -- "$output_dir/$xcframework"
mv "$stage/$xcframework" "$output_dir/$xcframework"
printf 'Generated %s\n' "$output_dir/$xcframework"
