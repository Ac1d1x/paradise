import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../ai/compaction_types.dart';
import '../ai/conversation_model.dart';
import '../ai/content.dart';
import '../ai/errors.dart';
import '../ai/schema.dart';
import '../ai_config.dart';
import '../models.dart';
import 'recall_distill_result.dart';
import 'recall_models.dart';
import 'recall_scorer.dart';
import 'recall_store.dart';

class MemoryGardener {
  MemoryGardener(
      {required this.store,
      required this.nowMs,
      required this.nextId,
      required this.leadModelFor,
      required this.commit});

  final RecallStore store;
  final int Function() nowMs;
  final String Function() nextId;
  final ModelRef? Function(Chat chat) leadModelFor;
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
    // A deleted cursor is stale metadata. Resume from the confirmed prefix
    // boundary available in the current history so distillation can progress.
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

  Future<RecallDistillResult> distill({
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
        !store.settings.enabled ||
        !access.readsRole ||
        !store.loadReliable) {
      return const RecallDistillResult(RecallDistillStatus.disabled);
    }
    if (isRunning(chat.id)) {
      return const RecallDistillResult(RecallDistillStatus.busy);
    }
    final token = cancel ?? AiCancel();
    _jobs[chat.id] = (token: token, manual: manual);
    final completion = _completions[chat.id] = Completer<void>();
    var processedMessages = 0;
    var changedAtoms = 0;
    var changedAny = false;
    RecallDistillResult? earlyResult;
    bool valid() =>
        _accepting &&
        store.settings.enabled &&
        (manual || store.settings.autoDistillOnCompact) &&
        !token.cancelled &&
        owns() &&
        access == chat.persona.memoryAccess;
    try {
      while (valid()) {
        final target = ai.summaryTarget(
          settings,
          leadModelFor(chat),
          allowPool: false,
        );
        if (target == null) {
          earlyResult = const RecallDistillResult(RecallDistillStatus.noModel);
          break;
        }
        List<(String, int, bool, String)> slice() =>
            pending(chat, throughCheckpoint: !manual)
                .take(store.settings.distillBatchLimit)
                .map((m) => (m.id, m.time, m.out, m.text))
                .toList();
        final batch = slice();
        if (batch.isEmpty) {
          if (processedMessages == 0) {
            earlyResult = const RecallDistillResult(
              RecallDistillStatus.nothingNew,
            );
          }
          break;
        }
        final role = store.profile(chat.id);
        final global =
            access.writesGlobal ? store.profile(globalRecallScope) : null;
        // Local dates let the gardener fold repeated fact changes into one
        // dated evolution card instead of one card per event.
        final transcript = batch
            .map((m) =>
                '[${_localDate(m.$2)}] ${m.$3 ? "User" : chat.persona.name}: ${m.$4}')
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
        final topics = store.topics(chat.id);
        final topicList = topics.isEmpty
            ? ''
            : 'Known topic warehouses: ${jsonEncode([
                for (final topic in topics) {'id': topic.id, 'name': topic.name}
              ])}. Optionally set topicId on a new or changed card to file it into one of these warehouses; omit topicId to leave it ungrouped for later routing.';
        final prompt = '''
Role scope: ${chat.id}. Current core: ${role.core}
${global == null ? '' : 'Global scope: global. Current globalCore: ${global.core}. Global capacity left: ${store.remaining(globalRecallScope)}.'}
Writable cards: ${jsonEncode(cards.map((a) => a.toJson()).toList())}
$topicList
Only return changed fields. Optional core${global == null ? '' : ' and globalCore'} up to 250 characters each.
Required atoms array (empty for no changes). Each change has id (existing or "new"), scope, kind (fact/preference/event/relation), text (up to 600 characters), triggers (up to 16 strings, each <=60 characters), alwaysOn (pin only essential facts), optional topicId, or delete:true for an existing id.
Timeline rule: when the same fact or topic changes over time (moving cities, trip progress, status updates), keep ONE card and append dated evolution lines inside its text, like "2026-12-25: lived in Beijing\n2026-12-26: went to Tianjin". Keep every historically important place or keyword in triggers (up to 16) so any date can still hit the card. When a card would exceed 6-8 evolution lines or approach the 600-character limit, fold the earliest consecutive entries into one phase summary line and keep recent details explicit.
Prefer evolving existing cards over deleting. Use delete:true only for pure junk or a fully wrong card; never delete a user's real history. If a pinned (alwaysOn) card's fact has fully ended, set alwaysOn:false so it returns to the on-demand pool.
Prefer merging. Role capacity left: ${store.remaining(chat.id)}.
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
        if (result.error != null) {
          final error = result.error!.redacted(ai.allSecrets);
          earlyResult = RecallDistillResult(
            error.isAborted || token.cancelled
                ? RecallDistillStatus.cancelled
                : RecallDistillStatus.failed,
            error: error,
          );
          break;
        }
        if (!valid()) {
          earlyResult =
              const RecallDistillResult(RecallDistillStatus.cancelled);
          break;
        }
        final source = result.text;
        final diff = jsonDecode(source.substring(
            source.indexOf('{'), source.lastIndexOf('}') + 1)) as Map;
        final changes = diff['atoms'];
        if (changes is! List) throw const FormatException('Invalid atoms');
        final next = _apply(cards, changes, chat.id, access);
        final profileChanged =
            (diff['core'] is String && diff['core'] != role.core) ||
                (monologueEnabled &&
                    diff['monologue'] is String &&
                    diff['monologue'] != role.monologue);
        final globalChanged = global != null &&
            diff['globalCore'] is String &&
            diff['globalCore'] != global.core;
        final changedCount = _changedAtomCount(cards, next);
        final profile = RecallProfile.fromJson({
          ...role.toJson(),
          if (diff.containsKey('core')) 'core': diff['core'],
          if (monologueEnabled && diff.containsKey('monologue'))
            'monologue': diff['monologue'],
          'distilledThrough': batch.last.$1,
          'distilledAt': nowMs(),
          'version': role.version + 1,
        });
        if (global == null && diff.containsKey('globalCore')) {
          earlyResult = const RecallDistillResult(RecallDistillStatus.failed);
          break;
        }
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
        if (!ok) {
          earlyResult = const RecallDistillResult(RecallDistillStatus.conflict);
          break;
        }
        processedMessages += batch.length;
        changedAtoms += changedCount;
        changedAny =
            changedAny || changedCount > 0 || profileChanged || globalChanged;
        onCommitted();
        if (manual) break;
      }
    } on RecallConflict {
      earlyResult = const RecallDistillResult(RecallDistillStatus.conflict);
    } catch (error) {
      final converted = toAiError(error).redacted(ai.allSecrets);
      earlyResult = RecallDistillResult(
        converted.isAborted || token.cancelled
            ? RecallDistillStatus.cancelled
            : RecallDistillStatus.failed,
        error: converted,
      );
    } finally {
      _jobs.remove(chat.id);
      _completions.remove(chat.id);
      completion.complete();
    }
    if (token.cancelled && processedMessages == 0) {
      return const RecallDistillResult(RecallDistillStatus.cancelled);
    }
    if (processedMessages == 0) {
      return earlyResult ??
          const RecallDistillResult(RecallDistillStatus.nothingNew);
    }
    if (earlyResult != null &&
        (earlyResult.status == RecallDistillStatus.failed ||
            earlyResult.status == RecallDistillStatus.conflict ||
            earlyResult.status == RecallDistillStatus.cancelled ||
            earlyResult.status == RecallDistillStatus.noModel)) {
      return RecallDistillResult(
        earlyResult.status,
        processedMessages: processedMessages,
        changedAtoms: changedAtoms,
        hasMore: pending(chat, throughCheckpoint: !manual).isNotEmpty,
        error: earlyResult.error,
      );
    }
    return RecallDistillResult(
      changedAny ? RecallDistillStatus.updated : RecallDistillStatus.processed,
      processedMessages: processedMessages,
      changedAtoms: changedAtoms,
      hasMore: pending(chat, throughCheckpoint: !manual).isNotEmpty,
    );
  }

  int _changedAtomCount(List<RecallAtom> before, List<RecallAtom> after) {
    final old = {for (final atom in before) atom.id: atom};
    final next = {for (final atom in after) atom.id: atom};
    var changed = 0;
    for (final id in {...old.keys, ...next.keys}) {
      if (old[id]?.toJson().toString() != next[id]?.toJson().toString()) {
        changed++;
      }
    }
    return changed;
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
      // Optional topicId files the card into a known warehouse; a missing or
      // blank value keeps the previous membership (or null) instead of failing.
      final rawTopic = change['topicId'] is String
          ? (change['topicId'] as String).trim()
          : null;
      final topicId = old?.topicId ??
          (rawTopic == null || rawTopic.isEmpty ? null : rawTopic);
      final atom = RecallAtom.fromJson({
        'id': old?.id ?? nextId(),
        'scope': target,
        'text': (change['text'] as String).trim(),
        'kind': change['kind'] ?? old?.kind.name ?? 'fact',
        'triggers': change['triggers'] ?? old?.triggers ?? [],
        'locked': false,
        'alwaysOn': change['alwaysOn'] ?? old?.alwaysOn ?? false,
        if (topicId != null) 'topicId': topicId,
        'createdAt': old?.createdAt ?? nowMs(),
        'updatedAt': nowMs(),
        'version': (old?.version ?? 0) + 1,
      });
      byId[atom.id] = atom;
    }
    return byId.values.toList();
  }

  /// Local calendar date (yyyy-MM-dd) for a message timestamp, so the
  /// gardener can anchor evolution lines to the day they happened.
  @visibleForTesting
  static String localDateForTest(int ms) => _localDate(ms);

  static String _localDate(int ms) {
    final days = (ms < 100000000000 ? ms * 1000 : ms) ~/ 86400000;
    // Civil-from-days arithmetic; no Intl dependency needed for a date only.
    final z = days + 719468;
    final era = (z >= 0 ? z : z - 146096) ~/ 146097;
    final doe = z - era * 146097;
    final yoe = (doe - doe ~/ 1460 + doe ~/ 36524 - doe ~/ 146096) ~/ 365;
    final y = yoe + era * 400;
    final doy = doe - (365 * yoe + yoe ~/ 4 - yoe ~/ 100);
    final mp = (5 * doy + 2) ~/ 153;
    final d = doy - (153 * mp + 2) ~/ 5 + 1;
    final m = mp < 10 ? mp + 3 : mp - 9;
    final year = m <= 2 ? y + 1 : y;
    final mm = m.toString().padLeft(2, '0');
    final dd = d.toString().padLeft(2, '0');
    return '$year-$mm-$dd';
  }
}
