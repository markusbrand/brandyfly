package rocks.brandstaetter.brandyfly_native

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** One v1 dispatcher per engine attachment. Only its worker touches the native runtime. */
internal class AndroidAirspaceChannel {
    private val worker = Executors.newSingleThreadExecutor { Thread(it, "brandyfly-airspace") }
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var detached = false
    private var runtime: AndroidAirspaceNative? = null

    // Method calls and engine lifecycle callbacks both arrive on the platform thread.
    fun dispatch(call: MethodCall, result: MethodChannel.Result) {
        worker.execute {
            if (detached) return@execute
            try {
                val reply = dispatchOnWorker(call)
                main.post { if (!detached) result.success(reply) }
            } catch (error: IllegalArgumentException) {
                main.post { if (!detached) result.error("bad_arguments", error.message, null) }
            }
        }
    }

    fun detach() {
        detached = true
        // Skip queued calls and let an in-flight call finish before closing its handle.
        worker.execute {
            runtime?.close()
            runtime = null
        }
        worker.shutdown()
    }

    private fun dispatchOnWorker(call: MethodCall): Map<String, Any?> = when (call.method) {
        OPEN -> {
            require(call.arguments == null) { "Expected no arguments" }
            if (runtime == null) runtime = AndroidAirspaceNative.open()
            mapOf("status" to if (runtime != null) "AVAILABLE" else "UNAVAILABLE")
        }
        REPLACE -> {
            val bytes = call.arguments
            if (bytes != null && bytes !is ByteArray) {
                // A failed selection must not leave the old dataset active.
                runtime?.clear()
                throw IllegalArgumentException("Expected OpenAir bytes or null")
            }
            val status = runtime?.replaceOpenAir(bytes as ByteArray?)
            mapOf("status" to (status ?: AndroidAirspaceNative.LoadStatus.UNAVAILABLE).name)
        }
        EVALUATE -> {
            val input = parseInput(call.arguments)
            val native = runtime
            val evaluation = native?.evaluate(input)
            native.encodeEvaluation(evaluation)
        }
        CLEAR -> {
            require(call.arguments == null) { "Expected no arguments" }
            val native = runtime
            native?.clear()
            mapOf("status" to if (native != null) "CLEARED" else "UNAVAILABLE")
        }
        else -> error("Unknown airspace runtime method")
    }

    private fun parseInput(arguments: Any?): AndroidAirspaceNative.Input {
        require(arguments is Map<*, *>) { "Expected an evaluation input map" }
        require(arguments.keys.all { it in inputKeys }) { "Unknown evaluation input key" }
        val timestamp = when (val value = arguments["timestampMs"]) {
            is Int -> value.toLong()
            is Long -> value
            else -> throw IllegalArgumentException("timestampMs must be an integer")
        }
        val reference = when (arguments["altitudeReference"]) {
            null, "UNKNOWN" -> AndroidAirspaceNative.AltitudeReference.UNKNOWN
            "MSL" -> AndroidAirspaceNative.AltitudeReference.MSL
            "STANDARD_PRESSURE" -> AndroidAirspaceNative.AltitudeReference.STANDARD_PRESSURE
            else -> throw IllegalArgumentException("Invalid altitudeReference")
        }
        fun optionalNumber(key: String): Double? {
            val number = when (val value = arguments[key]) {
                null -> return null
                is Int -> value.toDouble()
                is Long -> value.toDouble()
                is Double -> value
                else -> throw IllegalArgumentException("$key must be a number or null")
            }
            require(number.isFinite()) { "$key must be finite" }
            return number
        }
        return AndroidAirspaceNative.Input(
            timestampMs = timestamp,
            latitude = optionalNumber("latitude"),
            longitude = optionalNumber("longitude"),
            altitudeM = optionalNumber("altitudeM"),
            altitudeReference = reference,
            qnhHpa = optionalNumber("qnhHpa"),
            terrainElevationMsl = optionalNumber("terrainElevationMsl"),
            trackHeadingDeg = optionalNumber("trackHeadingDeg"),
            groundspeedMps = optionalNumber("groundspeedMps"),
            glideRatio = optionalNumber("glideRatio"),
        )
    }

    private fun AndroidAirspaceNative?.encodeEvaluation(
        evaluation: AndroidAirspaceNative.Evaluation?,
    ): Map<String, Any?> {
        val generation = evaluation?.datasetGeneration
        fun identity(index: Long): Map<String, String?> {
            fun text(field: AndroidAirspaceNative.IdentityField): String? =
                if (generation == null) null else this?.candidateText(generation, index, field)
            return mapOf(
                "id" to text(AndroidAirspaceNative.IdentityField.ID),
                "displayName" to text(AndroidAirspaceNative.IdentityField.DISPLAY_NAME),
                "classLabel" to text(AndroidAirspaceNative.IdentityField.CLASS_LABEL),
            )
        }
        return mapOf(
            "datasetGeneration" to generation,
            "proximity" to mapOf(
                "available" to (evaluation?.proximityAvailable == true),
                "alertLevel" to evaluation?.alertLevel?.name,
                "candidate" to evaluation?.candidate?.let {
                    mapOf(
                        "index" to it.index,
                        "identity" to identity(it.index),
                        "horizontalSeparationM" to it.horizontalSeparationM,
                        "verticalSeparationM" to it.verticalSeparationM,
                        "total3dDistanceM" to it.total3dDistanceM,
                        "insideHorizontal" to it.insideHorizontal,
                        "insideVertical" to it.insideVertical,
                        "floorMslM" to it.floorMslM,
                        "ceilingMslM" to it.ceilingMslM,
                    )
                },
            ),
            "projection" to mapOf(
                "status" to (evaluation?.projectionStatus ?: AndroidAirspaceNative.ProjectionStatus.UNAVAILABLE).name,
                "intersection" to evaluation?.intersection?.let {
                    mapOf(
                        "index" to it.index,
                        "identity" to identity(it.index),
                        "entryDistanceM" to it.entryDistanceM,
                        "timeToEntryS" to it.timeToEntryS,
                    )
                },
            ),
        )
    }

    companion object {
        const val OPEN = "airspaceRuntimeOpen"
        const val REPLACE = "airspaceRuntimeReplaceOpenAir"
        const val EVALUATE = "airspaceRuntimeEvaluate"
        const val CLEAR = "airspaceRuntimeClear"

        private val inputKeys: Set<Any?> = setOf(
            "timestampMs", "latitude", "longitude", "altitudeM", "altitudeReference", "qnhHpa",
            "terrainElevationMsl", "trackHeadingDeg", "groundspeedMps", "glideRatio",
        )
    }
}
