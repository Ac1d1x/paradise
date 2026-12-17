import 'dart:async';
import 'dart:convert';

import '../ai/compaction_types.dart';
import '../ai/conversation_model.dart';
import '../ai/content.dart';
import '../ai/schema.dart';
import '../ai_config.dart';
import '../models.dart';
import 'recall_models.dart';
import 'recall_scorer.dart';
import 'recall_store.dart';

class MemoryGardener {
  MemoryGardener(
      {required this.store,
      required this.nowMs,
      required this.nextId,
      required this.commit});

  final RecallStore store;
  final int Function() nowMs;
  final String Function() nextId;
  final Future<bool> Function(Future<bool> Function()) commit;
  final _jobs = <String, ({AiCancel token, bool manual})>{};
  final _completions = <String, Completer<void>>{};
  bool _accepting = true;

  bool isRunning(String chatId) => _jobs.containsKey(chatId);

  void cancelJobs({required bool includeManual}) {
    for (final job in _jobs.values) {
      if (includeManual || !job.manual) job.token.cancel();
    }
  }

  Future<void> stopAndDrain() async {
    _accepting = false;
    cancelJobs(includeManual: true);
    await Future.wait(
        [for (final completion in _completions.values) completion.future]);
  }

  Future<void> idle(String id) async => await _completions[id]?.future;

  List<Msg> pending(Chat chat, {bool throughCheckpoint = true}) {
    final checkpoint = store.checkpoint(chat.id);
    if (throughCheckpoint && checkpoint == null) return const [];
    final checkpointIndex = throughCheckpoint
        ? chat.msgs.indexWhere((m) => m.id == checkpoint!.upToMessageId)
        : chat.msgs.length - 1;
    if (throughCheckpoint && checkpointIndex < 0) {
      return const [];
    }
    final end = checkpointIndex + 1;
    final cursor = store.profile(chat.id).distilledThrough;
    final cursorIndex =
        cursor.isEmpty ? -1 : chat.msgs.indexWhere((m) => m.id == cursor);
    if (cursor.isNotEmpty && cursorIndex < 0) return const [];
    final start = cursorIndex + 1;
    if (end <= start) return const [];
    return chat.msgs
        .getRange(start, end)
        .where((m) =>
            !m.service &&
            !m.recalled &&
            !m.streaming &&
            m.text.trim().isNotEmpty)
        .toList();
  }

