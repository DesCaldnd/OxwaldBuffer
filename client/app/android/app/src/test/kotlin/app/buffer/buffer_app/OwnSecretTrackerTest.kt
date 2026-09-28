package app.buffer.buffer_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OwnSecretTrackerTest {
    @Test
    fun nothingWrittenIsNeverCleared() {
        val t = OwnSecretTracker()
        assertFalse(t.shouldClear(null))
        assertFalse(t.shouldClear(true))
    }

    @Test
    fun ownSecretIsClearedInTheBackground() {
        val t = OwnSecretTracker()
        t.wrote()
        t.changed(ours = true) // the change event of our own write
        assertTrue(t.shouldClear(null))
        t.cleared()
        assertFalse(t.shouldClear(null))
    }

    @Test
    fun anotherClipSeenSinceIsKept() {
        val t = OwnSecretTracker()
        t.wrote()
        t.changed(ours = false)
        assertFalse(t.shouldClear(null))
    }

    @Test
    fun readableDescriptionDecides() {
        val t = OwnSecretTracker()
        t.wrote()
        assertFalse(t.shouldClear(false))
        assertTrue(t.shouldClear(true))
    }
}
