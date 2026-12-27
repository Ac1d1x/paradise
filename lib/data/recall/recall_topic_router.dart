import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../ai/content.dart' show textPart;
import '../ai/conversation_model.dart' show ModelRef;
import '../ai/errors.dart' show AiCancel;
import '../ai/schema.dart' show ModelParams, Provider;
import '../ai/wire.dart' show ChatTurn;
import '../ai_config.dart';
import 'recall_models.dart';
import 'recall_store.dart';
import 'recall_vector_store.dart';

/// Pure-local topic membership routing for the recall warehouse.
///
/// Centroids are derived on demand from [RecallVectorStore.loadValid] and are
/// never persisted: they are pure functions of committed card vectors plus the
/// topic name/summary, so a backup or restore cannot drift from the cards.
/// When no vectors exist (lexical-only mode or unloaded model) routing falls
/// back to lightweight lexical overlap against topic name + summary.
class RecallTopicRouter {
  RecallTopicRouter({
    required this.store,
    required this.vectors,
    required this.modelTag,
    required this.dimension,
    required this.minCosine,
  });

  final RecallStore store;
  final RecallVectorStore? vectors;
  final String modelTag;
  final int dimension;
  final double minCosine;

  // Test access to the collaborators for constructing threshold variants.
  @visibleForTesting
  RecallStore get storeForTest => store;
  @visibleForTesting
  RecallVectorStore? get vectorsForTest => vectors;

  // ---------------------------------------------------------------- vectors

  /// L2-normalized centroid per topic id, computed from member card vectors.
  /// Topics without any vector-bearing member are absent from the map.
  Future<Map<String, List<double>>> centroids(String scope) async {
    final rows = await _loadValid(scope);
    if (rows.isEmpty) return const {};
    final byTopic = <String, List<List<double>>>{};
    for (final atom in store.atoms(scope)) {
      if (atom.topicId == null) continue;
      final row = rows[atom.id];
      if (row == null) continue;
      (byTopic[atom.topicId!] ??= []).add(row);
    }
    final out = <String, List<double>>{};
    for (final entry in byTopic.entries) {
      final sum = List<double>.filled(dimension, 0);
      for (final vector in entry.value) {
        for (var i = 0; i < dimension; i++) {
          sum[i] += vector[i];
        }
      }
      final normalized = _normalize(sum);
      if (normalized != null) out[entry.key] = normalized;
    }
    return out;
  }

  Future<Map<String, List<double>>> _loadValid(String scope) async {
    final vectors = this.vectors;
    if (vectors == null) return const {};
    try {
      final rows = await vectors.loadValid(
          modelTag: modelTag, dimension: dimension, scopes: {scope});
      return {for (final row in rows) row.atomId: row.vector};
    } catch (_) {
      // Derived vectors are a cache; routing degrades to lexical matching.
      return const {};
    }
  }

  List<double>? _normalize(List<double> vector) {
    var norm = 0.0;
    for (final value in vector) {
      norm += value * value;
    }
    if (norm <= 0) return null;
    norm = math.sqrt(norm);
    return [for (final value in vector) value / norm];
  }

  double _cosine(List<double> a, List<double> b) {
    var dot = 0.0;
    for (var i = 0; i < a.length && i < b.length; i++) {
      dot += a[i] * b[i];
    }
    return dot;
  }

  // ---------------------------------------------------------------- routing

  /// Best matching topic for free text, by vector cosine or lexical overlap.
  /// Returns null when no topic clears the threshold.
  Future<String?> matchTopicsForText(
      String scope, String text, List<RecallTopic> topics) async {
    if (topics.isEmpty || text.trim().isEmpty) return null;
    final centers = await centroids(scope);
    if (centers.isEmpty) return _matchLexically(text, topics);
    final query = await _embedText(text);
    if (query == null) return _matchLexically(text, topics);
    String? best;
    var bestScore = 0.0;
    for (final topic in topics) {
      final centroid = centers[topic.id];
      if (centroid == null) continue;
      final score = _cosine(query, centroid);
      if (score > bestScore) {
        bestScore = score;
        best = topic.id;
      }
    }
    return bestScore >= minCosine ? best : null;
  }

  /// Route one new or changed card into the most relevant topic warehouse.
  /// Returns the matched topic id, or null when the card stays ungrouped.
  Future<String?> routeAtomToTopic(RecallAtom atom) async {
    if (atom.topicId != null) return atom.topicId;
    final topics = store.topics(atom.scope);
    if (topics.isEmpty) return null;
    return matchTopicsForText(atom.scope, atom.text, topics);
  }

