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
        private val research: Boolean = false,
        private val installRuntime: () -> Unit) : Closeable {
    private val workerType = if (research) PreviewQuantResearchService::class.java
        else PreviewFullReplayService::class.java
    private val processSuffix = if (research) ":quant_research" else ":full_replay"
    private val maxIncomingBytes = if (research) 32767 else 32768
    private val maxOutgoingBytes = if (research) 32768 else 1024
    private val main = Handler(Looper.getMainLooper())
    private val writer = Executors.newSingleThreadExecutor()
    private val reader = Executors.newSingleThreadExecutor()
    private var current: Lease? = null
    private var closed = false
    private var installing = false
    private var quarantined: Lease? = null

    private inner class Lease(val launchReply: MethodChannel.Result) {
        val generation: String = UUID.randomUUID().toString()
        val inbound = ParcelFileDescriptor.createPipe()
        val outbound = try {
            ParcelFileDescriptor.createPipe()
        } catch (e: Exception) {
            inbound.forEach { runCatching { it.close() } }
            throw e
        }
        val input = ParcelFileDescriptor.AutoCloseInputStream(outbound[0]).buffered()
        val output = ParcelFileDescriptor.AutoCloseOutputStream(inbound[1])
        var attached = false
        var ready = false
        var startup = "runtime_install"
        var retiring = false
        var pendingRead: MethodChannel.Result? = null
        var pendingWrite: MethodChannel.Result? = null
        var closeReply: MethodChannel.Result? = null
        var pendingPss: MethodChannel.Result? = null
        var pssSequence = 0
        val pssDeadline = Runnable { finishPss("timeout") }

        fun finishPss(status: String, kib: Int? = null) {
            val reply = pendingPss ?: return
            pendingPss = null
            main.removeCallbacks(pssDeadline)
            reply.success(pssResult(status, kib))
        }
        var worker: IBinder? = null
        val death = IBinder.DeathRecipient { main.post { workerDied(this) }; Unit }
        val timeout = Runnable { retire(this) }
        // Binder can already be dead while its callback is queued on this
        // same Looper. Observe liveness at the deadline before quarantining.
        val closeDeadline = Runnable {
            finishRetirement(this, confirmed = worker?.isBinderAlive == false)
        }
        val acknowledgement = Messenger(Handler(Looper.getMainLooper()) { reply ->
            if (current !== this || retiring ||
                reply.sendingUid != android.os.Process.myUid() ||
                runCatching { reply.data.getString(PreviewFullReplayService.GENERATION) }
                    .getOrNull() != generation) {
                false
            } else if (reply.what == PreviewFullReplayService.PSS_RESULT && ready &&
                pendingPss != null && reply.arg1 == pssSequence) {
                val status = runCatching { reply.data.getInt(PreviewFullReplayService.PSS_STATUS) }
                    .getOrDefault(0)
                val count = reply.arg2.takeIf { it in 1..PreviewFullReplayService.MAX_PSS_KIB }
                when {
                    status == PreviewFullReplayService.PSS_DEBUG && count != null ->
                        finishPss("debugPss", count)
                    status == PreviewFullReplayService.PSS_MEMORY_INFO && count != null ->
                        finishPss("memoryInfo", count)
                    status == PreviewFullReplayService.PSS_RATE_LIMITED && reply.arg2 == 0 ->
                        finishPss("rateLimited")
                    status == PreviewFullReplayService.PSS_UNAVAILABLE && reply.arg2 == 0 ->
                        finishPss("unavailable")
                    else -> finishPss("invalidResult")
                }
                true
            } else if (reply.what == PreviewFullReplayService.START_ACK && !ready) {
                if (reply.arg1 == 1 && reply.arg2 == 0) {
                    ready = true
                    main.removeCallbacks(timeout)
                    launchReply.success(generation)
                } else {
                    startup = when (reply.arg2) {
                        10 -> "worker_start"
                        11 -> "worker_payload"
                        12 -> "worker_directory"
                        13 -> "native_library"
                        14 -> "python_config"
                        15 -> "python_init"
                        16 -> "python_import"
                        17 -> "worker_workspace"
                        PreviewReplayDirectory.PATH -> "worker_directory_path"
                        PreviewReplayDirectory.CREATE -> "worker_directory_create"
                        PreviewReplayDirectory.OWNER -> "worker_directory_owner"
                        PreviewReplayDirectory.PERMISSIONS -> "worker_directory_permissions"
                        else -> "worker_bootstrap"
                    }
                    retire(this)
                }
                true
            } else false
        })
        val connection = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, remote: IBinder) {
                if (current !== this@Lease || retiring || worker != null) return
                try {
                    remote.linkToDeath(death, 0)
                    worker = remote
                    startup = "worker_bootstrap"
                    Messenger(remote).send(Message.obtain(null, PreviewFullReplayService.START).apply {
                        replyTo = acknowledgement
                        data = Bundle().apply {
                            putString(PreviewFullReplayService.GENERATION, generation)
                            putParcelable("in", inbound[0])
                            putParcelable("out", outbound[1])
                        }
                    })
                    inbound[0].close()
                    outbound[1].close()
                } catch (_: Exception) { retire(this@Lease) }
            }
            // Binding lifecycle callbacks do not prove that this exact remote
            // process stopped. onBindingDied can follow a package replacement
            // or a framework invalidation. Only Binder death/liveness permits
            // a second claimant to open the authenticated index.
            override fun onServiceDisconnected(name: ComponentName) { retire(this@Lease) }
            override fun onNullBinding(name: ComponentName) { retire(this@Lease) }
            override fun onBindingDied(name: ComponentName) { retire(this@Lease) }
        }

        fun dropPipes() {
            // Close the file descriptors rather than the buffered stream. A
            // blocked read holds the buffered stream monitor.
            inbound.forEach { runCatching { it.close() } }
            outbound.forEach { runCatching { it.close() } }
        }

        fun releaseDeathWatch() {
            worker?.let { runCatching { it.unlinkToDeath(death, 0) } }
            worker = null
        }

        fun unbind(keepDeathWatch: Boolean) {
            if (!keepDeathWatch) releaseDeathWatch()
            if (attached) {
                attached = false
                runCatching { context.unbindService(connection) }
            }
        }
    }

    private fun denied(reply: MethodChannel.Result, stage: String? = null) {
        reply.error(if (research) "PREVIEW_QUANT_RESEARCH_UNAVAILABLE"
            else "PREVIEW_FULL_REPLAY_UNAVAILABLE", null, stage)
    }
    private fun workerDied(lease: Lease) {
        if (quarantined === lease) {
            quarantined = null
            lease.releaseDeathWatch()
        }
        retire(lease, alreadyDead = true)
    }

    private fun retire(lease: Lease, alreadyDead: Boolean = false) {
        if (current !== lease) return
        if (lease.retiring) {
            if (alreadyDead || lease.worker?.isBinderAlive != true) {
                finishRetirement(lease, confirmed = true)
            }
            return
        }
        lease.retiring = true
        main.removeCallbacks(lease.timeout)
        val read = lease.pendingRead
        val write = lease.pendingWrite
        lease.pendingRead = null
        lease.pendingWrite = null
        lease.finishPss("retired")
        lease.dropPipes()
        read?.success(null)
        if (write != null) denied(write)
        if (!lease.ready) denied(lease.launchReply, lease.startup)
        val worker = lease.worker
        if (alreadyDead || worker == null || !worker.isBinderAlive) {
            finishRetirement(lease, confirmed = true)
            return
        }
        runCatching {
            Messenger(worker).send(Message.obtain(null, PreviewFullReplayService.STOP).apply {
                replyTo = lease.acknowledgement
                data.putString(PreviewFullReplayService.GENERATION, lease.generation)
            })
        }
        // Do not acknowledge a reusable service before death is observed.
        // Bound this method independently of the Dart close fallback.
        main.postDelayed(lease.closeDeadline, 1500)
    }

    private fun finishRetirement(lease: Lease, confirmed: Boolean) {
        if (current !== lease) return
        current = null
        if (!confirmed) quarantined = lease
        main.removeCallbacks(lease.closeDeadline)
        lease.unbind(keepDeathWatch = !confirmed)
        val reply = lease.closeReply
        lease.closeReply = null
        if (reply != null) {
            if (confirmed) reply.success(null) else denied(reply)
        }
    }

    fun handle(call: MethodCall, reply: MethodChannel.Result) {
        when (call.method) {
            "available" -> reply.success(call.arguments == null && startupGate() == null)
            "preflight" -> {
                // A fixed classification, before any payload install/bind.
                // Never return actual package names, paths or SDK properties.
                if (call.arguments != null) denied(reply)
                else reply.success(startupGate() ?: "ready")
            }
            "launch" -> launch(call, reply)
            "receive" -> receive(call, reply)
            "send" -> send(call, reply)
            "sampleWorkerPss" -> sampleWorkerPss(call, reply)
            "close" -> {
                val lease = current
                if (lease == null || call.arguments != lease.generation) {
                    // The same failed close may be retried. Never report success
                    // for a generation whose worker can still own the store.
                    val pending = liveQuarantine()
                    if (pending != null && call.arguments == pending.generation) denied(reply)
                    else reply.success(null)
                } else if (lease.closeReply != null) {
                    denied(reply)
                } else {
                    lease.closeReply = reply
                    retire(lease)
                }
            }
            else -> reply.notImplemented()
        }
    }

    private fun startupGate(): String? {
        if (closed) return "channel_closed"
        if (context.packageName != "com.tradelab.engineeringpreview34" &&
            (!research || context.packageName != "com.tradelab.integratedpreview.ctrader"))
            return "app_identity"
        if (android.os.Build.VERSION.SDK_INT < 28) return "android_api"
        if (android.os.Build.SUPPORTED_64_BIT_ABIS.firstOrNull() != "arm64-v8a" ||
            !android.os.Process.is64Bit()) return "android_abi"
        if (!java.io.File(context.applicationInfo.nativeLibraryDir,
                "libtl_full_replay_jni.so").isFile) return "packaged_jni"
        if (research && !java.io.File(context.applicationInfo.nativeLibraryDir,
                "libsqlite3_python.so").isFile) return "research_sqlite_runtime"
        val valid = runCatching {
            @Suppress("DEPRECATION")
            val info = context.packageManager.getServiceInfo(
                ComponentName(context, workerType), 0)
            !info.exported && info.enabled && info.packageName == context.packageName &&
                info.processName == context.packageName + processSuffix
        }.getOrDefault(false)
        return if (valid) null else "service_manifest"
    }

    private fun liveQuarantine(): Lease? {
        val lease = quarantined ?: return null
        if (lease.worker?.isBinderAlive == true) return lease
        quarantined = null
        lease.releaseDeathWatch()
        return null
    }

    private fun launch(call: MethodCall, reply: MethodChannel.Result) {
        if (current != null || installing || liveQuarantine() != null ||
            call.arguments != null) return denied(reply, "worker_admission")
        startupGate()?.let { return denied(reply, it) }
        val lease = try { Lease(reply) } catch (_: Exception) { return denied(reply, "worker_pipes") }
        current = lease
        main.postDelayed(lease.timeout, 15000)
        installing = true
        writer.execute {
            val installed = try {
                installRuntime()
                true
            } catch (_: Exception) { false } catch (_: LinkageError) { false }
            main.post {
                installing = false
                if (current !== lease || lease.retiring) return@post
                if (!installed) { retire(lease); return@post }
                lease.startup = "service_bind"
                lease.attached = try {
                    context.bindService(Intent(context, workerType),
                        lease.connection, Context.BIND_AUTO_CREATE)
                } catch (_: Exception) { false }
                if (!lease.attached) retire(lease)
            }
        }
    }

    private fun pssResult(status: String, kib: Int? = null): Map<String, Any> =
        if (kib == null) mapOf("status" to status) else mapOf("status" to status, "kib" to kib)

    private fun sampleWorkerPss(call: MethodCall, reply: MethodChannel.Result) {
        val lease = current
        val worker = lease?.worker
        if (lease == null || worker == null || call.arguments != lease.generation || !lease.ready ||
            lease.retiring || lease.pssSequence == Int.MAX_VALUE) {
            reply.success(pssResult("retired"))
            return
        }
        if (lease.pendingPss != null) {
            reply.success(pssResult("rateLimited"))
            return
        }
        lease.pendingPss = reply
        val sequence = ++lease.pssSequence
        main.postDelayed(lease.pssDeadline, 1500)
        runCatching {
            Messenger(worker).send(Message.obtain(null, PreviewFullReplayService.SAMPLE_PSS, sequence, 0).apply {
                replyTo = lease.acknowledgement
                data.putString(PreviewFullReplayService.GENERATION, lease.generation)
            })
        }.onFailure { lease.finishPss("unavailable") }
    }

    private fun receive(call: MethodCall, reply: MethodChannel.Result) {
        val lease = current
        if (lease == null || call.arguments != lease.generation ||
            !lease.ready || lease.retiring || lease.pendingRead != null) return denied(reply)
        lease.pendingRead = reply
        reader.execute {
            val line = try {
                val out = ByteArrayOutputStream()
                while (true) {
                    val c = lease.input.read()
                    if (c == 10) break
                    require(c >= 0 && out.size() < maxIncomingBytes)
                    out.write(c)
                }
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(out.toByteArray())).toString()
            } catch (_: Exception) { null }
            main.post {
                if (current !== lease || lease.retiring || lease.pendingRead !== reply) return@post
                lease.pendingRead = null
                reply.success(line)
                if (line == null) retire(lease)
            }
        }
    }

    private fun send(call: MethodCall, reply: MethodChannel.Result) {
        val lease = current
        val args = call.arguments as? Map<*, *> ?: return denied(reply)
        val line = args["line"] as? String ?: return denied(reply)
        if (lease == null || args.keys != setOf("generation", "line") ||
            args["generation"] != lease.generation || !lease.ready || lease.retiring || lease.pendingWrite != null ||
            line.length >= maxOutgoingBytes || line.contains('\r') || line.contains('\n')) return denied(reply)
        val bytes = (line + "\n").toByteArray(Charsets.UTF_8)
        if (bytes.size > maxOutgoingBytes) return denied(reply)
        lease.pendingWrite = reply
        writer.execute {
            val success = try {
                lease.output.write(bytes)
                lease.output.flush()
                true
            } catch (_: Exception) { false }
            main.post {
                if (current !== lease || lease.retiring || lease.pendingWrite !== reply) return@post
                lease.pendingWrite = null
                if (success) reply.success(null)
                else { denied(reply); retire(lease) }
            }
        }
    }

    override fun close() {
        closed = true
        current?.let { retire(it) }
        reader.shutdown()
        writer.shutdown()
    }
}
