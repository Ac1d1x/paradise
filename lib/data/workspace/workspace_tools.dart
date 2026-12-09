import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../ai/content.dart';
import '../ai/media_probe.dart';
import 'apply_patch.dart';
import 'workspace_errors.dart';
import 'workspace.dart';
import 'workspace_metadata.dart';
import 'workspace_paths.dart';

/// One workspace tool call: what the model gets back, what the step row shows,
/// and any images that must accompany the text result.
class WsResult {
  const WsResult(this.text, this.meta, {this.images = const []});
  final String text;
  final WorkspaceToolMeta meta;
  final List<ImagePart> images;
}

/// Everything one tool call needs. Built once per reply by
/// `ConversationWorkspace.tools` so the path layer is not rebuilt per call.
class WsContext {
  WsContext({
    required this.paths,
    required this.binding,
    required this.disabledTools,
    this.chatId = '',
    this.confirmWrite,
  });

  final WorkspacePaths paths;
  final WorkspaceBinding binding;
  final String chatId;

  /// This workspace's own tool switches. Separate from the tool permission set
  /// on the tool page: that one says whether a call is allowed, this one says
  /// whether the tool is offered at all.
  final Set<String> disabledTools;

  /// Asked before any write lands, with the diff already computed. Null means
  /// nothing was asked and the write proceeds, which is what a background reply
  /// with no UI attached gets.
  final Future<bool?> Function(WsPendingWrite write)? confirmWrite;

  /// Set by the store for the duration of one reply.
  void Function()? checkCancelled;

  bool allows(String tool) => !disabledTools.contains(tool);

  WsResult denied(String tool, String code, String message,
          {String path = ''}) =>
      WsResult(
          toolError(code, message),
          WorkspaceToolMeta(
              tool: tool, status: 'denied', code: code, path: path));
}

/// One file in a pending multi-file write.
class WsPendingFile {
  const WsPendingFile({
    required this.modelPath,
    required this.hostPath,
    required this.diff,
    required this.added,
    required this.removed,
    required this.created,
    required this.deleted,
    required this.bytes,
    required this.strategy,
    this.movedFrom = '',
  });

  final String modelPath;
  final String hostPath;
  final String diff;
  final int added;
  final int removed;
  final bool created;
  final bool deleted;
  final int bytes;
  final String strategy;
  final String movedFrom;
}

/// A write that has been computed but not yet performed, so the confirmation
/// dialog has something to show. Holding the final bytes rather than the intent
/// is the point: the user approves the result, not the proposal.
class WsPendingWrite {
  const WsPendingWrite({
    required this.tool,
    required this.modelPath,
    required this.hostPath,
    required this.diff,
    required this.added,
    required this.removed,
    required this.created,
    required this.bytes,
    required this.strategy,
    required this.apply,
    this.files = const [],
  });

  final String tool;
  final String modelPath;
  final String hostPath;
  final String diff;
  final int added;
  final int removed;
  final bool created;
  final int bytes;
  final String strategy;
  final List<WsPendingFile> files;

  /// Performs the write transaction. Only called after the user said yes.
  final Future<void> Function() apply;

  int get fileCount => files.isEmpty ? 1 : files.length;
}

/// The modern workspace tools. The old file-search and one-shot shell tools
/// have been retired: code reads and searches through exec_command, and all
/// edits go through apply_patch so they share one review transaction.
class WorkspaceTools {
  const WorkspaceTools._();

  static const Set<String> toolNames = {
    'exec_command',
    'write_stdin',
    'apply_patch',
    'view_image',
  };

  /// Tools that only touch host files. They remain useful before Alpine has
  /// ever been installed and in linked workspaces that cannot mount a shell.
  static const Set<String> toolsWithoutEnvironment = {
    'apply_patch',
    'view_image',
  };

  static bool needsEnvironment(String tool) =>
      !toolsWithoutEnvironment.contains(tool);

  static const int maxImageBytes = 4718592; // 4.5 MiB

  static const Map<String, String> guestEnv = {
    'HOME': '/root',
    'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
    'LANG': 'C.UTF-8',
  };

