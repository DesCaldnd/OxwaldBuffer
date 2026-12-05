package ru.oxwald.buffer

import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.view.WindowManager
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import java.security.MessageDigest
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
 * - `release(uri)`: drops the persisted read grant taken at `pick` (kept
 *   so interrupted uploads can resume after an app restart);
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
    private var passResult: MethodChannel.Result? = null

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
        MethodChannel(messenger, "ru.oxwald.buffer/pass")
            .setMethodCallHandler(::handlePassBroker)
        MethodChannel(messenger, "ru.oxwald.buffer/intents")
            .setMethodCallHandler(::handleEcosystemIntent)
        MethodChannel(messenger, "app.buffer/aead", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result -> onAead(call, result) }
        MethodChannel(messenger, "app.buffer/clipboard")
            .setMethodCallHandler { call, result -> onClipboard(call, result) }
        MethodChannel(messenger, "app.buffer/window")
            .setMethodCallHandler { call, result -> onWindow(call, result) }
        watchClipboard()
        val lc = MethodChannel(messenger, "app.buffer/launch")
        lc.setMethodCallHandler { call, result -> onLaunchCall(call, result) }
        launchChannel = lc
        // Wi-Fi multicast lock for LAN delivery (LanMulticast.kt).
        LanMulticast.register(messenger, this)
        // Crash / ANR reports of previous runs for telemetry (CrashReports.kt).
        CrashReports.register(messenger, this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        passResult?.success(null)
        passResult = null
        launchChannel?.setMethodCallHandler(null)
        launchChannel = null
        launch.onDetached()
        LanMulticast.release()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Suppress("DEPRECATION")
    private fun passSigningCertificate(): String? = try {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            packageManager.getPackageInfo(PASS_PACKAGE, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners
        } else {
            packageManager.getPackageInfo(PASS_PACKAGE, PackageManager.GET_SIGNATURES).signatures
        }
        signatures?.singleOrNull()?.let { cert ->
            MessageDigest.getInstance("SHA-256").digest(cert.toByteArray())
                .joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
        }
    } catch (_: PackageManager.NameNotFoundException) {
        null
    }

    private fun handlePassBroker(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasBroker" -> result.success(passSigningCertificate() != null)
            "brokerCertificate" -> result.success(passSigningCertificate())
            "authorize" -> {
                if (passResult != null) {
                    result.error("busy", "OxwaldPass sign-in is already running", null)
                    return
                }
                val request = Intent("ru.oxwald.pass.ACTION_SSO_AUTH").setPackage(PASS_PACKAGE)
                for (field in listOf("client_id", "code_challenge", "code_challenge_method", "state")) {
                    val value = call.argument<String>(field)
                    if (value.isNullOrEmpty()) {
                        result.error("invalid_request", "Missing $field", null)
                        return
                    }
                    request.putExtra(field, value)
                }
                request.putStringArrayListExtra("scopes", ArrayList(call.argument<List<String>>("scopes") ?: emptyList()))
                try {
                    passResult = result
                    startActivityForResult(request, PASS_CODE)
                } catch (_: android.content.ActivityNotFoundException) {
                    passResult = null
                    result.success(null)
                }
            }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun handleEcosystemIntent(call: MethodCall, result: MethodChannel.Result) {
        val target = call.argument<String>("package")
        if (target.isNullOrBlank() || target == packageName) {
            result.success(false)
            return
        }
        try {
            packageManager.getApplicationInfo(target, 0)
            if (call.method == "isInstalled") {
                result.success(true)
                return
            }
            if (call.method != "open") {
                result.notImplemented()
                return
            }
            val path = call.argument<String>("path") ?: run {
                result.success(false)
                return
            }
            val uri = if (path.startsWith("content://")) Uri.parse(path) else {
                val file = File(path).canonicalFile
                if (!file.isFile) {
                    result.success(false)
                    return
                }
                FileProvider.getUriForFile(this, "$packageName.ecosystem.files", file)
            }
            val action = call.argument<String>("action")
            val transfer = action == "buffer.transfer.large_file"
            val mime = call.argument<String>("mime").orEmpty().ifBlank {
                contentResolver.getType(uri) ?: "application/octet-stream"
            }
            val intent = Intent(if (transfer) Intent.ACTION_SEND else Intent.ACTION_VIEW)
                .setPackage(target)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .putExtra("oxwald.intent.action", action)
                .putExtra("oxwald.intent.namespace", call.argument<String>("namespace"))
                .apply {
                    clipData = ClipData.newRawUri("OxwaldBuffer", uri)
                    if (transfer) {
                        type = mime
                        putExtra(Intent.EXTRA_STREAM, uri)
                    } else {
                        setDataAndType(uri, mime)
                    }
                }
            startActivity(intent)
            result.success(true)
        } catch (_: Exception) {
            result.success(false)
        }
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
            // A quick action is pending / running: the app lock defers its
            // prompt (lib/ui/screens/lock/app_lock_gate.dart).
            "actionBusy" -> result.success(launch.actionBusy)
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
            "release" -> {
                try {
                    contentResolver.releasePersistableUriPermission(
                        Uri.parse(call.argument<String>("uri")), Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: Exception) {}
                result.success(null)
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

    /**
     * Channel `app.buffer/window`: `setSecure {on}` sets FLAG_SECURE while
     * the app lock is enabled, so the Recents thumbnail, screenshots and
     * screen sharing never show clip contents.
     */
    private fun onWindow(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setSecure" -> {
                if (call.argument<Boolean>("on") == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Feeds [secrets] with primary clip changes (process-wide, once). */
    private fun watchClipboard() {
        if (clipboardWatched) return
        val cm = applicationContext.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager? ?: return
        clipboardWatched = true
        cm.addPrimaryClipChangedListener {
            val d = try { cm.primaryClipDescription } catch (_: Exception) { null }
            secrets.changed(isOwnSecret(d))
        }
    }

    private fun isOwnSecret(d: ClipDescription?): Boolean =
        d != null && d.label?.toString() == CLIP_LABEL && d.extras?.getBoolean(SENSITIVE_EXTRA, false) == true

    /**
     * Secret clips (contract v1.2), channel `app.buffer/clipboard`:
     * `writeSensitive {text, html?}` sets the primary clip with
     * `ClipDescription.EXTRA_IS_SENSITIVE` (keyboards and the Android 13+
     * clipboard overlay hide it), `isSensitive` reports the extra on the
     * current clip (a password manager copied it), `clear` empties it,
     * `clearOwnSecret` empties it only while it still holds the last secret
     * written here ([OwnSecretTracker]; works without window focus).
     * `readText` → {focused, text?, html?}: the primary clip as text
     * ([readClipText]), a fallback for super_clipboard, whose plain-text
     * read fails on styled (`Spanned`) clip text (Telegram etc.).
     */
    private fun onClipboard(call: MethodCall, result: MethodChannel.Result) {
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager?
        if (cm == null) {
            result.error("clipboard", "no clipboard service", null)
            return
        }
        try {
            when (call.method) {
                "writeSensitive" -> {
                    val text = call.argument<String>("text") ?: ""
                    val html = call.argument<String>("html")
                    val clip = if (html != null) ClipData.newHtmlText(CLIP_LABEL, text, html)
                        else ClipData.newPlainText(CLIP_LABEL, text)
                    val extras = PersistableBundle()
                    extras.putBoolean(SENSITIVE_EXTRA, true)
                    clip.description.extras = extras
                    cm.setPrimaryClip(clip)
                    secrets.wrote()
                    result.success(null)
                }
                "isSensitive" -> {
                    val d = cm.primaryClipDescription
                    result.success(d?.extras?.getBoolean(SENSITIVE_EXTRA, false) == true)
                }
                "clear" -> {
                    clearClipboard(cm)
                    result.success(null)
                }
                "readText" -> {
                    // Android 10+: null without window focus (as for an
                    // empty clipboard); `focused` tells the cases apart.
                    val clip = try { cm.primaryClip } catch (_: SecurityException) { null }
                    if (clip == null) {
                        result.success(mapOf("focused" to hasWindowFocus()))
                    } else {
                        // Content URIs are read as text: off the UI thread.
                        background(result) { readClipText(clip) }
                    }
                }
                "clearOwnSecret" -> {
                    // Unreadable without focus (Android 10+): null.
                    val d = try { cm.primaryClipDescription } catch (_: Exception) { null }
                    val clear = secrets.shouldClear(if (d == null) null else isOwnSecret(d))
                    if (clear) clearClipboard(cm)
                    result.success(clear)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("clipboard", e.toString(), null)
        }
    }

    /**
     * `readText` reply for a non-null [clip]: the first non-empty item text
     * (`coerceToText`: styled text flattened to a String, content URIs
     * read as text) and the first item HTML.
     */
    private fun readClipText(clip: ClipData): Map<String, Any?> {
        var text: String? = null
        var html: String? = null
        for (i in 0 until clip.itemCount) {
            val item = clip.getItemAt(i)
            if (text.isNullOrEmpty()) {
                text = try { item.coerceToText(this)?.toString() } catch (_: Exception) { null }
            }
            if (html == null) html = item.htmlText
            if (!text.isNullOrEmpty() && html != null) break
        }
        return mapOf("focused" to true, "text" to text, "html" to html)
    }

    private fun clearClipboard(cm: ClipboardManager) {
        if (Build.VERSION.SDK_INT >= 28) cm.clearPrimaryClip()
        else cm.setPrimaryClip(ClipData.newPlainText("", ""))
        secrets.cleared()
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
            PASS_CODE -> {
                val result = passResult ?: return
                passResult = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    result.success(null)
                } else {
                    result.success(mapOf(
                        "authorization_code" to data.getStringExtra("authorization_code"),
                        "state" to data.getStringExtra("state"),
                        "redirect_uri" to data.getStringExtra("redirect_uri"),
                    ))
                }
            }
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
                // Persisted read grants let an interrupted upload resume after
                // an app restart (contract v1.2); released by `release` once
                // the upload is done. Best effort (limited number of grants).
                for (u in uris) {
                    try {
                        contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: Exception) {}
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
        private const val PASS_CODE = 0xB0F3
        private const val PASS_PACKAGE = "ru.oxwald.pass"

        /** Label of the clips Buffer writes. */
        private const val CLIP_LABEL = "Buffer"

        /** Process-wide: survives activity re-creation. */
        private val secrets = OwnSecretTracker()
        private var clipboardWatched = false

        /** `ClipDescription.EXTRA_IS_SENSITIVE` (API 33; same key before). */
        private const val SENSITIVE_EXTRA = "android.content.extra.IS_SENSITIVE"
    }
}
