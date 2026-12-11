package com.example.tradelab_flutter

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.nio.charset.CodingErrorAction
import java.nio.ByteBuffer
import java.util.UUID
import java.util.concurrent.Executors

/** UI-side transport. One read and one write can be pending concurrently. */
internal class PreviewFullReplayTransport(private val context: Context,
        private val installRuntime: () -> Unit) : Closeable {
    private val main = Handler(Looper.getMainLooper())
    private val writer = Executors.newSingleThreadExecutor()
    private val reader = Executors.newSingleThreadExecutor()
    private var current: Lease? = null
    private var closed = false

    private inner class Lease(val launchReply: MethodChannel.Result) {
        val generation: String = UUID.randomUUID().toString()
        val inbound = ParcelFileDescriptor.createPipe()
        val outbound = ParcelFileDescriptor.createPipe()
        val input = ParcelFileDescriptor.AutoCloseInputStream(outbound[0]).buffered()
        val output = ParcelFileDescriptor.AutoCloseOutputStream(inbound[1])
        var attached = false
        var ready = false
        var reading = false
        var writing = false
        val timeout = Runnable { failed(this) }
        val acknowledgement = Messenger(Handler(Looper.getMainLooper()) { reply ->
            if (current !== this || reply.what != PreviewFullReplayService.START_ACK ||
                reply.sendingUid != android.os.Process.myUid() || ready) {
                false
            } else {
                if (reply.arg1 == 1) {
                    ready = true
                    main.removeCallbacks(timeout)
                    launchReply.success(generation)
                } else {
                    failed(this)
                }
                true
            }
        })
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, remote: IBinder) {
                if (current !== this@Lease) return
                try {
                    Messenger(remote).send(Message.obtain(null, PreviewFullReplayService.START).apply {
                        replyTo = acknowledgement
                        data = Bundle().apply {
                            putParcelable("in", inbound[0])
                            putParcelable("out", outbound[1])
                        }
                    })
                    inbound[0].close()
                    outbound[1].close()
                } catch (_: Exception) { failed(this@Lease) }
            }
            override fun onServiceDisconnected(name: ComponentName) { failed(this@Lease) }
            override fun onNullBinding(name: ComponentName) { failed(this@Lease) }
            override fun onBindingDied(name: ComponentName) { failed(this@Lease) }
        }

        fun closeQuietly() {
            main.removeCallbacks(timeout)
            // Close the file descriptors rather than the buffered stream. A
            // blocked read holds the buffered stream monitor.
            inbound.forEach { runCatching { it.close() } }
            outbound.forEach { runCatching { it.close() } }
            if (attached) {
                attached = false
                runCatching { context.unbindService(connection) }
            }
        }
    }

    private fun denied(reply: MethodChannel.Result) {
        reply.error("PREVIEW_FULL_REPLAY_UNAVAILABLE", null, null)
    }
    private fun failed(lease: Lease) {
        if (current !== lease) return
        current = null
        lease.closeQuietly()
        if (!lease.ready) denied(lease.launchReply)
    }

    fun handle(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "available" -> reply.success(call.arguments == null && supported())
            "launch" -> launch(call, reply)
            "receive" -> receive(call, reply)
            "send" -> send(call, reply)
            "close" -> {
                val lease = current
                if (lease != null && call.arguments == lease.generation) failed(lease)
                reply.success(null)
            }
            else -> reply.notImplemented()
        }
    }

    private fun supported(): Boolean = !closed && android.os.Build.VERSION.SDK_INT >= 28 &&
        android.os.Build.SUPPORTED_64_BIT_ABIS.firstOrNull() == "arm64-v8a" &&
        android.os.Process.is64Bit() &&
        java.io.File(context.applicationInfo.nativeLibraryDir, "libtl_full_replay_jni.so").isFile &&
        runCatching {
            @Suppress("DEPRECATION")
            val info = context.packageManager.getServiceInfo(
                ComponentName(context, PreviewFullReplayService::class.java), 0)
            !info.exported && info.processName == context.packageName + ":full_replay"
        }.getOrDefault(false)

    private fun launch(call: MethodCall, reply: MethodChannel.Result) {
        if (current != null || call.arguments != null || !supported()) return denied(reply)
        val lease = try { Lease(reply) } catch (_: Exception) { return denied(reply) }
        current = lease
        main.postDelayed(lease.timeout, 15000)
        writer.execute {
            val installed = try {
                installRuntime()
                true
            } catch (_: Exception) { false } catch (_: LinkageError) { false }
            main.post {
                if (current !== lease) return@post
                if (!installed) { failed(lease); return@post }
                lease.attached = try {
                    context.bindService(Intent(context, PreviewFullReplayService::class.java),
                        lease.connection, Context.BIND_AUTO_CREATE)
                } catch (_: Exception) { false }
                if (!lease.attached) failed(lease)
            }
        }
    }

    private fun receive(call: MethodCall, reply: MethodChannel.Result) {
        val lease = current
        if (lease == null || call.arguments != lease.generation ||
            !lease.ready || lease.reading) return denied(reply)
        lease.reading = true
        reader.execute {
            val line = try {
                val out = ByteArrayOutputStream()
                while (true) {
                    val c = lease.input.read()
                    if (c == 10) break
                    require(c >= 0 && out.size() < 32768)
                    out.write(c)
                }
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(out.toByteArray())).toString()
            } catch (_: Exception) { null }
            main.post {
                lease.reading = false
                reply.success(if (current === lease) line else null)
                if (line == null) failed(lease)
            }
        }
    }

    private fun send(call: MethodCall, reply: MethodChannel.Result) {
        val lease = current
        val args = call.arguments as? Map<*, *> ?: return denied(reply)
        val line = args["line"] as? String ?: return denied(reply)
        if (lease == null || args.keys != setOf("generation", "line") ||
            args["generation"] != lease.generation || !lease.ready || lease.writing ||
            line.length > 1023 || line.contains('\r') || line.contains('\n')) return denied(reply)
        val bytes = (line + "\n").toByteArray(Charsets.UTF_8)
        if (bytes.size > 1024) return denied(reply)
        lease.writing = true
        writer.execute {
            val success = try {
                lease.output.write(bytes)
                lease.output.flush()
                true
            } catch (_: Exception) { false }
            main.post {
                lease.writing = false
                if (success && current === lease) reply.success(null)
                else { denied(reply); failed(lease) }
            }
        }
    }

    override fun close() {
        closed = true
        current?.let { failed(it) }
        reader.shutdown()
        writer.shutdown()
    }
}
