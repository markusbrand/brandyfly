package rocks.brandstaetter.brandyfly_native

import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.*

internal class SkyDrop1LiveReaderTest {
    private fun sentence(body: String): String = "$" + body + "*" +
        "%02X".format(body.fold(0) { xor, c -> xor xor c.code }) + "\r\n"

    @Test fun connectionAloneDoesNotEmitSamples() {
        val reader = SkyDrop1LiveReader()
        var ended = 0
        reader.read({ link("junk\n" + sentence("LK8EX1,999999,99999,9999,20,99")) }, { 1 },
            { fail("Not a usable sample") }, { ended++ })
        assertEquals(1, ended)
    }

    @Test fun readsSplitFramesAndFinishesOnEof() {
        val frames = sentence("LK8EX1,101325,1300,-125,20,99,") +
            sentence("LK8EX1,999999,99999,0,9999,999")
        val samples = mutableListOf<Map<String, Any>>()
        var ended = 0
        SkyDrop1LiveReader().read({ link(frames, maxRead = 7) }, { 123L }, samples::add, { ended++ })
        assertEquals(1, ended)
        assertEquals(listOf<Map<String, Any>>(
            mapOf("pressureHpa" to 1013.25, "baroAltitudeMeters" to 1300.0, "climbMps" to -1.25, "capturedAtNanos" to 123L),
            mapOf("climbMps" to 0.0, "capturedAtNanos" to 123L),
        ), samples)
    }

    @Test fun invalidUnverifiedAndOversizeFramesDoNotReportReadiness() {
        val frames = "\$LK8EX1,101325,1300,0,20,99*00\r\n" +
            sentence("GPGGA,not-used") + sentence("LK8EX1,NaN,1300,0,20,99") +
            sentence("LK8EX1,20000,1300,0,20,99") + sentence("LK8EX1,1013,1300,0,20,${"0".repeat(500)}")
        SkyDrop1LiveReader().read({ link(frames) }, { 1L }, { fail("Invalid frame") }, {})
    }

    @Test fun connectAndReadErrorsCloseSocketAndEndAttempt() {
        for (failConnect in listOf(true, false)) {
            var closed = false
            var ended = false
            SkyDrop1LiveReader().read({ object : SkyDrop1Socket {
                override fun connect() { if (failConnect) throw IOException("connect") }
                override fun inputStream(): InputStream = throw IOException("read")
                override fun close() { closed = true }
            } }, { 1L }, { fail("No sample") }, { ended = true })
            assertTrue(closed && ended)
        }
    }

    @Test fun cancelClosesBlockingSocketWithoutLateEvents() {
        val reader = SkyDrop1LiveReader()
        val connecting = CountDownLatch(1)
        val closed = CountDownLatch(1)
        val worker = thread {
            reader.read({ object : SkyDrop1Socket {
                override fun connect() {
                    connecting.countDown()
                    check(closed.await(2, TimeUnit.SECONDS))
                    throw IOException("closed")
                }
                override fun inputStream(): InputStream = error("not connected")
                override fun close() = closed.countDown()
            } }, { 1L }, { fail("Cancelled attempt") }, { fail("Cancelled attempt") })
        }
        assertTrue(connecting.await(2, TimeUnit.SECONDS))
        reader.cancel()
        worker.join(2000)
        assertFalse(worker.isAlive)
    }

    private fun link(text: String, maxRead: Int = 512) = object : SkyDrop1Socket {
        override fun connect() = Unit
        override fun inputStream(): InputStream = object : java.io.ByteArrayInputStream(text.toByteArray()) {
            override fun read(b: ByteArray, off: Int, len: Int): Int = super.read(b, off, minOf(maxRead, len))
        }
        override fun close() = Unit
    }
}
