import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paradise/data/models.dart';
import 'package:paradise/data/workspace/conversation_workspace.dart';
import 'package:paradise/data/workspace/workspace.dart';
import 'package:paradise/data/workspace/workspace_bootstrap.dart';
import 'package:paradise/data/workspace/workspace_metadata.dart';
import 'package:paradise/data/workspace/workspace_runtime.dart';
import 'package:paradise/data/workspace/workspace_store.dart';
import 'package:paradise/data/workspace/workspace_tools.dart';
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

  String addFile(String path, String content) =>
      '*** Begin Patch\n*** Add File: $path\n'
      '${content.split('\n').map((line) => '+$line').join('\n')}\n'
      '*** End Patch';

  Map<String, dynamic> jsonOf(String text) =>
      jsonDecode(text) as Map<String, dynamic>;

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
    linked.disabledTools.add('apply_patch');
    chat.ws = WorkspaceBinding(workspaceId: linked.id);

    final withoutRuntime = (await service.tools(chat)).map((tool) => tool.name);
    expect(
        withoutRuntime,
        unorderedEquals(WorkspaceTools.toolsWithoutEnvironment
            .difference({'apply_patch'})));

    workspaceRuntimeProvider.debugSetStatus(ready);
    final withRuntime = (await service.tools(chat)).map((tool) => tool.name);
    // A linked folder can never host arbitrary guest commands, so a ready
    // runtime does not add the command pair.
    expect(
        withRuntime,
        unorderedEquals(WorkspaceTools.toolsWithoutEnvironment
            .difference({'apply_patch'})));
    expect(service.localToolCount(chat), withRuntime.length);
    final prompt = await service.prompt(chat);
    expect(prompt, contains('<workspace>'));
    expect(prompt, contains('exec_command is not available'));
  });

  test('offered workspace tools expose one root schema', () async {
    workspaceRuntimeProvider.debugSetStatus(ready);
    final tools = await service.tools(chat);
    expect(tools.map((tool) => tool.name),
        unorderedEquals(WorkspaceTools.toolNames));
    for (final tool in tools) {
      final schema = tool.spec.parameters;
      expect(schema['type'], 'object', reason: tool.name);
      final properties = schema['properties'] as Map;
      expect(properties['type'] == 'object' &&
          properties['properties'] is Map, isFalse, reason: tool.name);
      expect(schema['required'], WorkspaceTools.requiredFor(tool.name),
          reason: tool.name);
    }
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
    final exec = tools['exec_command']!.run;
    const args = {'cmd': 'printf blocked'};

    workspace.setToolsEnabled(false);
    expect(jsonOf(await exec(args))['error'], 'workspace_unavailable');
    workspace.setToolsEnabled(true);

    workspace.update(managed.copyWith(disabledTools: {'exec_command'}));
    expect(jsonOf(await exec(args))['error'], 'tool_disabled');

    workspaceRuntimeProvider.debugSetStatus(null);
    expect(service.available('exec_command'), isFalse);
    expect(service.available('apply_patch'), isTrue);
    expect((await service.tools(chat)).map((tool) => tool.name),
        unorderedEquals(['apply_patch', 'view_image']));

    chat.ws = WorkspaceBinding(workspaceId: managed.id);
    expect(jsonOf(await exec(args))['error'], 'workspace_unavailable');

    expect(metadata, isEmpty);
    expect(chat.ws.toolsUsed, isFalse);
    expect(workspace.byId(managed.id)!.lastUsedAt, isNull);
    expect(saves, 0);
    expect(
        await File(p.join(await workspace.hostRootFor(managed), 'blocked.txt'))
            .exists(),
        isFalse);
  });

  test('workspace replacement drains and rejects captured tool calls', () async {
    workspaceRuntimeProvider.debugSetStatus(ready);
    final tool = (await service.tools(chat))
        .singleWhere((candidate) => candidate.name == 'exec_command');
    await service.prepareWorkspaceBindingChange(chat.id);
    final result = jsonOf(await tool.run({'cmd': 'printf blocked'}));
    expect(result['error'], 'workspace_unavailable');
    expect(await service.tools(chat), isEmpty);
    service.finishWorkspaceBindingChange(chat.id);
  });

  test('approved patches keep the diff in metadata and record only first use',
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
    final patch = tools.singleWhere((tool) => tool.name == 'apply_patch');
    expect(patch.required, ['patch']);

    final result = await patch
        .run({'patch': addFile('/workspace/notes.txt', 'private line')});
    final (reviewChat, pending) = reviewed.single;
    expect(reviewChat, same(chat));
    expect(pending.diff, contains('+private line'));
    expect(jsonOf(result)['ok'], isTrue);
    expect(result, isNot(contains('private line')));
    expect(metadata.single.diff, pending.diff);
    expect(chat.ws.toolsUsed, isTrue);
    final lastUsedAt = managed.lastUsedAt;
    expect(lastUsedAt, isNotNull);

    expect(
        await File(p.join(await workspace.hostRootFor(managed), 'notes.txt'))
            .readAsString(),
        'private line\n');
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
    final patch = tools.singleWhere((tool) => tool.name == 'apply_patch');
    final args = {'patch': addFile('/workspace/notes.txt', 'note')};
    final file =
        File(p.join(await workspace.hostRootFor(managed), 'notes.txt'));

    expect(jsonOf(await patch.run(args))['error'], 'write_refused');
    expect(metadata.single.status, 'denied');
    expect(metadata.single.code, 'write_refused');
    expect(await file.exists(), isFalse);

    workspace.setConfirmWrites(false);
    final withoutReview = (await service.tools(chat))
        .singleWhere((tool) => tool.name == 'apply_patch');
    expect(jsonOf(await withoutReview.run(args))['ok'], isTrue);
    expect(await file.readAsString(), 'note\n');
    expect(asked, 1);
  });

  test(
      'cancellation during patch review reaches the exception trace without writing',
      () async {
    final asked = Completer<WsPendingWrite>();
    final decision = Completer<bool?>();
    review = (reviewChat, write) {
      asked.complete(write);
      return decision.future;
    };
    final metadata = <WorkspaceToolMeta>[];
    final tools = await service.tools(chat, onMeta: metadata.add);
    final patch = tools.singleWhere((tool) => tool.name == 'apply_patch');

    final outcome = patch
        .run({'patch': addFile('/workspace/cancelled.txt', 'not written')});
    final pending = await asked.future;
    cancelled = true;
    decision.complete(true);

    expect(await outcome, 'Error: cancelled');
    expect(await File(pending.hostPath).exists(), isFalse);
    expect(metadata.single.tool, 'apply_patch');
    expect(metadata.single.status, 'error');
    expect(metadata.single.code, 'exception');
  });
}
