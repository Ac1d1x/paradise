import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/workspace/android_proot_runtime.dart';
import 'package:paradise/data/workspace/environment_installer.dart';
import 'package:paradise/data/workspace/workspace.dart';
import 'package:paradise/data/workspace/workspace_bootstrap.dart';
import 'package:paradise/data/workspace/workspace_channel.dart';
import 'package:paradise/data/workspace/workspace_runtime.dart';
import 'package:paradise/data/workspace/workspace_tools.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_paths.dart';

// The shell tool. No environment runs here: the runner is injected, so what is
// under test is what the tool does with the outcome, which is where the logic
// that can be wrong actually is.

void main() {
  late Directory tmp;
  late Store st;
  late WsContext ctx;
  late Chat chat;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await useTempDocsDir('ws_shell');
    st = await Store.load();
    final c = st.createChat('A', 'p');
    chat = c;
    final w = await st.workspace.create(name: 'notes');
    c.ws = WorkspaceBinding(workspaceId: w.id);
    st.workspace.setToolsEnabled(true);
    ctx = (await st.wsContext(c))!;
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  /// Runs the tool against a fixed outcome, so nothing here needs an
  /// environment.
  Future<WsResult> call(Map<String, dynamic> args, ShellOutcome outcome) =>
      WorkspaceTools.shell(ctx, args, (_) async => outcome);

  Map<String, dynamic> jsonOf(WsResult r) => jsonDecode(r.text) as Map<String, dynamic>;

  group('the schema', () {
    test('shell declares a command and bounds its timeout', () {
      final s = WorkspaceTools.schemaFor('shell');
      expect(s.keys, containsAll(['command', 'cwd', 'timeout_seconds']));
    });

    test('shell is the only tool that needs an environment besides view_image', () {
      for (final t in WorkspaceTools.toolsWithoutEnvironment) {
        expect(WorkspaceTools.needsEnvironment(t), isFalse, reason: t);
      }
      expect(WorkspaceTools.needsEnvironment('shell'), isTrue);
      expect(WorkspaceTools.needsEnvironment('view_image'), isTrue);
    });
  });

  group('the outcome', () {
    test('a successful command reports its exit code and duration', () async {
      final r = await call({'command': 'ls'}, const ShellOutcome(exitCode: 0, duration: Duration(milliseconds: 120)));
      final j = jsonOf(r);
      expect(j['exit_code'], 0);
      expect(j['duration_ms'], 120);
      expect(r.meta.status, 'ok');
    });

    test('a failed command is an error and still returns its output', () async {
      final r = await call({'command': 'false'}, const ShellOutcome(exitCode: 1, duration: Duration(milliseconds: 5), stderr: 'boom'));
      final j = jsonOf(r);
      expect(j['exit_code'], 1);
      expect(j['stderr'], 'boom');
      expect(r.meta.status, 'error');
    });

    test('a timeout is reported as a timeout, not as an exit code', () async {
      final r = await call({'command': 'sleep 999'}, const ShellOutcome(exitCode: -1, duration: Duration(hours: 1), timedOut: true));
      final j = jsonOf(r);
      expect(j['timed_out'], isTrue);
      expect(j['exit_code'], -1);
    });

    test('a cancel is reported as a cancel', () async {
      final r = await call({'command': 'sleep 999'}, const ShellOutcome(exitCode: -1, duration: Duration(seconds: 2), cancelled: true));
      expect(jsonOf(r)['cancelled'], isTrue);
    });

    test('an empty command is refused before anything runs', () async {
      final r = await call({'command': '   '}, const ShellOutcome(exitCode: 0, duration: Duration.zero));
      expect(jsonOf(r)['error'], 'missing_command');
    });

    test('the timeout is clamped into a range the device will honour', () async {
      final seen = <Duration>[];
      await WorkspaceTools.shell(ctx, {'command': 'x', 'timeout_seconds': 999999}, (r) async {
        seen.add(r.timeout);
        return const ShellOutcome(exitCode: 0, duration: Duration.zero);
      });
      expect(seen.single.inSeconds, 3600);

      seen.clear();
      await WorkspaceTools.shell(ctx, {'command': 'x', 'timeout_seconds': 0}, (r) async {
        seen.add(r.timeout);
        return const ShellOutcome(exitCode: 0, duration: Duration.zero);
      });
      expect(seen.single.inSeconds, 1);
    });
  });

  group('changed files', () {
    test('a command that wrote a file reports it in model vocabulary', () async {
      File? seen;
      final r = await WorkspaceTools.shell(ctx, {'command': 'build'}, (req) async {
        seen = File('${ctx.paths.workspaceHostRoot}/out.txt');
        await seen!.writeAsString('built');
        return const ShellOutcome(exitCode: 0, duration: Duration(milliseconds: 30));
      });
      final j = jsonOf(r);
      expect(j['changed_files'], ['/workspace/out.txt']);
      expect(r.meta.count, 1);
      expect(r.meta.files.single.modelPath, '/workspace/out.txt');
    });

    test('a command that wrote nothing reports nothing rather than an empty list', () async {
      final r = await WorkspaceTools.shell(ctx, {'command': 'true'}, (_) async => const ShellOutcome(exitCode: 0, duration: Duration.zero));
      expect(jsonOf(r).containsKey('changed_files'), isFalse);
      expect(r.meta.count, 0);
    });

    test('a hidden file is not reported, because every build has one', () async {
      await WorkspaceTools.shell(ctx, {'command': 'build'}, (_) async {
        await Directory('${ctx.paths.workspaceHostRoot}/.git').create();
        await File('${ctx.paths.workspaceHostRoot}/.git/config').writeAsString('x');
        await File('${ctx.paths.workspaceHostRoot}/src.txt').writeAsString('x');
        return const ShellOutcome(exitCode: 0, duration: Duration.zero);
      });
      final r = await WorkspaceTools.shell(ctx, {'command': 'again'}, (_) async => const ShellOutcome(exitCode: 0, duration: Duration.zero));
      // the second run changed nothing, which is the point: the first run's
      // hidden files must not show up as fresh changes on it
      expect(jsonOf(r).containsKey('changed_files'), isFalse);
    });
  });

  group('output length', () {
    test('a long output keeps its tail, because that is where the error is', () async {
      final long = List.generate(2000, (i) => 'line $i').join('\n');
      final r = await call({'command': 'log'}, ShellOutcome(exitCode: 0, duration: Duration.zero, stdout: long));
      final out = jsonOf(r)['stdout'] as String;
      expect(out.length, lessThan(long.length));
      expect(out, contains('characters earlier'));
      expect(out.trimRight(), endsWith('line 1999'));
    });

    test('a short output is passed through whole', () async {
      final r = await call({'command': 'echo hi'}, const ShellOutcome(exitCode: 0, duration: Duration.zero, stdout: 'hi\n'));
      expect(jsonOf(r)['stdout'], 'hi\n');
    });
  });

  group('the prompt fragment', () {
    test('shell is not advertised while no environment is installed', () async {
      final prompt = await st.wsPrompt(chat);
      expect(prompt, isNotNull);
      expect(prompt, isNot(contains('shell')));
    });

    test('shell is advertised once an environment is ready', () async {
      workspaceRuntimeProvider.debugSetStatus(const RuntimeStatus(ready: true, engine: 'proot'));
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
      final prompt = await st.wsPrompt(chat);
      expect(prompt, contains('shell'));
      expect(prompt, contains('Linux environment'));
      expect(prompt, contains('Alpine Linux'));
      expect(prompt, contains('apk add --no-cache'));
      expect(prompt, contains('BusyBox'));
    });

    test('the citation syntax is in the fragment either way', () async {
      final prompt = await st.wsPrompt(chat);
      expect(prompt, contains('paradise://workspace/'));
      expect(prompt, contains('percent encoded'));
    });
  });

  group('the table', () {
    test('shell is withheld while no environment is installed', () async {
      expect((await st.wsTools(chat)).map((t) => t.name), isNot(contains('shell')));
    });

    test('shell and image preview declare required arguments once ready', () async {
      workspaceRuntimeProvider.debugSetStatus(const RuntimeStatus(ready: true, engine: 'proot'));
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
      final tools = {for (final tool in await st.wsTools(chat)) tool.name: tool};
      expect(tools.keys, unorderedEquals(WorkspaceTools.toolNames));
      expect(tools['shell']!.spec.parameters['required'], ['command']);
      expect(tools['shell']!.description, contains('/workspace'));
      expect(tools['shell']!.description, contains('Alpine Linux'));
      expect(tools['shell']!.description, contains('apk add --no-cache'));
      expect(tools['shell']!.description, contains('not apt'));
      expect(tools['view_image']!.spec.parameters['required'], ['path']);
      expect(tools['view_image']!.description, contains('preview link'));
    });

    test('the local tool count matches what is actually offered', () async {
      workspaceRuntimeProvider.debugSetStatus(const RuntimeStatus(ready: true, engine: 'proot'));
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
      expect(st.wsLocalToolCount(chat), (await st.wsTools(chat)).length);
    });

    test('a switched off tool is still not offered with an environment present', () async {
      workspaceRuntimeProvider.debugSetStatus(const RuntimeStatus(ready: true, engine: 'proot'));
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
      st.workspace.byId(chat.ws.workspaceId)!.disabledTools.add('shell');
      expect((await st.wsTools(chat)).map((t) => t.name), isNot(contains('shell')));
    });

    test('a linked workspace does not get a writable shell mount', () async {
      workspaceRuntimeProvider.debugSetStatus(const RuntimeStatus(ready: true, engine: 'proot'));
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
      final linkedDir = await Directory(p.join(tmp.path, 'linked')).create();
      final linked = await st.workspace.create(name: 'linked', kind: WorkspaceKind.linked, hostPath: linkedDir.path);
      chat.ws = WorkspaceBinding(workspaceId: linked.id);

      final names = (await st.wsTools(chat)).map((tool) => tool.name);
      expect(names, containsAll(['read_file', 'view_image']));
      expect(names, isNot(contains('shell')));
      expect(st.wsLocalToolCount(chat), names.length);
      expect(await st.wsPrompt(chat), isNot(contains('shell')));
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
      await File(EnvironmentDirs.versionMarker(dirs.rootfs)).writeAsString('alpine 3.23.8 arm64 v3.23');
      final installer = EnvironmentInstaller(channel: channel, dirs: dirs);
      st.workspaceStack = WorkspaceStack(channel: channel, installer: installer, dirs: dirs);
      workspaceRuntimeProvider.debugSetStatus(await st.workspaceStack!.runtime().status());
      addTearDown(installer.dispose);
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
    });

    test('file tools and shell share all four roots and the bound cwd', () async {
      chat.ws.cwd = 'sub';
      final tools = {for (final tool in await st.wsTools(chat)) tool.name: tool};
      final write = await tools['write_file']!.run({'path': 'input.txt', 'content': 'from file tool'});
      expect(jsonDecode(write)['ok'], isTrue);
      final workspaceRoot = await Directory(ctx.paths.workspaceHostRoot).resolveSymbolicLinks();
      await File(p.join(ctx.paths.skillsHostRoot, 'example.txt')).writeAsString('from installed skill');
      final skillWrite = await tools['write_file']!.run({'path': '/skills/example.txt', 'content': 'not allowed'});
      expect(jsonDecode(skillWrite)['error'], 'skills_readonly');
      final tmpWrite = await tools['write_file']!.run({'path': '/tmp/input.txt', 'content': 'from tmp'});
      expect(jsonDecode(tmpWrite)['ok'], isTrue);

      channel.onExec = (request) async {
        expect(request.cwd, '/workspace/sub');
        expect(request.rootfsDir, dirs.rootfs);
        expect(request.mounts, [
          Mount(host: workspaceRoot, guest: '/workspace'),
          Mount(host: ctx.paths.chatHostRoot, guest: '/chat'),
          Mount(host: ctx.paths.skillsHostRoot, guest: '/skills'),
          Mount(host: ctx.paths.tmpHostRoot, guest: '/tmp'),
        ]);
        final roots = {for (final mount in request.mounts) mount.guest: mount.host!};
        expect(await File(p.join(roots['/workspace']!, 'sub', 'input.txt')).readAsString(), 'from file tool');
        expect(await File(p.join(roots['/skills']!, 'example.txt')).readAsString(), 'from installed skill');
        expect(await File(p.join(roots['/tmp']!, 'input.txt')).readAsString(), 'from tmp');
        await File(p.join(roots['/workspace']!, 'sub', 'output.txt')).writeAsString('from fake shell');
        final spill = File(p.join(roots['/chat']!, 'outputs', 'spill.txt'));
        await spill.parent.create(recursive: true);
        await spill.writeAsString('from fake spill');
      };

      final result = await tools['shell']!.run({'command': 'printf hello'});
      expect(jsonDecode(result)['changed_files'], unorderedEquals(['/workspace/sub/output.txt', '/chat/outputs/spill.txt']));
      expect(await tools['read_file']!.run({'path': 'output.txt'}), contains('from fake shell'));
      expect(await tools['read_file']!.run({'path': '/chat/outputs/spill.txt'}), contains('from fake spill'));
    });

    test('exec creates the supplied zone directories before dispatch', () async {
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
      final shell = (await st.wsTools(chat)).singleWhere((tool) => tool.name == 'shell');
      final result = await shell.run({'command': 'printf hello', 'cwd': '/unmapped'});
      expect(jsonDecode(result)['error'], 'path_error');
      expect(channel.requests, isEmpty);
    });

    test('a tool switched off after the table was built never reaches exec', () async {
      final shell = (await st.wsTools(chat)).singleWhere((tool) => tool.name == 'shell');
      final workspace = st.wsFor(chat)!;
      st.workspace.update(workspace.copyWith(disabledTools: {'shell'}));
      final result = await shell.run({'command': 'printf hello'});
      expect(jsonDecode(result)['error'], 'tool_disabled');
      expect(channel.requests, isEmpty);
    });

    test('view_image returns an encoded in-app link instead of reading image bytes', () async {
      final image = File(p.join(ctx.paths.workspaceHostRoot, 'sample image.png'));
      await image.writeAsBytes([137, 80, 78, 71, 13, 10, 26, 10]);
      final viewImage = (await st.wsTools(chat)).singleWhere((tool) => tool.name == 'view_image');

      final result = await viewImage.run({'path': 'sample image.png'});
      expect(jsonDecode(result), {
        'ok': true,
        'path': '/workspace/sample image.png',
        'link': 'paradise://workspace/sample%20image.png',
      });
      expect(channel.requests, isEmpty);
    });

    test('view_image refuses unknown paths and files that are not images', () async {
      await File(p.join(ctx.paths.workspaceHostRoot, 'notes.txt')).writeAsString('sample');
      final viewImage = (await st.wsTools(chat)).singleWhere((tool) => tool.name == 'view_image');

      for (final (path, error) in [
        ('notes.txt', 'not_an_image'),
        ('missing.png', 'no_such_file'),
        ('/unmapped/image.png', 'path_error'),
      ]) {
        expect(jsonDecode(await viewImage.run({'path': path}))['error'], error);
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

class _RecordingChannel extends WorkspaceChannel {
  final requests = <CommandRequest>[];
  Future<void> Function(CommandRequest request)? onExec;

  @override
  Future<RuntimeStatus> probe() async => const RuntimeStatus(ready: true, engine: 'proot', abi: 'arm64-v8a');

  @override
  ({Stream<CommandEvent> events, Stream<CommandOutput> output}) exec(CommandRequest request) {
    for (final mount in request.mounts) {
      expect(Directory(mount.host!).existsSync(), isTrue, reason: '${mount.guest} must exist before exec');
    }
    requests.add(request);
    return (events: _exitAfter(request), output: const Stream<CommandOutput>.empty());
  }

  Stream<CommandEvent> _exitAfter(CommandRequest request) async* {
    await onExec?.call(request);
    yield const CommandExited(exitCode: 0, timedOut: false, cancelled: false, duration: Duration.zero);
  }
}
