import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;

import '../../l10n/x.dart';
import '../conversation/reply_tool.dart';
import '../models.dart';
import 'host_file_tools.dart';
import 'workspace.dart';
import 'workspace_bootstrap.dart';
import 'workspace_metadata.dart';
import 'workspace_runtime.dart';
import 'workspace_store.dart';
import 'workspace_tools.dart';

/// The workspace tools and prompt shared by both reply modes.
/// A chat without an enabled workspace binding gets neither.
class ConversationWorkspace {
  ConversationWorkspace({
    required WorkspaceStore workspace,
    required WorkspaceStack? Function() getStack,
    required bool Function(Chat) isCancelled,
    required Future<bool?> Function(Chat, WsPendingWrite) confirmWrite,
    required void Function() scheduleSave,
  })  : _workspace = workspace,
        _getStack = getStack,
        _isCancelled = isCancelled,
        _confirmWrite = confirmWrite,
        _scheduleSave = scheduleSave;

  final WorkspaceStore _workspace;
  final WorkspaceStack? Function() _getStack;
  final bool Function(Chat) _isCancelled;
  final Future<bool?> Function(Chat, WsPendingWrite) _confirmWrite;
  final void Function() _scheduleSave;

  /// Null when this chat has no workspace to work in. Null rather than empty so
  /// both call sites can ask before concatenating instead of one of them
  /// forgetting to.
  Workspace? forChat(Chat chat) {
    final id = chat.ws.workspaceId;
    return id == null ? null : _workspace.byId(id);
  }

  /// True when the tools would actually be offered, which is not the same as
  /// the switch being on. The settings row uses it to explain an inert toggle.
  bool active(Chat chat) => _workspace.toolsEnabled && forChat(chat) != null;

  Future<WsContext?> context(Chat chat, {Workspace? w}) async {
    final ws = w ?? forChat(chat);
    if (!_workspace.toolsEnabled || ws == null) return null;
    final binding = chat.ws;
    final ctx = WsContext(
      paths: await _workspace.pathsFor(ws, chat.id, cwd: binding.cwd),
      binding: binding,
      disabledTools: _wsDisabledTools(ws),
      confirmWrite: _workspace.confirmWrites
          ? (write) => _confirmWrite(chat, write)
          : null,
    );
    // a cancel that lands mid write should stop the write, not the next tool
    ctx.checkCancelled = () {
      if (_isCancelled(chat)) throw HostFileException('cancelled');
    };
    return ctx;
  }

  Set<String> _wsDisabledTools(Workspace ws) => ws.kind == WorkspaceKind.managed
      ? ws.disabledTools
      : {...ws.disabledTools, 'shell'};

  /// Local tools the workspace contributes. Empty when it contributes none, so
  /// the caller appends unconditionally.
  ///
  /// [onMeta] receives UI-only metadata separately from the text returned to
  /// the model. It can be omitted when the caller has no trace to update.
  Future<List<HTool>> tools(Chat chat,
      {void Function(WorkspaceToolMeta)? onMeta}) async {
    final ctx = await context(chat);
    if (ctx == null) return const [];
    // The first agent turn that has a workspace prepares the bundled
    // environment before the table is built. That is what lets the shell and
    // image tools appear on that turn instead of only after the user has
    // visited the settings page.
    await _getStack()?.ensureEnvironment();
    return [
      for (final name in WorkspaceTools.toolNames)
        if (ctx.allows(name) && available(name))
          HTool(name, _wsDescription(name), WorkspaceTools.schemaFor(name),
              (args) => _run(chat, ctx, name, args, onMeta),
              required: _wsRequired(name)),
    ];
  }

  /// The six file tools always can. shell and view_image need an installed Linux
  /// environment.
  bool available(String name) {
    if (!WorkspaceTools.needsEnvironment(name)) return true;
    final status = workspaceRuntimeProvider.lastStatus;
    return status != null && status.ready;
  }