  static String promptFragment(
    WsContext ctx, {
    required String name,
    required bool linuxReady,
    required bool managed,
  }) {
    final b = StringBuffer('<workspace>\n');
    b.writeln('Workspace "$name", current directory ${ctx.paths.cwd}.');
    b.writeln(
        'Mounts: /workspace, /chat, /skills (read only), /tmp. Host files outside these roots are not visible.');
    if (linuxReady) {
      b.writeln(
          'Linux: Alpine 3.23 with musl libc and BusyBox ash. Use apk, not apt; bash is not preinstalled.');
      if (!managed) {
        b.writeln(
            'This is a linked folder. Commands cannot write it and exec_command is not available.');
      }
    } else {
      b.writeln(
          'Linux is not installed. apply_patch and view_image work on host files only.');
    }
    b.writeln(
        r'Cite a produced file as [name](paradise://workspace/relative/path).');
    b.write('</workspace>');
    return b.toString();
  }

  static Future<WsResult> applyPatch(
      WsContext ctx, Map<String, dynamic> args) async {
    const tool = 'apply_patch';
    final patch = _str(args, 'patch');
    if (patch.trim().isEmpty)
      return _err(ctx, tool, 'missing_patch', 'patch is required');
    ApplyPatchPlan plan;
    try {
      plan = await prepareApplyPatch(
        paths: ctx.paths,
        patch: patch,
        cwd: ctx.paths.cwd,
        checkCancelled: ctx.checkCancelled,
      );
    } on PathResolutionException catch (error) {
      return _err(ctx, tool, 'path_error', error.message);
    } on ApplyPatchException catch (error) {
      return _err(ctx, tool, 'patch_failed', error.message);
    } on FileSystemException catch (error) {
      return _err(ctx, tool, 'patch_failed',
          'the patch could not be read: ${error.message}');
    }

    final files = [
      for (final change in plan.changes)
        WsPendingFile(
          modelPath: change.modelPath,
          hostPath: change.hostPath,
          diff: change.diff,
          added: change.added,
          removed: change.removed,
          created: change.created,
          deleted: change.deleted,
          bytes: change.bytes,
          strategy: change.strategy,
          movedFrom: change.sourceModelPath ?? '',
        ),
    ];
    final first = plan.changes.first;
    final pending = WsPendingWrite(
      tool: tool,
      modelPath: plan.changes.length == 1
          ? first.modelPath
          : '${plan.changes.length} files',
      hostPath: first.hostPath,
      diff: plan.diff,
      added: plan.added,
      removed: plan.removed,
      created: plan.created,
      bytes: plan.bytes,
      strategy: plan.strategy,
      files: files,
      apply: plan.apply,
    );
    final denied =
        await _approveWrite(ctx, pending, allowAll: ctx.binding.allowAll);
    if (denied != null) return denied;
    try {
      ctx.checkCancelled?.call();
      await pending.apply();
    } on HostFileException {
      rethrow;
    } catch (error) {
      return _err(
        ctx,
        tool,
        'write_failed',
        error is ApplyPatchException
            ? error.message
            : 'the patch could not be written: $error',
        path: pending.modelPath,
      );
    }
    return WsResult(
      toolResultText({
        'ok': true,
        'files': files.length,
        'created': files.where((f) => f.created).length,
        'deleted': files.where((f) => f.deleted).length,
        'moved': files.where((f) => f.movedFrom.isNotEmpty).length,
        'added': plan.added,
        'removed': plan.removed,
      }),
      WorkspaceToolMeta(
        tool: tool,
        path: pending.modelPath,
        files: [
          for (final change in plan.changes)
            WorkspaceToolFile(
              modelPath: change.modelPath,
              role: change.deleted
                  ? WorkspaceFileRole.deleted
                  : change.created
                      ? WorkspaceFileRole.created
                      : change.moved
                          ? WorkspaceFileRole.moved
                          : WorkspaceFileRole.modified,
            ),
        ],
        diff: plan.diff,
        added: plan.added,
        removed: plan.removed,
        created: plan.created,
        bytes: plan.bytes,
        count: files.length,
        strategy: plan.strategy,
      ),
    );
  }

