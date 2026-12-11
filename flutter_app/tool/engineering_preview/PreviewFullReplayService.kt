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
import java.io.File

/** Only generated for the separately installed Preview host. Not an isolated UID. */
class PreviewFullReplayService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var claim: Claim? = null
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { msg ->
        when (msg.what) {
            START -> { start(msg); true }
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
    }

    private fun messageGeneration(msg: Message): String? =
        runCatching { msg.data.getString(GENERATION) }.getOrNull()

    private fun acknowledge(client: Messenger, generation: String, accepted: Boolean) =
        runCatching {
            client.send(Message.obtain(null, START_ACK, if (accepted) 1 else 0, 0).apply {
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
            if (trusted) acknowledge(requireNotNull(client), requireNotNull(generation), false)
            return
        }
        val next = Claim(requireNotNull(generation), requireNotNull(client))
        try {
            next.client.binder.linkToDeath(next.death, 0)
            claim = next
            Thread({ runWorker(next, inbound, outbound) }, "preview-full-replay").start()
        } catch (_: Exception) {
            runCatching { inbound.close() }
            runCatching { outbound.close() }
            acknowledge(next.client, next.generation, false)
            claim = next
            retire(next)
        }
    }

    private fun retire(current: Claim) {
        if (claim !== current || current.retiring) return
        current.retiring = true
        runCatching { current.client.binder.unlinkToDeath(current.death, 0) }
        // The client first drops its pipe endpoints. Allow an orderly EOF to
        // release the worker's authenticated store, but bound a hung runtime.
        main.postDelayed({ if (claim === current) terminateWorkerProcess() }, 750)
    }

    private fun terminateWorkerProcess() {
        if (android.os.Build.VERSION.SDK_INT >= 28 &&
            Application.getProcessName() == packageName + ":full_replay") {
            Process.killProcess(Process.myPid())
        }
    }

    override fun onUnbind(intent: Intent): Boolean {
        claim?.let(::retire)
        return super.onUnbind(intent)
    }

    override fun onBind(intent: Intent): IBinder? =
        if (android.os.Build.VERSION.SDK_INT >= 28 &&
            Application.getProcessName() == packageName + ":full_replay") endpoint.binder
        else null

    private fun runWorker(current: Claim, inbound: ParcelFileDescriptor, outbound: ParcelFileDescriptor) {
        try {
            require(android.os.Build.SUPPORTED_64_BIT_ABIS.firstOrNull() == "arm64-v8a")
            val expected = assets.open("tl_runtime.sha256").bufferedReader().use { it.readText().trim() }
            require(expected.matches(Regex("[0-9a-f]{64}")))
            val payload = File(noBackupFilesDir, "engineering33/runtime-" + expected)
            require(File(payload, ".verified").readText() == expected)
            val state = File(noBackupFilesDir, "synthetic-full-replay-v1")
            require(state.isDirectory || state.mkdir())
            require(state.canonicalFile == state.absoluteFile)
            android.system.Os.chmod(state.absolutePath, 448)
            System.loadLibrary("python3.14")
            System.loadLibrary("tl_full_replay_jni")
            // This only acknowledges a checked native host. The Dart side
            // still performs its separate authenticated Python open handshake.
            if (!acknowledge(current.client, current.generation, true)) return
            runFixedSynthetic(File(payload, "python").absolutePath,
                File(payload, "modules").absolutePath, state.absolutePath, inbound.fd, outbound.fd)
        } catch (_: Exception) {
            // EOF is the protocol failure; do not disclose paths/details.
        } catch (_: LinkageError) {
            // EOF on unsupported build.
        } finally {
            runCatching { inbound.close() }
            runCatching { outbound.close() }
            // Retire this dedicated process, never the UI process. Do not reinitialize
            // extension-bearing CPython on a second session in the same process.
            terminateWorkerProcess()
        }
    }

    private external fun runFixedSynthetic(home: String, modules: String, state: String,
        inbound: Int, outbound: Int): Int

    companion object {
        internal const val START = 1
        internal const val START_ACK = 2
        internal const val STOP = 3
        internal const val GENERATION = "generation"
        private val TOKEN = Regex("[a-f0-9-]{36}")
    }
}
