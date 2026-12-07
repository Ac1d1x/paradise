package fan.x0.para

import android.content.ContentUris
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import fan.x0.para.workspace.WorkspacePlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class MainActivity : FlutterActivity() {
    private var workspacePlugin: WorkspacePlugin? = null
    private var backupChannel: MethodChannel? = null
    private var backupExecutor: ExecutorService? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(OfflineHtmlPlugin())
        flutterEngine.plugins.add(AppSettingsPlugin())
        val plugin = WorkspacePlugin(applicationContext)
        workspacePlugin = plugin
        plugin.configure(flutterEngine.dartExecutor.binaryMessenger)

        val executor = Executors.newSingleThreadExecutor()
        val main = Handler(Looper.getMainLooper())
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "paradise/backup")
        backupExecutor = executor
        backupChannel = channel
        channel.setMethodCallHandler { call, result ->
            val full = when (call.method) {
                "write", "read", "exists" -> false
                "writeFull", "readFull", "existsFull" -> true
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                result.error("api", "MediaStore.Downloads needs api 29+", null)
                return@setMethodCallHandler
            }
            try {
                executor.execute {
                    try {
                        val response = when (call.method) {
                            "write", "writeFull" -> {
                                val path = call.argument<String>("path")
                                require(!path.isNullOrEmpty()) { "a backup file path is required" }
                                publish(File(path), full)
                                null
                            }
                            "read", "readFull" -> readBackup(full)
                            else -> candidates(full).isNotEmpty()
                        }
                        main.post { result.success(response) }
                    } catch (error: IllegalArgumentException) {
                        main.post { result.error("args", error.message, null) }
                    } catch (error: Exception) {
                        main.post { result.error("io", error.message, null) }
                    }
                }
            } catch (error: RejectedExecutionException) {
                result.error("io", "Backup channel is shutting down", null)
            }
        }
    }

    /** Publish a fully written pending row before cleaning up any older copy. */
    private fun publish(source: File, full: Boolean) {
        if (!source.isFile) throw IOException("the backup file is gone")
        val name = if (full) BACKUP_FULL else BACKUP_NAME
        val previousPrefix = if (full) FULL_PREVIOUS_PREFIX else PREVIOUS_PREFIX
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, "$name-stage-${UUID.randomUUID()}.zip")
            put(MediaStore.Downloads.MIME_TYPE, "application/zip")
            put(MediaStore.Downloads.RELATIVE_PATH, BACKUP_PATH)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val staged = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("could not stage the backup")
        var previous: BackupRow? = null
        try {
            contentResolver.openOutputStream(staged, "w")?.use { output ->
                source.inputStream().use { input -> input.copyTo(output) }
            } ?: throw IOException("no backup output stream")

            previous = rows().firstOrNull { it.name == name && it.path == BACKUP_PATH }
            previous?.let { rename(it.uri, "$previousPrefix${UUID.randomUUID()}.zip") }

            val publish = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.IS_PENDING, 0)
            }
            if (contentResolver.update(staged, publish, null, null) != 1 || displayName(staged) != name) {
                throw IOException("could not publish the backup under its fixed name")
            }
        } catch (error: Exception) {
            runCatching { contentResolver.delete(staged, null, null) }
            previous?.let { runCatching { rename(it.uri, name) } }
            throw error
        }

        runCatching {
            for (old in rows()) {
                if (old.path != BACKUP_PATH || old.uri == staged) continue
                if (old.name.startsWith(previousPrefix) || (!full && old.name.matches(LEGACY_ZIP))) {
                    runCatching { contentResolver.delete(old.uri, null, null) }
                }
            }
        }
    }

    private fun rename(uri: Uri, name: String) {
        val values = ContentValues().apply { put(MediaStore.Downloads.DISPLAY_NAME, name) }
        if (contentResolver.update(uri, values, null, null) != 1 || displayName(uri) != name) {
            throw IOException("could not rename backup to $name")
        }
    }

    private fun displayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) return cursor.getString(0)
        }
        return null
    }

    private data class BackupRow(val uri: Uri, val name: String, val path: String)

    /** The old Downloads root is read-only; cleanup is limited to Paradise. */
    private fun rows(): List<BackupRow> {
        val rows = mutableListOf<BackupRow>()
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val columns = arrayOf(MediaStore.Downloads._ID, MediaStore.Downloads.DISPLAY_NAME, MediaStore.Downloads.RELATIVE_PATH)
        val selection = "${MediaStore.Downloads.RELATIVE_PATH} IN (?, ?)"
        val order = "${MediaStore.Downloads._ID} DESC"
        contentResolver.query(collection, columns, selection, arrayOf(BACKUP_PATH, "Download/"), order)?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1) ?: continue
                if (name != BACKUP_NAME && name != BACKUP_JSON && name != BACKUP_FULL &&
                    !name.startsWith(PREVIOUS_PREFIX) && !name.startsWith(FULL_PREVIOUS_PREFIX) &&
                    !name.matches(LEGACY_ZIP)) continue
                rows.add(BackupRow(ContentUris.withAppendedId(collection, cursor.getLong(0)), name, cursor.getString(2) ?: ""))
            }
        }
        return rows
    }

    private fun candidates(full: Boolean): List<BackupRow> {
        val rows = rows()
        if (full) {
            val local = rows.filter { it.path == BACKUP_PATH }
            return local.filter { it.name == BACKUP_FULL } + local.filter { it.name.startsWith(FULL_PREVIOUS_PREFIX) }
        }
        return rows.filter { it.name == BACKUP_NAME && it.path == BACKUP_PATH } +
            rows.filter { it.name == BACKUP_NAME && it.path != BACKUP_PATH } +
            rows.filter { it.name.matches(LEGACY_ZIP) }.sortedByDescending { it.name } +
            rows.filter { it.path == BACKUP_PATH && it.name.startsWith(PREVIOUS_PREFIX) } +
            rows.filter { it.name == BACKUP_JSON }
    }

    /** A unique cache path lets Dart consume a read without passing bytes through the channel. */
    private fun readBackup(full: Boolean): String? {
        for (row in candidates(full)) {
            var staged: File? = null
            try {
                val input = contentResolver.openInputStream(row.uri) ?: continue
                val bytes = input.use {
                    val output = File.createTempFile("paradise-backup-read-", ".zip", cacheDir)
                    staged = output
                    output.outputStream().use { stream -> input.copyTo(stream) }
                }
                if (bytes > 0) return staged?.absolutePath
            } catch (_: Exception) {
                // An unreadable copy should not hide the next candidate.
            }
            staged?.let { runCatching { it.delete() } }
        }
        return null
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        workspacePlugin?.attachActivity(this)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        backupChannel?.setMethodCallHandler(null)
        backupChannel = null
        backupExecutor?.shutdown()
        backupExecutor = null
        workspacePlugin?.dispose()
        workspacePlugin = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    companion object {
        const val BACKUP_NAME = "paradise_autobackup.zip"
        const val BACKUP_JSON = "paradise_autobackup.json"
        const val BACKUP_FULL = "paradise_full.zip"
        const val BACKUP_PATH = "Download/Paradise/"
        const val PREVIOUS_PREFIX = "paradise_autobackup-previous-"
        const val FULL_PREVIOUS_PREFIX = "paradise_full-previous-"
        val LEGACY_ZIP = Regex("paradise_autobackup-[0-9]{8}-[0-9]{6}\\.zip")
    }
}
