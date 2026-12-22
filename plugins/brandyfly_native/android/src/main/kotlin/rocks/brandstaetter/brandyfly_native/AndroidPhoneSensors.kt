package rocks.brandstaetter.brandyfly_native

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock

/** Owns foreground-only phone subscriptions. Setup is serialized on the main
 * looper; acquisition callbacks and validation run on the sensor worker. */
internal class AndroidPhoneSensors(private val context: Context) {
    private val worker = HandlerThread("brandyfly-phone-sensors").apply { start() }
    private val handler = Handler(worker.looper)
    private val main = Handler(Looper.getMainLooper())
    private val location = context.getSystemService(LocationManager::class.java)
    private val sensors = context.getSystemService(SensorManager::class.java)
    private var fixListener: LocationListener? = null
    private var pressureListener: SensorEventListener? = null
    private var fixStatus: String? = null
    private var pressureStatus: String? = null
    private var activity: Activity? = null
    private var sink: ((Map<String, Any>) -> Unit)? = null
    private var observingProviders = false
    private val preferences = context.getSharedPreferences("brandyfly_sensor_permissions", Context.MODE_PRIVATE)

    private val providerChanges = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = refreshLocation()
    }

    fun listen(deliver: ((Map<String, Any>) -> Unit)?) {
        sink = deliver
        reconcile()
    }

    fun foreground(activity: Activity?) {
        this.activity = activity
        reconcile()
    }

    fun permissionChanged() = refreshLocation()

    private val active: Boolean get() = activity != null && sink != null

    private fun reconcile() {
        if (active) {
            if (!observingProviders) {
                val filter = IntentFilter(LocationManager.PROVIDERS_CHANGED_ACTION)
                if (Build.VERSION.SDK_INT >= 33) {
                    context.registerReceiver(providerChanges, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    context.registerReceiver(providerChanges, filter)
                }
                observingProviders = true
            }
            startPressure()
            refreshLocation()
        } else {
            if (observingProviders) context.unregisterReceiver(providerChanges)
            observingProviders = false
            stopLocation()
            pressureListener?.let { sensors?.unregisterListener(it) }
            pressureListener = null
            status("gnss", "interrupted")
            status("barometric", "interrupted")
            fixStatus = null
            pressureStatus = null
        }
    }

    private fun status(domain: String, status: String) {
        sink?.invoke(phoneEvent(domain, status, System.nanoTime()))
    }

    private fun locationStatus(status: String) {
        if (fixStatus != status) {
            fixStatus = status
            status("gnss", status)
        }
    }

    @SuppressLint("MissingPermission") // Checked before subscribing; revocation can race the check.
    private fun refreshLocation() {
        val current = activity ?: return
        if (!active) return
        val service = location
        if (service == null || !service.allProviders.contains(LocationManager.GPS_PROVIDER)) {
            stopLocation()
            locationStatus("missingHardware")
            return
        }
        if (!service.isLocationEnabled || !service.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
            stopLocation()
            locationStatus("disabled")
            return
        }
        if (current.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            stopLocation()
            locationStatus("permissionDenied")
            if (!preferences.getBoolean("locationRequested", false)) {
                preferences.edit().putBoolean("locationRequested", true).apply()
                current.requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION), LOCATION_REQUEST)
            }
            return
        }
        if (fixListener != null) return
        val startedAt = SystemClock.elapsedRealtimeNanos()
        val listener = object : LocationListener {
            private var lastTime = startedAt - 1
            private val delivery = LatestSensorDelivery(main) { event ->
                if (fixListener === this) sink?.invoke(event)
            }

            override fun onLocationChanged(fix: Location) {
                if (fix.elapsedRealtimeNanos <= lastTime) return
                lastTime = fix.elapsedRealtimeNanos
                val event = phoneEvent("gnss", "sample", uptimeTimestamp(lastTime))
                if (!fix.hasAccuracy() || !fix.accuracy.isFinite() || fix.accuracy <= 0 ||
                    fix.latitude !in -90.0..90.0 || fix.longitude !in -180.0..180.0) {
                    event["status"] = "invalid"
                } else {
                    event["latitude"] = fix.latitude
                    event["longitude"] = fix.longitude
                    if (fix.hasAltitude() && fix.altitude.isFinite()) event["gnssAltitudeMeters"] = fix.altitude
                    if (fix.hasSpeed() && fix.speed.isFinite() && fix.speed >= 0) event["groundSpeedMps"] = fix.speed.toDouble()
                    if (fix.hasBearing() && fix.bearing in 0f..360f) event["courseDegrees"] = fix.bearing.toDouble()
                }
                delivery.offer(event)
            }

            override fun onProviderDisabled(provider: String) { main.post { refreshLocation() } }
            override fun onProviderEnabled(provider: String) { main.post { refreshLocation() } }
            @Deprecated("Deprecated in Android")
            override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) = Unit
        }
        fixListener = listener
        try {
            service.requestLocationUpdates(LocationManager.GPS_PROVIDER, 500L, 0f, listener, worker.looper)
            locationStatus("waiting")
        } catch (_: SecurityException) {
            stopLocation()
            locationStatus("permissionDenied")
        } catch (_: IllegalArgumentException) {
            stopLocation()
            locationStatus("missingHardware")
        }
    }

    private fun stopLocation() {
        val listener = fixListener ?: return
        fixListener = null
        location?.removeUpdates(listener)
    }

    private fun startPressure() {
        if (pressureListener != null || pressureStatus != null) return
        val service = sensors
        val pressure = service?.getDefaultSensor(Sensor.TYPE_PRESSURE)
        if (service == null || pressure == null) {
            pressureStatus = "missingHardware"
        } else {
            val listener = object : SensorEventListener {
                private var lastSentAt = 0L
                private val vario = PhonePressureVario()
                private val delivery = LatestSensorDelivery(main) { event ->
                    if (pressureListener === this) sink?.invoke(event)
                }

                override fun onSensorChanged(sample: SensorEvent) {
                    // UI bridge rate capped at 10 Hz even if hardware runs faster.
                    if (sample.timestamp - lastSentAt < 100_000_000L) return
                    lastSentAt = sample.timestamp
                    val hpa = sample.values.firstOrNull()?.toDouble()
                    val valid = hpa != null && hpa in 300.0..1200.0 &&
                        sample.accuracy != SensorManager.SENSOR_STATUS_UNRELIABLE
                    val event = phoneEvent("barometric", if (valid) "sample" else "invalid", uptimeTimestamp(sample.timestamp))
                    if (valid) {
                        event.putAll(vario.values(hpa, sample.timestamp))
                        event["altitudeReference"] = "standardPressure"
                    } else vario.reset()
                    delivery.offer(event)
                }

                override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
            }
            pressureStatus = if (service.registerListener(listener, pressure, 100_000, handler)) {
                pressureListener = listener
                "waiting"
            } else "interrupted"
        }
        status("barometric", pressureStatus!!)
    }

    fun close() {
        sink = null
        reconcile()
        worker.quitSafely()
    }

    companion object {
        const val LOCATION_REQUEST = 7130
    }
}

// Location and Android SensorEvent timestamps include sleep; the bridge's
// uptime clock does not. Translate at acquisition, preserving sample age.
private fun uptimeTimestamp(elapsedTimestamp: Long): Long {
    val age = (SystemClock.elapsedRealtimeNanos() - elapsedTimestamp).coerceAtLeast(0L)
    return (System.nanoTime() - age).coerceAtLeast(0L)
}

private fun phoneEvent(domain: String, status: String, timestamp: Long) = mutableMapOf<String, Any>(
    "domain" to domain, "source" to "phone", "status" to status, "capturedAtNanos" to timestamp
)

/** At most one queued delivery per sensor, even if the UI is busy. */
internal class LatestSensorDelivery(private val main: Handler, private val deliver: (Map<String, Any>) -> Unit) {
    private var latest: Map<String, Any>? = null

    @Synchronized fun offer(event: Map<String, Any>) {
        val pending = latest != null
        latest = event
        if (!pending) main.post {
            val next = synchronized(this) { latest.also { latest = null } }
            next?.let(deliver)
        }
    }
}
