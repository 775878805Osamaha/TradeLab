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
    private var claimed = false
    private val endpoint = Messenger(Handler(Looper.getMainLooper()) { msg ->
        if (msg.what != START) {
            false
        } else {
            @Suppress("DEPRECATION")
            val inbound = msg.data.getParcelable<ParcelFileDescriptor>("in")
            @Suppress("DEPRECATION")
            val outbound = msg.data.getParcelable<ParcelFileDescriptor>("out")
            val trusted = msg.sendingUid == Process.myUid() && msg.replyTo != null
            val accepted = trusted && !claimed && inbound != null && outbound != null
            val replied = trusted && runCatching {
                msg.replyTo.send(Message.obtain(null, START_ACK, if (accepted) 1 else 0, 0))
            }.isSuccess
            if (accepted && replied) {
                claimed = true
                Thread({ runWorker(inbound, outbound) }, "preview-full-replay").start()
            } else {
                runCatching { inbound?.close() }
                runCatching { outbound?.close() }
            }
            true
        }
    })

    override fun onBind(intent: Intent): IBinder? =
        if (android.os.Build.VERSION.SDK_INT >= 28 &&
            Application.getProcessName() == packageName + ":full_replay") endpoint.binder
        else null

    private fun runWorker(inbound: ParcelFileDescriptor, outbound: ParcelFileDescriptor) {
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
            Process.killProcess(Process.myPid())
        }
    }

    private external fun runFixedSynthetic(home: String, modules: String, state: String,
        inbound: Int, outbound: Int): Int

    companion object {
        internal const val START = 1
        internal const val START_ACK = 2
    }
}
