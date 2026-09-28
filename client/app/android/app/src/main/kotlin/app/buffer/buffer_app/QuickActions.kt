package app.buffer.buffer_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.RemoteViews
import java.security.SecureRandom

/**
 * Quick actions (Quick Settings tile, home-screen widget). Android 10+
 * blocks clipboard reads from the background, so every action opens
 * MainActivity with a special action; Dart runs it once the window has
 * focus and MainActivity shows the result and returns to the previous app.
 */
object QuickActions {
    private const val PREFS = "buffer_quick_actions"
    private const val KEY_TOKEN = "token"

    /**
     * Random secret proving a quick-action intent came from our own
     * PendingIntent (see [LaunchEvent.from]); created once, private prefs.
     */
    @Synchronized
    fun token(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.getString(KEY_TOKEN, null)?.let { return it }
        val bytes = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val t = bytes.joinToString("") { "%02x".format(it) }
        prefs.edit().putString(KEY_TOKEN, t).commit()
        // After «Clear data» placed widgets still hold PendingIntents with
        // the old token (ignored by LaunchEvent.from): rebind them.
        ClipboardWidgetProvider.refresh(context)
        return t
    }

    fun intent(context: Context, action: String): Intent =
        Intent(context, MainActivity::class.java)
            .setAction(action)
            .putExtra(LaunchEvent.EXTRA_TOKEN, token(context))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)

    fun pendingIntent(context: Context, action: String, requestCode: Int): PendingIntent =
        PendingIntent.getActivity(
            context, requestCode, intent(context, action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    const val REQUEST_TILE = 0xB1
    const val REQUEST_WIDGET_SEND = 0xB2
    const val REQUEST_WIDGET_COPY = 0xB3
}

/** Quick Settings tile «Buffer: send clipboard». */
class SendClipboardTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        val tile = qsTile ?: return
        tile.state = Tile.STATE_INACTIVE
        tile.label = getString(R.string.tile_send_label)
        tile.updateTile()
    }

    override fun onClick() {
        super.onClick()
        // Never act on the lock screen: the clipboard (and the result
        // toast) belong to the unlocked user.
        if (isLocked) unlockAndRun { launch() } else launch()
    }

    @Suppress("DEPRECATION")
    private fun launch() {
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(
                QuickActions.pendingIntent(this, LaunchEvent.ACTION_SEND_CLIPBOARD, QuickActions.REQUEST_TILE),
            )
        } else {
            startActivityAndCollapse(QuickActions.intent(this, LaunchEvent.ACTION_SEND_CLIPBOARD))
        }
    }
}

/** Home-screen widget: «Send clipboard» and «Copy latest». */
class ClipboardWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        bind(context, manager, ids)
    }

    companion object {
        /** Rebinds every placed widget (new token). */
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(context, ClipboardWidgetProvider::class.java))
            if (ids.isNotEmpty()) bind(context, manager, ids)
        }

        private fun bind(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val views = RemoteViews(context.packageName, R.layout.widget_clipboard)
            views.setOnClickPendingIntent(
                R.id.widget_send,
                QuickActions.pendingIntent(context, LaunchEvent.ACTION_SEND_CLIPBOARD, QuickActions.REQUEST_WIDGET_SEND),
            )
            views.setOnClickPendingIntent(
                R.id.widget_copy,
                QuickActions.pendingIntent(context, LaunchEvent.ACTION_COPY_LATEST, QuickActions.REQUEST_WIDGET_COPY),
            )
            for (id in ids) manager.updateAppWidget(id, views)
        }
    }
}
