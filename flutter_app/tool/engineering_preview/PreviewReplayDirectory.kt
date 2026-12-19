package com.example.tradelab_flutter

import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructStat
import java.io.File

/** Trust the Android framework's dataDir, not a spelling such as /data/user/0.
 * Resolve aliases above the application root, never for no_backup or its Replay leaf.
 */
internal object PreviewReplayDirectory {
    const val PATH = 19
    const val CREATE = 20
    const val OWNER = 21
    const val PERMISSIONS = 22
    private const val OWNER_ONLY = 448 // 0700
    private const val MODE_MASK = 4095 // 07777, including special mode bits
    private const val WRITE_BY_OTHERS = 2 // 0002
    private const val NAME = "synthetic-full-replay-v1"
    private const val RESEARCH_NAME = "quant-desk-research-v1"

    private fun directory(stat: StructStat): StructStat {
        require(OsConstants.S_ISDIR(stat.st_mode)) // lstat does not follow the leaf
        return stat
    }

    private fun sameDirectory(first: StructStat, second: StructStat): Boolean =
        OsConstants.S_ISDIR(second.st_mode) &&
            first.st_dev == second.st_dev && first.st_ino == second.st_ino

    fun prepare(dataDirectory: File, noBackupDirectory: File, uid: Int,
        phase: (Int) -> Unit): File =
        prepare(dataDirectory, noBackupDirectory, uid, research = false, phase = phase)

    fun prepare(dataDirectory: File, noBackupDirectory: File, uid: Int,
        research: Boolean, phase: (Int) -> Unit): File {
        phase(PATH)
        val app = dataDirectory.canonicalFile
        val root = File(app, "no_backup")
        require(noBackupDirectory.name == root.name &&
            noBackupDirectory.parentFile?.canonicalFile == app)
        val appStat = directory(Os.lstat(app.path))
        val rootStat = directory(Os.lstat(root.path))
        phase(OWNER)
        require(appStat.st_uid == uid && rootStat.st_uid == uid)
        phase(PERMISSIONS)
        require(appStat.st_mode and WRITE_BY_OTHERS == 0 &&
            rootStat.st_mode and WRITE_BY_OTHERS == 0)

        val state = File(root, if (research) RESEARCH_NAME else NAME)
        phase(CREATE)
        try {
            Os.mkdir(state.path, OWNER_ONLY)
        } catch (error: ErrnoException) {
            if (error.errno != OsConstants.EEXIST) throw error
        }

        phase(PATH)
        val leaf = directory(Os.lstat(state.path))
        require(sameDirectory(rootStat, Os.lstat(root.path)))
        phase(OWNER)
        require(leaf.st_uid == uid)

        phase(PERMISSIONS)
        // Android's public OsConstants does not expose O_DIRECTORY.
        // O_NOFOLLOW rejects link swaps, O_NONBLOCK avoids a substituted FIFO,
        // and fstat must confirm the same directory before any permission change.
        val fd = try {
            Os.open(state.path, OsConstants.O_RDONLY or OsConstants.O_NONBLOCK or
                OsConstants.O_NOFOLLOW or OsConstants.O_CLOEXEC, 0)
        } catch (error: ErrnoException) {
            if (error.errno == OsConstants.ELOOP || error.errno == OsConstants.ENOTDIR) phase(PATH)
            throw error
        }
        try {
            phase(PATH)
            val opened = Os.fstat(fd)
            require(sameDirectory(leaf, opened))
            phase(OWNER)
            require(opened.st_uid == uid)
            phase(PERMISSIONS)
            if (opened.st_mode and MODE_MASK != OWNER_ONLY) Os.fchmod(fd, OWNER_ONLY)
            val secured = Os.fstat(fd)
            require(secured.st_mode and MODE_MASK == OWNER_ONLY)
            phase(OWNER)
            require(secured.st_uid == uid)
            phase(PATH)
            require(sameDirectory(appStat, Os.lstat(app.path)) &&
                sameDirectory(rootStat, Os.lstat(root.path)) &&
                sameDirectory(secured, Os.lstat(state.path)))
            return state
        } finally {
            Os.close(fd)
        }
    }
}
