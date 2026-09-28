package app.buffer.buffer_app

/**
 * Whether the primary clip is still the last secret clip Buffer wrote
 * (channel `app.buffer/clipboard`, `clearOwnSecret`). Android 10+ gives an
 * app without window focus no read access to the clipboard, so the clear
 * timer of a secret clip (lib/state/clipboard_wiper.dart) cannot compare the
 * content once the user has switched to another app; this decides instead.
 *
 * Primary clip changes are only reported while the app may read the
 * clipboard (focus): something copied in another app while Buffer was in
 * the background is not seen, and is cleared too — a secret must not
 * outlive its clear delay.
 *
 * Kept free of Android types for JVM unit tests. Main thread only.
 */
class OwnSecretTracker {
    /** The last clip written by Buffer was a secret, and no other clip was seen since. */
    var own = false
        private set

    /** Buffer wrote a secret clip. */
    fun wrote() {
        own = true
    }

    /**
     * The primary clip changed; [ours]: its description (readable while the
     * listener is called) is a Buffer secret clip.
     */
    fun changed(ours: Boolean) {
        if (!ours) own = false
    }

    /**
     * Whether `clearOwnSecret` clears: our secret is still the last clip.
     * [current]: the description check when readable (true = Buffer's
     * secret), null when the clipboard is unreadable (background).
     */
    fun shouldClear(current: Boolean?): Boolean = own && current != false

    /** The clipboard was cleared. */
    fun cleared() {
        own = false
    }
}
