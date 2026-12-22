package rocks.brandstaetter.brandyfly_native

import kotlin.test.*

internal class PhonePressureVarioTest {
    @Test fun firstFixGapAndDiscontinuityDoNotProduceClimb() {
        val vario = PhonePressureVario()
        assertNull(vario.values(1013.25, 0)["climbMps"])
        assertEquals(0.0, vario.values(1013.25, 100_000_000)["climbMps"])
        assertNull(vario.values(950.0, 200_000_000)["climbMps"])
        val recovery = vario.values(949.99, 300_000_000).getValue("climbMps")
        assertTrue(recovery in 0.1..2.0)
        assertNull(vario.values(949.99, 5_300_000_000)["climbMps"])
        vario.reset()
        assertNull(vario.values(949.99, 5_400_000_000)["climbMps"])
    }
}
