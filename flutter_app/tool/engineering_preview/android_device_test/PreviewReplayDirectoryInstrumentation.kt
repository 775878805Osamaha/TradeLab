package com.example.tradelab_flutter

import android.app.Activity
import android.app.Instrumentation
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.nio.file.Files

/** Separate test APK only. Uses throwaway directories, never the real worker index. */
class PreviewReplayDirectoryInstrumentation : Instrumentation() {
    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        start()
    }

    override fun onStart() {
        val passed = ArrayList<String>()
        var gate = "scope"
        var failure: String? = null
        var fixture: File? = null
        fun checkGate(name: String, check: () -> Unit) {
            gate = name
            check()
            passed.add(name)
        }
        try {
            checkGate("scope") {
                check(Build.VERSION.SDK_INT == 33 &&
                    Build.SUPPORTED_64_BIT_ABIS.firstOrNull() == "arm64-v8a" &&
                    targetContext.packageName == "com.tradelab.engineeringpreview34.replayqa39")
            }
            gate = "fixture"
            val sandbox = Files.createTempDirectory(
                targetContext.noBackupFilesDir.canonicalFile.toPath(), "replay-policy-test-"
            ).toFile()
            fixture = sandbox
            val app = File(sandbox, "app")
            val backup = File(app, "no_backup")
            Os.mkdir(app.path, PRIVATE)
            Os.mkdir(backup.path, PRIVATE)
            val state = File(backup, "synthetic-full-replay-v1")
            val outside = File(sandbox, "outside")
            Os.mkdir(outside.path, PRIVATE)
            val uid = Process.myUid()
            var phase = 0
            fun prepare(data: File = app, root: File = backup, owner: Int = uid): File =
                PreviewReplayDirectory.prepare(data, root, owner) { phase = it }
            fun reject(expected: Int, attempt: () -> Unit) {
                phase = 0
                check(runCatching(attempt).isFailure && phase == expected)
            }
            checkGate("create0700") {
                check(prepare() == state)
                val stat = Os.lstat(state.path)
                check(stat.st_uid == uid && stat.st_mode and MODE_MASK == PRIVATE)
            }
            checkGate("descriptorIdentity") {
                val fd = Os.open(state.path,
                    OsConstants.O_RDONLY or OsConstants.O_NOFOLLOW or OsConstants.O_CLOEXEC, 0)
                try {
                    val opened = Os.fstat(fd)
                    val entry = Os.lstat(state.path)
                    check(OsConstants.S_ISDIR(opened.st_mode) && opened.st_uid == uid &&
                        opened.st_mode and MODE_MASK == PRIVATE &&
                        opened.st_dev == entry.st_dev && opened.st_ino == entry.st_ino)
                } finally {
                    Os.close(fd)
                }
                val closed = runCatching { Os.fstat(fd) }.exceptionOrNull()
                check(closed is ErrnoException && closed.errno == OsConstants.EBADF)
            }
            checkGate("rejectWrongUid") {
                reject(PreviewReplayDirectory.OWNER) { prepare(owner = uid + 1) }
            }
            checkGate("repairExistingMode") {
                Os.chmod(state.path, 493) // 0755
                check(prepare() == state && Os.lstat(state.path).st_mode and MODE_MASK == PRIVATE)
            }
            checkGate("acceptAncestorAlias") {
                val alias = File(sandbox, "system-alias-fixture")
                Os.symlink(app.path, alias.path)
                try { check(prepare(alias, File(alias, "no_backup")) == state) }
                finally { Files.delete(alias.toPath()) }
            }
            Files.delete(state.toPath())
            checkGate("rejectLeafLink") {
                val originalMode = Os.lstat(outside.path).st_mode
                Os.symlink(outside.path, state.path)
                try {
                    reject(PreviewReplayDirectory.PATH) { prepare() }
                    check(Os.lstat(outside.path).st_mode == originalMode)
                } finally { Files.delete(state.toPath()) }
            }
            checkGate("rejectBackupLink") {
                Files.delete(backup.toPath())
                Os.symlink(outside.path, backup.path)
                try { reject(PreviewReplayDirectory.PATH) { prepare() } }
                finally {
                    Files.delete(backup.toPath())
                    Os.mkdir(backup.path, PRIVATE)
                }
            }
            checkGate("rejectDeniedMkdir") {
                Os.chmod(backup.path, 320) // 0500; app UID has no directory write permission.
                try { reject(PreviewReplayDirectory.CREATE) { prepare() } }
                finally { Os.chmod(backup.path, PRIVATE) }
            }
            checkGate("recoverFromDeniedMkdir") { check(prepare() == state) }
        } catch (_: Exception) {
            failure = gate
        } finally {
            // Files.walk does not follow symbolic links.
            val cleanup = runCatching {
                fixture?.let { parent ->
                    Files.walk(parent.toPath()).use { paths ->
                        paths.sorted(Comparator.reverseOrder()).forEach { Files.delete(it) }
                    }
                }
            }
            if (cleanup.isFailure && failure == null) failure = "cleanup"
            val result = Bundle().apply {
                putString("schema", "tradelab.preview34.replay-directory-device.v1")
                putString("checks", passed.joinToString(","))
                putString("failed_stage", failure ?: "none")
                // No actual paths, UID values, inode, FD, account data or exception text.
            }
            finish(if (failure == null) Activity.RESULT_OK else Activity.RESULT_CANCELED, result)
        }
    }

    private companion object {
        const val PRIVATE = 448 // 0700
        const val MODE_MASK = 4095 // 07777
    }
}
