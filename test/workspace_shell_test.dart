import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/workspace/android_proot_runtime.dart';
import 'package:paradise/data/workspace/environment_installer.dart';
import 'package:paradise/data/workspace/workspace.dart';
import 'package:paradise/data/workspace/workspace_bootstrap.dart';
import 'package:paradise/data/workspace/workspace_channel.dart';
import 'package:paradise/data/workspace/workspace_exec_sessions.dart';
import 'package:paradise/data/workspace/workspace_runtime.dart';
import 'package:paradise/data/workspace/workspace_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_paths.dart';

// The command-session half of the modern workspace: a process that outlives one
// tool call, its stdin, its bounded output, and the dispatch from the tool table.

const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  late Directory tmp;
  late Store st;
  late WsContext ctx;
  late Chat chat;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await useTempDocsDir('ws_shell');
    st = await Store.load();
    chat = st.createChat('A', 'p');
    final w = await st.workspace.create(name: 'notes');
    chat.ws = WorkspaceBinding(workspaceId: w.id);
    st.workspace.setToolsEnabled(true);
    ctx = (await st.wsContext(chat))!;
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Map<String, dynamic> jsonOf(String text) =>
      jsonDecode(text) as Map<String, dynamic>;

  String addFile(String path, String content) =>
      '*** Begin Patch\n*** Add File: $path\n'
      '${content.split('\n').map((line) => '+$line').join('\n')}\n'
      '*** End Patch';

  group('the schema', () {
    test('exec_command declares cmd and bounds its output and yield', () {
      final s = WorkspaceTools.schemaFor('exec_command');
      expect(s['required'], ['cmd']);
      expect(
          s['properties'].keys,
          containsAll(
              ['cmd', 'workdir', 'yield_time_ms', 'max_output_tokens']));
    });

    test('only the command pair needs an installed environment', () {
      expect(WorkspaceTools.toolsWithoutEnvironment,
          {'apply_patch', 'view_image'});
      expect(WorkspaceTools.needsEnvironment('exec_command'), isTrue);
      expect(WorkspaceTools.needsEnvironment('write_stdin'), isTrue);
      expect(WorkspaceTools.needsEnvironment('apply_patch'), isFalse);
      expect(WorkspaceTools.needsEnvironment('view_image'), isFalse);
    });
  });

  group('the session manager', () {
    late _FakeStdio runtime;
    late WorkspaceExecSessions manager;

    setUp(() async {
      runtime = _FakeStdio();
      manager = WorkspaceExecSessions(
        runtime: runtime,
        outputHostDir: p.join(tmp.path, 'outputs'),
      );
    });

    tearDown(() => manager.closeAll());

    test('a running command returns a session id, then write_stdin closes it',
        () async {
      final first = jsonOf((await manager.execCommand(
        command: 'echo hello',
        yieldMs: 250,
        launch: (runId) => runtime.request(runId, command: 'echo hello'),
      ))
          .text);
      expect(first['ok'], isTrue);
      expect(first['running'], isTrue);
      expect(first['session_id'], isA<String>());
      expect(manager.hasSessions, isTrue);

      runtime.output.add(CommandOutput(
          Uint8List.fromList(utf8.encode('hello\n')),
          isStderr: false));
      runtime.events.add(const CommandExited(
        exitCode: 0,
        timedOut: false,
        cancelled: false,
        duration: Duration(milliseconds: 30),
      ));

      final done = jsonOf((await manager.writeStdin(
        sessionId: first['session_id'] as String,
        yieldMs: 250,
      ))
          .text);
      expect(done['output'], 'hello\n');
      expect(done['running'], isNull);
      expect(done['exit_code'], 0);
      expect(done['duration_ms'], 30);
      expect(manager.hasSessions, isFalse);
    });

    test('UTF-8 output remains intact across polling boundaries', () async {
      final first = jsonOf((await manager.execCommand(
        command: 'echo',
        yieldMs: 250,
        launch: (runId) => runtime.request(runId, command: 'echo'),
      ))
          .text);
      final sessionId = first['session_id'] as String;
      final bytes = utf8.encode('中');
      runtime.output.add(CommandOutput(Uint8List.fromList(bytes.sublist(0, 2)),
          isStderr: false));
      final firstPoll = jsonOf((await manager.writeStdin(
        sessionId: sessionId,
        yieldMs: 250,
      ))
          .text);
      expect(firstPoll['output'], isEmpty);

      runtime.output.add(
          CommandOutput(Uint8List.fromList(bytes.sublist(2)), isStderr: false));
      runtime.events.add(const CommandExited(
        exitCode: 0,
        timedOut: false,
        cancelled: false,
        duration: Duration(milliseconds: 1),
      ));
      final done = jsonOf((await manager.writeStdin(
        sessionId: sessionId,
        yieldMs: 250,
      ))
          .text);
      expect(done['output'], '中');
    });

    test('control-c cancels the native run instead of writing a byte',
        () async {
      final first = jsonOf((await manager.execCommand(
        command: 'sleep 99',
        yieldMs: 250,
        launch: (runId) => runtime.request(runId, command: 'sleep 99'),
      ))
          .text);
      final result = jsonOf((await manager.writeStdin(
        sessionId: first['session_id'] as String,
        chars: '\x03',
      ))
          .text);
      expect(runtime.cancelled, contains(first['session_id']));
      expect(result['cancelled'], isTrue);
      expect(runtime.writes, isEmpty);
    });

    test('command spools stop at the disk limit', () async {
      final first = jsonOf((await manager.execCommand(
        command: 'yes',
        yieldMs: 250,
        maxOutputTokens: 200,
        launch: (runId) => runtime.request(runId, command: 'yes'),
      ))
          .text);
      runtime.output.add(CommandOutput(
          Uint8List.fromList(Uint8List(9 * 1024 * 1024)),
          isStderr: false));
      runtime.events.add(const CommandExited(
        exitCode: 0,
        timedOut: false,
        cancelled: false,
        duration: Duration(milliseconds: 10),
      ));
      final result = jsonOf((await manager.writeStdin(
        sessionId: first['session_id'] as String,
        yieldMs: 250,
        maxOutputTokens: 200,
      ))
          .text);
      expect(result['truncated'], isTrue);
      expect(result['spool_truncated'], isTrue);
      expect(
          await File(p.join(
                  tmp.path, 'outputs', p.basename(result['full_output'])))
              .length(),
          8 * 1024 * 1024);
      final spool = result['full_output'] as String;
      expect(spool, startsWith('/chat/outputs/'));
      expect(
          await File(p.join(tmp.path, 'outputs', p.basename(spool))).exists(),
          isTrue);
    });

    test('a long output keeps a head and tail and points at the spool file',
        () async {
      final first = jsonOf((await manager.execCommand(
        command: 'yes',
        yieldMs: 250,
        maxOutputTokens: 200,
        launch: (runId) => runtime.request(runId, command: 'yes'),
      ))
          .text);
      runtime.output.add(CommandOutput(
          Uint8List.fromList(
              utf8.encode('line one\n${'x' * 4000}\nline end\n')),
          isStderr: false));
      runtime.events.add(const CommandExited(
        exitCode: 0,
        timedOut: false,
        cancelled: false,
        duration: Duration(milliseconds: 10),
      ));
      final result = jsonOf((await manager.writeStdin(
        sessionId: first['session_id'] as String,
        yieldMs: 250,
        maxOutputTokens: 200,
      ))
          .text);
      expect(result['truncated'], isTrue);
      expect(result['output'], contains('middle of output omitted'));
      final spool = result['full_output'] as String;
      expect(spool, startsWith('/chat/outputs/'));
      expect(
          await File(p.join(tmp.path, 'outputs', p.basename(spool))).exists(),
          isTrue);
    });

    test('closing the conversation reaps a live process', () async {
      final first = jsonOf((await manager.execCommand(
        command: 'sleep 99',
        yieldMs: 250,
        launch: (runId) => runtime.request(runId, command: 'sleep 99'),
      ))
          .text);
      await manager.closeAll();
      expect(runtime.cancelled, contains(first['session_id']));
      expect(manager.hasSessions, isFalse);
    });
  });

  group('the store dispatch', () {
    late _RecordingChannel channel;
    late EnvironmentDirs dirs;

    setUp(() async {
      channel = _RecordingChannel();
      final environment = await WorkspaceEnvironment.create(channel);
      dirs = environment.dirs;
      await dirs.ensure();
      final guestShell = File(p.join(dirs.rootfs, 'bin', 'sh'));
      await guestShell.parent.create(recursive: true);
      await guestShell.writeAsString('test shell marker');
      await File(EnvironmentDirs.versionMarker(dirs.rootfs))
          .writeAsString('alpine 3.23.8 arm64 v3.23');
      final installer = EnvironmentInstaller(channel: channel, dirs: dirs);
      st.workspaceStack =
          WorkspaceStack(channel: channel, installer: installer, dirs: dirs);
      workspaceRuntimeProvider
          .debugSetStatus(await st.workspaceStack!.runtime().status());
      addTearDown(installer.dispose);
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
    });

    test('patches and commands share all four roots and the bound cwd',
        () async {
      final tools = {
        for (final tool in await st.wsTools(chat)) tool.name: tool
      };

      final write = await tools['apply_patch']!
          .run({'patch': addFile('/workspace/input.txt', 'from patch tool')});
      expect(jsonOf(write)['ok'], isTrue);
      final skillWrite = await tools['apply_patch']!.run({
        'patch': addFile('/skills/example.txt', 'not allowed'),
      });
      expect(jsonOf(skillWrite)['error'], 'patch_failed');
      final tmpWrite = await tools['apply_patch']!
          .run({'patch': addFile('/tmp/input.txt', 'from tmp')});
      expect(jsonOf(tmpWrite)['ok'], isTrue);

      final workspaceRoot =
          await Directory(ctx.paths.workspaceHostRoot).resolveSymbolicLinks();
      channel.onExec = (request) async {
        expect(request.cwd, '/workspace');
        expect(request.rootfsDir, dirs.rootfs);
        expect(request.mounts, [
          Mount(host: workspaceRoot, guest: '/workspace'),
          Mount(host: ctx.paths.chatHostRoot, guest: '/chat'),
          Mount(host: ctx.paths.skillsHostRoot, guest: '/skills'),
          Mount(host: ctx.paths.tmpHostRoot, guest: '/tmp'),
        ]);
        final roots = {
          for (final mount in request.mounts) mount.guest: mount.host!
        };
        expect(
            (await File(p.join(roots['/workspace']!, 'input.txt'))
                    .readAsString())
                .trim(),
            'from patch tool');
        expect(
            (await File(p.join(roots['/tmp']!, 'input.txt')).readAsString())
                .trim(),
            'from tmp');
        final spill = File(p.join(roots['/chat']!, 'outputs', 'spill.txt'));
        await spill.parent.create(recursive: true);
        await spill.writeAsString('from fake spill');
      };

      final result = jsonOf(
          (await tools['exec_command']!.run({'cmd': 'printf hello'}))
              .toString());
      expect(result['ok'], isTrue);
      expect(result['exit_code'], 0);
      expect(result['output'], 'fake output\n');
    });

    test('exec creates the supplied zone directories before dispatch',
        () async {
      final runtime = st.workspaceStack!.runtime();
      final root = p.join(tmp.path, 'missing-zones');
      final mounts = runtime.zoneMounts(
        workspaceHost: p.join(root, 'workspace'),
        chatHost: p.join(root, 'chat'),
        skillsHost: p.join(root, 'skills'),
        tmpHost: p.join(root, 'tmp'),
      );
      expect(Directory(root).existsSync(), isFalse);

      final streams = await runtime.execStream(CommandRequest(
        runId: 'test-zones',
        command: 'true',
        rootfsDir: dirs.rootfs,
        tmpDir: dirs.tmp,
        mounts: mounts,
      ));
      expect(await streams.events.single, isA<CommandExited>());
      expect(channel.requests.single.mounts, mounts);
    });

    test('an unmapped working directory never reaches exec', () async {
      final exec = (await st.wsTools(chat))
          .singleWhere((tool) => tool.name == 'exec_command');
      final result =
          await exec.run({'cmd': 'printf hello', 'workdir': '/unmapped'});
      expect(jsonOf(result)['error'], 'path_error');
      expect(channel.requests, isEmpty);
    });

    test('a tool switched off after the table was built never reaches exec',
        () async {
      final exec = (await st.wsTools(chat))
          .singleWhere((tool) => tool.name == 'exec_command');
      final workspace = st.wsFor(chat)!;
      st.workspace.update(workspace.copyWith(disabledTools: {'exec_command'}));
      final result = await exec.run({'cmd': 'printf hello'});
      expect(jsonOf(result)['error'], 'tool_disabled');
      expect(channel.requests, isEmpty);
    });

    test('view_image returns real bytes plus an encoded in-app link', () async {
      final image =
          File(p.join(ctx.paths.workspaceHostRoot, 'sample image.png'));
      await image.writeAsBytes(base64Decode(_png));
      final viewImage = (await st.wsTools(chat))
          .singleWhere((tool) => tool.name == 'view_image');

      final result = await viewImage.runResult({'path': 'sample image.png'});
      final json = jsonOf(result.text);
      expect(json['ok'], isTrue);
      expect(json['path'], '/workspace/sample image.png');
      expect(json['link'], 'paradise://workspace/sample%20image.png');
      expect(json['mime'], 'image/png');
      expect(result.images, hasLength(1));
      expect(result.images.single.mime, 'image/png');
      expect(result.images.single.data, isNotEmpty);
      expect(channel.requests, isEmpty);
    });

    test('view_image refuses unknown paths and files that are not images',
        () async {
      await File(p.join(ctx.paths.workspaceHostRoot, 'notes.txt'))
          .writeAsString('sample');
      final viewImage = (await st.wsTools(chat))
          .singleWhere((tool) => tool.name == 'view_image');

      for (final (path, error) in [
        ('notes.txt', 'not_an_image'),
        ('missing.png', 'no_such_file'),
        ('/unmapped/image.png', 'path_error'),
      ]) {
        expect(jsonOf(await viewImage.run({'path': path}))['error'], error);
      }
      expect(channel.requests, isEmpty);
    });
  });

  group('the guest environment', () {
    test('a command gets a PATH and a locale, not the host environment', () {
      expect(WorkspaceTools.guestEnv['PATH'], contains('/usr/bin'));
      expect(WorkspaceTools.guestEnv['LANG'], 'C.UTF-8');
      expect(WorkspaceTools.guestEnv['HOME'], '/root');
    });
  });
}