  static Future<WsResult> viewImage(
      WsContext ctx, Map<String, dynamic> args) async {
    const tool = 'view_image';
    final path = _str(args, 'path');
    if (path.isEmpty)
      return _err(ctx, tool, 'missing_path', 'path is required');
    try {
      final resolved = await ctx.paths.resolveReal(path);
      final type =
          await FileSystemEntity.type(resolved.hostPath, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        return _err(
            ctx, tool, 'no_such_file', 'no such file: ${resolved.modelPath}',
            path: path);
      }
      if (type != FileSystemEntityType.file) {
        return _err(
            ctx, tool, 'not_an_image', '${resolved.modelPath} is not a file',
            path: path);
      }
      final file = File(resolved.hostPath);
      final length = await file.length();
      if (length > maxImageBytes) {
        return _err(
          ctx,
          tool,
          'image_too_large',
          '${resolved.modelPath} is ${(length / 1024 / 1024).toStringAsFixed(1)} MB; the limit is 4.5 MB',
          path: path,
        );
      }
      final bytes = await file.readAsBytes();
      final mime = _imageMime(bytes);
      if (mime == null) {
        return _err(
          ctx,
          tool,
          'not_an_image',
          '${resolved.modelPath} is not a PNG, JPEG, GIF or WebP image',
          path: path,
        );
      }
      final size = imagePixelSize(bytes);
      final link = FileLink.forPath(resolved.modelPath, ctx.paths);
      final images = [
        ImagePart(
          base64Encode(bytes),
          mime,
          pixelWidth: size?.width,
          pixelHeight: size?.height,
        ),
      ];
      return WsResult(
        toolResultText({
          'ok': true,
          'path': resolved.modelPath,
          'mime': mime,
          'bytes': bytes.length,
          if (size != null) 'width': size.width,
          if (size != null) 'height': size.height,
          if (link != null) 'link': link,
        }),
        WorkspaceToolMeta(
          tool: tool,
          path: resolved.modelPath,
          files: [WorkspaceToolFile(modelPath: resolved.modelPath)],
          bytes: bytes.length,
        ),
        images: images,
      );
    } on PathResolutionException catch (error) {
      return _err(ctx, tool, 'path_error', error.message, path: path);
    } on FileSystemException {
      return _err(
          ctx, tool, 'image_unavailable', 'the image could not be opened',
          path: path);
    }
  }

  static Future<WsResult> call(
          WsContext ctx, String tool, Map<String, dynamic> args) =>
      switch (tool) {
        'apply_patch' => applyPatch(ctx, args),
        'view_image' => viewImage(ctx, args),
        _ => Future.value(ctx.denied(
            tool, 'tool_unavailable', '$tool is not a host workspace tool')),
      };

  static Future<WsResult?> _approveWrite(
    WsContext ctx,
    WsPendingWrite write, {
    required bool allowAll,
  }) async {
    final paths = write.files.isEmpty
        ? [
            WsPendingFile(
              modelPath: write.modelPath,
              hostPath: write.hostPath,
              diff: write.diff,
              added: write.added,
              removed: write.removed,
              created: write.created,
              deleted: false,
              bytes: write.bytes,
              strategy: write.strategy,
            ),
          ]
        : write.files;
    for (final file in paths) {
      final resolved = await ctx.paths.resolveReal(file.modelPath);
      if (!WorkspacePaths.isWritableZone(resolved.zone)) {
        return ctx.denied(
          write.tool,
          'path_outside',
          '${file.modelPath} is outside every directory you can write to',
          path: file.modelPath,
        );
      }
      if (ctx.paths.isReadOnlyPath(resolved.hostPath)) {
        return ctx.denied(
          write.tool,
          'mount_readonly',
          '${file.modelPath} is read only, write somewhere else',
          path: file.modelPath,
        );
      }
    }
    final ask = ctx.confirmWrite;
    if (allowAll || ask == null) return null;
    final ok = await ask(write);
    return ok == true
        ? null
        : ctx.denied(
            write.tool,
            'write_refused',
            'the user did not approve this write, do not retry it',
            path: write.modelPath,
          );
  }

