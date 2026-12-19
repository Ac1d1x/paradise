import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../ai/tokenizer.dart';
import 'workspace_metadata.dart';
import 'workspace_runtime.dart';
import 'workspace_tools.dart';

/// Runs commands that can outlive one tool call and keeps their output bounded.
///
/// The native process never has to be killed to enforce the model-facing
/// output budget. It keeps running until it exits, the user cancels it, or the
/// reply ends and [closeAll] reaps it. Long output is spooled to
/// `/chat/outputs/<runId>.txt`; only a 50/50 middle slice is returned.
class WorkspaceExecSessions {
  WorkspaceExecSessions({
    required WorkspaceStdioRuntime runtime,
    required String outputHostDir,
    this.outputModelDir = '/chat/outputs',
    this.maxBufferBytes = 2 * 1024 * 1024,
  })  : _runtime = runtime,
        _outputHostDir = outputHostDir;

  final WorkspaceStdioRuntime _runtime;
  final String _outputHostDir;
  final String outputModelDir;
  final int maxBufferBytes;
  final Map<String, _ExecSession> _sessions = {};
  var _seq = 0;

  static const int defaultMaxOutputTokens = 4000;
  static const int hardMaxOutputTokens = 4000;

  String _newRunId() =>
      'exec-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_seq++}';

  Future<WsResult> execCommand({
    required String command,
    required CommandRequest Function(String runId) launch,
    int yieldMs = 10000,
    int? maxOutputTokens,
  }) async {
    if (command.trim().isEmpty) {
      return _error('exec_command', 'missing_command', 'cmd is required');
    }
    final runId = _newRunId();
    final hostOutput = '${_outputHostDir.replaceAll('\\', '/')}/$runId.txt';
    final modelOutput = '$outputModelDir/$runId.txt';
    final request = launch(runId);
    final session = _ExecSession(
      runId: runId,
      hostOutput: hostOutput,
      modelOutput: modelOutput,
      maxBufferBytes: maxBufferBytes,
    );
    _sessions[runId] = session;
    try {
      final streams = await _runtime.execStream(request);
      if (!_sessions.containsKey(runId)) {
        await streams.events.listen((_) {}, onError: (Object _) {}).cancel();
        await _runtime.cancel(runId);
        return _error(
            'exec_command', 'cancelled', 'Session closed during launch');
      }
      session.outputSub = streams.output.listen(
        session.addOutput,
        onError: session.fail,
        cancelOnError: false,
      );
      session.eventSub = streams.events.listen(
        session.onEvent,
        onError: session.fail,
        cancelOnError: false,
      );
    } catch (error) {
      session.fail(error);
    }

    final wait = Duration(milliseconds: yieldMs.clamp(250, 30000).toInt());
    try {
      await session.exit.future.timeout(wait);
    } on TimeoutException {
      // Still running: return what is there and hand the rest to write_stdin.
    }
    return _result(
      session,
      tool: 'exec_command',
      maxOutputTokens: clampMaxOutputTokens(maxOutputTokens),
      keepSession: true,
    );
  }

  Future<WsResult> writeStdin({
    required String sessionId,
    String? chars,
    int? yieldMs,
    int? maxOutputTokens,
  }) async {
    final session = _sessions[sessionId];
    if (session == null) {
      return _error('write_stdin', 'unknown_session',
          'no running command has session_id $sessionId');
    }
    final input = chars ?? '';
    if (input == '\x03') {
      session.cancelledByUser = true;
      await _runtime.cancel(session.runId);
      try {
        await session.exit.future.timeout(const Duration(seconds: 2));
      } catch (_) {}
      return _result(
        session,
        tool: 'write_stdin',
        maxOutputTokens: clampMaxOutputTokens(maxOutputTokens),
        keepSession: false,
      );
    }
    if (input.isNotEmpty) {
      return _error('write_stdin', 'stdin_closed',
          'model commands do not accept stdin; use the app terminal for interactive input');
    } else {
      final wait =
          Duration(milliseconds: (yieldMs ?? 5000).clamp(250, 60000).toInt());
      await session.waitForOutput(wait);
    }
    return _result(
      session,
      tool: 'write_stdin',
      maxOutputTokens: clampMaxOutputTokens(maxOutputTokens),
      keepSession: true,
    );
  }

