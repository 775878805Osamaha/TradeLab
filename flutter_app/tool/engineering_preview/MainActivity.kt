package com.example.tradelab_flutter

import android.app.Activity
import android.content.Intent
import android.system.Os
import android.os.Debug
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream

// Generated ONLY for the separately installed engineering preview.
class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var picker: MethodChannel.Result? = null
    private val channelName = "tradelab.engineering33"

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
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
                    if (picker != null) {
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
                else -> reply.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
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