  Future<List<double>?> _embedText(String text) async {
    final embedText = this.embedText;
    if (embedText == null) return null;
    try {
      final vector = await embedText(text);
      if (vector.length != dimension) return null;
      return _normalize(vector);
    } catch (_) {
      return null;
    }
  }

  /// Optional local embedder hook; null keeps routing lexical-only.
  Future<List<double>> Function(String text)? embedText;

  static final _lexicalRuns = RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]+|[\p{L}\p{N}]+',
    unicode: true,
  );
  static final _lexicalCjk = RegExp(
    r'^[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]',
    unicode: true,
  );

  static Set<String> _lexicalTerms(String text) {
    final terms = <String>{};
    for (final match in _lexicalRuns.allMatches(text.toLowerCase())) {
      final word = match[0]!;
      if (!_lexicalCjk.hasMatch(word)) {
        terms.add(word);
        continue;
      }
      final points = word.runes.toList();
      if (points.length == 1) terms.add(word);
      for (var i = 1; i < points.length; i++) {
        terms.add(String.fromCharCodes([points[i - 1], points[i]]));
      }
    }
    return terms;
  }

  String? _matchLexically(String text, List<RecallTopic> topics) {
    final terms = _lexicalTerms(text);
    if (terms.isEmpty) return null;
    String? best;
    var bestScore = 0;
    for (final topic in topics) {
      final document = _lexicalTerms('${topic.name} ${topic.summary}');
      if (document.isEmpty) continue;
      final overlap = terms.intersection(document).length;
      if (overlap > bestScore) {
        bestScore = overlap;
        best = topic.id;
      }
    }
    // A single shared bigram is too weak evidence for membership.
    return bestScore >= 2 ? best : null;
  }
}

/// Whole-warehouse curation driven by the gardener model.
///
/// Split out from [RecallTopicRouter] so the pure routing math stays testable
/// without an AI config, while [TopicCurator] owns model calls and commits.
class TopicCurator {
  TopicCurator({
    required this.store,
    required this.router,
    required this.targetFor,
    required this.ai,
    required this.nextId,
    required this.nowMs,
    required this.commit,
  });

  final RecallStore store;
  final RecallTopicRouter router;
  final ({Provider provider, String modelId})? Function(
          AiConfig ai, ModelRef? fallback)
      targetFor;
  final AiConfig? Function() ai;
  final String Function() nextId;
  final int Function() nowMs;
  final Future<bool> Function(Future<bool> Function()) commit;

  bool _curating = false;
  Future<void> _tail = Future.value();

  bool get isRunning => _curating;

  /// Number of cards above which a topic warehouse becomes eligible for a
  /// full-warehouse curation pass.
  int curateThreshold(int topicAtomCap) => topicAtomCap;

  /// Serialized curation tail so concurrent triggers queue instead of racing.
  Future<void> scheduleCurations(Iterable<String> topicIds,
      {required String scope, AiCancel? cancel}) {
    if (_stopped) return _tail;
    final ids = topicIds.toSet().toList();
    if (ids.isEmpty) return _tail;
    _tail = _tail.then((_) async {
      for (final id in ids) {
        if (_stopped) return;
        try {
          await curateTopic(scope: scope, topicId: id, cancel: cancel);
        } catch (_) {
          // A failed curation pass must never break the caller; the topic
          // simply stays oversized and can be curated again later.
        }
      }
    });
    return _tail;
  }

  bool _stopped = false;

  void stop() {
    _stopped = true;
  }

  /// Cards that reached the ungrouped buffer threshold.
  static const ungroupedCurateThreshold = 30;

  /// Curate one topic warehouse: dedupe, merge evolution cards, fold old
  /// timelines, and fission into two sub-topics when still over capacity.
  Future<bool> curateTopic(
      {required String scope, required String topicId, AiCancel? cancel}) async {
    if (_curating || _stopped) return false;
    final topic = store.topic(topicId);
    if (topic == null || topic.scope != scope) return false;
    final members =
        store.atomsByTopic(scope, topicId).where((a) => !a.locked).toList();
    final cap = store.settings.topicAtomCap;
    if (members.length < cap) return false;
    _curating = true;
    try {
      return await _run(topic, members, cancel: cancel);
    } finally {
      _curating = false;
    }
  }

