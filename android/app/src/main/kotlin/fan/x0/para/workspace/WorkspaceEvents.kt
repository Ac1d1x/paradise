package fan.x0.para.workspace

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.util.ArrayDeque

/**
 * Broadcast sink for `app.workspace/events`. Events are always posted to the
 * main looper. Until a listener attaches, payloads are queued so a late
 * Dart subscription does not drop the first extract/exec chunks.
 */
class WorkspaceEvents : EventChannel.StreamHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var sink: EventChannel.EventSink? = null
    private val pending = ArrayDeque<Map<String, Any?>>()
    private var pendingBytes = 0
    private var drainPosted = false
    private val maxPending = 512
    private val maxPendingBytes = 4 * 1024 * 1024
    private val drainBatch = 64

    private fun droppable(event: Map<String, Any?>): Boolean =
        event["type"] in setOf("stdout", "stderr", "extract") ||
            (event["type"] == "pty" && event["truncated"] != true)

    private fun eventBytes(event: Map<String, Any?>): Int =
        when (val data = event["data"]) {
            is ByteArray -> data.size
            is List<*> -> data.size
            else -> 128
        }

    private fun removeEvent(event: Map<String, Any?>) {
        if (pending.remove(event)) pendingBytes -= eventBytes(event)
    }

    private fun addTruncated(event: Map<String, Any?>) {
        val runId = event["runId"] as? String
        val sessionId = event["sessionId"] as? String
        val marker = when {
            !runId.isNullOrEmpty() -> mapOf("type" to "truncated", "runId" to runId)
            !sessionId.isNullOrEmpty() -> mapOf(
                "type" to "pty",
                "sessionId" to sessionId,
                "data" to "[workspace output truncated]".toByteArray(),
                "truncated" to true,
            )
            else -> return
        }
        val alreadyMarked = pending.any {
            if (runId != null) it["type"] == "truncated" && it["runId"] == runId
            else it["sessionId"] == sessionId && it["data"] is ByteArray &&
                (it["data"] as ByteArray).contentEquals("[workspace output truncated]".toByteArray())
        }
        if (!alreadyMarked && pending.size < maxPending &&
            pendingBytes + eventBytes(marker) <= maxPendingBytes) {
            pending.addLast(marker)
            pendingBytes += eventBytes(marker)
        }
    }

    private fun queue(event: Map<String, Any?>) {
        if (event["type"] == "extract") {
            val previous = pending.lastOrNull { it["type"] == "extract" }
            if (previous != null) removeEvent(previous)
        }
        val bytes = eventBytes(event)
        while (pending.size >= maxPending || pendingBytes + bytes > maxPendingBytes) {
            val disposable = pending.firstOrNull(::droppable)
            if (disposable != null) {
                removeEvent(disposable)
                addTruncated(disposable)
                continue
            }
            if (droppable(event)) {
                addTruncated(event)
                return
            }
            val replaceable = pending.firstOrNull { it["type"] != "exit" }
                ?: pending.firstOrNull()
                ?: return
            removeEvent(replaceable)
        }
        pending.addLast(event)
        pendingBytes += bytes
    }

    private fun scheduleDrain() {
        if (drainPosted || sink == null) return
        drainPosted = true
        mainHandler.post(::drain)
    }

    private fun drain() {
        val batch = mutableListOf<Map<String, Any?>>()
        val currentSink: EventChannel.EventSink?
        synchronized(lock) {
            currentSink = sink
            if (currentSink == null) {
                drainPosted = false
                return
            }
            repeat(drainBatch) {
                val event = pending.pollFirst() ?: return@repeat
                pendingBytes -= eventBytes(event)
                batch.add(event)
            }
        }
        val activeSink = currentSink ?: return
        batch.forEach(activeSink::success)
        synchronized(lock) {
            if (pending.isEmpty()) drainPosted = false else mainHandler.post(::drain)
        }
    }

    fun emit(event: Map<String, Any?>) {
        synchronized(lock) {
            queue(event)
            scheduleDrain()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        synchronized(lock) {
            sink = events
            scheduleDrain()
        }
    }

    override fun onCancel(arguments: Any?) {
        synchronized(lock) {
            sink = null
        }
    }
}
