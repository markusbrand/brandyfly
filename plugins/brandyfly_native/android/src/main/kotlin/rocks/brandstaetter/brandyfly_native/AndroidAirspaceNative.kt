package rocks.brandstaetter.brandyfly_native

/** Owns one production evaluator. Open, use and close on the same serial worker. */
internal class AndroidAirspaceNative private constructor(private var handle: Long) : AutoCloseable {
    enum class AltitudeReference(internal val code: Int) { UNKNOWN(0), MSL(1), STANDARD_PRESSURE(2) }
    enum class LoadStatus { UNAVAILABLE, LOADED, REJECTED }
    enum class AlertLevel { CLEAR, ADVISORY, WARNING, VIOLATION }
    enum class ProjectionStatus { UNAVAILABLE, NO_INTERSECTION, INTERSECTION }
    enum class IdentityField { ID, DISPLAY_NAME, CLASS_LABEL }

    /** Null denotes missing input; zero is a value, including for terrain. */
    data class Input(
        val timestampMs: Long,
        val latitude: Double? = null,
        val longitude: Double? = null,
        val altitudeM: Double? = null,
        val altitudeReference: AltitudeReference = AltitudeReference.UNKNOWN,
        val qnhHpa: Double? = null,
        val terrainElevationMsl: Double? = null,
        val trackHeadingDeg: Double? = null,
        val groundspeedMps: Double? = null,
        val glideRatio: Double? = null,
    )

    data class Candidate(
        val index: Long,
        val horizontalSeparationM: Double,
        val verticalSeparationM: Double,
        val total3dDistanceM: Double,
        val insideHorizontal: Boolean,
        val insideVertical: Boolean,
        val floorMslM: Double,
        val ceilingMslM: Double,
    )

    data class Intersection(val index: Long, val entryDistanceM: Double, val timeToEntryS: Double)

    data class Evaluation(
        val datasetGeneration: Long,
        val alertLevel: AlertLevel?,
        val candidate: Candidate?,
        val projectionStatus: ProjectionStatus,
        val intersection: Intersection?,
    ) {
        val proximityAvailable: Boolean get() = alertLevel != null
    }

    /** Replace with configured UTF-8 bytes, or null for missing or unreadable configuration. */
    fun replaceOpenAir(bytes: ByteArray?): LoadStatus {
        if (handle == 0L) return LoadStatus.UNAVAILABLE
        return LoadStatus.entries.getOrElse(AndroidAirspaceJni.replaceOpenAir(handle, bytes)) {
            LoadStatus.UNAVAILABLE
        }
    }

    fun clear() {
        if (handle != 0L) AndroidAirspaceJni.clear(handle)
    }

    /** Null means closed; a live evaluator reports unavailable via the individual result flags. */
    fun evaluate(input: Input): Evaluation? {
        if (handle == 0L) return null
        // AirspaceRuntimeInput presence bits in flight_core; absent values are ignored by Rust.
        var present = 0
        if (input.latitude != null && input.longitude != null) present = present or (1 shl 0)
        if (input.altitudeM != null) present = present or (1 shl 1)
        if (input.qnhHpa != null) present = present or (1 shl 2)
        if (input.terrainElevationMsl != null) present = present or (1 shl 3)
        if (input.trackHeadingDeg != null) present = present or (1 shl 4)
        if (input.groundspeedMps != null) present = present or (1 shl 5)
        if (input.glideRatio != null) present = present or (1 shl 6)
        val flags = LongArray(8)
        val metrics = DoubleArray(7)
        AndroidAirspaceJni.evaluate(
            handle,
            input.latitude ?: Double.NaN,
            input.longitude ?: Double.NaN,
            input.altitudeM ?: Double.NaN,
            input.qnhHpa ?: Double.NaN,
            input.terrainElevationMsl ?: Double.NaN,
            input.trackHeadingDeg ?: Double.NaN,
            input.groundspeedMps ?: Double.NaN,
            input.glideRatio ?: Double.NaN,
            input.timestampMs,
            present,
            input.altitudeReference.code,
            flags,
            metrics,
        )
        // Private JNI wire layout; see runtime_evaluate in airspace_jni.c.
        val alert = if (flags[1] == 1L) AlertLevel.entries.getOrNull(flags[3].toInt()) else null
        val projection = ProjectionStatus.entries.getOrElse(flags[6].toInt()) {
            ProjectionStatus.UNAVAILABLE
        }
        return Evaluation(
            datasetGeneration = flags[0],
            alertLevel = alert,
            candidate = if (alert != null && flags[2] != 0L) {
                Candidate(
                    index = flags[2],
                    horizontalSeparationM = metrics[0],
                    verticalSeparationM = metrics[1],
                    total3dDistanceM = metrics[2],
                    insideHorizontal = flags[4] != 0L,
                    insideVertical = flags[5] != 0L,
                    floorMslM = metrics[3],
                    ceilingMslM = metrics[4],
                )
            } else null,
            projectionStatus = projection,
            intersection = if (projection == ProjectionStatus.INTERSECTION) {
                Intersection(flags[7], metrics[5], metrics[6])
            } else null,
        )
    }

    /** Indices from either result are one-based and scoped to this runtime and generation. */
    fun candidateText(generation: Long, index: Long, field: IdentityField): String? {
        if (handle == 0L) return null
        return AndroidAirspaceJni.candidateText(handle, generation, index, field.ordinal)
            ?.toString(Charsets.UTF_8)
    }

    override fun close() {
        val owned = handle
        handle = 0L
        if (owned != 0L) AndroidAirspaceJni.close(owned)
    }

    companion object {
        private val libraryLoaded by lazy {
            try {
                System.loadLibrary("brandyfly_airspace")
                true
            } catch (_: LinkageError) {
                false
            } catch (_: SecurityException) {
                false
            }
        }

        /** Null means unavailable (load, registration/linkage or runtime initialization failure). */
        fun open(): AndroidAirspaceNative? {
            if (!libraryLoaded) return null
            return try {
                val handle = AndroidAirspaceJni.open()
                if (handle == 0L) null else AndroidAirspaceNative(handle)
            } catch (_: LinkageError) {
                // Also covers an older packaged library without the registered methods.
                null
            }
        }
    }
}

// JNI_OnLoad registers these instance methods by JVM name and descriptor.
private object AndroidAirspaceJni {
    external fun open(): Long
    external fun close(handle: Long)
    external fun replaceOpenAir(handle: Long, bytes: ByteArray?): Int
    external fun clear(handle: Long)
    external fun evaluate(
        handle: Long,
        latitude: Double,
        longitude: Double,
        altitudeM: Double,
        qnhHpa: Double,
        terrainElevationMsl: Double,
        trackHeadingDeg: Double,
        groundspeedMps: Double,
        glideRatio: Double,
        timestampMs: Long,
        present: Int,
        altitudeReference: Int,
        flags: LongArray,
        metrics: DoubleArray,
    )
    external fun candidateText(handle: Long, generation: Long, index: Long, field: Int): ByteArray?
}
