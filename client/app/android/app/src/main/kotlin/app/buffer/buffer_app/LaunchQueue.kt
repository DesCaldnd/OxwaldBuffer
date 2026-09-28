package app.buffer.buffer_app

/** Something that opened MainActivity from outside (channel `app.buffer/launch`). */
sealed class LaunchEvent {
    /** Connect link `buffer://host:port/<name>#fp=…` (deep link). */
    data class Link(val url: String) : LaunchEvent()

    /** Quick Settings tile / home-screen widget button. */
    data class Action(val name: String) : LaunchEvent()

    /** Payload of the Dart `intent` call (lib/platform/launch_intents.dart). */
    fun toMap(): Map<String, String> = when (this) {
        is Link -> mapOf("type" to "link", "url" to url)
        is Action -> mapOf("type" to "action", "action" to name)
    }

    companion object {
        const val SCHEME = "buffer"
        const val ACTION_VIEW = "android.intent.action.VIEW"
        const val ACTION_SEND_CLIPBOARD = "app.buffer.action.SEND_CLIPBOARD"
        const val ACTION_COPY_LATEST = "app.buffer.action.COPY_LATEST"
        const val EXTRA_TOKEN = "app.buffer.extra.TOKEN"

        /**
         * Maps the parts of an Intent that matter (kept free of Android
         * types for JVM unit tests); null for any other intent.
         *
         * - [fromHistory]: relaunched from Recents with the original intent
         *   (FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) — never replayed.
         * - Quick actions need [token] == [expectedToken]: MainActivity is
         *   exported, and another app must not be able to make us copy the
         *   latest clip into the clipboard (and read it back) or send its
         *   contents. Only our own immutable PendingIntents carry the token.
         */
        fun from(
            action: String?,
            scheme: String?,
            data: String?,
            token: String?,
            expectedToken: String,
            fromHistory: Boolean,
        ): LaunchEvent? {
            if (fromHistory) return null
            return when (action) {
                ACTION_SEND_CLIPBOARD, ACTION_COPY_LATEST -> {
                    if (expectedToken.isEmpty() || token != expectedToken) return null
                    Action(if (action == ACTION_SEND_CLIPBOARD) "send_clipboard" else "copy_latest")
                }
                ACTION_VIEW ->
                    if (scheme.equals(SCHEME, ignoreCase = true) && !data.isNullOrBlank()) Link(data) else null
                else -> null
            }
        }
    }
}

/**
 * Holds launch events until Dart listens (`ready`) and, for quick actions,
 * until the window has input focus: Android 10+ only lets the focused app
 * read the clipboard. Only the latest link and the latest action are kept
 * (tapping twice while one runs does not queue many).
 *
 * Main thread only.
 */
class LaunchQueue(private val deliver: (LaunchEvent) -> Unit) {
    private var ready = false
    private var focused = false
    private var link: LaunchEvent.Link? = null
    private var action: LaunchEvent.Action? = null

    /** Whether the pending / running action came while the app was not visible. */
    private var pendingFromBackground = false
    private var runningFromBackground = false
    private var actionRunning = false

    /**
     * A quick action is waiting or running: Dart must not show the app lock
     * prompt meanwhile (it takes window focus, so the clipboard becomes
     * unreadable and `moveTaskToBack` cancels it).
     */
    val actionBusy: Boolean
        get() = action != null || actionRunning

    /** [visible]: the activity was started (on screen) when the event arrived. */
    fun offer(event: LaunchEvent, visible: Boolean) {
        when (event) {
            is LaunchEvent.Link -> link = event
            is LaunchEvent.Action -> {
                // A repeated tap keeps «from background» of the first one.
                pendingFromBackground = (action != null && pendingFromBackground) || !visible
                action = event
            }
        }
        flush()
    }

    /** Dart subscribed to launch intents. */
    fun onReady() {
        ready = true
        flush()
    }

    /** The engine went away: wait for `ready` again; a running action is lost. */
    fun onDetached() {
        ready = false
        actionRunning = false
        runningFromBackground = false
    }

    fun onFocus(hasFocus: Boolean) {
        focused = hasFocus
        flush()
    }

    /**
     * Dart finished the running action. True when the app should go back
     * to the background: Dart allows it ([background]), the action came
     * while the app was not visible and no other action started meanwhile.
     */
    fun onActionFinished(background: Boolean): Boolean {
        if (!actionRunning) return false
        val wasBackground = runningFromBackground
        actionRunning = false
        runningFromBackground = false
        flush()
        return background && wasBackground && !actionRunning
    }

    private fun flush() {
        if (!ready) return
        link?.let {
            link = null
            deliver(it)
        }
        val a = action
        if (a != null && focused && !actionRunning) {
            action = null
            actionRunning = true
            runningFromBackground = pendingFromBackground
            pendingFromBackground = false
            deliver(a)
        }
    }
}