  /// Build topics from the ungrouped buffer once it accumulates enough cards.
  Future<bool> curateUngrouped(String scope, {AiCancel? cancel}) async {
    if (_curating || _stopped) return false;
    final loose = store
        .atomsByTopic(scope, null)
        .where((a) => !a.locked && a.text.trim().isNotEmpty)
        .toList();
    final cap = store.settings.topicAtomCap;
    if (loose.length < math.min(TopicCurator.ungroupedCurateThreshold, cap)) {
      return false;
    }
    _curating = true;
    try {
      return await _runUngrouped(scope, loose, cancel: cancel);
    } finally {
      _curating = false;
    }
  }

  static const _curatorSystem =
      'Curate structured recall topic warehouses. Return one JSON object only.';

  /// Curate one topic warehouse: dedupe, merge evolution cards, fold old
  /// timeline steps, and fission into two sub-topics when still over cap.
  Future<bool> _run(
      RecallTopic topic, List<RecallAtom> members,
      {AiCancel? cancel}) async {
    final config = ai();
    if (config == null) return false;
    final target = targetFor(config, null);
    if (target == null) return false;
    final result = await config.gateway.runDirect(
        provider: target.provider,
        modelId: target.modelId,
        params: const ModelParams(temperature: 0.2, maxOutput: 4000),
        kind: 'memory',
        system: _curatorSystem,
        messages: [
          ChatTurn('user', [textPart(_curatePrompt(topic, members))])
        ],
        sessionId: 'recall-curate:${topic.id}',
        cancel: cancel);
    if (result.error != null || cancel?.cancelled == true) return false;
    final source = result.text;
    final json = jsonDecode(source.substring(
            source.indexOf('{'), source.lastIndexOf('}') + 1)) as Map;
    return _commitPlan(topic, members, json);
  }

  Future<bool> _runUngrouped(String scope, List<RecallAtom> loose,
      {AiCancel? cancel}) async {
    final config = ai();
    if (config == null) return false;
    final target = targetFor(config, null);
    if (target == null) return false;
    final result = await config.gateway.runDirect(
        provider: target.provider,
        modelId: target.modelId,
        params: const ModelParams(temperature: 0.2, maxOutput: 4000),
        kind: 'memory',
        system: _curatorSystem,
        messages: [
          ChatTurn('user', [textPart(_ungroupedPrompt(scope, loose))])
        ],
        sessionId: 'recall-curate:$scope:ungrouped',
        cancel: cancel);
    if (result.error != null || cancel?.cancelled == true) return false;
    final source = result.text;
    final json = jsonDecode(source.substring(
            source.indexOf('{'), source.lastIndexOf('}') + 1)) as Map;
    return _commitUngroupedPlan(scope, loose, json);
  }

  String _curatePrompt(RecallTopic topic, List<RecallAtom> members) {
    final cap = store.settings.topicAtomCap;
    return '''Topic warehouse "${topic.name}" has ${members.length} cards (limit $cap). Curate the full warehouse: merge duplicate cards, fold evolution history into single timeline cards, drop pure junk via delete:true.
Each card: {"id": ..., "action": "update"|"delete", "text": up to 600 characters, "triggers": up to 16, "alwaysOn": true|false}.
When the warehouse should split into two clearer sub-topics, also return "split": [{"name": up to 80 characters, "summary": up to 240 characters, "atomIds": [...]}] with exactly two halves covering every kept card id.
Cards:
${jsonEncode(members.map((a) => a.toJson()).toList())}''';
  }

  String _ungroupedPrompt(String scope, List<RecallAtom> loose) {
    return '''Uncategorized recall cards below need topics. Create one or more topics and assign every card a topicIndex.
Topic: {"name": up to 80 characters, "summary": up to 240 characters}. Card assignment: {"id": ..., "topicIndex": 0-based}.
Cards:
${jsonEncode(loose.map((a) => a.toJson()).toList())}''';
  }

