package com.example.tradelab_flutter

import android.system.Os
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.attribute.PosixFilePermissions

private const val NAME = "synthetic-full-replay-v1"
private fun mode(p: Path, bits: String) {
    Files.setPosixFilePermissions(p, PosixFilePermissions.fromString(bits))
}

fun main() {
    val tmp = Files.createTempDirectory("replay-dir-jvm").toRealPath()
    try {
        val app = Files.createDirectory(tmp.resolve("app"))
        val root = Files.createDirectory(app.resolve("no_backup"))
        val alias = Files.createSymbolicLink(tmp.resolve("android-system-alias"), app)
        val uid = Os.lstat(app.toString()).st_uid
        val state = root.resolve(NAME)
        val research = root.resolve("quant-desk-research-v1")
        val outside = Files.createDirectory(tmp.resolve("outside"))
        val marker = Files.writeString(outside.resolve("keep"), "untouched")
        var phase = 0
        fun open(data: Path = app, backup: Path = root) =
            PreviewReplayDirectory.prepare(data.toFile(), backup.toFile(), uid) { phase = it }
        fun denied(name: String, expected: Int, block: () -> Unit) {
            phase = 0
            check(runCatching(block).isFailure && phase == expected && Os.openCount == 0) {
                "$name: unexpected result at phase $phase"
            }
            println("PASS $name phase=$phase")
        }
        val oldSpelling = alias.resolve("no_backup").resolve(NAME).toFile()
        check(oldSpelling.mkdir() && oldSpelling.isDirectory)
        check(oldSpelling.canonicalFile != oldSpelling.absoluteFile)
        check(Files.isSameFile(oldSpelling.toPath(), state))
        mode(state, "rwxr-xr-x")
        println("PASS baseline reproduced: mkdir succeeded; canonical equality rejected same inode")
        check(open(alias, alias.resolve("no_backup")).toPath() == state)
        check(Os.lstat(state.toString()).st_mode and 4095 == 448)
        println("PASS aliased trusted framework root; existing 0755 repaired to 0700")
        check(open() == state.toFile() && Os.chmodCalls == 1 && Os.openCount == 0)
        println("PASS unchanged existing private directory")
        fun openResearch() = PreviewReplayDirectory.prepare(
            alias.toFile(), alias.resolve("no_backup").toFile(), uid, research = true,
        ) { phase = it }
        check(openResearch().toPath() == research &&
            Os.lstat(research.toString()).st_mode and 4095 == 448 && !Files.isSameFile(state, research))
        println("PASS research directory is private and separate from Replay")
        Files.delete(research)
        Files.createSymbolicLink(research, outside)
        denied("research leaf symlink", PreviewReplayDirectory.PATH) { openResearch() }
        Files.delete(research)
        denied("backup outside context", PreviewReplayDirectory.PATH) { open(app, outside) }
        Files.delete(state)
        Files.move(root, app.resolve("saved"))
        Files.createSymbolicLink(root, outside)
        denied("symlink in no_backup", PreviewReplayDirectory.PATH) { open() }
        Files.delete(root)
        Files.move(app.resolve("saved"), root)
        for (target in listOf(outside, root, tmp.resolve("missing"))) {
            Files.createSymbolicLink(state, target)
            denied("state symlink", PreviewReplayDirectory.PATH) { open() }
            Files.delete(state)
        }
        Files.writeString(state, "not a directory")
        denied("existing regular file", PreviewReplayDirectory.PATH) { open() }
        Files.delete(state)
        Os.denyMkdir = true
        denied("mkdir denied", PreviewReplayDirectory.CREATE) { open() }
        Os.denyMkdir = false
        check(open() == state.toFile())
        check(Os.lstat(state.toString()).st_mode and 4095 == 448)
        println("PASS new 0700 directory")
        Os.forceOwnerAt = state.toString()
        denied("wrong leaf owner", PreviewReplayDirectory.OWNER) { open() }
        Os.forceOwnerAt = root.toString()
        denied("wrong root owner", PreviewReplayDirectory.OWNER) { open() }
        Os.forceOwnerAt = null
        mode(state, "rwxr-xr-x")
        Os.denyChmod = true
        denied("fchmod denied", PreviewReplayDirectory.PERMISSIONS) { open() }
        Os.denyChmod = false
        check(Os.lstat(state.toString()).st_mode and 4095 == 493)
        Os.replaceOnOpen = { path ->
            Files.move(Path.of(path), root.resolve("prior"))
            Files.createDirectory(Path.of(path))
        }
        denied("inode substituted before open", PreviewReplayDirectory.PATH) { open() }
        Os.replaceOnOpen = null
        check(Files.readString(marker) == "untouched" && Os.openCount == 0)
    } finally {
        Files.walk(tmp).use { all ->
            all.sorted(Comparator.reverseOrder()).forEach { Files.deleteIfExists(it) }
        }
    }
}
