package app.buffer.buffer_app

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.Executors

/**
 * Crash reports of previous runs for the app's telemetry (channel
 * `app.buffer/crash`, lib/platform/crash_reports.dart):
 *
 * - `exitReasons {sinceMs}` → crashes / native crashes / ANRs recorded by
 *   the system after `sinceMs` (Android 11+, ApplicationExitInfo), each
 *   `{kind, timestamp, description, trace, importance, pss}`; empty list
 *   below Android 11;
 * - `deviceModel` → coarse device model (Build.MODEL);
 * - `osVersion` → e.g. "14 (API 34)".
 *
 * Nothing user-specific is read: the system description and the crash
 * trace (Java stack or tombstone / ANR thread dump, truncated) only. The
 * Dart side redacts messages before they are queued.
 */
object CrashReports {
    private val io = Executors.newSingleThreadExecutor()

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        MethodChannel(messenger, "app.buffer/crash").setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceModel" -> result.success(ExitReports.coarse(Build.MODEL))
                "osVersion" -> result.success(
                    ExitReports.coarse("${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})"))
                "exitReasons" -> {
                    val since = (call.argument<Number>("sinceMs") ?: 0).toLong()
                    io.execute {
                        try {
                            val v = exitReasons(app, since)
                            main.post { result.success(v) }
                        } catch (e: Exception) {
                            main.post { result.error("crash", e.toString(), null) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun exitReasons(context: Context, sinceMs: Long): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager?
            ?: return emptyList()
        val infos = am.getHistoricalProcessExitReasons(context.packageName, 0, ExitReports.MAX_REASONS)
        val out = ArrayList<Map<String, Any?>>()
        for (info in infos) {
            val kind = ExitReports.kindOf(info.reason) ?: continue
            if (!ExitReports.isNew(info.timestamp, sinceMs)) continue
            out.add(
                ExitReports.entry(
                    kind = kind,
                    timestamp = info.timestamp,
                    description = info.description,
                    trace = readTrace(info),
                    importance = info.importance,
                    pss = info.pss,
                )
            )
        }
        return out
    }

    private fun readTrace(info: ApplicationExitInfo): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        return try {
            info.traceInputStream?.use { ExitReports.readLimited(it) }
        } catch (_: Exception) {
            null
        }
    }
}

/** Pure logic of [CrashReports] (JVM unit-tested, no Android types). */
object ExitReports {
    /** Values of ApplicationExitInfo.REASON_* (stable API constants). */
    const val REASON_ANR = 6
    const val REASON_CRASH = 4
    const val REASON_CRASH_NATIVE = 5

    const val MAX_REASONS = 16
    const val MAX_TRACE_BYTES = 16 * 1024
    const val MAX_FIELD_CHARS = 64

    /** "crash" / "native_crash" / "anr", or null for other exit reasons. */
    fun kindOf(reason: Int): String? = when (reason) {
        REASON_CRASH -> "crash"
        REASON_CRASH_NATIVE -> "native_crash"
        REASON_ANR -> "anr"
        else -> null
    }

    /** Only exits after the last reported one. */
    fun isNew(timestamp: Long, sinceMs: Long): Boolean = timestamp > sinceMs

    fun entry(
        kind: String,
        timestamp: Long,
        description: String?,
        trace: String?,
        importance: Int,
        pss: Long,
    ): Map<String, Any?> = mapOf(
        "kind" to kind,
        "timestamp" to timestamp,
        "description" to description?.take(1024),
        "trace" to trace,
        "importance" to importance,
        "pss" to if (pss > 0) pss else null,
    )

    /**
     * At most [max] bytes of [input] as text (a split character is dropped).
     * Binary traces (Android 12+ native crash tombstones are protobuf) are
     * reduced to their printable runs, like `strings`.
     */
    fun readLimited(input: InputStream, max: Int = MAX_TRACE_BYTES): String {
        val buf = ByteArray(max)
        var n = 0
        while (n < max) {
            val r = input.read(buf, n, max - n)
            if (r < 0) break
            n += r
        }
        return if (isBinary(buf, n)) printableRuns(buf, n) else truncateUtf8(buf, n)
    }

    /** More than 5% control bytes (other than tab / CR / LF). */
    fun isBinary(bytes: ByteArray, len: Int): Boolean {
        if (len == 0) return false
        var bad = 0
        for (i in 0 until len) {
            val b = bytes[i].toInt() and 0xFF
            if (b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D || b == 0x7F) bad++
        }
        return bad * 20 > len
    }

    /** ASCII printable runs of at least [minRun] characters, one per line. */
    fun printableRuns(bytes: ByteArray, len: Int, minRun: Int = 4): String {
        val out = StringBuilder()
        val run = StringBuilder()
        fun flush() {
            if (run.length >= minRun) out.append(run).append('\n')
            run.setLength(0)
        }
        for (i in 0 until len) {
            val b = bytes[i].toInt() and 0xFF
            if (b in 0x20..0x7E) run.append(b.toChar()) else flush()
        }
        flush()
        return out.toString().trimEnd()
    }

    /** Decodes [len] bytes, cutting off an incomplete trailing UTF-8 sequence. */
    fun truncateUtf8(bytes: ByteArray, len: Int): String {
        var end = len
        // Step back over continuation bytes to the lead byte of the last char.
        var i = end - 1
        var cont = 0
        while (i >= 0 && (bytes[i].toInt() and 0xC0) == 0x80 && cont < 3) {
            i--
            cont++
        }
        if (i >= 0) {
            val lead = bytes[i].toInt() and 0xFF
            val need = when {
                lead < 0x80 -> 0
                lead >= 0xF0 -> 3
                lead >= 0xE0 -> 2
                lead >= 0xC0 -> 1
                else -> 0
            }
            if (need > cont) end = i
        }
        return String(bytes, 0, end, Charsets.UTF_8)
    }

    /** Trimmed, at most [MAX_FIELD_CHARS] characters. */
    fun coarse(s: String?): String = (s ?: "").trim().take(MAX_FIELD_CHARS)
}
