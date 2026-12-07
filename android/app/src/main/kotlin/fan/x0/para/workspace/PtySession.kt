package fan.x0.para.workspace

import android.os.ParcelFileDescriptor
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit

class PtySessions(
    private val events: WorkspaceEvents,
) {
    private val sessions = ConcurrentHashMap<String, PtySession>()

    fun open(
        sessionId: String,
        nativeLibDir: File,
        rootfsDir: File,
        tmpDir: File,
        binds: List<BindMount>,
        cwd: String,
        env: Map<String, String>,
        cols: Int,
        rows: Int,
        prootArguments: List<String> = emptyList(),
        shell: String? = null,
    ): Int {
        tmpDir.mkdirs()
        ProotCommand.stageTalloc(nativeLibDir, tmpDir)
        RootfsCertificates.ensureInstalled(rootfsDir)
        val launch = ProotCommand.build(
            nativeLibDir = nativeLibDir,
            rootfsDir = rootfsDir,
            tmpDir = tmpDir,
            binds = binds,
            cwd = cwd,
            command = null,
            env = env,
            extraArgs = prootArguments,
            shell = shell,
        )
        val session = PtySession(sessionId, events) { ended -> sessions.remove(sessionId, ended) }
        sessions.put(sessionId, session)?.close()
        return try {
            session.start(launch, rows = rows, cols = cols)
        } catch (error: Throwable) {
            sessions.remove(sessionId, session)
            throw error
        }
    }

    fun write(sessionId: String, data: ByteArray) {
        sessions[sessionId]?.write(data)
    }

    fun resize(sessionId: String, cols: Int, rows: Int) {
        sessions[sessionId]?.resize(rows = rows, cols = cols)
    }

    fun close(sessionId: String) {
        sessions.remove(sessionId)?.close()
    }

    fun closeAll() {
        sessions.keys.toList().forEach { close(it) }
    }
}

class PtySession(
    private val sessionId: String,
    private val events: WorkspaceEvents,
    private val onExit: (PtySession) -> Unit,
) {
    private val lifecycle = Any()
    private var masterPfd: ParcelFileDescriptor? = null
    private var pid: Int = -1
    private var killTask: ScheduledFuture<*>? = null
    @Volatile private var closed = false

    fun start(launch: ProotLaunch, rows: Int, cols: Int): Int {
        check(!closed) { "workspace PTY was closed before launch" }
        val pidOut = IntArray(1)
        val hostEnv = launch.processEnv.map { "${it.key}=${it.value}" }.toTypedArray()
        val args = launch.argv.drop(1).toTypedArray()
        val fd = PtyJni.createSubprocess(
            launch.argv.first(),
            launch.workingDirectory.absolutePath,
            args,
            hostEnv,
            pidOut,
            rows,
            cols,
        )
        if (fd < 0) {
            throw IllegalStateException("failed to open workspace PTY")
        }
        val childPid = pidOut[0]
        val descriptor = try {
            ParcelFileDescriptor.adoptFd(fd)
        } catch (error: Throwable) {
            PtyJni.close(fd)
            stopUnstarted(childPid)
            throw error
        }
        try {
            synchronized(lifecycle) {
                check(!closed) { "workspace PTY was closed during launch" }
                Thread({ readLoop(descriptor, childPid) }, "ws-pty-$sessionId").apply {
                    isDaemon = true
                    start()
                }
                masterPfd = descriptor
                pid = childPid
            }
        } catch (error: Throwable) {
            closeMaster(descriptor)
            stopUnstarted(childPid)
            throw error
        }
        return childPid
    }

    fun write(data: ByteArray) {
        if (data.isEmpty()) return
        val descriptor = synchronized(lifecycle) { masterPfd?.fileDescriptor } ?: return
        var offset = 0
        while (offset < data.size) {
            val written = Os.write(descriptor, data, offset, data.size - offset)
            if (written <= 0) break
            offset += written
        }
    }

    fun resize(rows: Int, cols: Int) {
        synchronized(lifecycle) {
            val fd = masterPfd?.fd ?: return
            PtyJni.setPtyWindowSize(fd, rows, cols)
        }
    }

    fun close() {
        synchronized(lifecycle) {
            if (closed) return
            closed = true
            closeMaster(masterPfd)
            masterPfd = null
            if (!signalRunningChild(pid, OsConstants.SIGHUP)) return
            killTask = shutdown.schedule({
                synchronized(lifecycle) { signalRunningChild(pid, OsConstants.SIGKILL) }
            }, 500L, TimeUnit.MILLISECONDS)
        }
    }

    private fun readLoop(descriptor: ParcelFileDescriptor, childPid: Int) {
        val buffer = ByteArray(4096)
        try {
            while (!closed) {
                val read = try {
                    Os.read(descriptor.fileDescriptor, buffer, 0, buffer.size)
                } catch (_: Exception) {
                    break
                }
                if (read <= 0 || closed) break
                events.emit(
                    mapOf(
                        "type" to "pty",
                        "sessionId" to sessionId,
                        "data" to buffer.copyOf(read),
                    ),
                )
            }
        } finally {
            val exited = PtyJni.observeExit(childPid, blocking = true) == childPid
            val exitCode = synchronized(lifecycle) {
                pid = -1
                closed = true
                killTask?.cancel(false)
                killTask = null
                closeMaster(masterPfd)
                masterPfd = null
                if (exited) PtyJni.waitFor(childPid) else -1
            }
            onExit(this)
            events.emit(
                mapOf(
                    "type" to "ptyExit",
                    "sessionId" to sessionId,
                    "exitCode" to exitCode,
                ),
            )
        }
    }

    private companion object {
        val shutdown = ScheduledThreadPoolExecutor(1) { task ->
            Thread(task, "ws-pty-shutdown").apply { isDaemon = true }
        }.apply { removeOnCancelPolicy = true }

        fun closeMaster(descriptor: ParcelFileDescriptor?) {
            try {
                descriptor?.close()
            } catch (_: IOException) {
            }
        }

        fun stopUnstarted(pid: Int) {
            signalRunningChild(pid, OsConstants.SIGKILL)
            PtyJni.waitFor(pid)
        }

        /** The reader leaves the PID reserved until it can reap under the same lock as signaling. */
        fun signalRunningChild(pid: Int, signal: Int): Boolean {
            if (pid <= 0 || PtyJni.observeExit(pid, blocking = false) != 0) return false
            try {
                Os.kill(pid, signal)
            } catch (error: ErrnoException) {
                if (error.errno == OsConstants.ESRCH) return false
            }
            return true
        }
    }
}
