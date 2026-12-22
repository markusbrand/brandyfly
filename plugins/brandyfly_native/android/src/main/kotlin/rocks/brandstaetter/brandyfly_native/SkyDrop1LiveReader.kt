package rocks.brandstaetter.brandyfly_native

import java.io.IOException
import java.io.InputStream

internal interface SkyDrop1Socket : AutoCloseable {
    fun connect()
    fun inputStream(): InputStream
}

/** A single blocking attempt, run on a worker; no readiness on connect alone.
 * Cancellation closes the socket from another thread to interrupt connect/read. */
internal class SkyDrop1LiveReader {
    private var socket: SkyDrop1Socket? = null
    @Volatile private var canceled = false

    fun read(open: () -> SkyDrop1Socket, clock: () -> Long, sample: (Map<String, Any>) -> Unit, ended: () -> Unit) {
        try {
            if (canceled) return
            open().use { link ->
                synchronized(this) {
                    if (canceled) return
                    socket = link
                }
                link.connect()
                val input = link.inputStream()
                val buffer = ByteArray(512)
                val decoder = Lk8ex1Decoder()
                while (!canceled) {
                    val count = input.read(buffer)
                    val captured = clock()
                    if (count < 0) break
                    decoder.accept(buffer, count) { values ->
                        if (!canceled) sample(values + ("capturedAtNanos" to captured))
                    }
                }
            }
        } catch (_: IOException) {
            // Socket transport failures end the attempt; the coordinator retries.
        } catch (_: SecurityException) {
            // Permissions or bonding can change after the initial checks.
        } catch (_: IllegalArgumentException) {
            // Device removed or no longer addressable.
        } finally {
            synchronized(this) { socket = null }
            if (!canceled) ended()
        }
    }

    fun cancel() {
        val link = synchronized(this) { canceled = true; socket }
        try { link?.close() } catch (_: IOException) { }
    }
}

/** Bounded ASCII framing; production subset of the documented LK8EX1
 * contract. Unverified sentences and checksum failures never become samples. */
internal class Lk8ex1Decoder {
    private val line = StringBuilder(128)
    private var collecting = false

    fun accept(bytes: ByteArray, count: Int, sample: (Map<String, Any>) -> Unit) {
        for (i in 0 until count) {
            val c = bytes[i].toInt().toChar()
            when {
                c == '$' -> { line.setLength(0); collecting = true }
                !collecting -> Unit
                c == '\n' -> { parse(line.toString().removeSuffix("\r"))?.let(sample); collecting = false }
                line.length >= 128 || (c !in ' '..'~' && c != '\r') -> collecting = false
                else -> line.append(c)
            }
        }
    }

    private fun parse(line: String): Map<String, Any>? {
        val star = line.indexOf('*')
        if (star <= 0 || star != line.length - 3) return null
        val checksum = line.substring(star + 1).toIntOrNull(16) ?: return null
        val body = line.substring(0, star)
        if (body.fold(0) { xor, c -> xor xor c.code } != checksum) return null
        val fields = body.split(',')
        if (fields.size !in 6..7 || (fields.size == 7 && fields[6].isNotEmpty()) ||
            fields[0] != "LK8EX1") return null
        val values = mutableMapOf<String, Any>()
        fun field(index: Int, sentinel: String, key: String, bounds: ClosedFloatingPointRange<Double>, convert: (Double) -> Double): Boolean {
            val text = fields[index].trim()
            if (text.isEmpty() || text == sentinel) return true
            val raw = text.toDoubleOrNull() ?: return false
            val value = convert(raw)
            if (!value.isFinite() || value !in bounds) return false
            values[key] = value
            return true
        }
        if (!field(1, "999999", "pressureHpa", 300.0..1200.0) { if (it > 10_000) it / 100 else it } ||
            !field(2, "99999", "baroAltitudeMeters", -500.0..15000.0) { it } ||
            !field(3, "9999", "climbMps", -50.0..50.0) { it / 100 }) return null
        return values.takeIf { it.isNotEmpty() }
    }
}