  static Map<String, dynamic> schemaFor(String tool) => switch (tool) {
        'exec_command' => {
            'type': 'object',
            'properties': {
              'cmd': {
                'type': 'string',
                'description':
                    'Shell command to run. It runs through BusyBox ash.'
              },
              'workdir': {
                'type': 'string',
                'description': 'Working directory, default /workspace.'
              },
              'tty': {
                'type': 'boolean',
                'description': 'Keep stdin open for write_stdin. Default false.'
              },
              'yield_time_ms': {
                'type': 'integer',
                'description':
                    'Wait this long for the command to exit, 250-30000 ms. Default 10000.'
              },
              'max_output_tokens': {
                'type': 'integer',
                'description':
                    'Returned output budget, default and maximum 4000 tokens.'
              },
            },
            'required': ['cmd'],
          },
        'write_stdin' => {
            'type': 'object',
            'properties': {
              'session_id': {
                'type': 'string',
                'description': 'Session id from exec_command.'
              },
              'chars': {
                'type': 'string',
                'description':
                    'Text to write to stdin. Include \\u0003 to cancel. Omit to poll output.'
              },
              'yield_time_ms': {
                'type': 'integer',
                'description':
                    'Wait 250-30000 ms after a write, or up to 60000 ms while polling.'
              },
              'max_output_tokens': {
                'type': 'integer',
                'description':
                    'Returned output budget, default and maximum 4000 tokens.'
              },
            },
            'required': ['session_id'],
          },
        'apply_patch' => {
            'type': 'object',
            'properties': {
              'patch': {
                'type': 'string',
                'description':
                    'A *** Begin Patch block with Add, Update, Move or Delete file operations.'
              },
            },
            'required': ['patch'],
          },
        'view_image' => {
            'type': 'object',
            'properties': {
              'path': {
                'type': 'string',
                'description':
                    'Image path under /workspace, /chat, /tmp or a mount.'
              },
            },
            'required': ['path'],
          },
        _ => {'type': 'object', 'properties': <String, dynamic>{}},
      };

  static String descriptionFor(String tool) => switch (tool) {
        'exec_command' =>
          'Run a command in the bundled Alpine Linux environment. Long-running commands return a session_id for write_stdin. The working directory must stay inside the workspace zones.',
        'write_stdin' =>
          'Write to a command started with tty:true, or poll new output and the exit status of any exec_command session. Send \\u0003 to stop the process.',
        'apply_patch' =>
          'Apply one or more file additions, updates, moves and deletes atomically. All changes are checked together and the user reviews one combined diff.',
        'view_image' =>
          'Open a PNG, JPEG, GIF or WebP from a workspace zone. Vision models receive the actual image; every model also receives an in-app preview link.',
        _ => '',
      };

  static List<String> requiredFor(String tool) => switch (tool) {
        'exec_command' => const ['cmd'],
        'write_stdin' => const ['session_id'],
        'apply_patch' => const ['patch'],
        'view_image' => const ['path'],
        _ => const [],
      };

  static String? _imageMime(Uint8List bytes) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return 'image/gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    return null;
  }

  static WsResult _err(
    WsContext ctx,
    String tool,
    String code,
    String message, {
    String path = '',
  }) =>
      WsResult(
          toolError(code, message),
          WorkspaceToolMeta(
              tool: tool, status: 'error', code: code, path: path));

  static String _str(Map<String, dynamic> args, String key) =>
      '${args[key] ?? ''}'.trim();
}

/// One result a tool hands back to the model.
String toolResultText(Map<String, dynamic> payload) => jsonEncode(payload);

/// The error envelope every failing workspace tool returns.
String toolError(String code, String message) =>
    jsonEncode({'type': 'tool_error', 'error': code, 'message': message});

/// Accept both the documented `cmd` and the older, now-undeclared `command`
/// spelling. Unknown approval fields from other harnesses are ignored.
String commandFrom(Map<String, dynamic> args) {
  final direct = '${args['cmd'] ?? ''}'.trim();
  if (direct.isNotEmpty) return direct;
  return '${args['command'] ?? ''}'.trim();
}

int integerArg(
    Map<String, dynamic> args, String key, int fallback, int min, int max) {
  final raw = args[key];
  final value = raw is num ? raw.toInt() : int.tryParse('$raw') ?? fallback;
  return value.clamp(min, max);
}

String textArg(Map<String, dynamic> args, String key) => '${args[key] ?? ''}';

String resolveWorkdir(WsContext ctx, Map<String, dynamic> args) {
  final raw = '${args['workdir'] ?? args['cwd'] ?? ''}'.trim();
  return raw.isEmpty
      ? ctx.paths.cwd
      : ctx.paths.resolve(raw, cwd: ctx.paths.cwd).modelPath;
}
