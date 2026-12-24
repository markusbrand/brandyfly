#ifndef BRANDYFLY_AIRSPACE_RUNTIME_H
#define BRANDYFLY_AIRSPACE_RUNTIME_H

#include <stddef.h>
#include <stdint.h>

// Production C ABI from crates/flight_core/src/airspace/ffi.rs. Keep natural
// alignment and use uint8_t for Rust repr(u8) enums, not a C enum or bool.
typedef struct AirspaceRuntime AirspaceRuntime;
typedef uint8_t AirspaceLoadStatus;
typedef uint8_t AirspaceProjectionStatus;

typedef struct {
    double latitude;
    double longitude;
    double altitude_m;
    double qnh_hpa;
    double terrain_elevation_msl;
    double track_heading_deg;
    double groundspeed_mps;
    double glide_ratio;
    uint64_t timestamp_ms;
    uint32_t present;
    uint8_t altitude_reference;
} AirspaceRuntimeInput;

typedef struct {
    uint64_t dataset_generation;
    uint8_t proximity_available;
    uint32_t candidate_index;
    uint8_t alert_level;
    double horizontal_separation_m;
    double vertical_separation_m;
    double total_3d_distance_m;
    uint8_t is_inside_horizontal;
    uint8_t is_inside_vertical;
    double floor_msl_m;
    double ceiling_msl_m;
    AirspaceProjectionStatus projection_status;
    uint32_t projected_candidate_index;
    double projected_entry_distance_m;
    double projected_time_to_entry_s;
} AirspaceRuntimeOutput;

AirspaceRuntime *airspace_runtime_open(void);
void airspace_runtime_close(AirspaceRuntime *runtime);
AirspaceLoadStatus airspace_runtime_replace_openair(
    AirspaceRuntime *runtime, const uint8_t *data, size_t len);
void airspace_runtime_clear(AirspaceRuntime *runtime);
AirspaceRuntimeOutput airspace_runtime_evaluate(AirspaceRuntime *runtime, AirspaceRuntimeInput input);
size_t airspace_runtime_candidate_text(const AirspaceRuntime *runtime, uint64_t generation,
                                       uint32_t index, uint8_t field, uint8_t *buffer,
                                       size_t capacity);

#endif
