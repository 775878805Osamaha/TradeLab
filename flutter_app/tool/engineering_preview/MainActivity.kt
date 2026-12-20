package com.example.tradelab_flutter

import android.app.Activity
import android.content.Intent
import android.content.pm.verify.domain.DomainVerificationManager
import android.content.pm.verify.domain.DomainVerificationUserState
import android.net.Uri
import android.provider.OpenableColumns
import android.system.Os
import android.os.Build
import android.os.Debug
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.FrameMetrics
import android.view.InputDevice
import android.view.MotionEvent
import android.view.Window
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream

/**
 * Verify the exact bytes through a fresh read. The caller owns bounded IO,
 * errors and lifecycle, while the transport contract is testable on the JVM.
 */
internal fun writeVerifiedPineSource(
    expected: ByteArray, write: () -> Unit, read: () -> ByteArray
): Boolean {
    write()
    return read().contentEquals(expected)
}

// Generated ONLY for the separately installed engineering preview.
class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private data class PineFileRequest(
        val result: MethodChannel.Result,
        val bytes: ByteArray?, // null means open; otherwise create a new document.
    )
    @Volatile private var pineFile: PineFileRequest? = null
    private val pineFileChannel = "tradelab.preview.pineSourceFiles"
    private val pineFileRequestCode = 734
    private val pineFileMaxBytes = 65536
    private var pineFileAwaitingPicker = false

    private val historyPicker = 735
    private val historyKey by lazy {
        try {
            assets.open("tl_history_owner_spki.der").use {
                val bounded = ByteArray(257)
                val input = java.io.DataInputStream(it)
                var count = 0
                while (count < bounded.size) {
                    val n = input.read(bounded, count, bounded.size - count)
                    if (n < 0) break
                    require(n > 0)
                    count += n
                }
                PreviewHistoryAdmission.readKey(bounded.copyOf(count))
            }
        } catch (_: Exception) { null }
    }
    private class HistoryImport(val reply: MethodChannel.Result) {
        val cancelled = java.util.concurrent.atomic.AtomicBoolean(false)
        val descriptorCancellation = android.os.CancellationSignal()
        fun cancel(): Boolean {
            if (!cancelled.compareAndSet(false, true)) return false
            descriptorCancellation.cancel()
            return true
        }
    }
    private var historyImport: HistoryImport? = null
    private var receivingHistory = false

    private val fullReplay by lazy { PreviewFullReplayTransport(applicationContext) { install(); Unit } }
    private val quantResearch by lazy {
        PreviewFullReplayTransport(applicationContext, research = true) { install(); Unit }
    }

    private val channelName = "tradelab.engineering33"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var nativeDiagnostics: WindowDiagnostics? = null
    private var nativeDiagnosticsHandler: HandlerThread? = null
    private var resourceDiagnosticsThread: HandlerThread? = null
    private var resourceDiagnosticsHandler: Handler? = null
    private var resourceDiagnosticsSampler: Runnable? = null
    private var nativeDiagnosticsListener: Window.OnFrameMetricsAvailableListener? = null
    private val diagnosticsTimeLimit = Runnable { freezeNativeDiagnostics("native_time_limit") }

    private fun hasVerifiedCTraderLink(host: String?): Boolean {
        if (packageName != "com.tradelab.integratedpreview.ctrader" ||
            Build.VERSION.SDK_INT < 31 || host == null || host.length > 253 ||
            !host.matches(Regex("(?:[a-z0-9-]+\\.)+[a-z][a-z0-9-]+")) ||
            host == "tradelab-vercel-gateway.vercel.app") return false
        return try {
            val manager = getSystemService(DomainVerificationManager::class.java)
            val state = manager?.getDomainVerificationUserState(packageName)
            state?.isLinkHandlingAllowed == true &&
                state.hostToStateMap[host] == DomainVerificationUserState.DOMAIN_STATE_VERIFIED
        } catch (_: Exception) {
            false
        }
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "tradelab.preview.fullReplay")
            .setMethodCallHandler { call, reply -> fullReplay.handle(call, reply) }
        MethodChannel(engine.dartExecutor.binaryMessenger, "tradelab.preview.quantResearch")
            .setMethodCallHandler { call, reply -> quantResearch.handle(call, reply) }
        MethodChannel(engine.dartExecutor.binaryMessenger, "tradelab.preview.ctraderLink")
            .setMethodCallHandler { call, reply ->
                if (call.method == "verified") {
                    reply.success(hasVerifiedCTraderLink(call.arguments as? String))
                } else reply.notImplemented()
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "tradelab.preview.ownerHistory")
            .setMethodCallHandler { call, reply ->
                if (call.arguments != null) {
                    reply.error("PREVIEW_HISTORY_INVALID_REQUEST", null, null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "available" -> reply.success(android.os.Build.VERSION.SDK_INT >= 26 && historyKey != null)
                    "installed" -> reply.success(historyKey != null &&
                        File(noBackupFilesDir, "engineering33/${PreviewHistoryAdmission.STORE}/approved.meta").isFile)
                    "import" -> {
                        if (android.os.Build.VERSION.SDK_INT < 26 || historyKey == null) {
                            reply.error("PREVIEW_HISTORY_NOT_AUTHORIZED", null, null)
                        } else if (historyImport != null || picker != null || pineFile != null) {
                            reply.error("PREVIEW_PICKER_BUSY", null, null)
                        } else {
                            historyImport = HistoryImport(reply)
                            receivingHistory = false
                            try {
                                startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                                    // Downloads/Files may assign different MIME types
                                    // to .tlhistory. Admission validates actual bytes,
                                    // never the provider MIME or display name.
                                    type = "*/*"
                                }, historyPicker)
                            } catch (_: Exception) {
                                historyImport = null
                                reply.error("PREVIEW_HISTORY_PICKER_UNAVAILABLE", null, null)
                            }
                        }
                    }
                    "cancel" -> reply.success(historyImport?.cancel() == true)
                    else -> reply.notImplemented()
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, pineFileChannel)
            .setMethodCallHandler { call, reply ->
                when (call.method) {
                    "open" -> if (call.arguments == null) {
                        openPineChooser(reply, null)
                    } else reply.error("PINE_INVALID_SOURCE", null, null)
                    "create" -> {
                        val bytes = call.arguments as? ByteArray
                        if (bytes == null) {
                            reply.error("PINE_INVALID_SOURCE", null, null)
                        } else {
                            try {
                                verifyPineSource(bytes)
                                openPineChooser(reply, bytes)
                            } catch (error: PineFileFailure) {
                                reply.error(error.code, null, null)
                            }
                        }
                    }
                    else -> reply.notImplemented()
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, reply ->
            when (call.method) {
                "install" -> worker.execute {
                    try {
                        val paths = install()
                        runOnUiThread { reply.success(paths) }
                    } catch (_: Exception) {
                        runOnUiThread { reply.error("PREVIEW_RUNTIME_INSTALL_FAILED", null, null) }
                    } catch (_: LinkageError) {
                        runOnUiThread { reply.error("PREVIEW_NATIVE_LINK_FAILED", null, null) }
                    }
                }
                "localFixture" -> {
                    if (picker != null || pineFile != null || historyImport != null) {
                        reply.error("PREVIEW_PICKER_BUSY", null, null)
                    } else {
                        picker = reply
                        try {
                            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "*/*"
                            }, 733)
                        } catch (_: Exception) {
                            picker = null
                            reply.error("PREVIEW_PICKER_UNAVAILABLE", null, null)
                        }
                    }
                }
                "processMemory" -> reply.success(Debug.getPss().toLong() * 1024)
                "startNativeDiagnostics" -> startNativeDiagnostics(reply)
                "stopNativeDiagnostics" -> {
                    val recording = nativeDiagnostics
                    if (recording == null || recording.token != call.arguments) {
                        reply.error("NO_DIAGNOSTICS_SESSION", null, null)
                    } else {
                        freezeNativeDiagnostics("requested")
                        nativeDiagnostics = null
                        worker.execute {
                            val summary = recording.summary()
                            runOnUiThread { reply.success(summary) }
                        }
                    }
                }
                "cancelNativeDiagnostics" -> {
                    if (nativeDiagnostics?.token == call.arguments && nativeDiagnostics != null) {
                        freezeNativeDiagnostics("cancelled")
                        nativeDiagnostics = null
                    }
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun thermalStatus(): Int? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching { getSystemService(PowerManager::class.java)?.currentThermalStatus }
                .getOrNull()
        } else null

    private fun processCpuMillis(): Long? = runCatching {
        android.os.Process.getElapsedCpuTime().takeIf { it >= 0L }
    }.getOrNull()

    private fun startNativeDiagnostics(reply: MethodChannel.Result) {
        if (nativeDiagnostics != null) {
            reply.error("DIAGNOSTICS_ALREADY_STARTED", null, null)
            return
        }
        if (window.decorView.isHardwareAccelerated.not() || !hasWindowFocus()) {
            reply.error("WINDOW_METRICS_UNAVAILABLE", null, null)
            return
        }
        val thread = HandlerThread("TradeLabPreviewWindowMetrics")
        thread.start()
        val recording = WindowDiagnostics(thermalStatus(), processCpuMillis())
        val callback = Window.OnFrameMetricsAvailableListener { _, metrics, reportsDropped ->
            // Read only primitive values here. FrameMetrics is reused by Android.
            val deadline = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                metrics.getMetric(FrameMetrics.DEADLINE)
            } else -1L
            recording.sample(
                metrics.getMetric(FrameMetrics.TOTAL_DURATION), deadline, reportsDropped,
                metrics.getMetric(FrameMetrics.FIRST_DRAW_FRAME) == 1L
            )
        }
        try {
            window.addOnFrameMetricsAvailableListener(callback, Handler(thread.looper))
            nativeDiagnostics = recording
            nativeDiagnosticsHandler = thread
            nativeDiagnosticsListener = callback
            startResourceDiagnostics(recording)
            mainHandler.postDelayed(diagnosticsTimeLimit, 125_000L)
            reply.success(recording.token)
        } catch (_: RuntimeException) {
            // Roll back even if setup failed after adding the listener.
            freezeNativeDiagnostics("setup_failed")
            nativeDiagnostics = null
            thread.quitSafely()
            reply.error("WINDOW_METRICS_UNAVAILABLE", null, null)
        }
    }

    /**
     * Poll Android's own process PSS separately from FrameMetrics so smaps
     * collection cannot make the frame callback queue drop its reports.
     */
    private fun startResourceDiagnostics(recording: WindowDiagnostics) {
        val thread = HandlerThread("TradeLabPreviewResources")
        thread.start()
        val handler = Handler(thread.looper)
        val sample = object : Runnable {
            override fun run() {
                if (!recording.resourceSamplingAllowed()) return
                val pssKiB = runCatching { Debug.getPss() }.getOrNull()
                val thermal = thermalStatus()
                if (recording.sampleResources(pssKiB, thermal)) {
                    handler.postDelayed(this, WindowDiagnostics.RESOURCE_INTERVAL_MS)
                }
            }
        }
        resourceDiagnosticsThread = thread
        resourceDiagnosticsHandler = handler
        resourceDiagnosticsSampler = sample
        handler.post(sample)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val recording = nativeDiagnostics
        if (recording != null && nativeDiagnosticsListener != null &&
            event.actionMasked == MotionEvent.ACTION_DOWN &&
            event.isFromSource(InputDevice.SOURCE_TOUCHSCREEN) &&
            event.pointerCount == 1 && event.getToolType(0) == MotionEvent.TOOL_TYPE_FINGER
        ) {
            // Android eventTime and uptimeMillis share a clock. This boundary
            // is Activity dispatch, not Flutter handling or display presentation.
            recording.sampleTouchArrival(event.eventTime, SystemClock.uptimeMillis())
        }
        return super.dispatchTouchEvent(event)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) freezeNativeDiagnostics("window_focus_lost")
    }

    private fun freezeNativeDiagnostics(reason: String) {
        val listener = nativeDiagnosticsListener ?: return
        nativeDiagnostics?.stop(reason, thermalStatus(), processCpuMillis())
        mainHandler.removeCallbacks(diagnosticsTimeLimit)
        nativeDiagnosticsListener = null
        runCatching { window.removeOnFrameMetricsAvailableListener(listener) }
        nativeDiagnosticsHandler?.quitSafely()
        nativeDiagnosticsHandler = null
        resourceDiagnosticsSampler?.let { resourceDiagnosticsHandler?.removeCallbacks(it) }
        resourceDiagnosticsThread?.quitSafely()
        resourceDiagnosticsThread = null
        resourceDiagnosticsHandler = null
        resourceDiagnosticsSampler = null
    }

    override fun onDestroy() {
        freezeNativeDiagnostics("activity_destroyed")
        nativeDiagnostics = null
        val pendingPine = pineFile
        pineFile = null
        pineFileAwaitingPicker = false
        pendingPine?.result?.error("PINE_PICKER_UNAVAILABLE", null, null)
        historyImport?.cancel()
        historyImport = null
        fullReplay.close()
        quantResearch.close()
        super.onDestroy()
    }

    /**
     * Callback receipt window, not a compositor stream. Flutter's SurfaceView
     * can update independently of the Android Window / HWUI callbacks.
     */
    internal class WindowDiagnostics(startThermal: Int?, private val startCpuMillis: Long? = null) {
        companion object {
            const val RESOURCE_INTERVAL_MS = 2_000L
            private const val RESOURCE_CAP = 63
            private const val TOUCH_CAP = 2_048
        }
        val token = java.util.UUID.randomUUID().toString()
        private val data = LongArray(16_000)
        private val started = System.nanoTime()
        private var finished: Long? = null
        private var reason = "active"
        private var count = 0
        private var omitted = 0
        private var invalid = 0
        private var reportLoss = 0L
        private var firstDraw = 0
        private var deadlineSamples = 0
        private var deadlineNotBelow = 0
        private val thermalStart = startThermal
        private var thermalEnd: Int? = null
        private var cpuDurationMillis: Long? = null
        private val thermalHistogram = IntArray(7)
        private var resourceAttempts = 0
        private var pssCount = 0
        private var peakPssBytes = 0L
        private var lastPssBytes: Long? = null
        private val touchMillis = LongArray(TOUCH_CAP)
        private var touchCount = 0
        private var touchInvalid = 0L
        private var touchOmitted = 0L

        @Synchronized
        fun resourceSamplingAllowed(): Boolean = finished == null && resourceAttempts < RESOURCE_CAP

        @Synchronized
        fun sampleResources(pssKiB: Long?, thermalCode: Int?): Boolean {
            if (!resourceSamplingAllowed()) return false
            resourceAttempts++
            if (pssKiB != null && pssKiB in 1 .. (Long.MAX_VALUE / 1024)) {
                val bytes = pssKiB * 1024
                pssCount++
                lastPssBytes = bytes
                peakPssBytes = maxOf(peakPssBytes, bytes)
            }
            if (thermalCode != null && thermalCode in thermalHistogram.indices) {
                thermalHistogram[thermalCode]++
            }
            return resourceSamplingAllowed()
        }

        @Synchronized
        fun sampleTouchArrival(eventUptimeMs: Long, arrivedUptimeMs: Long) {
            if (finished != null) return
            if (eventUptimeMs < 0 || arrivedUptimeMs < eventUptimeMs ||
                arrivedUptimeMs - eventUptimeMs > 125_000L
            ) {
                touchInvalid++
                return
            }
            if (touchCount == touchMillis.size) {
                touchOmitted++
                return
            }
            touchMillis[touchCount++] = arrivedUptimeMs - eventUptimeMs
        }

        @Synchronized
        fun sample(total: Long, deadline: Long, droppedReports: Int, isFirstDraw: Boolean) {
            if (finished != null) return
            reportLoss += droppedReports.coerceAtLeast(0)
            if (isFirstDraw) {
                firstDraw++
                return
            }
            if (total <= 0) {
                invalid++
                return
            }
            if (count == data.size) {
                omitted++
                return
            }
            data[count++] = total
            if (deadline > 0) {
                deadlineSamples++
                if (total >= deadline) deadlineNotBelow++
            }
        }

        @Synchronized
        fun stop(stopReason: String, endThermal: Int?, endCpuMillis: Long? = null) {
            if (finished != null) return
            finished = System.nanoTime()
            thermalEnd = endThermal
            if (startCpuMillis != null && startCpuMillis >= 0L &&
                endCpuMillis != null && endCpuMillis >= startCpuMillis
            ) cpuDurationMillis = endCpuMillis - startCpuMillis
            reason = stopReason
        }

        @Synchronized
        fun summary(): Map<String, Any?> {
            check(finished != null)
            val totals = data.copyOf(count).also { it.sort() }
            fun percentile(p: Int): Long? =
                if (count == 0) null else totals[(p * count + 99) / 100 - 1] / 1_000L
            val thermalAvailable = thermalStart != null && thermalEnd != null
            val touches = touchMillis.copyOf(touchCount).also { it.sort() }
            val thermalSamples = thermalHistogram.sum()
            fun touchPercentile(p: Int, minimumSamples: Int): Long? =
                if (touchCount < minimumSamples || touchOmitted > 0 || touchInvalid > 0) null
                else touches[(p * touchCount + 99) / 100 - 1]
            return mapOf(
                "android_window_frames" to mapOf(
                    "scope" to "android_hwui_window_callback_receipt",
                    "status" to when {
                        count == 0 -> "no_window_frame_samples"
                        omitted > 0 || reportLoss > 0 || invalid > 0 -> "partial"
                        else -> "sampled"
                    },
                    "stop_reason" to reason,
                    "window_us" to (finished!! - started) / 1_000L,
                    "sample_count" to count,
                    "ignored_first_draw_frames" to firstDraw,
                    "invalid_duration_reports" to invalid,
                    "callback_reports_missed" to reportLoss,
                    "omitted_after_sample_cap" to omitted,
                    "total_us" to mapOf(
                        "p50" to percentile(50), "p95" to percentile(95),
                        "p99" to percentile(99), "max" to percentile(100)
                    ),
                    "deadline_sample_count" to deadlineSamples,
                    "duration_not_below_deadline" to if (deadlineSamples > 0) deadlineNotBelow else null
                ),
                "android_main_process_cpu" to mapOf(
                    "scope" to "android_main_process_cpu_time_not_utilization",
                    "duration_ms" to cpuDurationMillis
                ),
                "android_main_process_pss" to mapOf(
                    "scope" to "android_main_process_pss_sampling",
                    "attempt_count" to resourceAttempts,
                    "sample_count" to pssCount,
                    "nominal_interval_ms" to RESOURCE_INTERVAL_MS,
                    "sampled_peak_bytes" to if (pssCount == 0) null else peakPssBytes,
                    "last_sample_bytes" to lastPssBytes
                ),
                "android_touch_arrival" to mapOf(
                    "scope" to "android_finger_down_to_activity_dispatch_not_present",
                    "sample_count" to touchCount,
                    "invalid_clock_samples" to touchInvalid,
                    "omitted_after_sample_cap" to touchOmitted,
                    "latency_ms" to mapOf(
                        "p50" to touchPercentile(50, 1), "p95" to touchPercentile(95, 20),
                        "p99" to touchPercentile(99, 100), "max" to touchPercentile(100, 1)
                    )
                ),
                "thermal" to mapOf(
                    "status" to if (thermalAvailable) "sampled_endpoints" else "unavailable",
                    "scope" to "android_thermal_status_not_temperature",
                    "start_status_code" to thermalStart,
                    "end_status_code" to thermalEnd,
                    "periodic_status_sample_count" to thermalSamples,
                    "periodic_status_counts" to thermalHistogram.toList(),
                    "periodic_peak_status_code" to thermalHistogram.indexOfLast { it > 0 }
                        .takeIf { it >= 0 }
                )
            )
        }
    }

    private class PineFileFailure(val code: String) : Exception()

    /** Both sides validate independently; sending a typed byte array preserves UTF-8 exactly. */
    private fun verifyPineSource(bytes: ByteArray) {
        if (bytes.size > pineFileMaxBytes) throw PineFileFailure("PINE_TOO_LARGE")
        val source = try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes)).toString()
        } catch (_: CharacterCodingException) {
            throw PineFileFailure("PINE_INVALID_SOURCE")
        }
        if (source.isBlank() || source.any { it < ' ' && it != '\r' && it != '\n' && it != '\t' }) {
            throw PineFileFailure("PINE_INVALID_SOURCE")
        }
    }

    private fun openPineChooser(reply: MethodChannel.Result, bytes: ByteArray?) {
        if (picker != null || pineFile != null || historyImport != null) {
            reply.error("PINE_PICKER_BUSY", null, null)
            return
        }
        pineFile = PineFileRequest(reply, bytes)
        pineFileAwaitingPicker = true
        try {
            startActivityForResult(Intent(
                if (bytes == null) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT
            ).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                // Providers may report .pine as plain text or generic octet-stream.
                // Verify the actual display-name suffix and UTF-8 stream before accepting.
                type = if (bytes == null) "*/*" else
                    MimeTypeMap.getSingleton().getMimeTypeFromExtension("pine") ?: "application/octet-stream"
                if (bytes != null) putExtra(Intent.EXTRA_TITLE, "script.pine")
            }, pineFileRequestCode)
        } catch (_: Exception) {
            finishPineFile(pineFile ?: return, error = "PINE_PICKER_UNAVAILABLE")
        }
    }

    private fun finishPineFile(request: PineFileRequest, value: Any? = null, error: String? = null) {
        if (pineFile !== request) return
        pineFile = null
        pineFileAwaitingPicker = false
        if (error == null) request.result.success(value)
        else request.result.error(error, null, null)
    }

    private fun readPineFile(uri: Uri): ByteArray =
        contentResolver.openInputStream(uri)?.use { input ->
            ByteArrayOutputStream().use { output ->
                val buffer = ByteArray(8192)
                while (true) {
                    // Read at most one byte past the bound; do not trust metadata sizes.
                    val count = input.read(buffer, 0,
                        minOf(buffer.size, pineFileMaxBytes + 1 - output.size()))
                    if (count < 0) break
                    if (count == 0) throw PineFileFailure("PINE_FILE_UNAVAILABLE")
                    if (output.size() + count > pineFileMaxBytes) {
                        throw PineFileFailure("PINE_TOO_LARGE")
                    }
                    output.write(buffer, 0, count)
                }
                output.toByteArray()
            }
        } ?: throw PineFileFailure("PINE_FILE_UNAVAILABLE")

    private fun finishPineChooser(resultCode: Int, uri: Uri?) {
        val pending = pineFile ?: return
        if (!pineFileAwaitingPicker) return
        pineFileAwaitingPicker = false
        if (resultCode != Activity.RESULT_OK) {
            finishPineFile(pending) // User cancelled; do not mutate the draft.
            return
        }
        if (uri == null || uri.scheme != "content") {
            finishPineFile(pending, error = "PINE_FILE_UNAVAILABLE")
            return
        }
        worker.execute {
            try {
                if (pineFile !== pending) return@execute
                val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME),
                    null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getString(0) else null
                }
                if (name?.endsWith(".pine", ignoreCase = true) != true) {
                    throw PineFileFailure("PINE_FILE_TYPE")
                }
                val value: Any = if (pending.bytes == null) {
                    val bytes = readPineFile(uri)
                    verifyPineSource(bytes)
                    bytes
                } else {
                    // ACTION_CREATE_DOCUMENT never opens an existing target for overwrite.
                    // The OS/provider handles collisions and the user chooses the destination.
                    // Only a successful byte-for-byte read-back may show a
                    // success notification. The provider may have created a
                    // partial/unreadable document, so do not delete or retry
                    // through another URI without a new user choice.
                    try {
                        val verified = writeVerifiedPineSource(pending.bytes, write = {
                            contentResolver.openOutputStream(uri, "w")?.use { output ->
                                output.write(pending.bytes)
                                output.flush()
                            } ?: throw PineFileFailure("PINE_EXPORT_NOT_VERIFIED")
                        }, read = { readPineFile(uri) })
                        if (!verified) throw PineFileFailure("PINE_EXPORT_NOT_VERIFIED")
                    } catch (_: Exception) {
                        throw PineFileFailure("PINE_EXPORT_NOT_VERIFIED")
                    }
                    true
                }
                runOnUiThread { finishPineFile(pending, value) }
            } catch (error: PineFileFailure) {
                runOnUiThread { finishPineFile(pending, error = error.code) }
            } catch (_: SecurityException) {
                runOnUiThread { finishPineFile(pending, error = "PINE_FILE_PERMISSION") }
            } catch (_: Exception) {
                runOnUiThread { finishPineFile(pending, error = "PINE_FILE_UNAVAILABLE") }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == historyPicker) {
            val pending = historyImport ?: return
            if (receivingHistory) return
            val uri = data?.data
            val key = historyKey
            if (resultCode != Activity.RESULT_OK || uri == null || key == null || pending.cancelled.get()) {
                historyImport = null
                pending.reply.success(null)
                return
            }
            receivingHistory = true
            worker.execute {
                val installed = try {
                    val root = File(noBackupFilesDir, "engineering33")
                    require(root.isDirectory || root.mkdirs())
                    val fd = contentResolver.openFileDescriptor(uri, "r", pending.descriptorCancellation)
                        ?: error("archive not readable")
                    android.os.ParcelFileDescriptor.AutoCloseInputStream(fd).use { input ->
                        require(android.system.OsConstants.S_ISREG(Os.fstat(fd.fileDescriptor).st_mode))
                        PreviewHistoryAdmission.install(root.toPath(), input, key) { pending.cancelled.get() }
                    }
                    true
                } catch (_: Exception) { false }
                runOnUiThread {
                    if (historyImport === pending) {
                        historyImport = null
                        receivingHistory = false
                        when {
                            // A late cancellation after atomically installing cannot undo publication.
                            installed -> pending.reply.success("installed_relaunch")
                            pending.cancelled.get() -> pending.reply.success(null)
                            else -> pending.reply.error("PREVIEW_HISTORY_ADMISSION_FAILED", null, null)
                        }
                    }
                }
            }
            return
        }
        if (requestCode == pineFileRequestCode) {
            finishPineChooser(resultCode, data?.data)
            return
        }
        if (requestCode != 733) return
        val pending = picker ?: return
        picker = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return
        }
        worker.execute {
            // Temporary app-owned copy; no URI/provider details returned to Dart.
            val target = File.createTempFile("stage33-import-", ".json", cacheDir)
            try {
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(target).use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var bytes = 0L
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            bytes += count
                            require(bytes <= 12L * 1024 * 1024)
                            output.write(buffer, 0, count)
                        }
                        require(bytes > 0)
                    }
                } ?: error("cannot read selected file")
                runOnUiThread { pending.success(target.absolutePath) }
            } catch (_: Exception) {
                target.delete()
                runOnUiThread { pending.error("PREVIEW_FIXTURE_READ_FAILED", null, null) }
            }
        }
    }

    private fun File.directChild(relative: String): File {
        require(relative.matches(Regex("(?:python|modules)(?:/[a-zA-Z0-9_.+@\u002d]+)+")))
        require(relative.split('/').none { it == "." || it == ".." })
        val file = File(this, relative)
        require(file.canonicalFile.toPath().startsWith(canonicalFile.toPath()))
        return file
    }

    @Synchronized
    private fun install(): Map<String, String> {
        val expected = assets.open("tl_runtime.sha256").bufferedReader().use { it.readText().trim() }
        require(expected.matches(Regex("[0-9a-f]{64}")))
        val root = File(noBackupFilesDir, "engineering33")
        require(root.isDirectory || root.mkdirs())
        val payload = File(root, "runtime-$expected")
        if (!File(payload, ".verified").exists()) {
            val staged = File(root, "partial-${java.util.UUID.randomUUID()}")
            require(staged.mkdir())
            try {
                val archive = File(staged, "archive.zip")
                val hash = MessageDigest.getInstance("SHA-256")
                assets.open("tl_runtime.zip").use { input ->
                    FileOutputStream(archive).use { out ->
                        val block = ByteArray(64 * 1024)
                        var bytes = 0L
                        while (true) {
                            val count = input.read(block)
                            if (count < 0) break
                            bytes += count
                            require(bytes <= 32L * 1024 * 1024)
                            hash.update(block, 0, count)
                            out.write(block, 0, count)
                        }
                    }
                }
                require(hash.digest().joinToString("") { "%02x".format(it.toInt() and 255) } == expected)
                var files = 0
                var bytes = 0L
                val block = ByteArray(64 * 1024)
                ZipInputStream(archive.inputStream().buffered()).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        require(!entry.isDirectory && ++files <= 3200)
                        val file = staged.directChild(entry.name)
                        require(file.parentFile!!.isDirectory || file.parentFile!!.mkdirs())
                        require(file.createNewFile())
                        FileOutputStream(file).use { out ->
                            while (true) {
                                val count = zip.read(block)
                                if (count < 0) break
                                bytes += count
                                require(bytes <= 96L * 1024 * 1024)
                                out.write(block, 0, count)
                            }
                        }
                    }
                }
                require(archive.delete())
                require(File(staged, "python/lib/python3.14/encodings/__init__.py").isFile)
                require(File(staged, "modules/runtime_probe/native_wire.py").isFile)
                val native = File(applicationInfo.nativeLibraryDir)
                val bindings = mapOf("_tradelab_replay_tape.so" to "libtl_replay_tape.so",
                    "_tl_checkpoint_bind.so" to "libtl_checkpoint_bind.so")
                for ((link, name) in bindings) {
                    val library = File(native, name)
                    require(library.isFile)
                    Os.symlink(library.absolutePath, File(staged, "modules/$link").absolutePath)
                }
                File(staged, ".verified").writeText(expected)
                require(staged.renameTo(payload))
            } finally {
                staged.deleteRecursively()
            }
        }
        require(File(payload, ".verified").readText() == expected)
        // Load the exact NDK-shipped dependencies, never library names from an import.
        System.loadLibrary("python3.14")
        System.loadLibrary("tradelab_pine")
        val lib = File(applicationInfo.nativeLibraryDir, "libtradelab_pine.so")
        require(lib.isFile)
        return mapOf("bridge" to lib.absolutePath, "python" to File(payload, "python").absolutePath,
            "modules" to File(payload, "modules").absolutePath, "work" to root.absolutePath,
            "native" to applicationInfo.nativeLibraryDir)
    }
}
