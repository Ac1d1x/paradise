import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';
import 'package:paradise/data/workspace/conversation_workspace.dart';
import 'package:paradise/data/workspace/workspace.dart';
import 'package:paradise/data/workspace/workspace_bootstrap.dart';
import 'package:paradise/data/workspace/workspace_metadata.dart';
import 'package:paradise/data/workspace/workspace_runtime.dart';
import 'package:paradise/data/workspace/workspace_store.dart';
import 'package:paradise/data/workspace/workspace_tools.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  late WorkspaceStore workspace;
  late Workspace managed;
  late ConversationWorkspace service;
  late Chat chat;
  late Future<bool?> Function(Chat, WsPendingWrite) review;
  late bool cancelled;
  late int saves;

  const ready = RuntimeStatus(ready: true, engine: 'proot');

  setUp(() async {
    docs = await useTempDocsDir('conversation_workspace');
    addTearDown(() async => docs.delete(recursive: true));
    workspaceRuntimeProvider.debugSetStatus(null);
    addTearDown(() => workspaceRuntimeProvider.debugSetStatus(null));

    SharedPreferences.setMockInitialValues({});
    workspace =
        await WorkspaceStore.load(await SharedPreferences.getInstance());
    addTearDown(workspace.dispose);
    managed = await workspace.create(name: 'notes');
    workspace.setToolsEnabled(true);
    chat = Chat(id: 'chat', persona: Persona(name: 'A', prompt: 'p', color: 0))
      ..ws = WorkspaceBinding(workspaceId: managed.id);
    addTearDown(chat.dispose);

    review = (reviewChat, write) async => true;
    cancelled = false;
    saves = 0;
    service = ConversationWorkspace(
      workspace: workspace,
      getStack: () => null,
      isCancelled: (toolChat) => identical(toolChat, chat) && cancelled,
      confirmWrite: (toolChat, write) => review(toolChat, write),
      scheduleSave: () => saves++,
    );
  });

  test('disabled, unbound and missing workspaces contribute nothing', () async {
    Future<void> expectInactive() async {
      expect(service.active(chat), isFalse);
      expect(await service.context(chat), isNull);
      expect(await service.tools(chat), isEmpty);
      expect(await service.prompt(chat), isNull);
      expect(service.localToolCount(chat), 0);
    }

    workspace.setToolsEnabled(false);
    expect(service.forChat(chat), same(managed));
    await expectInactive();

    workspace.setToolsEnabled(true);
    for (final id in [null, 'missing']) {
      chat.ws = WorkspaceBinding(workspaceId: id);
      expect(service.forChat(chat), isNull);
      await expectInactive();
    }
  });

  test('linked workspace table, prompt and count agree with availability',
      () async {
    final linkedDir = await Directory(p.join(docs.path, 'linked')).create();
    final linked = await workspace.create(
        name: 'linked', kind: WorkspaceKind.linked, hostPath: linkedDir.path);
    linked.disabledTools.add('write_file');
    chat.ws = WorkspaceBinding(workspaceId: linked.id);

    final withoutRuntime = (await service.tools(chat)).map((tool) => tool.name);
    expect(
        withoutRuntime,
        unorderedEquals(
            WorkspaceTools.toolsWithoutEnvironment.difference({'write_file'})));

    workspaceRuntimeProvider.debugSetStatus(ready);
    final withRuntime = (await service.tools(chat)).map((tool) => tool.name);
    expect(
        withRuntime,
        unorderedEquals(
            WorkspaceTools.toolNames.difference({'write_file', 'shell'})));
    expect(service.localToolCount(chat), withRuntime.length);
    expect(await service.prompt(chat),
        contains('Enabled tools: ${withRuntime.join(', ')}.'));
  });

  test(
      'captured tools recheck permissions, runtime and binding before dispatch',
      () async {
    workspaceRuntimeProvider.debugSetStatus(ready);
    final metadata = <WorkspaceToolMeta>[];
    final tools = {
      for (final tool in await service.tools(chat, onMeta: metadata.add))
        tool.name: tool
    };
    final write = tools['write_file']!.run;
    const args = {'path': 'blocked.txt', 'content': 'not written'};

    workspace.setToolsEnabled(false);
    expect(jsonDecode(await write(args))['error'], 'workspace_unavailable');
    workspace.setToolsEnabled(true);

    workspace.update(managed.copyWith(disabledTools: {'write_file'}));
    expect(jsonDecode(await write(args))['error'], 'tool_disabled');

    workspaceRuntimeProvider.debugSetStatus(null);
    expect(
        jsonDecode(
            await tools['view_image']!.run({'path': 'image.png'}))['error'],
        'tool_unavailable');

    chat.ws = WorkspaceBinding(workspaceId: managed.id);
    expect(jsonDecode(await write(args))['error'], 'workspace_unavailable');

    expect(metadata, isEmpty);
    expect(chat.ws.toolsUsed, isFalse);
    expect(workspace.byId(managed.id)!.lastUsedAt, isNull);
    expect(saves, 0);
    expect(
        await File(p.join(await workspace.hostRootFor(managed), 'blocked.txt'))
            .exists(),
        isFalse);
  });

  test('approved writes keep the diff in metadata and record only first use',
      () async {
    final reviewed = <(Chat, WsPendingWrite)>[];
    review = (reviewChat, write) async {
      reviewed.add((reviewChat, write));
      return true;
    };
    var touches = 0;
    chat.addListener(() => touches++);
    final metadata = <WorkspaceToolMeta>[];
    final tools = await service.tools(chat, onMeta: (meta) {
      expect(chat.ws.toolsUsed, isFalse);
      metadata.add(meta);
    });
    final write = tools.singleWhere((tool) => tool.name == 'write_file');
    expect(write.required, ['path', 'content']);

    final result =
        await write.run({'path': 'notes.txt', 'content': 'private line\n'});
    final (reviewChat, pending) = reviewed.single;
    expect(reviewChat, same(chat));
    expect(pending.diff, contains('+private line'));
    expect(jsonDecode(result)['ok'], isTrue);
    expect(result, isNot(contains('private line')));
    expect(metadata.single.diff, pending.diff);
    expect(chat.ws.toolsUsed, isTrue);
    final lastUsedAt = managed.lastUsedAt;
    expect(lastUsedAt, isNotNull);

    final read = (await service.tools(chat))
        .singleWhere((tool) => tool.name == 'read_file');
    expect(await read.run({'path': 'notes.txt'}), contains('private line'));
    expect(saves, 1);
    expect(touches, 1);
    expect(managed.lastUsedAt, same(lastUsedAt));
  });

  test(
      'a dismissed review leaves the file untouched; turning review off skips it',
      () async {
    var asked = 0;
    review = (reviewChat, write) async {
      asked++;
      return null;
    };
    final metadata = <WorkspaceToolMeta>[];
    final tools = await service.tools(chat, onMeta: metadata.add);
    final write = tools.singleWhere((tool) => tool.name == 'write_file');
    const args = {'path': 'notes.txt', 'content': 'note'};
    final file =
        File(p.join(await workspace.hostRootFor(managed), 'notes.txt'));

    expect(jsonDecode(await write.run(args))['error'], 'write_refused');
    expect(metadata.single.status, 'denied');
    expect(metadata.single.code, 'write_refused');
    expect(await file.exists(), isFalse);

    workspace.setConfirmWrites(false);
    final withoutReview = (await service.tools(chat))
        .singleWhere((tool) => tool.name == 'write_file');
    expect(jsonDecode(await withoutReview.run(args))['ok'], isTrue);
    expect(await file.readAsString(), 'note');
    expect(asked, 1);
  });

  test(
      'cancellation during write review reaches the exception trace without writing',
      () async {
    final asked = Completer<WsPendingWrite>();
    final decision = Completer<bool?>();
    review = (reviewChat, write) {
      asked.complete(write);
      return decision.future;
    };
    final metadata = <WorkspaceToolMeta>[];
    final tools = await service.tools(chat, onMeta: metadata.add);
    final write = tools.singleWhere((tool) => tool.name == 'write_file');

    final outcome =
        write.run({'path': 'cancelled.txt', 'content': 'not written'});
    final pending = await asked.future;
    cancelled = true;
    decision.complete(true);

    expect(await outcome, 'Error: cancelled');
    expect(await File(pending.hostPath).exists(), isFalse);
    expect(metadata.single.tool, 'write_file');
    expect(metadata.single.status, 'error');
    expect(metadata.single.code, 'exception');
  });
}
