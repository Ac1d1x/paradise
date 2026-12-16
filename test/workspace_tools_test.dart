import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/store.dart';
import 'package:paradise/data/workspace/app_dirs.dart';
import 'package:paradise/data/workspace/workspace.dart';
import 'package:paradise/data/workspace/workspace_bootstrap.dart';
import 'package:paradise/data/workspace/workspace_metadata.dart';
import 'package:paradise/data/workspace/workspace_paths.dart'
    show WorkspaceZone;
import 'package:paradise/data/workspace/workspace_runtime.dart';
import 'package:paradise/data/workspace/workspace_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_paths.dart';

// The host-tool half of the modern workspace: what is offered, the patch
// approval transaction, the metadata a step row carries, and the store that
// backs it.

void main() {
  late Directory tmp;
  late Store st;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    st = await Store.load();
    tmp = await useTempDocsDir('ws_tools');
    workspaceRuntimeProvider.debugSetStatus(null);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  String addFile(String path, String content) =>
      '*** Begin Patch\n*** Add File: $path\n'
      '${content.split('\n').map((line) => '+$line').join('\n')}\n'
      '*** End Patch';

  String updateFile(String path, String oldText, String newText) =>
      '*** Begin Patch\n*** Update File: $path\n@@\n'
      '${oldText.split('\n').map((line) => '-$line').join('\n')}\n'
      '${newText.split('\n').map((line) => '+$line').join('\n')}\n'
      '*** End Patch';

  Map<String, dynamic> jsonOf(String text) =>
      jsonDecode(text) as Map<String, dynamic>;

  group('the three states', () {
    test('nothing is offered before a workspace exists', () async {
      final c = st.createChat('A', 'p');
      expect(c.ws.isBound, isFalse);
      expect(await st.wsTools(c, null), isEmpty);
      expect(await st.wsPrompt(c), isNull);
      expect(st.wsActive(c), isFalse);
    });

    test('a binding with the switch off offers nothing and says nothing',
        () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      expect(c.ws.isBound, isTrue);
      expect(st.workspace.toolsEnabled, isFalse);
      expect(await st.wsTools(c, null), isEmpty);
      expect(await st.wsPrompt(c), isNull);
      expect(st.wsActive(c), isFalse);
    });

    test('switch on plus bound offers the available tools', () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final tools = await st.wsTools(c, null);
      expect(tools.map((t) => t.name).toSet(),
          WorkspaceTools.toolsWithoutEnvironment);
      expect(st.wsActive(c), isTrue);
      expect(st.wsLocalToolCount(c),
          WorkspaceTools.toolsWithoutEnvironment.length);
      expect(await st.wsPrompt(c), contains('/workspace'));
      expect(await st.wsPrompt(c), isNot(contains('current directory')));
    });

    test('the command pair becomes visible when the environment is ready',
        () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      expect((await st.wsTools(c, null)).map((t) => t.name),
          unorderedEquals(WorkspaceTools.toolsWithoutEnvironment));

      workspaceRuntimeProvider
          .debugSetStatus(const RuntimeStatus(ready: true, engine: 'proot'));
      addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));
      expect((await st.wsTools(c, null)).map((t) => t.name),
          containsAll(['exec_command', 'write_stdin']));
    });

    test('a tool switched off on the workspace is not offered at all',
        () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      w.disabledTools
          .addAll({'apply_patch', 'view_image', 'exec_command', 'write_stdin'});
      st.workspace.setToolsEnabled(true);
      final tools = await st.wsTools(c, null);
      expect(tools, isEmpty);
      expect(st.wsLocalToolCount(c), 0);
      expect(await st.wsPrompt(c), contains('<workspace>'));
    });

    test('an unbound chat is unaffected by the switch', () async {
      st.workspace.setToolsEnabled(true);
      final c = st.createChat('A', 'p');
      expect(await st.wsTools(c, null), isEmpty);
      expect(st.wsLocalToolCount(c), 0);
    });
  });

  group('the tool schema', () {
    test('required arguments are declared so the model cannot omit them', () {
      expect(WorkspaceTools.schemaFor('apply_patch')['required'], ['patch']);
      expect(WorkspaceTools.schemaFor('view_image')['required'], ['path']);
      expect(WorkspaceTools.schemaFor('exec_command')['required'], ['cmd']);
      expect(
          WorkspaceTools.schemaFor('write_stdin')['required'], ['session_id']);
    });

    test('every tool has a description and a schema', () {
      for (final t in WorkspaceTools.toolNames) {
        expect(WorkspaceTools.descriptionFor(t), isNotEmpty, reason: t);
        expect(WorkspaceTools.schemaFor(t), isNotEmpty, reason: t);
      }
    });
  });

  group('the error envelope', () {
    test('names the code so the model can branch on it', () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final ctx = (await st.wsContext(c))!;
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {'patch': ' '});
      final j = jsonOf(out.text);
      expect(j['error'], 'missing_patch');
      expect(j['message'], contains('patch is required'));
      expect(out.meta.status, 'error');
    });

    test('a switched off tool says so rather than pretending not to exist',
        () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final tool = (await st.wsTools(c, null))
          .singleWhere((tool) => tool.name == 'apply_patch');
      w.disabledTools.add('apply_patch');
      final out = await tool.run({'patch': addFile('/workspace/a.txt', 'x')});
      expect(jsonOf(out)['error'], 'tool_disabled');
    });

    test('an unknown tool name is refused', () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final out =
          await WorkspaceTools.call((await st.wsContext(c))!, 'rm_rf', {});
      expect(jsonOf(out.text)['error'], 'tool_unavailable');
    });
  });

  group('patch confirmation', () {
    late WsContext ctx;
    late List<WsPendingWrite> asked;

    setUp(() async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      asked = [];
      ctx = WsContext(
        paths: await st.workspace.pathsFor(w, c.id),
        binding: c.ws,
        disabledTools: const {},
        confirmWrite: (write) async {
          asked.add(write);
          return false;
        },
      );
    });

    for (final phase in ['stage', 'backup']) {
      test('failed $phase preserves untouched originals', () async {
        final root = ctx.paths.workspaceHostRoot;
        final a = await File('$root/a').writeAsString('one\n');
        final b = await File('$root/b').writeAsString('two\n');
        final c = await File('$root/c').writeAsString('three\n');
        final review = WsContext(
            paths: ctx.paths,
            binding: ctx.binding,
            disabledTools: const {},
            confirmWrite: (_) async {
              if (phase == 'backup') {
                await b.delete();
              } else {
                await File('$root/dir').writeAsString('block');
              }
              return true;
            });
        final out = await WorkspaceTools.call(review, 'apply_patch', {
          'patch':
              '*** Begin Patch\n*** Update File: /workspace/a\n@@\n-one\n+1\n'
                  '*** Update File: /workspace/b\n@@\n-two\n+2\n'
                  '*** Update File: /workspace/c\n@@\n-three\n+3\n'
                  '*** Add File: /workspace/dir/file\n+x\n*** End Patch',
        });
        expect(jsonOf(out.text)['error'], 'write_failed');
        expect(await a.readAsString(), 'one\n');
        expect(await c.readAsString(), 'three\n');
      });
    }

    test('a refusal leaves every file in the patch untouched', () async {
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': '${addFile('/workspace/a.txt', 'hello')}'
            '\n*** Add File: /workspace/b.txt\n+world',
      });
      expect(asked, hasLength(1));
      expect(jsonOf(out.text)['error'], 'write_refused');
      expect(
          await File('${ctx.paths.workspaceHostRoot}/a.txt').exists(), isFalse);
      expect(
          await File('${ctx.paths.workspaceHostRoot}/b.txt').exists(), isFalse);
    });

    test('a file changed while approval is pending is left untouched',
        () async {
      final path = '${ctx.paths.workspaceHostRoot}/a.txt';
      await File(path).writeAsString('before\n');
      final changedDuringReview = WsContext(
        paths: ctx.paths,
        binding: ctx.binding,
        disabledTools: const {},
        confirmWrite: (write) async {
          await File(path).writeAsString('concurrent edit\n');
          return true;
        },
      );

      final out =
          await WorkspaceTools.call(changedDuringReview, 'apply_patch', {
        'patch': updateFile('/workspace/a.txt', 'before', 'patched'),
      });

      expect(jsonOf(out.text)['error'], 'write_failed');
      expect(await File(path).readAsString(), 'concurrent edit\n');
    });

    test('the question carries the combined diff and file list', () async {
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': addFile('/workspace/a.txt', 'one\ntwo'),
      });
      expect(asked.single.files, hasLength(1));
      expect(asked.single.files.single.diff, contains('+one'));
      expect(asked.single.files.single.created, isTrue);
      expect(asked.single.diff, contains('+two'));
      expect(jsonOf(out.text)['error'], 'write_refused');

      final open = WsContext(
          paths: ctx.paths, binding: ctx.binding, disabledTools: const {});
      await WorkspaceTools.call(open, 'apply_patch', {
        'patch': addFile('/workspace/a.txt', 'one\ntwo'),
      });
      asked.clear();
      final again = WsContext(
        paths: ctx.paths,
        binding: ctx.binding,
        disabledTools: const {},
        confirmWrite: (w) async {
          asked.add(w);
          return false;
        },
      );
      await WorkspaceTools.call(again, 'apply_patch', {
        'patch': updateFile('/workspace/a.txt', 'two', 'TWO'),
      });
      expect(asked.single.diff, contains('-two'));
      expect(asked.single.diff, contains('+TWO'));
      expect(asked.single.files.single.created, isFalse);
      expect(File('${ctx.paths.workspaceHostRoot}/a.txt').readAsStringSync(),
          'one\ntwo\n');
    });

    test('allowAll skips the question entirely', () async {
      ctx.binding.allowAll = true;
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': addFile('/workspace/a.txt', 'x'),
      });
      expect(asked, isEmpty);
      expect(jsonOf(out.text)['ok'], isTrue);
    });

    test('a headless context has nobody to ask and writes', () async {
      final headless = WsContext(
          paths: ctx.paths, binding: ctx.binding, disabledTools: const {});
      final out = await WorkspaceTools.call(headless, 'apply_patch', {
        'patch': addFile('/workspace/b.txt', 'x'),
      });
      expect(jsonOf(out.text)['ok'], isTrue);
      expect(await File('${ctx.paths.workspaceHostRoot}/b.txt').readAsString(),
          'x\n');
    });

    test('delete and move commit in the same transaction as the updates',
        () async {
      ctx.binding.allowAll = true;
      final added = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': '*** Begin Patch\n'
            '*** Add File: /workspace/a.txt\n+old\n'
            '*** Add File: /workspace/b.txt\n+old\n'
            '*** End Patch',
      });
      expect(jsonOf(added.text)['ok'], isTrue);

      final changed = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': '*** Begin Patch\n'
            '*** Delete File: /workspace/a.txt\n'
            '*** Update File: /workspace/b.txt\n'
            '*** Move to: /workspace/c.txt\n'
            '@@\n-old\n+new\n'
            '*** End Patch',
      });
      final json = jsonOf(changed.text);
      expect(json['ok'], isTrue);
      expect(json['deleted'], 1);
      expect(json['moved'], 1);
      expect(
          await File('${ctx.paths.workspaceHostRoot}/a.txt').exists(), isFalse);
      expect(
          await File('${ctx.paths.workspaceHostRoot}/b.txt').exists(), isFalse);
      expect(await File('${ctx.paths.workspaceHostRoot}/c.txt').readAsString(),
          'new\n');
    });

    test('a read only zone is refused without asking anything', () async {
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': addFile('/skills/k/SKILL.md', 'x'),
      });
      expect(asked, isEmpty);
      expect(jsonOf(out.text)['error'], 'patch_failed');
    });

    test('a path outside every zone is refused without asking', () async {
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': addFile('/workspace/../escape.txt', 'x'),
      });
      expect(asked, isEmpty);
      expect(jsonOf(out.text)['error'], 'path_error');
    });
  });

  group('the trace metadata', () {
    test('round trips through the chat json', () {
      final m = WorkspaceToolMeta(
          tool: 'apply_patch',
          path: '/workspace/a.txt',
          diff: '-a\n+b\n',
          added: 1,
          removed: 1,
          strategy: 'exact',
          files: [const WorkspaceToolFile(modelPath: '/workspace/a.txt')]);
      final back = WorkspaceToolMeta.fromJson(
          jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>);
      expect(back.tool, 'apply_patch');
      expect(back.diff, '-a\n+b\n');
      expect(back.added, 1);
      expect(back.removed, 1);
      expect(back.strategy, 'exact');
      expect(back.files.single.modelPath, '/workspace/a.txt');
    });

    test('an empty meta writes nothing but the status', () {
      final j = WorkspaceToolMeta(tool: 'view_image').toJson();
      expect(j.keys, ['tool', 'status']);
    });

    test('the diff never appears in what the model is given', () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final ctx = (await st.wsContext(c))!;
      ctx.binding.allowAll = true;
      final out = await WorkspaceTools.call(ctx, 'apply_patch', {
        'patch': addFile('/workspace/a.txt', 'secret line'),
      });
      expect(out.meta.diff, contains('+secret line'));
      expect(out.text, isNot(contains('secret line')));
      expect(jsonOf(out.text)['added'], 1);
      expect(jsonOf(out.text)['files'], 1);
    });
  });

  group('the binding', () {
    test('an unbound chat writes no ws key at all', () {
      final c = st.createChat('A', 'p');
      expect(c.toJson().containsKey('ws'), isFalse);
    });

    test('a bound chat survives a round trip', () {
      final c = st.createChat('A', 'p')
        ..ws = WorkspaceBinding(
            workspaceId: 'ws_1',
            cwd: '/workspace/sub',
            toolsUsed: true,
            allowAll: true);
      final back = Chat.fromJson(
          jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.ws.workspaceId, 'ws_1');
      expect(back.ws.cwd, '/workspace/sub');
      expect(back.ws.toolsUsed, isTrue);
      expect(back.ws.allowAll, isFalse);
      expect(c.ws.toJson(), isNot(contains('allowAll')));
    });

    test('an unknown workspace id resolves to nothing rather than throwing',
        () async {
      final c = st.createChat('A', 'p')
        ..ws = WorkspaceBinding(workspaceId: 'gone');
      expect(st.wsFor(c), isNull);
      expect(st.wsActive(c), isFalse);
    });
  });

  group('the store', () {
    test('tools are off on a fresh install', () async {
      expect(st.workspace.toolsEnabled, isFalse);
      expect(st.workspace.confirmWrites, isTrue);
    });

    test('a managed workspace gets a directory when it is created', () async {
      final w = await st.workspace.create(name: 'notes');
      expect(w.kind, WorkspaceKind.managed);
      expect(w.id, startsWith('ws_'));
    });

    test('the list survives a reload', () async {
      await st.workspace.create(name: 'notes');
      await st.workspace.create(name: 'other');
      st.workspace.setToolsEnabled(true);
      final again = await Store.load();
      expect(again.workspace.all.map((e) => e.name),
          containsAll(['notes', 'other']));
      expect(again.workspace.toolsEnabled, isTrue);
    });

    test('a damaged blob loads as empty rather than throwing', () async {
      SharedPreferences.setMockInitialValues({'w_workspaces': 'not json'});
      final s2 = await Store.load();
      expect(s2.workspace.all, isEmpty);
    });

    test('the sort puts what was used first and never used last', () async {
      final a = await st.workspace.create(name: 'alpha');
      final b = await st.workspace.create(name: 'bravo');
      await st.workspace.create(name: 'charlie');
      a.lastUsedAt = DateTime(2026, 1, 1);
      b.lastUsedAt = DateTime(2026, 6, 1);
      expect(st.workspace.sorted.map((e) => e.name),
          ['bravo', 'alpha', 'charlie']);
    });

    test('deleting a managed workspace takes its files with it', () async {
      final w = await st.workspace.create(name: 'notes');
      final root = await st.workspace.hostRootFor(w);
      await Directory('$root/sub').create(recursive: true);
      await File('$root/sub/a.txt').writeAsString('x');
      await st.workspace.remove(w.id);
      expect(await Directory(root).exists(), isFalse);
      expect(st.workspace.all, isEmpty);
    });

    test('deleting without the files switch leaves them', () async {
      final w = await st.workspace.create(name: 'notes');
      final root = await st.workspace.hostRootFor(w);
      await File('$root/a.txt').writeAsString('x');
      await st.workspace.remove(w.id, deleteFiles: false);
      expect(await File('$root/a.txt').exists(), isTrue);
    });

    test('a linked workspace is never deleted from disk', () async {
      final w = await st.workspace.create(
          name: 'linked', kind: WorkspaceKind.linked, hostPath: tmp.path);
      await st.workspace.remove(w.id);
      expect(await tmp.exists(), isTrue);
    });

    test('an export round trips', () async {
      await st.workspace.create(name: 'notes');
      final raw = st.workspace.exportJson();
      final s2 = await Store.load();
      s2.workspace.importJson(raw, overwrite: true);
      expect(s2.workspace.all.map((e) => e.name), ['notes']);
    });

    test('an import of something else is refused', () {
      expect(
          () => st.workspace
              .importJson('{"kind":"something.else"}', overwrite: true),
          throwsFormatException);
    });
  });

  group('the links', () {
    test(
        'a workspace file gets a link and parsing it gives the model path back',
        () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final ctx = (await st.wsContext(c))!;
      final link = FileLink.forPath('/workspace/sub/report.md', ctx.paths);
      expect(link, startsWith('paradise://workspace/sub/'));
      expect(FileLink.tryParse(link!)!.modelPath, '/workspace/sub/report.md');
    });

    test('a name with a space is encoded and comes back decoded', () async {
      final c = st.createChat('A', 'p');
      final w = await st.workspace.create(name: 'notes');
      c.ws = WorkspaceBinding(workspaceId: w.id);
      st.workspace.setToolsEnabled(true);
      final ctx = (await st.wsContext(c))!;
      final link = FileLink.forPath('/workspace/my notes/a b.md', ctx.paths);
      expect(link, contains('%20'));
      expect(FileLink.tryParse(link!)!.modelPath, '/workspace/my notes/a b.md');
    });

    test('a foreign link is not ours to resolve', () {
      expect(FileLink.tryParse('https://example.com/x'), isNull);
      expect(FileLink.tryParse('paradise://elsewhere/x'), isNull);
      expect(FileLink.tryParse('not a uri at all'), isNull);
    });

    test('a percent encoded cjk name survives the round trip', () {
      const link =
          'paradise://workspace/%E5%92%AA%E7%9A%84%E8%A7%82%E5%AF%9F%E6%97%A5%E8%AE%B0.txt';
      final parsed = FileLink.tryParse(link);
      expect(parsed, isNotNull);
      expect(parsed!.zone, WorkspaceZone.workspace);
      expect(parsed.modelPath, '/workspace/咪的观察日记.txt');
    });
  });

  group('safe names', () {
    test('separators and control characters are gone', () {
      expect(safeFileName('../../etc/passwd'), isNot(contains('/')));
      expect(safeFileName('a\x00b'), isNot(contains('\x00')));
    });

    test('a leading dot is dropped so the browser does not hide it', () {
      expect(safeFileName('.hidden'), 'hidden');
      expect(safeFileName('..'), 'file');
      expect(safeFileName(''), 'file');
    });

    test('the extension survives, it is what routes the preview', () {
      expect(safeFileName('a<b>.md'), 'a_b_.md');
      expect(safeFileName('report.tar.gz'), endsWith('.gz'));
    });

    test('uniqueName counts up and keeps the extension', () {
      expect(uniqueName('a.txt', {}), 'a.txt');
      expect(uniqueName('a.txt', {'a.txt'}), 'a (2).txt');
      expect(uniqueName('a.txt', {'a.txt', 'a (2).txt'}), 'a (3).txt');
      expect(uniqueName('a.md', {'A.MD'}), 'a (2).md');
    });
  });

  group('the reply gate', () {
    test('a workspace tool names itself in the permission list', () {
      // ignored by design: this is a reminder, not an assertion. The table is
      // tested in workspace_ui_test.dart where the constants are imported.
      // ignore: avoid_print
      print(
          'kBuiltinTools must contain: ${WorkspaceTools.toolNames.join(', ')}');
    });
  });
}
