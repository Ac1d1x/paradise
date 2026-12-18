package fan.x0.para

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteDatabaseLockedException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Holds the foreground OS-backed writer lock on `store-writer.db` natively so
 * `MainActivity.cleanUpFlutterEngine` always releases it synchronously when the
 * Activity/FlutterEngine is torn down (for example on system Back), preventing
 * a leaked `sqflite` static connection from deadlocking the next launch.
 */
class StoreLeasePlugin(private val context: Context) : MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var ownerId = 0L

    fun configure(messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "tryAcquire" -> {
                val rawPath = call.argument<String>("path") ?: "store-writer.db"
                try {
                    val acquired = tryAcquire(rawPath)
                    result.success(acquired)
                } catch (error: Exception) {
                    result.error("lease", error.message, null)
                }
            }
            "release" -> {
                release()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun tryAcquire(rawPath: String): Boolean = synchronized(processLock) {
        val nextOwner = ++nextOwnerId
        if (processDatabase != null) {
            processOwnerId = nextOwner
            ownerId = nextOwner
            return true
        }
        val file = if (rawPath.startsWith("/")) File(rawPath) else context.getDatabasePath(rawPath)
        file.parentFile?.mkdirs()
        var opened: SQLiteDatabase? = null
        try {
            opened = SQLiteDatabase.openDatabase(
                file.absolutePath,
                null,
                SQLiteDatabase.OPEN_READWRITE or SQLiteDatabase.CREATE_IF_NECESSARY,
            )
            opened.rawQuery("PRAGMA busy_timeout = 0", null).use { }
            opened.beginTransaction()
            processDatabase = opened
            processOwnerId = nextOwner
            ownerId = nextOwner
            true
        } catch (error: SQLiteDatabaseLockedException) {
            runCatching { opened?.close() }
            false
        } catch (error: Exception) {
            runCatching { opened?.close() }
            val msg = error.message?.lowercase().orEmpty()
            if (msg.contains("locked") || msg.contains("busy")) {
                false
            } else {
                throw error
            }
        }
    }

    fun release() {
        synchronized(processLock) {
            if (ownerId == 0L || ownerId != processOwnerId) return
            val current = processDatabase ?: return
            processDatabase = null
            processOwnerId = 0L
            ownerId = 0L
            runCatching {
                if (current.inTransaction()) current.endTransaction()
            }
            runCatching { current.close() }
        }
    }

    fun dispose() {
        channel?.setMethodCallHandler(null)
        channel = null
        release()
    }

    companion object {
        const val CHANNEL = "paradise/lease"
        private val processLock = Any()
        private var processDatabase: SQLiteDatabase? = null
        private var processOwnerId = 0L
        private var nextOwnerId = 0L
    }
}
