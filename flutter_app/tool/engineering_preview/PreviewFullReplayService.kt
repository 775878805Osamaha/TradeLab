package com.example.tradelab_flutter

import android.app.Application
import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.os.Process
import android.util.Log
import java.io.File

/** Only generated for the separately installed Preview host. Not an isolated UID. */
open class PreviewFullReplayService : Service() {
    protected open val research = false
    private val ownsProcess: Boolean
        get() = android.os.Build.VERSION.SDK_INT >= 28 &&
            Application.getProcessName() == packageName +
                (if (research) ":quant_research" else ":full_replay")
    private val main = Handler(Looper.getMainLooper())
    private var claim: Claim? = null
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { msg ->
        when (msg.what) {
            START -> { start(msg); true }
            SAMPLE_PSS -> { samplePss(msg); true }
            STOP -> {
                val current = claim
                if (msg.sendingUid == Process.myUid() && current != null &&
                    messageGeneration(msg) == current.generation &&
                    msg.replyTo?.binder == current.client.binder) retire(current)
                true
            }
            else -> false
        }
    })

    private inner class Claim(val generation: String, val client: Messenger) {
        val death = IBinder.DeathRecipient { main.post { retire(this) }; Unit }
        var retiring = false
        @Volatile var workerReady = false
        var samplingPss = false
        var pssLastStartedMs: Long? = null
        var researchWallLimit: Runnable? = null
        var researchMemoryCheck: Runnable? = null
    }

    private fun messageGeneration(msg: Message): String? =
        runCatching { msg.data.getString(GENERATION) }.getOrNull()

    private fun acknowledge(client: Messenger, generation: String, accepted: Boolean, failure: Int = 0) =
        runCatching {
            client.send(Message.obtain(null, START_ACK, if (accepted) 1 else 0, failure).apply {
                data.putString(GENERATION, generation)
            })
        }.isSuccess

    private fun start(msg: Message) {
        val client = msg.replyTo
        val generation = messageGeneration(msg)
        @Suppress("DEPRECATION")
        val inbound = runCatching { msg.data.getParcelable<ParcelFileDescriptor>("in") }.getOrNull()
        @Suppress("DEPRECATION")
        val outbound = runCatching { msg.data.getParcelable<ParcelFileDescriptor>("out") }.getOrNull()
        val trusted = msg.sendingUid == Process.myUid() && client != null &&
            generation != null && TOKEN.matches(generation)
        if (!trusted || claim != null || inbound == null || outbound == null) {
            runCatching { inbound?.close() }
            runCatching { outbound?.close() }
            if (trusted) acknowledge(requireNotNull(client), requireNotNull(generation), false, REJECT_START)
            return
        }
        val next = Claim(requireNotNull(generation), requireNotNull(client))
        try {
            next.client.binder.linkToDeath(next.death, 0)
            claim = next
            if (research) armResearchLimits(next)
            Thread({ runWorker(next, inbound, outbound) },
                if (research) "preview-quant-research" else "preview-full-replay").start()
        } catch (_: Exception) {
            runCatching { inbound.close() }
            runCatching { outbound.close() }
            acknowledge(next.client, next.generation, false, REJECT_START)
            claim = next
            retire(next)
        }
    }

    // The research worker has one claim per process. Poll VM+native PSS off
    // the main Looper. This is an observed ceiling, not RLIMIT_AS: ART may
    // reserve more virtual address space than the complete physical budget.
    private fun armResearchLimits(owner: Claim) {
        val wall = Runnable { retire(owner) }
        owner.researchWallLimit = wall
        main.postDelayed(wall, RESEARCH_WALL_MS)
        val check = object : Runnable {
            override fun run() {
                if (claim !== owner || owner.retiring) return
                try {
                    Thread({
                        val direct = runCatching { android.os.Debug.getPss() }.getOrDefault(0L)
                        val kib = if (direct > 0L) direct else runCatching {
                            val info = android.os.Debug.MemoryInfo()
                            android.os.Debug.getMemoryInfo(info)
                            info.totalPss.toLong()
                        }.getOrDefault(0L)
                        main.post {
                            if (claim !== owner || owner.retiring) return@post
                            if (kib <= 0L || kib > RESEARCH_MAX_PSS_KIB) retire(owner)
                            else main.postDelayed(this, RESEARCH_PSS_SAMPLE_MS)
                        }
                    }, "preview-research-memory").start()
                } catch (_: RuntimeException) { retire(owner) }
            }
        }
        owner.researchMemoryCheck = check
        main.postDelayed(check, RESEARCH_PSS_SAMPLE_MS)
    }

    private fun samplePss(msg: Message) {
        val owner = claim ?: return
        if (msg.sendingUid != Process.myUid() || messageGeneration(msg) != owner.generation ||
            msg.replyTo?.binder != owner.client.binder || owner.retiring || !owner.workerReady ||
            msg.arg1 <= 0) return
        val sequence = msg.arg1
        val now = android.os.SystemClock.elapsedRealtime()
        if (owner.samplingPss || owner.pssLastStartedMs?.let { now - it < 1500 } == true) {
            reportPss(owner, sequence, 0, PSS_RATE_LIMITED)
            return
        }
        owner.pssLastStartedMs = now
        owner.samplingPss = true
        try {
            Thread({
                // This measures only :full_replay. No PID, timestamp, or
                // client-supplied process can be exported or sampled.
                val direct = runCatching { android.os.Debug.getPss() }.getOrDefault(0L)
                val fallback = if (direct in 1L..MAX_PSS_KIB.toLong()) 0L else runCatching {
                    val info = android.os.Debug.MemoryInfo()
                    android.os.Debug.getMemoryInfo(info)
                    info.totalPss.toLong()
                }.getOrDefault(0L)
                main.post {
                    owner.samplingPss = false
                    if (claim !== owner || owner.retiring) return@post
                    when {
                        direct in 1L..MAX_PSS_KIB.toLong() ->
                            reportPss(owner, sequence, direct.toInt(), PSS_DEBUG)
                        fallback in 1L..MAX_PSS_KIB.toLong() ->
                            reportPss(owner, sequence, fallback.toInt(), PSS_MEMORY_INFO)
                        else -> reportPss(owner, sequence, 0, PSS_UNAVAILABLE)
                    }
                }
            }, "preview-replay-pss").start()
        } catch (_: RuntimeException) {
            owner.samplingPss = false
            reportPss(owner, sequence, 0, PSS_UNAVAILABLE)
        }
    }

    private fun reportPss(owner: Claim, sequence: Int, value: Int, status: Int) {
        runCatching {
            owner.client.send(Message.obtain(null, PSS_RESULT, sequence, value).apply {
                data.putString(GENERATION, owner.generation)
                data.putInt(PSS_STATUS, status)
            })
        }
    }

    private fun retire(current: Claim) {
        if (claim !== current || current.retiring) return
        current.retiring = true
        current.researchWallLimit?.let { main.removeCallbacks(it) }
        current.researchMemoryCheck?.let { main.removeCallbacks(it) }
        runCatching { current.client.binder.unlinkToDeath(current.death, 0) }
        // The client first drops its pipe endpoints. Allow an orderly EOF to
        // release the worker's authenticated store, but bound a hung runtime.
        main.postDelayed({ if (claim === current) terminateWorkerProcess() }, 750)
    }

    private fun terminateWorkerProcess() {
        if (ownsProcess) {
            Process.killProcess(Process.myPid())
        }
    }

    override fun onUnbind(intent: Intent): Boolean {
        claim?.let(::retire)
        return super.onUnbind(intent)
    }

    override fun onBind(intent: Intent): IBinder? =
        if (ownsProcess) endpoint.binder else null

    private fun runWorker(current: Claim, inbound: ParcelFileDescriptor, outbound: ParcelFileDescriptor) {
        var stage = WORKER_PAYLOAD
        var acknowledged = false
        var failure = false
        try {
            require(android.os.Build.SUPPORTED_64_BIT_ABIS.firstOrNull() == "arm64-v8a")
            val expected = assets.open("tl_runtime.sha256").bufferedReader().use { it.readText().trim() }
            require(expected.matches(Regex("[0-9a-f]{64}")))
            val payload = File(noBackupFilesDir, "engineering33/runtime-" + expected)
            require(File(payload, ".verified").readText() == expected)
            stage = WORKER_DIRECTORY
            val state = PreviewReplayDirectory.prepare(
                dataDir, noBackupFilesDir, Process.myUid(), research = research,
            ) { stage = it }
            stage = WORKER_LOAD
            System.loadLibrary("python3.14")
            if (research) System.loadLibrary("sqlite3_python")
            System.loadLibrary("tl_full_replay_jni")
            stage = WORKER_PY_CONFIG
            val home = File(payload, "python").absolutePath
            val modules = File(payload, "modules").absolutePath
            val native = if (research) {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                bootstrapResearch(home, modules, state.path, inbound.fd, outbound.fd)
            } else bootstrapFixedSynthetic(home, modules, state.path, inbound.fd, outbound.fd)
            if (native != 0) {
                stage = when (native) {
                    2 -> WORKER_PY_INIT
                    3 -> WORKER_PY_IMPORT
                    4 -> WORKER_WORKSPACE
                    else -> WORKER_PY_CONFIG
                }
                failure = true
                return
            }
            // Initialize the bridge and lock its authenticated workspace first.
            // A synthetic session still requires a separate validated open.
            current.workerReady = true
            acknowledged = acknowledge(current.client, current.generation, true)
            stage = WORKER_LOOP
            failure = runFixedSynthetic(acknowledged) != 0
        } catch (_: Exception) {
            failure = true
        } catch (_: LinkageError) {
            failure = true
            stage = WORKER_LOAD
        } finally {
            var startupFailureReported = false
            if (failure) {
                // A closed numeric vocabulary; never exception text, paths, fd
                // numbers, capabilities, tokens, or data entered by the owner.
                Log.w(if (research) "TradeLabResearch" else "TradeLabReplay",
                    if (research) "preview_research_stage=$stage" else "preview_full_replay_stage=$stage")
                if (!acknowledged) startupFailureReported =
                    acknowledge(current.client, current.generation, false, stage)
            }
            runCatching { inbound.close() }
            runCatching { outbound.close() }
            // Retire this dedicated process, never the UI process. Do not reinitialize
            // extension-bearing CPython on a second session in the same process.
            // The failure ACK is a one-way Messenger message. Let its peer
            // consume the reason before Binder death can supersede it. Reuse
            // the existing retirement timeout; no claim is released early.
            if (startupFailureReported) main.post { retire(current) }
            else terminateWorkerProcess()
        }
    }

    private external fun bootstrapFixedSynthetic(home: String, modules: String, state: String,
        inbound: Int, outbound: Int): Int
    private external fun bootstrapResearch(home: String, modules: String, state: String,
        inbound: Int, outbound: Int): Int
    private external fun runFixedSynthetic(admitted: Boolean): Int

    companion object {
        private const val RESEARCH_WALL_MS = 180_000L
        private const val RESEARCH_PSS_SAMPLE_MS = 2_000L
        private const val RESEARCH_MAX_PSS_KIB = 256L * 1024L
        internal const val START = 1
        internal const val START_ACK = 2
        internal const val STOP = 3
        internal const val SAMPLE_PSS = 4
        internal const val PSS_RESULT = 5
        internal const val PSS_STATUS = "pss_status"
        internal const val PSS_DEBUG = 1
        internal const val PSS_MEMORY_INFO = 2
        internal const val PSS_RATE_LIMITED = 3
        internal const val PSS_UNAVAILABLE = 4
        internal const val MAX_PSS_KIB = 16 * 1024 * 1024
        internal const val REJECT_START = 10
        private const val WORKER_PAYLOAD = 11
        private const val WORKER_DIRECTORY = 12
        private const val WORKER_LOAD = 13
        private const val WORKER_PY_CONFIG = 14
        private const val WORKER_PY_INIT = 15
        private const val WORKER_PY_IMPORT = 16
        private const val WORKER_WORKSPACE = 17
        private const val WORKER_LOOP = 18
        internal const val GENERATION = "generation"
        private val TOKEN = Regex("[a-f0-9-]{36}")
    }
}


// Separate process and Binder identity; there is no alternate APK or engine.
class PreviewQuantResearchService : PreviewFullReplayService() {
    override val research = true
}