  Future<String> _run(
      Chat chat,
      WsContext ctx,
      String name,
      Map<String, dynamic> args,
      void Function(WorkspaceToolMeta)? onMeta) async {
    final ws = forChat(chat);
    if (ws == null ||
        !_workspace.toolsEnabled ||
        !identical(ctx.binding, chat.ws)) {
      return toolError(
          'workspace_unavailable', 'the workspace binding is no longer active');
    }
    if (_wsDisabledTools(ws).contains(name)) {
      return toolError('tool_disabled',
          '$name is switched off or unavailable for this workspace');
    }
    if (!available(name)) {
      return toolError(
          'tool_unavailable', '$name is not available on this device');
    }

    WsResult out;
    try {
      out = await WorkspaceTools.callWithShell(
          ctx, name, args, (request) => _runShell(ws, ctx, request));
    } catch (e) {
      out = WsResult('Error: $e',
          WorkspaceToolMeta(tool: name, status: 'error', code: 'exception'));
    }
    onMeta?.call(out.meta);
    _recordUse(chat);
    return out.text;
  }

  /// Runs one command in the installed environment.
  ///
  /// The output is capped and spilled to a file past the cap, because a build
  /// that prints ten thousand lines would otherwise land in the transcript and
  /// blow the context on its own.
  Future<ShellOutcome> _runShell(
      Workspace ws, WsContext ctx, ShellRequest request) async {
    final stack = _getStack();
    final runtime = stack?.runtime();
    if (runtime == null) {
      throw HostFileException('no workspace runtime is registered');
    }
    // A direct tool call can arrive without tools() having run (a retry, or a
    // restored chat), so the same idempotent preparation is repeated here.
    await stack!.ensureEnvironment();
    final status = await runtime.status();
    if (!status.ready) {
      throw HostFileException(status.reason.isEmpty
          ? 'the Linux environment is not ready'
          : status.reason);
    }
    // resolves the guest path and refuses one that escapes, so a shell command
    // cannot be aimed at a directory the file tools would not open
    final cwd = ctx.paths.resolve(request.cwd).modelPath;
    final workspaceHost = await _workspace.shellHostRootFor(ws, ctx.paths);
    if (cwd == ctx.paths.modelRoot ||
        p.posix.isWithin(ctx.paths.modelRoot, cwd)) {
      final resolved = await ctx.paths.resolveReal(cwd);
      if (!p.equals(resolved.hostPath, workspaceHost) &&
          !p.isWithin(workspaceHost, resolved.hostPath)) {
        throw HostFileException(
            'the working directory must stay inside the workspace');
      }
    }

    final id = 'ws-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final stream = await runtime.execStream(
      CommandRequest(
        runId: id,
        command: request.command,
        rootfsDir: runtime.rootfsDir,
        tmpDir: runtime.tmpDir,
        cwd: cwd,
        timeout: request.timeout,
        env: WorkspaceTools.guestEnv,
        mounts: runtime.zoneMounts(
          workspaceHost: workspaceHost,
          chatHost: ctx.paths.chatHostRoot,
          skillsHost: ctx.paths.skillsHostRoot,
          tmpHost: ctx.paths.tmpHostRoot,
        ),
      ),
    );

    final out = StringBuffer();
    final err = StringBuffer();
    final sub = stream.output.listen((o) {
      final text = utf8.decode(o.bytes, allowMalformed: true);
      (o.isStderr ? err : out).write(text);
      if (out.length + err.length > _shellOutputCap) {
        // the cap is enforced by cancelling rather than by truncating, so the
        // model gets a real failure rather than output that stops mid line
        unawaited(runtime.cancel(id));
      }
    });