  Future<bool> distill({
    required Chat chat,
    required AiConfig ai,
    required CompactionSettings settings,
    required bool manual,
    required bool monologueEnabled,
    AiCancel? cancel,
    required bool Function() owns,
    required void Function() onCommitted,
  }) async {
    final access = chat.persona.memoryAccess;
    if (!_accepting ||
        !access.readsRole ||
        !store.loadReliable ||
        isRunning(chat.id)) {
      return false;
    }
    final token = cancel ?? AiCancel();
    _jobs[chat.id] = (token: token, manual: manual);
    final completion = _completions[chat.id] = Completer<void>();
    var updated = false;
    bool valid() =>
        _accepting &&
        store.settings.enabled &&
        (manual || store.settings.autoDistillOnCompact) &&
        !token.cancelled &&
        owns() &&
        access == chat.persona.memoryAccess;
    try {
      while (valid()) {
        final target = ai.summaryTarget(settings, null, requireExplicit: true);
        if (target == null) break;
        List<(String, bool, String)> slice() =>
            pending(chat, throughCheckpoint: !manual)
                .take(store.settings.distillBatchLimit)
                .map((m) => (m.id, m.out, m.text))
                .toList();
        final batch = slice();
        if (batch.isEmpty) break;
        final role = store.profile(chat.id);
        final global =
            access.writesGlobal ? store.profile(globalRecallScope) : null;
        final transcript = batch
            .map((m) => '${m.$2 ? "User" : chat.persona.name}: ${m.$3}')
            .join('\n');
        final cards = const RecallScorer().rank(
            transcript,
            [
              ...store.atoms(chat.id),
              if (access.writesGlobal) ...store.atoms(globalRecallScope),
            ].where((a) => !a.locked),
            limit: 8);
        final persona = [
          chat.persona.name,
          chat.persona.bio,
          chat.persona.prompt
        ].join(' ').runes.take(600);
        final prompt = '''
Role scope: ${chat.id}. Current core: ${role.core}
${global == null ? '' : 'Global scope: global. Current globalCore: ${global.core}. Global capacity left: ${store.remaining(globalRecallScope)}.'}
Writable cards: ${jsonEncode(cards.map((a) => a.toJson()).toList())}
Only return changed fields. Optional core${global == null ? '' : ' and globalCore'} up to 250 characters each.
Required atoms array (empty for no changes). Each change has id (existing or "new"), scope, kind (fact/preference/event/relation), text (1-200 characters), triggers (up to 12 strings, each <=60 characters), alwaysOn (pin only essential facts), or delete:true for an existing id. Prefer merging. Role capacity left: ${store.remaining(chat.id)}.
${monologueEnabled ? 'Include monologue, 1-2 first-person sentences under 200 characters in this persona’s voice: ${String.fromCharCodes(persona)}' : ''}
Transcript:
$transcript''';
        final result = await ai.gateway.runDirect(
            provider: target.provider,
            modelId: target.modelId,
            params: ModelParams(
                temperature: 0.3,
                maxOutput: 1400,
                reasoning: settings.reasoning),
            kind: 'memory',
            system:
                'Update structured recall cards from the transcript. Return one JSON object only.',
            messages: [
              ChatTurn('user', [textPart(prompt)])
            ],
            sessionId: 'recall:${chat.id}',
            cancel: token);
        if (result.error != null || !valid()) break;
        final source = result.text;
        final diff = jsonDecode(source.substring(
            source.indexOf('{'), source.lastIndexOf('}') + 1)) as Map;
        final next = _apply(cards, diff['atoms'] as List, chat.id, access);
        final profile = RecallProfile.fromJson({
          ...role.toJson(),
          if (diff.containsKey('core')) 'core': diff['core'],
          if (monologueEnabled && diff.containsKey('monologue'))
            'monologue': diff['monologue'],
          'distilledThrough': batch.last.$1,
          'distilledAt': nowMs(),
          'version': role.version + 1,
        });
        if (global == null && diff.containsKey('globalCore')) break;
        final updatedGlobal = global != null && diff.containsKey('globalCore')
            ? RecallProfile.fromJson({
                ...global.toJson(),
                'core': diff['globalCore'],
                'version': global.version + 1,
              })
            : null;
        bool unchanged() {
          if (!valid()) return false;
          final current = slice();
          if (current.length < batch.length) return false;
          for (var i = 0; i < batch.length; i++) {
            if (batch[i] != current[i]) return false;
          }
          return true;
        }

        final ok = await commit(() => store.commitDistillation(
            scope: chat.id,
            expectedProfile: role,
            nextProfile: profile,
            expectedAtoms: cards,
            nextAtoms: next,
            expectedGlobalProfile: global,
            nextGlobalProfile: updatedGlobal,
            valid: unchanged));
        if (!ok) break;
        updated = true;
        onCommitted();
        if (manual) break;
      }
    } catch (_) {
      // Invalid proposals and failed requests leave this batch pending.
    } finally {
      _jobs.remove(chat.id);
      _completions.remove(chat.id);
      completion.complete();
    }
    return updated;
  }

  List<RecallAtom> _apply(
      List<RecallAtom> cards, List changes, String scope, MemoryAccess access) {
    final byId = {for (final atom in cards) atom.id: atom};
    final seen = <String>{};
    for (final change in changes.cast<Map>()) {
      final id = change['id'] as String;
      final old = byId[id];
      if (id != 'new' && (old == null || !seen.add(id))) {
        throw const RecallConflict();
      }
      final target = change['scope'] ?? old?.scope ?? scope;
      if ((target != scope &&
              !(target == globalRecallScope && access.writesGlobal)) ||
              (old != null && old.scope != target)) {
        throw const RecallConflict();
      }
      if (change['delete'] == true) {
        if (old == null) throw const RecallConflict();
        byId.remove(id);
        continue;
      }
      final atom = RecallAtom.fromJson({
        'id': old?.id ?? nextId(),
        'scope': target,
        'text': (change['text'] as String).trim(),
        'kind': change['kind'] ?? old?.kind.name ?? 'fact',
        'triggers': change['triggers'] ?? old?.triggers ?? [],
        'locked': false,
        'alwaysOn': change['alwaysOn'] ?? old?.alwaysOn ?? false,
        'createdAt': old?.createdAt ?? nowMs(),
        'updatedAt': nowMs(),
        'version': (old?.version ?? 0) + 1,
      });
      byId[atom.id] = atom;
    }
    return byId.values.toList();
  }
}
