package rocks.brandstaetter.brandyfly_native

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors

/** Foreground discovery is deliberately limited to eligible OS-bonded devices.
 * Ordering, first-sample deadlines and retries are owned by the app. */
@SuppressLint("MissingPermission") // inventory/start are guarded; platform transitions can still race
internal class AndroidSkyDropAccessories(private val context: Context) {
    private val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
    private val worker = Executors.newSingleThreadExecutor()
    private val closer = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var activity: Activity? = null
    private var current: SkyDrop1LiveReader? = null
    private var live: ((Map<String, Any>) -> Unit)? = null
    private var inventorySink: ((Map<String, Any>) -> Unit)? = null
    private var registered = false
    private val watcher = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = publishInventory()
    }

    fun foreground(value: Activity?) {
        activity = value
        if (value == null) stop()
        publishInventory()
    }

    fun inventoryListener(sink: ((Map<String, Any>) -> Unit)?) {
        inventorySink = sink
        if (sink != null && !registered) {
            val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED).apply {
                addAction(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
            }
            // Bluetooth broadcasts may come from the Bluetooth stack UID. Re-read
            // local state instead of trusting broadcast extras.
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(watcher, filter, Context.RECEIVER_EXPORTED)
            else context.registerReceiver(watcher, filter)
            registered = true
        } else if (sink == null && registered) {
            context.unregisterReceiver(watcher)
            registered = false
        }
        publishInventory()
    }

    fun liveListener(sink: ((Map<String, Any>) -> Unit)?) {
        live = sink
        if (sink == null) stop()
        publishInventory()
    }

    private fun hasAccess() = Build.VERSION.SDK_INT < 31 ||
        context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    fun requestAccess() {
        if (Build.VERSION.SDK_INT >= 31 && !hasAccess()) activity?.requestPermissions(
            arrayOf(Manifest.permission.BLUETOOTH_CONNECT), BLUETOOTH_REQUEST
        )
    }

    private fun state(): String = when {
        adapter == null -> "unsupported"
        activity == null || live == null -> "interrupted"
        !hasAccess() -> "permissionDenied"
        !adapter.isEnabled -> "disabled"
        else -> "available"
    }

    private fun eligibleDevices(): List<BluetoothDevice> = adapter?.bondedDevices.orEmpty().filter {
        it.bondState == BluetoothDevice.BOND_BONDED &&
            it.name?.contains("SkyDrop", ignoreCase = true) == true &&
            it.type != BluetoothDevice.DEVICE_TYPE_LE
    }

    fun publishInventory() {
        val inventory = try {
            val status = state()
            val devices = if (status == "available") eligibleDevices().map {
                mapOf("id" to it.address, "name" to (it.name ?: "SkyDrop"))
            } else emptyList()
            mapOf("status" to status, "devices" to devices)
        } catch (_: SecurityException) {
            mapOf("status" to "permissionDenied", "devices" to emptyList<Map<String, String>>())
        }
        if (inventory["status"] != "available") stop()
        inventorySink?.invoke(inventory)
    }

    fun start(id: String, attemptId: Long): Boolean {
        stop()
        val device = try {
            if (live == null || state() != "available") return false
            eligibleDevices().firstOrNull { it.address == id } ?: return false
        } catch (_: SecurityException) { return false }
        val reader = SkyDrop1LiveReader()
        current = reader
        val identity = mapOf("source" to "accessory", "domain" to "barometric", "deviceId" to id,
            "attemptId" to attemptId)
        val delivery = LatestSensorDelivery(main) { event ->
            if (current === reader) live?.invoke(event)
        }
        worker.execute {
            var lastSample = Long.MIN_VALUE / 2
            reader.read(open = {
                val socket = device.createRfcommSocketToServiceRecord(SkyDrop1TransportManager.SPP_UUID)
                object : SkyDrop1Socket {
                    override fun connect() = socket.connect()
                    override fun inputStream() = socket.inputStream
                    override fun close() = socket.close()
                }
            }, clock = System::nanoTime, sample = { event ->
                val time = event.getValue("capturedAtNanos") as Long
                if (time - lastSample >= 100_000_000L) {
                    delivery.offer(event + identity + ("status" to "sample"))
                    lastSample = time
                }
            }, ended = {
                main.post {
                    if (current === reader) {
                        current = null
                        live?.invoke(identity + mapOf("status" to "interrupted", "capturedAtNanos" to System.nanoTime()))
                    }
                }
            })
        }
        return true // Attempt accepted, not connected or ready.
    }

    fun stop() {
        val reader = current ?: return
        current = null
        closer.execute(reader::cancel)
    }

    fun close() {
        inventoryListener(null)
        liveListener(null)
        stop()
        closer.shutdown()
        worker.shutdownNow()
    }

    companion object {
        const val BLUETOOTH_REQUEST = 7131
    }
}
