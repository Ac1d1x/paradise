import 'dart:math' show Random;
import '../ai/compaction.dart';
import '../ai/conversation_compaction.dart';
import '../ai/staged_compaction_state.dart';
import '../ai/conversation_model.dart';
import '../ai/prompt.dart';
import '../ai/schema.dart';
import '../ai/tokenizer.dart' show truncateHistory;
import '../models.dart';
import '../persona/persona_store.dart';
import '../recall/conversation_recall.dart';
import '../recall/recall_engine.dart';
import '../settings/store_settings.dart';
import '../skills/skill.dart';
import '../skills/skill_prompt.dart';
import '../skills/skill_store.dart';
import '../world_book/injector.dart';
import '../world_book/world_book.dart';
import '../world_book/world_store.dart';
import 'chat_host.dart';
import 'chat_persistence.dart';
import 'conversation_history.dart';
import 'conversation_world_tail.dart';
import 'reply_tool.dart';
import 'skill_tool.dart';

/// Pure read-only context assembly for a chat: model routing, system prompt,
/// world-book evaluation & single-turn cache, skills, history turns, and
/// compaction bridging.
class ConversationContext {
  ConversationContext({
    required this.personas,
    required this.settings,
    required this.skills,
    required this.worldBooks,
    required this.host,
    required this.persistence,
    required this.isHeadless,
  });

  final PersonaStore personas;
  final StoreSettings settings;
  final SkillStore skills;
  final WorldStore worldBooks;
  final ChatRuntimeHost host;
  final ChatPersistence persistence;
  final bool Function() isHeadless;
  final stagedCompactions = StagedCompactionState();
  void invalidateStaged(String chatId) => stagedCompactions.invalidate(chatId);

  // ------------------------------------------------------------------ models

  ModelRef? leadModelFor(Chat chat) {
    final config = host.ai;
    if (config == null) return null;
    final target = config.gateway.leadTarget(
      sessionId: chat.id,
      overrideProviderId: chat.persona.modelProvider,
      overrideModelId: chat.persona.modelId,
      allowFallback: chat.persona.modelFallback,
    );
    if (target == null) return null;
    return ModelRef(providerId: target.provider.id, modelId: target.modelId);
  }

  int? contextWindowFor(Chat chat) {
    final config = host.ai;
    final lead = leadModelFor(chat);
    if (config == null || lead == null) return null;
    final window =
        config.gateway.contextWindowFor(lead.providerId, lead.modelId);
    return window > 0 ? window : null;
  }

  ModelCaps capsFor(Chat chat) {
    final config = host.ai;
    if (config == null) return const ModelCaps();
    final p = chat.persona;
    var caps = const ModelCaps();
    if (p.hasModelOverride) {
      caps = caps | capsOf(config.settings, p.modelProvider, p.modelId);
      if (!p.modelFallback) return caps;
    }
    return caps | poolCaps(config.settings, config.settings.pool);
  }

  ConversationModel? modelFor(Chat chat, {bool trackServing = true}) {
    final config = host.ai;
    return config == null
        ? null
        : GatewayConversationModel(
            gateway: config.gateway,
            sessionId: chat.id,
            overrideProviderId: chat.persona.modelProvider,
            overrideModelId: chat.persona.modelId,
            overrideReasoning: chat.persona.modelReasoning,
            allowFallback: chat.persona.modelFallback,
            onServing: trackServing ? host.noteServing : null,
          );
  }

  // ----------------------------------------------------------- system & world