  Future<bool> _commitPlan(
      RecallTopic topic, List<RecallAtom> members, Map json) async {
    final deleteIds = <String>{};
    final updates = <String, Map>{};
    final rawCards = json['cards'] as List?;
    if (rawCards == null) return false;
    for (final raw in rawCards.cast<Map>()) {
      final id = raw['id'] as String?;
      if (id == null || !members.any((a) => a.id == id)) return false;
      if (raw['action'] == 'delete') {
        deleteIds.add(id);
        continue;
      }
      updates[id] = raw;
    }
    // Every member must appear exactly once as update or delete.
    if (updates.length + deleteIds.length != members.length) return false;
    final halves = (json['split'] as List?)?.cast<Map>().toList();
    final fission = halves != null;
    if (fission) {
      if (halves.length != 2) return false;
      final assigned = <String>{};
      for (final half in halves) {
        final ids = (half['atomIds'] as List?)?.cast<String>() ?? const [];
        if (ids.isEmpty) return false;
        if (!ids.every((id) => updates.containsKey(id) && assigned.add(id))) {
          return false;
        }
      }
      if (assigned.length != updates.length) return false;
    }
    final nextAtoms = <RecallAtom>[];
    for (final member in members) {
      if (deleteIds.contains(member.id)) continue;
      final raw = updates[member.id]!;
      final text = (raw['text'] as String?)?.trim() ?? member.text;
      final triggers = (raw['triggers'] as List?)?.cast<String>() ?? member.triggers;
      final alwaysOn = raw['alwaysOn'] as bool? ?? member.alwaysOn;
      nextAtoms.add(RecallAtom.fromJson({
        ...member.toJson(),
        'text': text,
        'triggers': triggers,
        'alwaysOn': alwaysOn,
        'version': member.version + 1,
        if (!fission) 'topicId': member.topicId,
      }));
    }
    List<RecallTopic>? newTopics;
    if (fission) {
      newTopics = [
        for (final half in halves)
          RecallTopic(
              id: nextId(),
              scope: topic.scope,
              name: (half['name'] as String).trim(),
              summary: (half['summary'] as String?)?.trim() ?? '',
              updatedAt: nowMs()),
      ];
      final assigned = <RecallAtom>[];
      for (final atom in nextAtoms) {
        var index = -1;
        for (var i = 0; i < 2; i++) {
          final ids =
              (halves[i]['atomIds'] as List).cast<String>().toSet();
          if (ids.contains(atom.id)) index = i;
        }
        assigned.add(index < 0
            ? atom
            : atom.copyWith(topicId: newTopics[index].id));
      }
      nextAtoms
        ..clear()
        ..addAll(assigned);
    }
    final expectedTopicVersion = topic.version;
    final topicsLocked = newTopics;
    final ok = await commit(() async {
      // Per-atom optimistic saves: any conflict or missing row aborts the
      // whole pass and leaves the warehouse untouched for a later retry.
      if (fission) {
        for (final half in topicsLocked!) {
          await store.saveTopic(half);
        }
        for (final atom in nextAtoms) {
          await store.saveAtom(atom);
        }
        // Cards survive; only the oversized warehouse is dissolved.
        await store.deleteTopic(topic.id);
        return true;
      }
      for (final atom in nextAtoms) {
        await store.saveAtom(atom);
      }
      for (final id in deleteIds) {
        final atom = store.atom(id);
        if (atom != null) await store.deleteAtom(atom);
      }
      return true;
    });
    if (!ok) return false;
    // Bump the topic timestamp so UI ordering reflects the curation.
    if (!fission) {
      try {
        await store.saveTopic(RecallTopic(
            id: topic.id,
            scope: topic.scope,
            name: topic.name,
            summary: topic.summary,
            updatedAt: nowMs(),
            version: expectedTopicVersion + 1));
      } catch (_) {
        // A concurrent topic edit must not fail the whole curation.
        return true;
      }
    }
    return true;
  }

  Future<bool> _commitUngroupedPlan(
      String scope, List<RecallAtom> loose, Map json) async {
    final rawTopics = json['topics'] as List?;
    final assignments = json['assignments'] as List?;
    if (rawTopics == null || rawTopics.isEmpty || assignments == null) {
      return false;
    }
    final topics = <RecallTopic>[
      for (final raw in rawTopics.cast<Map>())
        RecallTopic(
            id: nextId(),
            scope: scope,
            name: ((raw['name'] as String?) ?? '').trim(),
            summary: ((raw['summary'] as String?) ?? '').trim(),
            updatedAt: nowMs()),
    ];
    if (topics.any((t) => t.name.isEmpty)) return false;
    final byId = {for (final atom in loose) atom.id: atom};
    final moves = <String, int>{};
    for (final raw in assignments.cast<Map>()) {
      final id = raw['id'] as String?;
      final index = raw['topicIndex'] as int?;
      if (id == null || index == null || !byId.containsKey(id)) return false;
      if (index < 0 || index >= topics.length) return false;
      if (!moves.containsKey(id)) moves[id] = index;
    }
    if (moves.isEmpty) return false;
    return await commit(() async {
      for (final topic in topics) {
        await store.saveTopic(topic);
      }
      for (final entry in moves.entries) {
        final atom = store.atom(entry.key);
        if (atom == null) continue;
        await store.saveAtom(atom.copyWith(
            topicId: topics[entry.value].id, version: atom.version + 1));
      }
      return true;
    });
  }
}
