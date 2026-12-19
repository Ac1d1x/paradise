package fan.x0.para

import android.content.Context
import android.content.res.AssetManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

class RecallModelPlugin(private val context: Context) {
    private val executor = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null

    fun configure(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "paradise/recall_model").also { methodChannel ->
            methodChannel.setMethodCallHandler { call, result ->
                if (call.method == "isBundled") { result.success(BuildConfig.BUNDLE_EMBED_MODEL); return@setMethodCallHandler }
                if (call.method == "removeInstalled") {
                    executor.execute {
                        try {
                            val directory = File(context.noBackupFilesDir, "recall/models")
                            val removed = !directory.exists() || directory.deleteRecursively()
                            android.os.Handler(context.mainLooper).post { result.success(removed) }
                        } catch (error: Exception) {
                            android.os.Handler(context.mainLooper).post {
                                result.error("remove", error.message, null)
                            }
                        }
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "installBundled") { result.notImplemented(); return@setMethodCallHandler }
                val expectedHash = call.argument<String>("sha256")
                if (expectedHash.isNullOrBlank()) { result.error("args", "model hash required", null); return@setMethodCallHandler }
                executor.execute {
                    try {
                        val installed = install(expectedHash)
                        android.os.Handler(context.mainLooper).post { result.success(installed.absolutePath) }
                    } catch (error: Exception) {
                        android.os.Handler(context.mainLooper).post { result.error("install", error.message, null) }
                    }
                }
            }
        }
    }

    private fun install(expectedHash: String): File {
        val directory = File(context.noBackupFilesDir, "recall/models/$expectedHash")
        if (!directory.exists() && !directory.mkdirs()) error("Could not create model directory")
        val target = File(directory, "model.gguf")
        if (target.isFile && sha256(target) == expectedHash) return target
        val partial = File(directory, "model.gguf.part")
        val digest = MessageDigest.getInstance("SHA-256")
        context.assets.open("models/bge-small-zh-v1.5-q8_0.gguf", AssetManager.ACCESS_STREAMING).use { input ->
            FileOutputStream(partial).use { output ->
                val buffer = ByteArray(128 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                    digest.update(buffer, 0, count)
                }
                output.fd.sync()
            }
        }
        val actualHash = digest.digest().joinToString("") { "%02x".format(it) }
        if (actualHash != expectedHash || partial.length() < 1024 * 1024) {
            partial.delete()
            error("Bundled model verification failed")
        }
        if (target.exists() && !target.delete()) error("Could not replace old model")
        if (!partial.renameTo(target)) error("Could not commit installed model")
        return target
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(128 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    fun dispose() { channel?.setMethodCallHandler(null); channel = null; executor.shutdown() }
}