  String systemPrompt(Chat c, {WorldContext? snapshot}) {
    final card = personas.personaFor(c);
    final base = buildSystemPrompt(
      PromptInput(
        personaName: c.persona.name,
        personaPrompt:
            expandMacros(c.persona.prompt, c.persona.name, card.name),
        personaBio: c.persona.bio,
        personaExamples:
            expandMacros(c.persona.examples, c.persona.name, card.name),
        userName: card.name,
        userBio: personas.userBio,
        userDescription:
            expandMacros(card.description, c.persona.name, card.name),
        userPosition: card.position,
      ),
    );
    final world = snapshot ?? worldContextFor(c);
    final head = world.staticTextFor(EntryPosition.beforeChar);
    final mid = world.staticTextFor(EntryPosition.afterChar);
    final tail = world.staticTextFor(EntryPosition.bottomNote);
    final memory = persistence.recall == null
        ? ''
        : RecallEngine(persistence.recall!).staticMemory(c);
    return [
      if (head.isNotEmpty) head,
      base,
      if (memory.isNotEmpty) '[STABLE RECALL]\n$memory',
      if (mid.isNotEmpty) mid,
      if (tail.isNotEmpty) tail,
    ].join('\n\n');
  }

  WorldContext worldContextFor(Chat c, {List<String>? recentMessages}) {
    try {
      final books = [
        for (final book in worldBooks.resolve(c.persona.worldBookIds))
          book.copy(entries: [
            for (final entry in book.entries)
              if (!entry.content.contains('{{')) entry else
                entry.copy()..content = expandMacros(
                    entry.content, c.persona.name, personas.personaFor(c).name),
          ]),
      ];
      if (books.isEmpty) return WorldContext();
      final messages = recentMessages ?? worldHistoryText(c);
      if (messages.isEmpty &&
          books.every((b) => b.entries.every((e) => !e.constant))) {
        return WorldContext();
      }
      return WorldInjector.evaluate(
        books,
        recentMessages: messages,
        rng: Random(WorldInjector.seedFor(
          c.id,
          c.msgs.where((message) => !message.service).length,
        )),
        budgetChars: worldBooks.budgetChars,
      ).context;
    } catch (_) {
      return WorldContext();
    }
  }

  List<String> worldHistoryText(Chat c, {int max = 40}) {
    final real =
        c.msgs.where((m) => !m.service && m.text.trim().isNotEmpty).toList();
    final start = real.length > max ? real.length - max : 0;
    return [for (var i = start; i < real.length; i++) real[i].text];
  }

