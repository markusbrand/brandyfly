package rocks.brandstaetter.brandyfly_native

import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.pow

/** Standard pressure altitude and a smoothed derivative of this phone's own
 * readings. Never ingest another source's altitude into this baseline. */
internal class PhonePressureVario {
    private var previous: Pair<Long, Double>? = null
    private var climb: Double? = null

    fun reset() { previous = null; climb = null }

    fun values(pressureHpa: Double, time: Long): Map<String, Double> {
        val altitude = 44330.0 * (1.0 - (pressureHpa / 1013.25).pow(0.190294957))
        val last = previous
        previous = time to altitude
        climb = if (last == null) null else {
            val dt = (time - last.first) / 1e9
            val raw = (altitude - last.second) / dt
            if (dt <= 0.0 || dt >= 5.0 || !raw.isFinite() || abs(raw) > 50.0) null
            else climb?.let { it + (raw - it) * (1.0 - exp(-dt / 0.8)) } ?: raw
        }
        return buildMap {
            put("pressureHpa", pressureHpa)
            put("baroAltitudeMeters", altitude)
            climb?.let { put("climbMps", it) }
        }
    }
}
