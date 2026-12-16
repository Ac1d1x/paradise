import 'dart:convert';

import '../../ai/compaction_types.dart';
import '../../ai/content.dart';
import '../../ai/conversation_model.dart';
import '../../ai/errors.dart';
import '../../ai/schema.dart';
import '../../ai/wire.dart';
import '../../ai_config.dart';
import '../../models.dart';
import '../memory.dart';

class DistillResult {
  const DistillResult({
    required this.ok,
    this.updated = false,
    this.error,
  });

  final bool ok;
  final bool updated;
  final String? error;
}

/// Sidecar memory + inner-monologue distiller (Codex / Claude Code pattern).
///
/// Runs asynchronously outside the main reply loop using the configured summary
/// model (or the chat's active model as fallback), merging new conversation
/// turns into:
/// - `globalProfile`: shared facts about the user
/// - `roleNote`: persona-specific relationship & shared history
/// - `monologue`: 1-2 short first-person sentences of the persona's inner state
class MemoryDistiller {
  MemoryDistiller({required this.nowMs});

  final int Function() nowMs;
  final Set<String> _inFlight = {};

  bool isRunning(String chatId) => _inFlight.contains(chatId);

  List<Msg> pendingMessages(Chat chat, ExternalMemory memory) {
    final real = [
      for (final m in chat.msgs)
        if (!m.service && !m.recalled && m.text.trim().isNotEmpty) m,
    ];
    if (real.isEmpty) return const [];
    final cursor = memory.cursorOf(chat.id);
    if (cursor.isEmpty) return real;
    final idx = real.lastIndexWhere((m) => m.id == cursor);
    if (idx >= 0) return real.sublist(idx + 1);
    final updatedAt = memory.updatedAtOf(chat.id);
    if (updatedAt > 0 && real.any((m) => m.time > 0)) {
      return [for (final m in real) if (m.time > updatedAt) m];
    }
    return real;
  }

  bool shouldRun(
    Chat chat,
    ExternalMemory memory, {
    int minNewMessages = 4,
    int minNewChars = 0,
    bool force = false,
  }) {
    if (_inFlight.contains(chat.id)) return false;
    final delta = pendingMessages(chat, memory);
    if (delta.isEmpty) return false;
    if (force) return true;
    if (delta.length < minNewMessages) return false;
    if (minNewChars > 0) {
      final chars = delta.fold<int>(0, (sum, m) => sum + m.text.trim().length);
      if (chars < minNewChars) return false;
    }
    return true;
  }

  Future<DistillResult> distill({
    required Chat chat,
    required ExternalMemory memory,
    required AiConfig aiConfig,
    required CompactionSettings compaction,
    required ModelRef? fallbackModel,
    int minNewMessages = 4,
    int minNewChars = 0,
    bool force = false,
    AiCancel? cancel,
  }) async {
    if (_inFlight.contains(chat.id)) {
      return const DistillResult(ok: true, updated: false);
    }
    final delta = pendingMessages(chat, memory);
    if (delta.isEmpty) {
      return const DistillResult(ok: true, updated: false);
    }
    if (!force) {
      if (delta.length < minNewMessages) {
        return const DistillResult(ok: true, updated: false);
      }
      if (minNewChars > 0) {
        final chars =
            delta.fold<int>(0, (sum, m) => sum + m.text.trim().length);
        if (chars < minNewChars) {
          return const DistillResult(ok: true, updated: false);
        }
      }
    }
    final target = _resolveModel(aiConfig, compaction, fallbackModel);
    if (target == null) {
      return const DistillResult(ok: false, error: 'no model available');
    }

    _inFlight.add(chat.id);
    try {
      // Bound transcript size so small summary models stay fast and cheap.
      final recent = delta.length > 40 ? delta.sublist(delta.length - 40) : delta;
      final transcript = recent
          .map((m) => '${m.out ? 'User' : chat.persona.name}: ${m.text.trim()}')
          .join('\n');
      final prompt = _buildUserPrompt(
        personaName: chat.persona.name,
        personaBio: chat.persona.bio,
        globalProfile: memory.globalProfile,
        roleNote: memory.roleNoteOf(chat.id),
        monologue: memory.monologueOf(chat.id),
        transcript: transcript,
      );
      final outcome = await aiConfig.gateway.runDirect(
        provider: target.provider,
        modelId: target.modelId,
        params: const ModelParams(
          temperature: 0.3,
          maxOutput: 1200,
          reasoning: ReasoningEffort.off,
        ),
        kind: 'memory',
        system: _systemPrompt,
        messages: [ChatTurn('user', [textPart(prompt)])],
        sessionId: 'memory:${chat.id}',
        cancel: cancel,
      );
      if (outcome.error != null) {
        return DistillResult(ok: false, error: outcome.error!.message);
      }
      final parsed = _parseResponse(outcome.text);
      if (parsed == null) {
        return const DistillResult(ok: false, error: 'invalid distiller JSON');
      }
      if (parsed.globalProfile != null) {
        memory.setGlobalProfile(parsed.globalProfile!);
      }
      if (parsed.roleMemory != null) {
        memory.setRoleNote(chat.id, parsed.roleMemory!);
      }
      if (parsed.innerMonologue != null) {
        memory.setMonologue(chat.id, parsed.innerMonologue!);
      }
      memory.setCursor(chat.id, recent.last.id, now: nowMs());
      return const DistillResult(ok: true, updated: true);
    } catch (e) {
      return DistillResult(ok: false, error: '$e');
    } finally {
      _inFlight.remove(chat.id);
    }
  }

