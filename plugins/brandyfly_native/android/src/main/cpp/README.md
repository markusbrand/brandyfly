# Android airspace production JNI

AGP drives CMake once per ABI/configuration. Cargo builds `flight_core` as a
static archive (`--locked`; dev for Debug, release otherwise). The NDK links it
into `libbrandyfly_airspace.so`; only that shared library is packaged. The link
requires all six `airspace_runtime_*` symbols. `JNI_OnLoad` registers the private
`AndroidAirspaceJni` methods; only `JNI_OnLoad` and the Rust ABI need dynamic
exports. The default Android shrinker rules keep classes and names with native
methods; a custom shrinker configuration must preserve this binding's JVM name
and native signatures.

The repository's path dependency finds the Rust workspace relative to the
plugin, not the app. A hosted plugin does not contain the workspace or a
prebuilt evaluator. Hosted builds need a separately provisioned checkout
matching the plugin's ABI, with `BRANDYFLY_RUST_WORKSPACE=/absolute/path/to/checkout`
in the Gradle environment (or `-PbrandyflyRustWorkspace=/absolute/path/to/checkout`).
Missing sources fail Android native configuration; there is no stub artifact.

## Kotlin API for the serial worker

- `AndroidAirspaceNative.open(): AndroidAirspaceNative?` lazily loads the library
  and opens an empty Rust runtime. Null means evaluator unavailable (including
  load or link failure); never fall back to a fixture or a second evaluator.
- `replaceOpenAir(bytes: ByteArray?): LoadStatus` synchronously replaces and
  indexes the configured local UTF-8 bytes. Pass null for absent or unreadable
  configuration (`UNAVAILABLE`). Empty or rejected bytes return `REJECTED`.
  Every replacement invalidates the previous selection, even on failure.
- `clear()` drops the selection. `close()` is idempotent and releases the runtime.
  After close, replace reports `UNAVAILABLE`, clear does nothing, and evaluate
  and candidate lookup return null. Do not share a handle between workers or
  race any operation with close.
- `evaluate(input: Input): Evaluation?` consumes the input timestamp, nullable
  latitude/longitude (both required for position), altitude in meters with its
  declared `AltitudeReference`, QNH in hPa, terrain elevation in MSL meters,
  track in degrees, groundspeed in m/s, and glide ratio. Nulls become absent
  presence bits; zero terrain is present. Rust handles altitude conversion and
  input validity. `Input.timestampMs` and `Evaluation.datasetGeneration` are
  `Long` carriers of exact Rust `u64` bits (`toULong()` for unsigned use); do not
  route them through `Double`. Generation starts at zero and advances on every
  replacement or clear; it is local to the opened runtime.
- A live evaluation includes its dataset generation even when unavailable.
  `proximityAvailable = false` / `alertLevel = null` is **not** `CLEAR`.
  `candidate` contains proximity metrics only when Rust returns a current
  candidate. `projectionStatus` independently reports `UNAVAILABLE`,
  `NO_INTERSECTION`, or `INTERSECTION`; only the last has `intersection` metrics.
- `candidateText(generation: Long, index: Long, field: IdentityField): String?`
  reads `ID`, `DISPLAY_NAME`, or `CLASS_LABEL` using the result's generation and
  its current or projected one-based candidate index. Indices preserve the
  entire `u32` range in `Long`. Lookup returns null for stale generation,
  invalid index, or empty identity text. UTF-8 is decoded in Kotlin (not JNI
  modified UTF-8). Resolve identity on the same worker before replacing data.

## Android method channel (v1)

Use `brandyfly_native` with Flutter's default `StandardMethodCodec`. These are
separate from the legacy airspace methods. Call `airspaceRuntimeOpen` first;
each engine attachment owns a fresh serial worker and initially has no selected
file. Operations and identity lookups run in worker order. Engine detach skips
queued work, suppresses outstanding replies, and closes the handle on the worker
after any operation already running. A new attachment does not inherit data.

| Method | Arguments | Success reply |
| --- | --- | --- |
| `airspaceRuntimeOpen` | null (no arguments) | `{status: "AVAILABLE" \| "UNAVAILABLE"}`. `AVAILABLE` means the evaluator opened, not that a dataset is loaded. Idempotent once open. |
| `airspaceRuntimeReplaceOpenAir` | raw `Uint8List` of configured local UTF-8 OpenAir bytes, or null for missing/unreadable data | `{status: "LOADED" \| "REJECTED" \| "UNAVAILABLE"}`. Empty, invalid UTF-8, or rejected OpenAir is `REJECTED`; null or no open evaluator is `UNAVAILABLE`. |
| `airspaceRuntimeEvaluate` | input map below | evaluation map below |
| `airspaceRuntimeClear` | null (no arguments) | `{status: "CLEARED" \| "UNAVAILABLE"}`. `CLEARED` means the dataset was dropped, not a proximity alert level. |