class _FakeStdio extends WorkspaceStdioRuntime {
  final requests = <CommandRequest>[];
  final writes = <String>[];
  final cancelled = <String>[];
  var events = StreamController<CommandEvent>();
  var output = StreamController<CommandOutput>();

  CommandRequest request(String runId, {required String command}) =>
      CommandRequest(
        runId: runId,
        command: command,
        rootfsDir: '/rootfs',
        tmpDir: '/tmp',
        timeout: Duration.zero,
      );

  @override
  Future<RuntimeStatus> status() async =>
      const RuntimeStatus(ready: true, engine: 'proot');

  @override
  bool get supportsPty => false;

  @override
  bool get supportsSystemTerminal => false;

  @override
  Future<PtySession?> openPty({
    required String sessionId,
    required List<Mount> mounts,
    required String cwd,
    required Map<String, String> env,
    int cols = 80,
    int rows = 24,
    List<String> prootArguments = const [],
    String? shell,
  }) async =>
      null;

  @override
  Future<void> revealInFileManager(String hostPath) async {}

  @override
  Future<void> dispose() async {}

  @override
  Stream<CommandEvent> run(CommandRequest request) => const Stream.empty();

  @override
  Future<({Stream<CommandEvent> events, Stream<CommandOutput> output})>
      execStream(CommandRequest request) async {
    requests.add(request);
    events = StreamController<CommandEvent>();
    output = StreamController<CommandOutput>();
    return (events: events.stream, output: output.stream);
  }