  ({Provider provider, String modelId})? _resolveModel(
    AiConfig config,
    CompactionSettings cp,
    ModelRef? fallback,
  ) {
    if (cp.providerId.isNotEmpty && cp.modelId.isNotEmpty) {
      final p = findProvider(config.settings, cp.providerId);
      if (p != null &&
          p.enabled &&
          config.hasUsableKey(p.id) &&
          findModel(config.settings, p.id, cp.modelId) != null) {
        return (provider: p, modelId: cp.modelId);
      }
    }
    if (fallback != null) {
      final p = findProvider(config.settings, fallback.providerId);
      if (p != null && p.enabled && config.hasUsableKey(p.id)) {
        return (provider: p, modelId: fallback.modelId);
      }
    }
    final pool = activePool(config.settings);
    for (final entry in pool) {
      final p = findProvider(config.settings, entry.providerId);
      if (p != null && p.enabled && config.hasUsableKey(p.id)) {
        return (provider: p, modelId: entry.modelId);
      }
    }
    return null;
  }

  static const _systemPrompt =
      'You maintain concise external Markdown memory and a brief first-person '
      'inner monologue for a chat persona. Output strictly one JSON object '
      'with keys "global_profile", "role_memory", and "inner_monologue". '
      'No markdown fences or extra commentary outside the JSON.';

  static String _buildUserPrompt({
    required String personaName,
    required String personaBio,
    required String globalProfile,
    required String roleNote,
    required String monologue,
    required String transcript,
  }) =>
      '''
Persona: $personaName${personaBio.trim().isEmpty ? '' : ' (${personaBio.trim()})'}

Current global_profile (shared facts about the user across all chats, <= 1200 chars):
${globalProfile.trim().isEmpty ? '(empty)' : globalProfile.trim()}

Current role_memory (shared experiences, open promises, running jokes between this persona and the user, <= 1800 chars):
${roleNote.trim().isEmpty ? '(empty)' : roleNote.trim()}

Previous inner_monologue (1-2 short first-person sentences of how $personaName feels right now):
${monologue.trim().isEmpty ? '(empty)' : monologue.trim()}

New conversation turns:
$transcript

Instructions:
1. Update global_profile with durable user facts (name, schedule, preferences, boundaries) as crisp Markdown bullets. Keep still-valid existing facts; deduplicate and overwrite outdated ones.
2. Update role_memory with durable shared experiences, ongoing topics, and promises specific to this relationship as crisp Markdown bullets. Drop trivial chatter and completed items.
3. Write inner_monologue as 1-2 natural first-person sentences in $personaName's own voice describing their current private thought/feeling after this conversation. No numeric scores, no affection levels, no game labels.
4. Match the language of the conversation. Return valid JSON only:
{"global_profile":"...","role_memory":"...","inner_monologue":"..."}
''';

  static ({
    String? globalProfile,
    String? roleMemory,
    String? innerMonologue,
  })? _parseResponse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
    if (fence != null) text = fence.group(1)!.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(text.substring(start, end + 1));
      if (decoded is! Map) return null;
      return (
        globalProfile: decoded['global_profile'] is String
            ? decoded['global_profile'] as String
            : null,
        roleMemory: decoded['role_memory'] is String
            ? decoded['role_memory'] as String
            : null,
        innerMonologue: decoded['inner_monologue'] is String
            ? decoded['inner_monologue'] as String
            : null,
      );
    } catch (_) {
      return null;
    }
  }
}
