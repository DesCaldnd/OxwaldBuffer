package app.buffer.buffer_app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.widget.Toast
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * Large-file helpers of the files feed (channel `app.buffer/files`), so 4 GiB
 * files are never copied into the app cache or read into memory:
 *
 * - `pick`: SAF ACTION_OPEN_DOCUMENT (multiple) → [{uri, name, size, mime}];
 * - `stat(uri)` → {name, size, mime};
 * - `open(uri)` → handle, `read(handle, max)` → bytes (empty = EOF),
 *   `close(handle)`: pull-based streaming of content:// URIs (uploads);
 * - `saveAs(path, name, mime)`: SAF ACTION_CREATE_DOCUMENT, then copies the
 *   file at `path` into the document in 1 MiB chunks → true / false (cancel);
 * - `takeShared()`: content URIs of «Поделиться → Buffer» (ACTION_SEND /
 *   SEND_MULTIPLE with EXTRA_STREAM). They are removed from the intent
 *   before plugins see it, because receive_sharing_intent copies shared
 *   streams into the cache on the main thread. Dart is told by `shared`.
 *
 * Launch intents (channel `app.buffer/launch`, lib/platform/launch_intents.dart):
 * `buffer://` deep links and the quick actions of the tile / widget
 * ([QuickActions]) are queued in [LaunchQueue] and sent to Dart as `intent`
 * once Dart calls `ready` (actions: once the window also has focus, so the
 * clipboard is readable). They are removed from the intent too, otherwise
 * receive_sharing_intent reports a VIEW link as a shared URL. Dart answers
 * an action with `finishAction {message, ok, background}`: a toast, then
 * back to the previous app if the action came while we were not visible.
 */