  @override
  Future<bool> cancel(String runId) async {
    cancelled.add(runId);
    if (!events.isClosed) {
      events.add(const CommandExited(
        exitCode: -1,
        timedOut: false,
        cancelled: true,
        duration: Duration.zero,
      ));
    }
    return true;
  }

  @override
  Future<void> writeStdin(String runId, Uint8List data) async {
    writes.add(utf8.decode(data));
  }
}

class _RecordingChannel extends WorkspaceChannel {
  final requests = <CommandRequest>[];
  Future<void> Function(CommandRequest request)? onExec;

  @override
  Future<RuntimeStatus> probe() async =>
      const RuntimeStatus(ready: true, engine: 'proot', abi: 'arm64-v8a');

  @override
  ({Stream<CommandEvent> events, Stream<CommandOutput> output}) exec(
      CommandRequest request) {
    for (final mount in request.mounts) {
      expect(Directory(mount.host!).existsSync(), isTrue,
          reason: '${mount.guest} must exist before exec');
    }
    requests.add(request);
    return (
      events: _exitAfter(request),
      output: Stream<CommandOutput>.value(CommandOutput(
          Uint8List.fromList(utf8.encode('fake output\n')),
          isStderr: false)),
    );
  }

  Stream<CommandEvent> _exitAfter(CommandRequest request) async* {
    await onExec?.call(request);
    yield const CommandExited(
        exitCode: 0,
        timedOut: false,
        cancelled: false,
        duration: Duration.zero);
  }
}