  Future<WsResult> _result(
    _ExecSession session, {
    required String tool,
    required int maxOutputTokens,
    required bool keepSession,
  }) async {
    var text = session.takeUnreadText();
    if (session.exited != null) text += session.finishText();
    final excess =
        estimateTokens(text) > maxOutputTokens || session.droppedOutput;
    String? fullPath;
    if (excess) {
      session.keepOutputFile = true;
      await session.flush();
      fullPath = session.modelOutput;
      if (session.spoolTruncated) text = '[Disk copy capped at 8 MiB]\n$text';
      text = truncateMiddle(
        text,
        maxOutputTokens,
        fullOutput: fullPath,
      );
    }
    final exit = session.exited;
    final payload = <String, dynamic>{
      'ok': exit == null ||
          (exit.exitCode == 0 && !exit.cancelled && !session.cancelledByUser),
      'output': text,
      'truncated': excess,
      if (session.spoolTruncated) 'spool_truncated': true,
      if (fullPath != null) 'full_output': fullPath,
      if (exit == null) 'session_id': session.runId,
      if (exit == null) 'running': true,
      if (exit != null) 'exit_code': exit.exitCode,
      if (session.failure != null) 'error': session.failure,
      if (exit != null) 'timed_out': exit.timedOut,
      if (exit != null) 'cancelled': exit.cancelled || session.cancelledByUser,
      if (exit != null) 'duration_ms': exit.duration.inMilliseconds,
      'max_output_tokens': maxOutputTokens,
    };
    final done = exit != null && !session.hasUnread;
    if ((done && keepSession) || !keepSession) {
      _sessions.remove(session.runId);
      await session.dispose(keepFile: session.keepOutputFile);
    }
    final isError = exit != null &&
        (exit.exitCode != 0 || exit.cancelled || session.cancelledByUser ||
            exit.timedOut || session.failure != null);
    return WsResult(
      jsonEncode(payload),
      WorkspaceToolMeta(
        tool: tool,
        status: isError ? 'error' : 'ok',
        code: isError ? 'command_failed' : '',
        path: fullPath ?? '',
        bytes: utf8.encode(text).length,
        count: 1,
        truncated: excess,
        lines: text.isEmpty ? 0 : '\n'.allMatches(text).length + 1,
      ),
      isError: isError,
    );
  }

  bool get hasSessions => _sessions.isNotEmpty;

  /// Reaps every process belonging to this conversation.
  Future<void> closeAll() async {
    final sessions = _sessions.values.toList();
    _sessions.clear();
    await Future.wait([
      for (final session in sessions)
        () async {
          if (session.exited == null) {
            try {
              await _runtime.cancel(session.runId);
            } catch (_) {}
            try {
              await session.exit.future
                  .timeout(const Duration(milliseconds: 750));
            } catch (_) {}
          }
          await session.dispose(keepFile: session.keepOutputFile);
        }(),
    ]);
  }

  WsResult _error(String tool, String code, String message) => WsResult(
      toolError(code, message),
      WorkspaceToolMeta(tool: tool, status: 'error', code: code),
      isError: true);
}

int clampMaxOutputTokens(int? requested) {
  if (requested == null || requested <= 0) {
    return WorkspaceExecSessions.defaultMaxOutputTokens;
  }
  return requested.clamp(1, WorkspaceExecSessions.hardMaxOutputTokens);
}

/// Keeps a proportional head and tail. The estimate is the same character/CJK
/// approximation the context accounting uses; providers do not expose an exact
/// local tokenizer, and this cap is an OOM/context guard rather than billing.
String truncateMiddle(String text, int maxTokens,
    {required String fullOutput}) {
  final header = 'Full output saved to: $fullOutput\n\n';
  const marker = '\n\n... [middle of output omitted] ...\n\n';
  final fixed = estimateTokens(header) + estimateTokens(marker);
  final available = maxTokens - fixed;
  final budget = available < 2 ? maxTokens : available;
  final headBudget = budget ~/ 2;
  final tailBudget = budget - headBudget;
  final headEnd = _prefixEnd(text, headBudget);
  final tailStart = _suffixStart(text, tailBudget, headEnd);
  final head = text.substring(0, headEnd);
  final tail = text.substring(tailStart);
  return '$header$head$marker$tail';
}

int _prefixEnd(String text, int tokenBudget) {
  if (tokenBudget <= 0) return 0;
  var lo = 0;
  var hi = text.length;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    final safe = _safeBoundary(text, mid);
    if (estimateTokens(text.substring(0, safe)) <= tokenBudget) {
      lo = safe;
    } else {
      hi = safe - 1;
    }
  }
  return _safeBoundary(text, lo);
}

int _suffixStart(String text, int tokenBudget, int notBefore) {
  if (tokenBudget <= 0) return text.length;
  var lo = notBefore;
  var hi = text.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    final safe = _safeBoundary(text, mid);
    if (estimateTokens(text.substring(safe)) <= tokenBudget) {
      hi = safe;
    } else {
      lo = safe + 1;
    }
  }
  return _safeBoundary(text, lo);
}

int _safeBoundary(String text, int index) {
  if (index <= 0) return 0;
  if (index >= text.length) return text.length;
  final unit = text.codeUnitAt(index - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) {
    return index + 1 < text.length ? index + 1 : index - 1;
  }
  final next = text.codeUnitAt(index);
  if (next >= 0xDC00 && next <= 0xDFFF) return index - 1;
  return index;
}

class _ExecSession {
  _ExecSession({
    required this.runId,
    required this.hostOutput,
    required this.modelOutput,
    required this.maxBufferBytes,
  });

