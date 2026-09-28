package app.buffer.buffer_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LaunchEventTest {
    private val link = "buffer://clip.home.lan:7443/family#fp=" + "AB".repeat(32)

    private fun from(
        action: String?,
        scheme: String? = null,
        data: String? = null,
        token: String? = null,
        expected: String = "secret",
        fromHistory: Boolean = false,
    ) = LaunchEvent.from(action, scheme, data, token, expected, fromHistory)

    @Test
    fun viewWithBufferSchemeIsALink() {
        assertEquals(LaunchEvent.Link(link), from(LaunchEvent.ACTION_VIEW, "buffer", link))
        assertEquals(LaunchEvent.Link(link), from(LaunchEvent.ACTION_VIEW, "BUFFER", link))
    }

    @Test
    fun otherViewsAreIgnored() {
        assertNull(from(LaunchEvent.ACTION_VIEW, "https", "https://example.com"))
        assertNull(from(LaunchEvent.ACTION_VIEW, "buffer", null))
        assertNull(from(LaunchEvent.ACTION_VIEW, "buffer", "  "))
        assertNull(from("android.intent.action.MAIN"))
        assertNull(from(null))
    }

    @Test
    fun quickActionsNeedTheToken() {
        assertEquals(
            LaunchEvent.Action("send_clipboard"),
            from(LaunchEvent.ACTION_SEND_CLIPBOARD, token = "secret"),
        )
        assertEquals(
            LaunchEvent.Action("copy_latest"),
            from(LaunchEvent.ACTION_COPY_LATEST, token = "secret"),
        )
        assertNull(from(LaunchEvent.ACTION_COPY_LATEST))
        assertNull(from(LaunchEvent.ACTION_COPY_LATEST, token = "guess"))
        assertNull(from(LaunchEvent.ACTION_COPY_LATEST, token = "", expected = ""))
    }

    @Test
    fun relaunchFromRecentsIsNotReplayed() {
        assertNull(from(LaunchEvent.ACTION_SEND_CLIPBOARD, token = "secret", fromHistory = true))
        assertNull(from(LaunchEvent.ACTION_VIEW, "buffer", link, fromHistory = true))
    }

    @Test
    fun dartPayload() {
        assertEquals(mapOf("type" to "link", "url" to link), LaunchEvent.Link(link).toMap())
        assertEquals(
            mapOf("type" to "action", "action" to "copy_latest"),
            LaunchEvent.Action("copy_latest").toMap(),
        )
    }
}

class LaunchQueueTest {
    private val delivered = ArrayList<LaunchEvent>()
    private val q = LaunchQueue { delivered.add(it) }
    private val link = LaunchEvent.Link("buffer://h/ns")
    private val send = LaunchEvent.Action("send_clipboard")
    private val copy = LaunchEvent.Action("copy_latest")

    @Test
    fun linksWaitForDartOnly() {
        q.offer(link, visible = false)
        assertTrue(delivered.isEmpty())
        q.onReady()
        assertEquals(listOf<LaunchEvent>(link), delivered)
        q.offer(link, visible = true)
        assertEquals(2, delivered.size)
    }

    @Test
    fun onlyTheLatestLinkIsKept() {
        val other = LaunchEvent.Link("buffer://h/other")
        q.offer(link, visible = false)
        q.offer(other, visible = false)
        q.onReady()
        assertEquals(listOf<LaunchEvent>(other), delivered)
    }

    @Test
    fun actionsWaitForDartAndFocus() {
        q.offer(send, visible = false)
        q.onReady()
        assertTrue(delivered.isEmpty())
        q.onFocus(true)
        assertEquals(listOf<LaunchEvent>(send), delivered)
        q.onFocus(false)
        q.onFocus(true)
        assertEquals(1, delivered.size)
    }

    @Test
    fun actionFromBackgroundGoesBack() {
        q.onReady()
        q.onFocus(true)
        q.offer(send, visible = false)
        assertTrue(q.onActionFinished(background = true))
    }

    @Test
    fun actionWhileVisibleStays() {
        q.onReady()
        q.onFocus(true)
        q.offer(send, visible = true)
        assertFalse(q.onActionFinished(background = true))
    }

    @Test
    fun dartCanKeepTheAppOpen() {
        q.onReady()
        q.onFocus(true)
        q.offer(send, visible = false)
        assertFalse(q.onActionFinished(background = false))
    }

    @Test
    fun finishWithoutARunningActionIsIgnored() {
        q.onReady()
        assertFalse(q.onActionFinished(background = true))
    }

    @Test
    fun oneActionAtATime() {
        q.onReady()
        q.onFocus(true)
        q.offer(send, visible = false)
        q.offer(copy, visible = true)
        q.offer(send, visible = true)
        assertEquals(listOf<LaunchEvent>(send), delivered)
        // The next one starts right away: do not go back yet.
        assertFalse(q.onActionFinished(background = true))
        assertEquals(listOf<LaunchEvent>(send, send), delivered)
        // It was queued while visible.
        assertFalse(q.onActionFinished(background = true))
    }

    @Test
    fun repeatedTapKeepsFromBackground() {
        q.offer(send, visible = false)
        q.offer(copy, visible = true)
        q.onReady()
        q.onFocus(true)
        assertEquals(listOf<LaunchEvent>(copy), delivered)
        assertTrue(q.onActionFinished(background = true))
    }

    @Test
    fun detachedEngineWaitsForReadyAgain() {
        q.onReady()
        q.onFocus(true)
        q.offer(send, visible = false)
        q.onDetached()
        q.offer(copy, visible = false)
        assertEquals(1, delivered.size)
        q.onReady()
        assertEquals(listOf<LaunchEvent>(send, copy), delivered)
    }
}

class LaunchQueueBusyTest {
    @Test
    fun busyWhilePendingAndRunning() {
        val delivered = ArrayList<LaunchEvent>()
        val q = LaunchQueue { delivered.add(it) }
        assertFalse(q.actionBusy)
        q.offer(LaunchEvent.Action("copy_latest"), visible = false)
        assertTrue(q.actionBusy) // not ready / no focus yet
        q.onReady()
        q.onFocus(true)
        assertEquals(1, delivered.size)
        assertTrue(q.actionBusy) // running in Dart
        q.onActionFinished(background = true)
        assertFalse(q.actionBusy)
        q.offer(LaunchEvent.Link("buffer://x/y"), visible = true)
        assertFalse(q.actionBusy)
    }
}
