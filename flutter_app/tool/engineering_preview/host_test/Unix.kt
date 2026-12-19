package android.system

import java.io.FileDescriptor
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.FileAlreadyExistsException
import java.nio.file.attribute.PosixFilePermissions

// JVM boundary fixture: real Linux metadata and directory creation; FD lifetime,
// denial, chmod and substitutions are simulated. Never shipped in the app.
class ErrnoException(val errno: Int) : IOException()
data class StructStat(val st_dev: Long, val st_ino: Long, val st_mode: Int, val st_uid: Int)
object OsConstants {
    const val O_RDONLY = 0
    const val O_NONBLOCK = 2048
    const val O_NOFOLLOW = 131072
    const val O_CLOEXEC = 524288
    const val EEXIST = 17
    const val ELOOP = 40
    const val ENOTDIR = 20
    fun S_ISDIR(mode: Int) = mode and 61440 == 16384
}

object Os {
    private val descriptors = mutableMapOf<FileDescriptor, String>()
    var denyMkdir = false
    var denyChmod = false
    var forceOwnerAt: String? = null
    var replaceOnOpen: ((String) -> Unit)? = null
    var chmodCalls = 0
    val openCount get() = descriptors.size
    fun mkdir(path: String, mode: Int) {
        check(mode == 448)
        if (denyMkdir) throw ErrnoException(13)
        try {
            Files.createDirectory(Path.of(path),
                PosixFilePermissions.asFileAttribute(PosixFilePermissions.fromString("rwx------")))
        } catch (_: FileAlreadyExistsException) { throw ErrnoException(17) }
    }
    fun lstat(path: String): StructStat {
        val info = Files.readAttributes(Path.of(path), "unix:dev,ino,mode,uid", NOFOLLOW_LINKS)
        return StructStat((info.getValue("dev") as Number).toLong(),
            (info.getValue("ino") as Number).toLong(), info.getValue("mode") as Int,
            (info.getValue("uid") as Int) + (if (path == forceOwnerAt) 1 else 0))
    }
    fun open(path: String, flags: Int, ignoredMode: Int): FileDescriptor {
        check(flags and OsConstants.O_NOFOLLOW != 0 && flags and OsConstants.O_NONBLOCK != 0 &&
            flags and OsConstants.O_CLOEXEC != 0 && ignoredMode == 0)
        replaceOnOpen?.invoke(path)
        if (Files.isSymbolicLink(Path.of(path))) throw ErrnoException(40)
        return FileDescriptor().also { descriptors[it] = path }
    }
    fun fstat(fd: FileDescriptor) = lstat(descriptors.getValue(fd))
    fun fchmod(fd: FileDescriptor, mode: Int) {
        check(mode == 448)
        ++chmodCalls
        if (denyChmod) throw ErrnoException(13)
        Files.setPosixFilePermissions(Path.of(descriptors.getValue(fd)),
            PosixFilePermissions.fromString("rwx------"))
    }
    fun close(fd: FileDescriptor) { check(descriptors.remove(fd) != null) }
}