    try {
      await for (final e in stream.events) {
        if (e is CommandExited) {
          await sub.cancel();
          final spill = await _spill(ctx, id, out.toString() + err.toString());
          return ShellOutcome(
            exitCode: e.exitCode,
            duration: e.duration,
            stdout: out.toString(),
            stderr: err.toString(),
            timedOut: e.timedOut,
            cancelled: e.cancelled,
            outputFile: spill,
          );
        }
      }
    } finally {
      await sub.cancel();
    }
    // the stream closed without an exit event, which means the native side
    // refused the command rather than running it
    throw HostFileException('the command did not start');
  }

  static const int _shellOutputCap = 64 * 1024;

  /// Writes output that went past the cap into the session outputs zone, where
  /// the model can read_file it and the user can open it.
  Future<String?> _spill(WsContext ctx, String id, String text) async {
    if (text.length <= _shellOutputCap) return null;
    final file = await ctx.files.writeFile('/chat/outputs/$id.txt', text);
    return file.modelPath;
  }

  /// Records the first call that reaches tool dispatch so unbinding can ask.
  void _recordUse(Chat chat) {
    if (chat.ws.toolsUsed || !chat.ws.isBound) return;
    chat.ws.toolsUsed = true;
    chat.touch();
    _scheduleSave();
    _workspace.touchLastUsed(chat.ws.workspaceId!);
  }

  /// The `<workspace>` block for the system prompt, or null.
  Future<String?> prompt(Chat chat) async {
    final ctx = await context(chat);
    final ws = forChat(chat);
    if (ctx == null || ws == null) return null;
    return WorkspaceTools.promptFragment(ctx,
        name: ws.name, isAvailable: available);
  }

  /// One line for the chat header and the workspace picker: where the files are
  /// and how many tools are on, so a user who cannot tell why the model cannot
  /// see a file can work it out from the row.
  String summary(Chat chat) {
    final ws = forChat(chat);
    if (ws == null) return L10n.current.wsNoWorkspace;
    if (!_workspace.toolsEnabled) {
      return '${ws.name} · ${L10n.current.wsToolsOff}';
    }
    final on = WorkspaceTools.toolNames
        .where((tool) => !ws.disabledTools.contains(tool))
        .length;
    return '${ws.name} · $on/${WorkspaceTools.toolNames.length}';
  }

  // ------------------------------------------------------------- tool table

  String _wsDescription(String name) => switch (name) {
        'read_file' =>
          'Read a file from the workspace as numbered lines. Pass offset to continue a read that was cut short. Images come back as a link you can show.',
        'write_file' =>
          'Create a file or replace its whole contents. The user sees the diff before it lands. Prefer edit_file when the file already exists.',
        'edit_file' =>
          'Replace one piece of text in a file. Matching tolerates whitespace drift but old_string must be unique unless replace_all is set. Read the file first.',
        'list_dir' =>
          'List a directory in the workspace. Directories end with /, files show their size.',
        'glob' =>
          'Find files by name pattern, for example **/*.dart. Matches paths relative to the search directory.',
        'grep' =>
          'Search file contents with a regex across the workspace. An invalid regex is searched for literally.',
        'shell' =>
          'Run a non-interactive command in the bundled Alpine Linux environment (musl libc, BusyBox ash) with the managed workspace mounted at /workspace. Use apk, not apt; install a missing tool with `apk add --no-cache <package>`. BusyBox flags differ from GNU, and bash is not preinstalled.',
        'view_image' =>
          'Return an in-app preview link for a workspace image. This tool does not send the image contents to the assistant.',
        _ => '',
      };

  List<String> _wsRequired(String name) => switch (name) {
        'read_file' => const ['path'],
        'write_file' => const ['path', 'content'],
        'edit_file' => const ['path', 'old_string', 'new_string'],
        'list_dir' => const [],
        'glob' => const ['pattern'],
        'grep' => const ['pattern'],
        'shell' => const ['command'],
        'view_image' => const ['path'],
        _ => const [],
      };

  /// The tools this chat contributed locally, so the prompt's "you have N tools"
  /// line stays true without a constant to keep in step by hand. Counts only what
  /// is actually offered, which is why it consults [available] rather than the
  /// raw name list.
  int localToolCount(Chat chat) {
    final ws = forChat(chat);
    if (ws == null || !_workspace.toolsEnabled) return 0;
    final disabled = _wsDisabledTools(ws);
    return WorkspaceTools.toolNames
        .where((tool) => !disabled.contains(tool) && available(tool))
        .length;
  }
}
