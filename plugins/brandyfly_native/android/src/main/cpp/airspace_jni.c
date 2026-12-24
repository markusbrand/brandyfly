#include <jni.h>
#include <string.h>

#include "airspace_runtime.h"

_Static_assert(sizeof(AirspaceRuntimeInput) == 80, "Rust input layout on Android 64-bit");
_Static_assert(sizeof(AirspaceRuntimeOutput) == 96, "Rust output layout on Android 64-bit");
_Static_assert(sizeof(jlong) == sizeof(uint64_t), "JNI must carry all u64 bits");

static AirspaceRuntime *runtime_from_handle(jlong handle) {
    return (AirspaceRuntime *)(intptr_t)handle;
}

static jlong runtime_open(JNIEnv *env, jobject binding) {
    (void)env;
    (void)binding;
    return (jlong)(intptr_t)airspace_runtime_open();
}

static void runtime_close(JNIEnv *env, jobject binding, jlong handle) {
    (void)env;
    (void)binding;
    airspace_runtime_close(runtime_from_handle(handle));
}

static jint runtime_replace_openair(JNIEnv *env, jobject binding, jlong handle, jbyteArray data) {
    (void)binding;
    AirspaceRuntime *runtime = runtime_from_handle(handle);
    if (data == NULL) {
        return airspace_runtime_replace_openair(runtime, NULL, 0);
    }
    jsize len = (*env)->GetArrayLength(env, data);
    if (len == 0) {
        // A selected empty file is rejected by Rust, not treated as missing.
        const uint8_t empty = 0;
        return airspace_runtime_replace_openair(runtime, &empty, 0);
    }
    jbyte *bytes = (*env)->GetByteArrayElements(env, data, NULL);
    if (bytes == NULL) {
        // Even a JNI allocation failure must invalidate the old selection.
        airspace_runtime_clear(runtime);
        return 0;
    }
    AirspaceLoadStatus status = airspace_runtime_replace_openair(runtime, (const uint8_t *)bytes,
                                                                (size_t)len);
    (*env)->ReleaseByteArrayElements(env, data, bytes, JNI_ABORT);
    return status;
}

static void runtime_clear(JNIEnv *env, jobject binding, jlong handle) {
    (void)env;
    (void)binding;
    airspace_runtime_clear(runtime_from_handle(handle));
}

static void runtime_evaluate(JNIEnv *env, jobject binding, jlong handle, jdouble latitude,
                             jdouble longitude, jdouble altitude_m, jdouble qnh_hpa,
                             jdouble terrain_elevation_msl, jdouble track_heading_deg,
                             jdouble groundspeed_mps, jdouble glide_ratio, jlong timestamp_ms,
                             jint present, jint altitude_reference, jlongArray flags,
                             jdoubleArray metrics) {
    (void)binding;
    AirspaceRuntimeInput input = {
        .latitude = latitude,
        .longitude = longitude,
        .altitude_m = altitude_m,
        .qnh_hpa = qnh_hpa,
        .terrain_elevation_msl = terrain_elevation_msl,
        .track_heading_deg = track_heading_deg,
        .groundspeed_mps = groundspeed_mps,
        .glide_ratio = glide_ratio,
        .timestamp_ms = (uint64_t)timestamp_ms,
        .present = (uint32_t)present,
        .altitude_reference = (uint8_t)altitude_reference,
    };
    AirspaceRuntimeOutput out = airspace_runtime_evaluate(runtime_from_handle(handle), input);

    // Private wire layout, decoded by AndroidAirspaceNative.evaluate. IDs and
    // generations never travel through the floating-point metrics array.
    jlong values[] = {
        0, out.proximity_available, out.candidate_index, out.alert_level,
        out.is_inside_horizontal, out.is_inside_vertical, out.projection_status,
        out.projected_candidate_index,
    };
    memcpy(&values[0], &out.dataset_generation, sizeof(values[0]));
    const jdouble distances[] = {
        out.horizontal_separation_m, out.vertical_separation_m, out.total_3d_distance_m,
        out.floor_msl_m, out.ceiling_msl_m, out.projected_entry_distance_m,
        out.projected_time_to_entry_s,
    };
    (*env)->SetLongArrayRegion(env, flags, 0, sizeof(values) / sizeof(values[0]), values);
    if (!(*env)->ExceptionCheck(env)) {
        (*env)->SetDoubleArrayRegion(env, metrics, 0,
                                     sizeof(distances) / sizeof(distances[0]), distances);
    }
}

static jbyteArray runtime_candidate_text(JNIEnv *env, jobject binding, jlong handle,
                                         jlong generation, jlong index, jint field) {
    (void)binding;
    if (index <= 0 || index > UINT32_MAX || field < 0 || field > 2) {
        return NULL;
    }
    const AirspaceRuntime *runtime = runtime_from_handle(handle);
    size_t len = airspace_runtime_candidate_text(runtime, (uint64_t)generation, (uint32_t)index,
                                                 (uint8_t)field, NULL, 0);
    if (len == 0 || len > INT32_MAX) {
        return NULL;
    }
    jbyteArray text = (*env)->NewByteArray(env, (jsize)len);
    if (text == NULL) {
        return NULL;
    }
    jbyte *bytes = (*env)->GetByteArrayElements(env, text, NULL);
    if (bytes == NULL) {
        return NULL;
    }
    size_t copied = airspace_runtime_candidate_text(runtime, (uint64_t)generation, (uint32_t)index,
                                                    (uint8_t)field, (uint8_t *)bytes, len);
    (*env)->ReleaseByteArrayElements(env, text, bytes, copied == len ? 0 : JNI_ABORT);
    return copied == len ? text : NULL;
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
    (void)reserved;
    JNIEnv *env = NULL;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        return JNI_ERR;
    }
    jclass binding = (*env)->FindClass(env,
        "rocks/brandstaetter/brandyfly_native/AndroidAirspaceJni");
    if (binding == NULL) {
        return JNI_ERR;
    }
    static const JNINativeMethod methods[] = {
        {"open", "()J", (void *)runtime_open},
        {"close", "(J)V", (void *)runtime_close},
        {"replaceOpenAir", "(J[B)I", (void *)runtime_replace_openair},
        {"clear", "(J)V", (void *)runtime_clear},
        {"evaluate", "(JDDDDDDDDJII[J[D)V", (void *)runtime_evaluate},
        {"candidateText", "(JJJI)[B", (void *)runtime_candidate_text},
    };
    jint result = (*env)->RegisterNatives(env, binding, methods, sizeof(methods) / sizeof(methods[0]));
    (*env)->DeleteLocalRef(env, binding);
    return result == JNI_OK ? JNI_VERSION_1_6 : JNI_ERR;
}