class MainActivity : FlutterFragmentActivity() {
    private val io: ExecutorService = Executors.newCachedThreadPool()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private val streams = HashMap<Int, InputStream>()
    private var nextHandle = 1
    private val shared = ArrayList<Map<String, Any?>>()
    private var pickResult: MethodChannel.Result? = null
    private var saveResult: MethodChannel.Result? = null
    private var saveSource: String? = null
    private var launchChannel: MethodChannel? = null
    private val launch = LaunchQueue { e -> launchChannel?.invokeMethod("intent", e.toMap()) }
    private var started = false

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null) {
            val cleaned = takeSharedStreams(intent) ?: takeLaunch(intent, visible = false)
            if (cleaned != null) setIntent(cleaned)
        }
        super.onCreate(savedInstanceState)
    }

    override fun onStart() {
        super.onStart()
        started = true
    }

    override fun onStop() {
        started = false
        super.onStop()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        launch.onFocus(hasFocus)
    }

    override fun onNewIntent(intent: Intent) {
        val launched = takeLaunch(intent, visible = started)
        if (launched != null) {
            setIntent(launched)
            super.onNewIntent(launched)
            return
        }
        val cleaned = takeSharedStreams(intent)
        if (cleaned != null) {
            setIntent(cleaned)
            super.onNewIntent(cleaned)
            channel?.invokeMethod("shared", null)
        } else {
            super.onNewIntent(intent)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.buffer/files")
        ch.setMethodCallHandler { call, result -> onCall(call, result) }
        channel = ch
        // AES-256-GCM for buffer_core (lib/platform/android_aead.dart), run on
        // a background task queue so 1 MiB chunks never block the UI thread.
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "app.buffer/aead", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result -> onAead(call, result) }
        val lc = MethodChannel(messenger, "app.buffer/launch")
        lc.setMethodCallHandler { call, result -> onLaunchCall(call, result) }
        launchChannel = lc
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        launchChannel?.setMethodCallHandler(null)
        launchChannel = null
        launch.onDetached()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Null when [intent] is no launch intent; else queues it and returns
     * a plain MAIN copy for the plugins.
     */
    private fun takeLaunch(intent: Intent?, visible: Boolean): Intent? {
        if (intent == null) return null
        val event = LaunchEvent.from(
            action = intent.action,
            scheme = intent.scheme,
            data = intent.dataString,
            token = intent.getStringExtra(LaunchEvent.EXTRA_TOKEN),
            expectedToken = QuickActions.token(this),
            fromHistory = (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0,
        ) ?: return null
        launch.offer(event, visible)
        val copy = Intent(intent)
        copy.action = Intent.ACTION_MAIN
        copy.data = null
        copy.removeExtra(LaunchEvent.EXTRA_TOKEN)
        return copy
    }

    private fun onLaunchCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ready" -> {
                result.success(null)
                launch.onReady()
            }
            "finishAction" -> {
                val message = call.argument<String>("message")
                if (!message.isNullOrEmpty()) {
                    Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()
                }
                if (launch.onActionFinished(call.argument<Boolean>("background") == true)) {
                    moveTaskToBack(true)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onDestroy() {
        synchronized(streams) {
            for (s in streams.values) {
                try { s.close() } catch (_: Exception) {}
            }
            streams.clear()
        }
        super.onDestroy()
    }

    /** Null when [intent] carries no shared streams; else a copy without them. */
    private fun takeSharedStreams(intent: Intent?): Intent? {
        if (intent == null) return null
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
        val uris = ArrayList<Uri>()
        if (action == Intent.ACTION_SEND) {
            val u = streamExtra(intent)
            if (u != null) uris.add(u)
        } else {
            val list = streamListExtra(intent)
            if (list != null) uris.addAll(list)
        }
        if (uris.isEmpty()) return null
        // Unsafe URIs are dropped but still stripped from the intent, so no
        // plugin opens them either.
        synchronized(shared) {
            for (u in uris) {
                if (isForeignContentUri(u)) {
                    shared.add(mapOf("uri" to u.toString(), "mime" to (intent.type ?: "")))
                }
            }
        }
        val copy = Intent(intent)
        copy.removeExtra(Intent.EXTRA_STREAM)
        copy.removeExtra(Intent.EXTRA_TEXT)
        copy.action = Intent.ACTION_MAIN
        copy.type = null
        return copy
    }

    /**
     * Only `content://` URIs of other apps are read: a malicious sender could
     * otherwise make us upload our own private files (`file:///data/data/…`,
     * or a content provider of this app such as share_plus's FileProvider,
     * which runs with our permissions).
     */
    private fun isForeignContentUri(uri: Uri): Boolean {
        if (uri.scheme?.lowercase() != "content") return false
        val authority = uri.authority ?: return false
        for (a in authority.split(';')) {
            if (a.startsWith(packageName)) return false
            val owner = try {
                packageManager.resolveContentProvider(a, 0)?.packageName
            } catch (_: Exception) {
                null
            }
            if (owner == packageName) return false
        }
        return true
    }

    private fun foreignUri(s: String?): Uri {
        val uri = Uri.parse(s ?: throw IllegalArgumentException("no uri"))
        if (!isForeignContentUri(uri)) throw SecurityException("refused uri")
        return uri
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamListExtra(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "takeShared" -> {
                val out = synchronized(shared) {
                    val c = ArrayList(shared)
                    shared.clear()
                    c
                }
                result.success(out)
            }
            "stat" -> background(result) { stat(foreignUri(call.argument<String>("uri"))) }
            "open" -> background(result) {
                val s = contentResolver.openInputStream(foreignUri(call.argument<String>("uri")))
                    ?: throw IllegalStateException("cannot open")
                synchronized(streams) {
                    val h = nextHandle++
                    streams[h] = s
                    h
                }
            }
            "read" -> {
                val h = call.argument<Int>("handle")!!
                val max = call.argument<Int>("max") ?: (1 shl 20)
                background(result) {
                    val s = synchronized(streams) { streams[h] } ?: throw IllegalStateException("closed")
                    val buf = ByteArray(max)
                    var n = 0
                    while (n < max) {
                        val r = s.read(buf, n, max - n)
                        if (r < 0) break
                        n += r
                    }
                    if (n == max) buf else buf.copyOf(n)
                }
            }
            "close" -> {
                val h = call.argument<Int>("handle")!!
                val s = synchronized(streams) { streams.remove(h) }
                background(result) {
                    s?.close()
                    null
                }
            }
            "pick" -> {
                if (pickResult != null) {
                    result.error("busy", "picker already open", null)
                    return
                }
                pickResult = result
                val i = Intent(Intent.ACTION_OPEN_DOCUMENT)
                i.addCategory(Intent.CATEGORY_OPENABLE)
                i.type = "*/*"
                i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                startActivityForResult(i, PICK_CODE)
            }
            "saveAs" -> {
                if (saveResult != null) {
                    result.error("busy", "save dialog already open", null)
                    return
                }
                saveResult = result
                saveSource = call.argument<String>("path")
                val mime = call.argument<String>("mime")
                val i = Intent(Intent.ACTION_CREATE_DOCUMENT)
                i.addCategory(Intent.CATEGORY_OPENABLE)
                i.type = if (mime.isNullOrEmpty()) "application/octet-stream" else mime
                i.putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                startActivityForResult(i, SAVE_CODE)
            }
            else -> result.notImplemented()
        }
    }

    /** `seal`/`open` {key, nonce, data, aad} → ciphertext‖tag / plaintext. */
    private fun onAead(call: MethodCall, result: MethodChannel.Result) {
        val seal = when (call.method) {
            "seal" -> true
            "open" -> false
            else -> { result.notImplemented(); return }
        }
        try {
            val key = call.argument<ByteArray>("key")!!
            val nonce = call.argument<ByteArray>("nonce")!!
            val data = call.argument<ByteArray>("data")!!
            val aad = call.argument<ByteArray>("aad")!!
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(if (seal) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE,
                SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
            if (aad.isNotEmpty()) c.updateAAD(aad)
            result.success(c.doFinal(data))
        } catch (e: AEADBadTagException) {
            result.error("auth", "AEAD authentication failed", null)
        } catch (e: Exception) {
            result.error("aead", e.toString(), null)
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val v = work()
                main.post { result.success(v) }
            } catch (e: Exception) {
                main.post { result.error("io", e.toString(), null) }
            }
        }
    }

    private fun stat(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size = -1L
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val si = c.getColumnIndex(OpenableColumns.SIZE)
                if (ni >= 0 && !c.isNull(ni)) name = c.getString(ni)
                if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
            }
        }
        if (size < 0) {
            try {
                contentResolver.openAssetFileDescriptor(uri, "r")?.use { fd -> size = fd.length }
            } catch (_: Exception) {}
        }
        return mapOf(
            "uri" to uri.toString(),
            "name" to (name ?: uri.lastPathSegment ?: "file"),
            "size" to size,
            "mime" to (contentResolver.getType(uri) ?: ""),
        )
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            PICK_CODE -> {
                val r = pickResult ?: return
                pickResult = null
                val uris = ArrayList<Uri>()
                if (resultCode == Activity.RESULT_OK && data != null) {
                    val clip = data.clipData
                    if (clip != null) {
                        for (k in 0 until clip.itemCount) uris.add(clip.getItemAt(k).uri)
                    } else {
                        data.data?.let { uris.add(it) }
                    }
                }
                background(r) { uris.filter { isForeignContentUri(it) }.map { stat(it) } }
            }
            SAVE_CODE -> {
                val r = saveResult ?: return
                saveResult = null
                val src = saveSource
                saveSource = null
                val target = data?.data
                if (resultCode != Activity.RESULT_OK || target == null || src == null) {
                    r.success(false)
                    return
                }
                background(r) {
                    try {
                        FileInputStream(File(src)).use { input ->
                            val out = contentResolver.openOutputStream(target, "w")
                                ?: throw IllegalStateException("cannot write")
                            out.use { input.copyTo(it, 1 shl 20) }
                        }
                        true
                    } catch (e: Exception) {
                        try { DocumentsContract.deleteDocument(contentResolver, target) } catch (_: Exception) {}
                        throw e
                    }
                }
            }
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
    }

    companion object {
        private const val PICK_CODE = 0xB0F1
        private const val SAVE_CODE = 0xB0F2
    }
}
