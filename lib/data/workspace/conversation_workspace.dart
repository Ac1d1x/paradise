import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../l10n/x.dart';
import '../conversation/reply_tool.dart';
import '../models.dart';
import 'workspace_errors.dart';
import 'workspace.dart';
import 'workspace_bootstrap.dart';
import 'workspace_exec_sessions.dart';
import 'workspace_metadata.dart';
import 'workspace_paths.dart';
import 'workspace_runtime.dart';
import 'workspace_store.dart';
import 'workspace_tools.dart';

/// The modern workspace tools and prompt shared by both reply modes.
///
/// Four tools are the whole surface: a persistent command session, its stdin,
/// transactional patches, and real image input. The old read/write/edit/list/
/// glob/grep/shell set has been retired, so there is no classic profile to keep
/// in step.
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
  final Map<String, WorkspaceExecSessions> _execSessions = {};
  final Set<String> _changingBindings = {};

  Workspace? forChat(Chat chat) {
    final id = chat.ws.workspaceId;
    return id == null ? null : _workspace.byId(id);
  }

  bool active(Chat chat) => _workspace.toolsEnabled && forChat(chat) != null;

  /// Reads one file the model named, with the same containment every workspace
  /// tool already goes through. The card tool uses this instead of ever
  /// touching a host path it was handed.
  Future<Uint8List> readBytes(Chat chat, String path) async {
    final ctx = await context(chat);
    if (ctx == null) {
      throw HostFileException('the workspace is not ready');
    }
    final resolved = await ctx.paths.resolveReal(path);
    if (resolved.zone == WorkspaceZone.outside) {
      throw HostFileException('path is outside the workspace');
    }
    final file = File(resolved.hostPath);
    final length = await file.length();
    if (length > 8 * 1024 * 1024) {
      throw HostFileException('file is larger than 8 MB');
    }
    return file.readAsBytes();
  }

  Future<WsContext?> context(Chat chat, {Workspace? w}) async {
    final ws = w ?? forChat(chat);
    if (!_workspace.toolsEnabled || ws == null) return null;
    final binding = chat.ws;
    final ctx = WsContext(
      paths: await _workspace.pathsFor(ws, chat.id, cwd: binding.cwd),
      binding: binding,
      disabledTools: _wsDisabledTools(ws),
      chatId: chat.id,
      confirmWrite: _workspace.confirmWrites
          ? (write) => _confirmWrite(chat, write)
          : null,
    );
    ctx.checkCancelled = () {
      if (_isCancelled(chat)) throw HostFileException('cancelled');
    };
    return ctx;
  }

  Set<String> _wsDisabledTools(Workspace ws) => ws.disabledTools;

  /// Local tools the workspace contributes. Empty when it contributes none, so
  /// the caller appends unconditionally.
  Future<List<HTool>> tools(
    Chat chat, {
    void Function(WorkspaceToolMeta)? onMeta,
  }) async {
    final ctx = await context(chat);
    final ws = forChat(chat);
    if (ctx == null || ws == null || _changingBindings.contains(chat.id)) {
      return const [];
    }
    return [
      for (final name in _toolNamesFor(ws))
        if (available(name) && ctx.allows(name))
          HTool.rich(
            name,
            WorkspaceTools.descriptionFor(name),
            WorkspaceTools.schemaFor(name),
            (args) async {
              final result = await _run(chat, ctx, name, args, onMeta);
              return ToolRunResult(result.text,
                  images: result.images, isError: result.isError);
            },
            required: WorkspaceTools.requiredFor(name),
          ),
    ];
  }

  /// Host-only tools always work. Command tools need a ready runtime, and only
  /// a managed workspace can be mounted writable for arbitrary guest commands.
  bool available(String name) {
    if (!WorkspaceTools.needsEnvironment(name)) return true;
    final status = workspaceRuntimeProvider.lastStatus;
    return status != null && status.ready;
  }

  Set<String> _toolNamesFor(Workspace ws, {Set<String>? disabled}) {
    final out = <String>{'apply_patch', 'view_image'};
    if (ws.kind == WorkspaceKind.managed) {
      out.addAll(const ['exec_command', 'write_stdin']);
    }
    final off = disabled ?? _wsDisabledTools(ws);
    return out.where((name) => !off.contains(name)).toSet();
  }

  Future<WsResult> _run(
    Chat chat,
    WsContext ctx,
    String name,
    Map<String, dynamic> args,
    void Function(WorkspaceToolMeta)? onMeta,
  ) async {
    final ws = forChat(chat);
    if (ws == null ||
        _changingBindings.contains(chat.id) ||
        !_workspace.toolsEnabled ||
        !identical(ctx.binding, chat.ws)) {
      return WsResult(
        toolError('workspace_unavailable',
            'the workspace binding is no longer active'),
        WorkspaceToolMeta(
            tool: name, status: 'error', code: 'workspace_unavailable'),
      );
    }
    if (_wsDisabledTools(ws).contains(name)) {
      return WsResult(
        toolError('tool_disabled',
            '$name is switched off or unavailable for this workspace'),
        WorkspaceToolMeta(tool: name, status: 'error', code: 'tool_disabled'),
      );
    }
    if (!available(name)) {
      return WsResult(
        toolError('tool_unavailable', '$name is not available on this device'),
        WorkspaceToolMeta(
            tool: name, status: 'error', code: 'tool_unavailable'),
      );
    }

    WsResult out;
    try {
      out = switch (name) {
        'exec_command' => await _runExecCommand(ws, ctx, args),
        'write_stdin' => await _runWriteStdin(ctx, args),
        _ => await WorkspaceTools.call(ctx, name, args),
      };
    } on PathResolutionException catch (error) {
      out = WsResult(
        toolError('path_error', error.message),
        WorkspaceToolMeta(tool: name, status: 'error', code: 'path_error'),
      );
    } catch (error) {
      out = WsResult(
        'Error: $error',
        WorkspaceToolMeta(tool: name, status: 'error', code: 'exception'),
        isError: true,
      );
    }
    if (out.meta.status == 'error' || out.meta.status == 'denied') {
      out = WsResult(out.text, out.meta, images: out.images, isError: true);
    }
    onMeta?.call(out.meta);
    _recordUse(chat);
    return out;
  }

  WorkspaceExecSessions _sessionsFor(WsContext ctx) {
    return _execSessions.putIfAbsent(ctx.chatId, () {
      final stack = _getStack();
      final runtime = stack?.runtime();
      if (runtime == null) {
        throw HostFileException('no workspace runtime is registered');
      }
      return WorkspaceExecSessions(
        runtime: runtime,
        outputHostDir: p.join(ctx.paths.chatHostRoot, 'outputs'),
      );
    });
  }

  Future<WsResult> _runExecCommand(
    Workspace ws,
    WsContext ctx,
    Map<String, dynamic> args,
  ) async {
    if (ws.kind != WorkspaceKind.managed) {
      return WsResult(
        toolError('tool_unavailable',
            'exec_command requires a managed workspace with a writable mount'),
        WorkspaceToolMeta(
            tool: 'exec_command', status: 'error', code: 'tool_unavailable'),
      );
    }
    final stack = _getStack();
    final runtime = stack?.runtime();
    if (runtime == null) {
      return WsResult(
        toolError(
            'tool_unavailable', 'the workspace runtime is not registered'),
        WorkspaceToolMeta(
            tool: 'exec_command', status: 'error', code: 'tool_unavailable'),
      );
    }
    final status = workspaceRuntimeProvider.lastStatus;
    if (status == null || !status.ready) {
      return WsResult(
        toolError(
          'environment_not_ready',
          status == null || status.reason.isEmpty
              ? 'the Linux environment is not ready'
              : status.reason,
        ),
        WorkspaceToolMeta(
            tool: 'exec_command',
            status: 'error',
            code: 'environment_not_ready'),
      );
    }

    final command = commandFrom(args);
    if (command.isEmpty) {
      return WsResult(
        toolError('missing_command', 'cmd is required'),
        WorkspaceToolMeta(
            tool: 'exec_command', status: 'error', code: 'missing_command'),
      );
    }
    final workdir = resolveWorkdir(ctx, args);
    final workspaceHost = await _workspace.shellHostRootFor(ws, ctx.paths);
    // Resolving through the guest layer is the boundary check: a workdir that
    // escapes the four roots never reaches proot.
    final cwd = ctx.paths.resolve(workdir).modelPath;
    if (cwd == ctx.paths.modelRoot ||
        p.posix.isWithin(ctx.paths.modelRoot, cwd)) {
      final resolved = await ctx.paths.resolveReal(cwd);
      if (!p.equals(resolved.hostPath, workspaceHost) &&
          !p.isWithin(workspaceHost, resolved.hostPath)) {
        return WsResult(
          toolError('cwd_outside_workspace',
              'the working directory must stay inside the workspace'),
          WorkspaceToolMeta(
              tool: 'exec_command',
              status: 'error',
              code: 'cwd_outside_workspace',
              path: cwd),
        );
      }
    }

    final yieldMs = integerArg(args, 'yield_time_ms', 10000, 250, 30000);
    final maxTokens =
        clampMaxOutputTokens(_optionalInt(args['max_output_tokens']));
    ctx.checkCancelled?.call();
    final manager = _sessionsFor(ctx);
    return manager.execCommand(
      command: command,
      yieldMs: yieldMs,
      maxOutputTokens: maxTokens,
      launch: (runId) => CommandRequest(
        runId: runId,
        command: command,
        rootfsDir: runtime.rootfsDir,
        tmpDir: runtime.tmpDir,
        cwd: cwd,
        // Zero is the native "no deadline" sentinel. The Dart session manager
        // owns the yield window and background lifetime.
        timeout: Duration.zero,
        env: WorkspaceTools.guestEnv,
        mounts: runtime.zoneMounts(
          workspaceHost: workspaceHost,
          chatHost: ctx.paths.chatHostRoot,
          skillsHost: ctx.paths.skillsHostRoot,
          tmpHost: ctx.paths.tmpHostRoot,
        ),
      ),
    );
  }

  Future<WsResult> _runWriteStdin(
    WsContext ctx,
    Map<String, dynamic> args,
  ) async {
    final id = textArg(args, 'session_id').trim();
    if (id.isEmpty) {
      return WsResult(
        toolError('missing_session_id', 'session_id is required'),
        WorkspaceToolMeta(
            tool: 'write_stdin', status: 'error', code: 'missing_session_id'),
      );
    }
    ctx.checkCancelled?.call();
    final manager = _sessionsFor(ctx);
    return manager.writeStdin(
      sessionId: id,
      chars: args.containsKey('chars') ? textArg(args, 'chars') : null,
      yieldMs: _optionalInt(args['yield_time_ms']),
      maxOutputTokens:
          clampMaxOutputTokens(_optionalInt(args['max_output_tokens'])),
    );
  }

  static int? _optionalInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('${value ?? ''}');

  Future<void> closeExecSessions(String chatId) async {
    final sessions = _execSessions.remove(chatId);
    await sessions?.closeAll();
  }

  Future<void> prepareWorkspaceBindingChange(String chatId) async {
    _changingBindings.add(chatId);
    await closeExecSessions(chatId);
  }

  void finishWorkspaceBindingChange(String chatId) {
    _changingBindings.remove(chatId);
  }

  Future<void> closeAllExecSessions() async {
    final sessions = _execSessions.values.toList();
    _execSessions.clear();
    await Future.wait([for (final session in sessions) session.closeAll()]);
  }

  void _recordUse(Chat chat) {
    if (chat.ws.toolsUsed || !chat.ws.isBound) return;
    chat.ws.toolsUsed = true;
    chat.touch();
    _scheduleSave();
    _workspace.touchLastUsed(chat.ws.workspaceId!);
  }

  Future<String?> prompt(Chat chat) async {
    final ctx = await context(chat);
    final ws = forChat(chat);
    if (ctx == null || ws == null) return null;
    return WorkspaceTools.promptFragment(
      name: ws.name,
      managed: ws.kind == WorkspaceKind.managed,
    );
  }

  String summary(Chat chat) {
    final ws = forChat(chat);
    if (ws == null) return L10n.current.wsNoWorkspace;
    if (!_workspace.toolsEnabled) {
      return '${ws.name}${L10n.current.listSep}${L10n.current.wsToolsOff}';
    }
    final on = _toolNamesFor(ws).where((tool) => available(tool)).length;
    final total = _toolNamesFor(ws, disabled: const {}).length;
    return '${ws.name}${L10n.current.listSep}$on/$total';
  }

  int localToolCount(Chat chat) {
    final ws = forChat(chat);
    if (ws == null || !_workspace.toolsEnabled) return 0;
    return _toolNamesFor(ws).where(available).length;
  }
}