Every replacement invalidates the previous selection, even if rejected or of
the wrong argument type. No path, text string, byte list, or fixture selector
is accepted. Malformed channel arguments return a `bad_arguments` platform
error with null details, not a result from prior inputs.

Evaluation accepts exactly these keys (only `timestampMs` is required):

| Key | Type / units |
| --- | --- |
| `timestampMs` | codec integer (32- or 64-bit, sign-extended to 64 bits as needed); passed as exact Rust `u64` bits, never as a double |
| `latitude`, `longitude` | nullable numbers in degrees, both needed for position |
| `altitudeM` | nullable number in meters |
| `altitudeReference` | nullable string: `MSL`, `STANDARD_PRESSURE`, or `UNKNOWN` (same as null/omitted) |
| `qnhHpa` | nullable number in hPa |
| `terrainElevationMsl` | nullable number in MSL meters; zero is present |
| `trackHeadingDeg` | nullable number in degrees |
| `groundspeedMps` | nullable number in m/s |
| `glideRatio` | nullable number, dimensionless |

Numbers are finite codec integers or doubles. Omitted or explicitly null optional
fields are absent, never defaulted to telemetry values. Rust determines input
usability (ranges, altitude reference/QNH, and projection eligibility).

Evaluation always replies with these keys on success:

```text
{
  datasetGeneration: int?,
  proximity: {
    available: bool,
    alertLevel: ("CLEAR" | "ADVISORY" | "WARNING" | "VIOLATION")?,
    candidate: {
      index: int, identity: {id: String?, displayName: String?, classLabel: String?},
      horizontalSeparationM: double, verticalSeparationM: double, total3dDistanceM: double,
      insideHorizontal: bool, insideVertical: bool, floorMslM: double, ceilingMslM: double
    }?
  },
  projection: {
    status: "UNAVAILABLE" | "NO_INTERSECTION" | "INTERSECTION",
    intersection: {
      index: int, identity: {id: String?, displayName: String?, classLabel: String?},
      entryDistanceM: double, timeToEntryS: double
    }?
  }
}
```

A missing/unopened evaluator has null `datasetGeneration`, unavailable proximity
(null alert and candidate), and `UNAVAILABLE` projection (null intersection).
An open evaluator reports its generation even with no dataset or unusable inputs.
The generation carries exact Rust `u64` bits in a signed codec integer. Candidate
and intersection indices are one-based within that generation; identity is
resolved separately for each within the same evaluation operation, with null for
missing text. A valid proximity result need not have a candidate, and projection
can be unavailable even when proximity is valid. Only `INTERSECTION` carries an
intersection. Unavailable is never `CLEAR` or `NO_INTERSECTION`.

## Local and CI prerequisites

Use the existing Flutter/JDK/Android SDK setup and a Cargo/Rust toolchain on
`PATH` that supports edition 2024. The Android CI job (not just the separate
Rust job) needs a full checkout, Cargo, both Rust targets, and these Android SDK
packages. With SDK licenses already accepted and `sdkmanager` on `PATH`:

```sh
rustup target add aarch64-linux-android x86_64-linux-android
sdkmanager 'platforms;android-36' 'ndk;28.2.13676358' 'cmake;3.22.1'
```

Run from the checkout root to build both APK variants. Explicitly select these
targets in CI and for release packaging: the library's ABI filters do not set
the consuming app's ABI policy (32-bit ARM is not supported by this evaluator).

```sh
cd apps/mobile
flutter clean
flutter pub get
flutter build apk --debug --target-platform=android-arm64,android-x64
flutter build apk --release --target-platform=android-arm64,android-x64
```

From `apps/mobile`, verify both APKs (Linux example; use the corresponding NDK
host directory on macOS):

```sh
set -eu
ndk_bin="$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin"
for mode in debug release; do
  for abi in arm64-v8a x86_64; do
    entry="lib/$abi/libbrandyfly_airspace.so"
    out="build/airspace-apk-check/$mode/$entry"
    mkdir -p "$(dirname "$out")"
    unzip -p "build/app/outputs/flutter-apk/app-$mode.apk" "$entry" > "$out"
    "$ndk_bin/llvm-readelf" -h "$out" | grep 'Machine:'
    symbols=$("$ndk_bin/llvm-nm" --dynamic --defined-only "$out")
    for symbol in JNI_OnLoad airspace_runtime_open airspace_runtime_close \
        airspace_runtime_replace_openair airspace_runtime_clear \
        airspace_runtime_evaluate airspace_runtime_candidate_text; do
      printf '%s\n' "$symbols" | grep -q " ${symbol}$"
    done
  done
done
```

Expect AArch64 for `arm64-v8a` and x86-64 for `x86_64` in each mode.