  final String runId;
  final String hostOutput;
  final String modelOutput;
  static const _maxSpool = 8 * 1024 * 1024;
  bool get spoolTruncated => _end > _maxSpool;
  IOSink? _sink;
  final _pending = BytesBuilder();
  Completer<void>? _waiting;

  Future<void> waitForOutput(Duration timeout) async {
    if (hasUnread || exit.isCompleted || _closed) return;
    final ready = _waiting ??= Completer<void>();
    await ready.future.timeout(timeout, onTimeout: () {});
  }

  void _wake() {
    _waiting?.complete();
    _waiting = null;
  }

  IOSink _spool() {
    final file = File(hostOutput);
    file.parent.createSync(recursive: true);
    final sink = file.openWrite();
    sink.done.catchError((Object error) {
      fail(error);
    });
    sink.add(_pending.takeBytes());
    return _sink = sink;
  }

  final int maxBufferBytes;
  final StringBuffer _decoded = StringBuffer();
  late final ByteConversionSink _decoder = const Utf8Decoder(
          allowMalformed: true)
      .startChunkedConversion(StringConversionSink.fromStringSink(_decoded));
  bool _decoderClosed = false;
  final Completer<void> exit = Completer<void>();
  final List<_Chunk> _chunks = [];
  late StreamSubscription<CommandOutput> outputSub;
  late StreamSubscription<CommandEvent> eventSub;
  CommandExited? exited;
  String? failure;
  bool keepOutputFile = false;
  bool cancelledByUser = false;
  bool droppedOutput = false;
  var _end = 0;
  var _read = 0;
  var _closed = false;

  bool get hasUnread => _end > _read;

  void addOutput(CommandOutput output) {
    if (_closed) return;
    final bytes = output.bytes;
    if (bytes.isEmpty) return;
    final remaining = _maxSpool - _end;
    if (remaining > 0) {
      final saved = bytes.length <= remaining
          ? bytes
          : Uint8List.sublistView(bytes, 0, remaining);
      if (_sink == null) {
        _pending.add(saved);
        if (_pending.length > maxBufferBytes) _spool();
      } else {
        _sink!.add(saved);
      }
    }
    _wake();
    if (bytes.length > maxBufferBytes) {
      droppedOutput = true;
      final start = bytes.length - maxBufferBytes;
      _chunks.add(_Chunk(_end + start, bytes.sublist(start)));
    } else {
      _chunks.add(_Chunk(_end, bytes));
    }
    _end += bytes.length;
    _trim();
  }

  String takeUnreadText() {
    final bytes = takeUnread();
    if (bytes.isNotEmpty && !_decoderClosed) _decoder.add(bytes);
    final text = _decoded.toString();
    _decoded.clear();
    return text;
  }

  String finishText() {
    if (!_decoderClosed) {
      _decoder.close();
      _decoderClosed = true;
    }
    final text = _decoded.toString();
    _decoded.clear();
    return text;
  }

  void _trim() {
    while (_chunks.isNotEmpty && _chunks.first.end <= _read) {
      _chunks.removeAt(0);
    }
    while (_chunks.isNotEmpty && _end - _chunks.first.start > maxBufferBytes) {
      droppedOutput = true;
      _chunks.removeAt(0);
    }
    if (_chunks.isNotEmpty && _chunks.first.start > _read) {
      // Bytes before the first retained chunk are gone from memory. The spool
      // file still has them and the result points there.
      _read = _chunks.first.start;
    }
  }

  Uint8List takeUnread() {
    if (_end <= _read) return Uint8List(0);
    final out = BytesBuilder(copy: false);
    for (final chunk in _chunks) {
      if (chunk.end <= _read) continue;
      final from = chunk.start < _read ? _read - chunk.start : 0;
      if (from < chunk.bytes.length)
        out.add(Uint8List.sublistView(chunk.bytes, from));
    }
    _read = _end;
    _trim();
    return out.takeBytes();
  }

  void onEvent(CommandEvent event) {
    if (event is CommandStarted) return;
    if (event is CommandExited) {
      exited = event;
      _wake();
      if (!exit.isCompleted) exit.complete();
    }
  }

  void fail(Object error) {
    if (exit.isCompleted) return;
    _wake();
    failure = '$error';
    exited = CommandExited(
      exitCode: -1,
      timedOut: false,
      cancelled: false,
      duration: Duration.zero,
    );
    exit.complete();
  }

  Future<void> flush() async {
    try {
      await (_sink ?? _spool()).flush();
    } catch (_) {}
  }

  Future<void> dispose({required bool keepFile}) async {
    if (_closed) return;
    _closed = true;
    _wake();
    try {
      await outputSub.cancel();
    } catch (_) {}
    try {
      await eventSub.cancel();
    } catch (_) {}
    try {
      await _sink?.close();
    } catch (_) {}
    if (!keepFile && _sink != null) {
      try {
        final file = File(hostOutput);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }
}

class _Chunk {
  const _Chunk(this.start, this.bytes);
  final int start;
  final Uint8List bytes;
  int get end => start + bytes.length;
}
