package app.buffer.buffer_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream

class ExitReportsTest {
    @Test
    fun mapsCrashReasons() {
        assertEquals("crash", ExitReports.kindOf(ExitReports.REASON_CRASH))
        assertEquals("native_crash", ExitReports.kindOf(ExitReports.REASON_CRASH_NATIVE))
        assertEquals("anr", ExitReports.kindOf(ExitReports.REASON_ANR))
    }

    @Test
    fun ignoresOtherReasons() {
        // EXIT_SELF, SIGNALED, LOW_MEMORY, USER_REQUESTED, OTHER …
        for (r in listOf(0, 1, 2, 3, 7, 8, 9, 10, 11, 12, 13)) {
            assertNull("reason $r", ExitReports.kindOf(r))
        }
    }

    @Test
    fun onlyNewerThanLastSeen() {
        assertTrue(ExitReports.isNew(1001, 1000))
        assertFalse(ExitReports.isNew(1000, 1000))
        assertFalse(ExitReports.isNew(999, 1000))
        assertTrue(ExitReports.isNew(1, 0))
    }

    @Test
    fun entryOmitsUnknownPss() {
        val e = ExitReports.entry("anr", 5, "Input dispatching timed out", null, 100, 0)
        assertEquals("anr", e["kind"])
        assertEquals(5L, e["timestamp"])
        assertEquals("Input dispatching timed out", e["description"])
        assertNull(e["trace"])
        assertNull(e["pss"])
        assertEquals(2048L, ExitReports.entry("crash", 1, null, "t", 100, 2048)["pss"])
    }

    @Test
    fun traceIsTruncated() {
        val big = "a".repeat(40_000).toByteArray()
        val s = ExitReports.readLimited(ByteArrayInputStream(big))
        assertEquals(ExitReports.MAX_TRACE_BYTES, s.length)
        assertEquals("short", ExitReports.readLimited(ByteArrayInputStream("short".toByteArray())))
    }

    @Test
    fun truncationDropsSplitCharacter() {
        // "ab" + "ж" (2 bytes) + "€" (3 bytes)
        val bytes = "abж€".toByteArray(Charsets.UTF_8)
        assertEquals(7, bytes.size)
        assertEquals("abж€", ExitReports.truncateUtf8(bytes, 7))
        assertEquals("abж", ExitReports.truncateUtf8(bytes, 6))
        assertEquals("abж", ExitReports.truncateUtf8(bytes, 5))
        assertEquals("abж", ExitReports.truncateUtf8(bytes, 4))
        assertEquals("ab", ExitReports.truncateUtf8(bytes, 3))
        assertEquals("", ExitReports.truncateUtf8(bytes, 0))
        val s = ExitReports.readLimited(ByteArrayInputStream(bytes), max = 5)
        assertEquals("abж", s)
    }

    @Test
    fun binaryTombstoneIsReducedToStrings() {
        val bytes = byteArrayOf(0x0a, 0x05) + "SIGSEGV".toByteArray() +
            byteArrayOf(0x12, 0x00, 0x01) + "ab".toByteArray() + byteArrayOf(0x1a, 0x10) +
            "libflutter.so".toByteArray() + byteArrayOf(0x00)
        assertTrue(ExitReports.isBinary(bytes, bytes.size))
        assertEquals("SIGSEGV\nlibflutter.so", ExitReports.readLimited(ByteArrayInputStream(bytes)))
        val text = "\"main\" prio=5 tid=1 Native\n\tat java.lang.Object.wait(Native Method)\n"
            .toByteArray()
        assertFalse(ExitReports.isBinary(text, text.size))
        assertEquals(String(text), ExitReports.readLimited(ByteArrayInputStream(text)))
    }

    @Test
    fun coarseTrimsAndLimits() {
        assertEquals("Pixel 8", ExitReports.coarse("  Pixel 8 "))
        assertEquals("", ExitReports.coarse(null))
        assertEquals(64, ExitReports.coarse("x".repeat(100)).length)
    }
}
