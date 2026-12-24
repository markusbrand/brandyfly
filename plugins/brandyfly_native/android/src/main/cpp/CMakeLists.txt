cmake_minimum_required(VERSION 3.22.1)
project(brandyfly_airspace LANGUAGES C)

if(ANDROID_ABI STREQUAL "arm64-v8a")
    set(rust_target aarch64-linux-android)
elseif(ANDROID_ABI STREQUAL "x86_64")
    set(rust_target x86_64-linux-android)
else()
    message(FATAL_ERROR "Unsupported BrandyFly airspace Android ABI: ${ANDROID_ABI}")
endif()

if(NOT EXISTS "${BRANDYFLY_RUST_WORKSPACE}/Cargo.toml" OR
   NOT EXISTS "${BRANDYFLY_RUST_WORKSPACE}/Cargo.lock" OR
   NOT EXISTS "${BRANDYFLY_RUST_WORKSPACE}/crates/flight_core/Cargo.toml" OR
   NOT EXISTS "${BRANDYFLY_RUST_WORKSPACE}/packages/contracts/Cargo.toml")
    message(FATAL_ERROR
        "BrandyFly Android requires the flight_core Rust workspace. "
        "Use the plugin in the full checkout or set BRANDYFLY_RUST_WORKSPACE "
        "(or Gradle property brandyflyRustWorkspace) to a matching checkout's root. "
        "A hosted plugin package does not include that workspace.")
endif()

find_program(CARGO_EXECUTABLE NAMES cargo NO_CMAKE_FIND_ROOT_PATH)
if(NOT CARGO_EXECUTABLE)
    message(FATAL_ERROR "Put Cargo on PATH and install the Rust target ${rust_target} before building BrandyFly Android.")
endif()

set(cargo_profile_args)
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
    set(cargo_profile debug)
else()
    set(cargo_profile release)
    list(APPEND cargo_profile_args --release)
endif()

# AGP configures a separate CMake binary directory for each ABI/configuration. Cargo
# checks its own inputs every native build; Ninja relinks when the archive changes.
set(cargo_target_dir "${CMAKE_CURRENT_BINARY_DIR}/cargo-target")
set(rust_archive "${cargo_target_dir}/${rust_target}/${cargo_profile}/libflight_core.a")
add_custom_target(flight_core_cargo
    COMMAND "${CARGO_EXECUTABLE}" rustc --locked
        --manifest-path "${BRANDYFLY_RUST_WORKSPACE}/Cargo.toml"
        --package flight_core --lib --crate-type staticlib
        --target "${rust_target}" --target-dir "${cargo_target_dir}" ${cargo_profile_args}
    WORKING_DIRECTORY "${BRANDYFLY_RUST_WORKSPACE}"
    BYPRODUCTS "${rust_archive}"
    VERBATIM)
add_library(flight_core STATIC IMPORTED)
set_target_properties(flight_core PROPERTIES IMPORTED_LOCATION "${rust_archive}")

# Cargo emits only a static archive. The NDK compiler performs the final Android
# link at the configured minSdk, and AGP packages only this shared library.
add_library(brandyfly_airspace SHARED airspace_jni.c)
target_compile_features(brandyfly_airspace PRIVATE c_std_11)
add_dependencies(brandyfly_airspace flight_core_cargo)
target_link_libraries(brandyfly_airspace PRIVATE flight_core dl log m)

# JNI_OnLoad registers local JNI functions; no Java_* exports are needed.
# Preserve the packaged Rust ABI exports and fail linking if any are missing.
set(runtime_symbols
    airspace_runtime_open
    airspace_runtime_close
    airspace_runtime_replace_openair
    airspace_runtime_clear
    airspace_runtime_evaluate
    airspace_runtime_candidate_text)
foreach(symbol IN LISTS runtime_symbols)
    target_link_options(brandyfly_airspace PRIVATE "LINKER:--undefined=${symbol}")
endforeach()
set(export_map "${CMAKE_CURRENT_BINARY_DIR}/airspace.exports")
string(JOIN ";\n    " exported_symbols JNI_OnLoad ${runtime_symbols})
file(GENERATE OUTPUT "${export_map}" CONTENT "{\n  global:\n    ${exported_symbols};\n  local: *;\n};\n")
set_property(TARGET brandyfly_airspace APPEND PROPERTY LINK_DEPENDS "${export_map}")
target_link_options(brandyfly_airspace PRIVATE
    "LINKER:--version-script=${export_map}"
    "LINKER:--no-undefined-version"
    "LINKER:--no-undefined")