  void _injectDepth(Chat c, WorldContext world, List<ChatTurn> turns) {
    final card = personas.personaFor(c);
    if (card.position == PersonaPosition.atDepth) {
      injectPersonaDepth(
        turns,
        expandMacros(card.description, c.persona.name, card.name),
        depth: card.depth,
        role: card.role,
      );
    }
    try {
      for (final spec in world.turns()) {
        injectPersonaDepth(
          turns,
          spec.text,
          depth: spec.depth,
          role: switch (spec.roleName) {
            'user' => PersonaRole.user,
            'assistant' => PersonaRole.assistant,
            _ => PersonaRole.system,
          },
        );
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------------ skills

  List<Skill> skillsFor(Chat c) {
    try {
      return skills.resolveFor(c.persona.skillIds);
    } catch (_) {
      return const [];
    }
  }

  String skillFragmentFor(Chat c) {
    if (!settings.skillsEnabled) return '';
    final list = skillsFor(c);
    if (list.isEmpty) return '';
    try {
      return buildAvailableSkillsFragment(list);
    } catch (_) {
      return '';
    }
  }

  HTool? skillToolFor(Chat c) {
    if (!settings.skillsEnabled) return null;
    return readSkillTool(
      available: () => settings.skillsEnabled ? skillsFor(c) : const [],
      readSkill: skills.readSkill,
    );
  }

  // ----------------------------------------------------- history & compaction

  List<HistoryItem> _historyItems(Chat chat, Compaction? checkpoint) =>
      conversationHistoryItems(chat.msgs,
          stickerMeaning: host.stickerMeaning,
          companion: host.humanOn,
          checkpoint: checkpoint);

  Future<List<ChatTurn>> historyFor(Chat chat, {WorldContext? snapshot}) =>
      _renderHistory(chat, persistence.checkpoint(chat.id), snapshot);

  Future<List<ChatTurn>> _renderHistory(
      Chat chat, Compaction? checkpoint, WorldContext? snapshot) => withFileSamples(chat.msgs, () async {
    final turns = await buildConversationTurns(
      items: _historyItems(chat, checkpoint),
      messages: chat.msgs,
      checkpoint: checkpoint,
      capabilities: capsFor(chat),
      workspaceChatId: host.workspaceActive(chat) ? chat.id : null,
      injectDepth: (turns) =>
          _injectDepth(chat, snapshot ?? worldContextFor(chat), turns),
    );
    return renderRecallHistory(chat, turns, persistence.recall,
        world: snapshot ?? worldContextFor(chat));
  });

  Future<bool> prepareRecall(
    Chat chat, {
    required String? anchorId,
    required WorldContext world,
    required Set<String> visibleMessageIds,
  }) =>
      prepareRecallSnapshot(
        chat,
        persistence,
        anchorId: anchorId,
        world: world,
        visibleMessageIds: visibleMessageIds,
      );

  ConversationCompaction _compactionFor(Chat chat, [WorldContext? snapshot]) {
    final interaction = chat.human;
    return ConversationCompaction(
      chatId: chat.id,
      config: () => persistence.owns(chat) && identical(interaction, chat.human)
          ? host.ai
          : null,
      settings: () => settings.compaction,
      leadModel: () => leadModelFor(chat),
      systemPrompt: () => systemPrompt(chat, snapshot: snapshot),
      checkpoint: () => persistence.checkpoint(chat.id),
      commit: (expected, next, valid) =>
          persistence.commitCheckpoint(chat, expected, next, valid: valid),
      historyItems: () => _historyItems(chat, persistence.checkpoint(chat.id)),
      history: (checkpoint) => _renderHistory(chat, checkpoint, snapshot),
      staged: stagedCompactions.jobs,
      generation: () => stagedCompactions.generationOf(chat.id),
      headless: isHeadless,
      invalidate: () => invalidateStaged(chat.id),
    );
  }

  List<HistoryItem> uncompactedSliceFor(Chat chat) => compactableSlice(
        _historyItems(chat, persistence.checkpoint(chat.id)),
        persistence.checkpoint(chat.id),
      );

  Future<({List<ChatTurn> turns, bool compacted})> prepareHistory(
    Chat chat,
    String system, {
    WorldContext? snapshot,
    AiCancel? cancel,
  }) => withFileSamples(chat.msgs, () async {
    final world = snapshot ?? worldContextFor(chat);
    final res = await _compactionFor(chat, world).prepareWithStatus(
      system,
      cancel: cancel,
    );
    return (
      turns: _fitHistory(chat, world, res.turns, system),
      compacted: res.compacted
    );
  });

  // Measure the full checkpoint tail for compaction before cutting any turns.
  List<ChatTurn> _fitHistory(Chat chat, WorldContext world, List<ChatTurn> turns, String system) {
    return truncateHistory(attachWorldTail(chat, world, turns,
        recalledWorldIds: recalledWorldIds(chat, persistence.recall, world)),
        contextWindowFor(chat) ?? 0, system: system);
  }

  List<ChatTurn> applyRecall(Chat chat, String system, List<ChatTurn> turns, String anchor) =>
      truncateHistory(renderRequestHistory(chat, turns, persistence.recall,
          worldContextFor(chat), anchor),
          contextWindowFor(chat) ?? 0, system: system);

  Future<List<ChatTurn>> preparedHistory(Chat chat, String system,
          {AiCancel? cancel}) async =>
      (await prepareHistory(chat, system, cancel: cancel)).turns;

  Future<List<ChatTurn>?> compact(
    Chat chat,
    ModelRef? fallback, {
    String system = '',
    WorldContext? snapshot,
    AiCancel? cancel,
  }) async {
    final world = snapshot ?? worldContextFor(chat);
    final turns = await _compactionFor(chat, world).compact(
      fallback,
      cancel: cancel,
    );
    return turns == null ? null : _fitHistory(chat, world, turns, system);
  }

  Future<CompactionReport> compactForTest(Chat chat) =>
      _compactionFor(chat).inspect();
}
