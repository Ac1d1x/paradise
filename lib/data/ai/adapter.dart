import 'content.dart';
import 'errors.dart';
import 'provider_model.dart';
import 'router.dart';
import 'tool_wire.dart';

/// Provider-reported token accounting, normalized across protocols.
class TokenUsage {
  const TokenUsage({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.cacheReadTokens = 0,
    this.cacheWriteTokens = 0,
  });

  final int inputTokens;
  final int outputTokens;
  final int cacheReadTokens;
  final int cacheWriteTokens;

  bool get isEmpty =>
      inputTokens == 0 &&
      outputTokens == 0 &&
      cacheReadTokens == 0 &&
      cacheWriteTokens == 0;

  TokenUsage merge(TokenUsage other) => TokenUsage(
        inputTokens: other.inputTokens > 0 ? other.inputTokens : inputTokens,
        outputTokens: other.outputTokens > 0 ? other.outputTokens : outputTokens,
        cacheReadTokens:
            other.cacheReadTokens > 0 ? other.cacheReadTokens : cacheReadTokens,
        cacheWriteTokens: other.cacheWriteTokens > 0
            ? other.cacheWriteTokens
            : cacheWriteTokens,
      );
}

// a stream produces either visible text or a reasoning trace, they are kept apart
// so a thinking model never leaks its scratchpad into the message bubble
class StreamChunk {
  const StreamChunk.text(this.delta)
      : reasoning = false,
        call = null,
        finishReason = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null,
        usage = null;
  const StreamChunk.reasoning(
    this.delta, {
    this.reasoningIndex = 0,
    this.signature,
    this.encrypted,
    this.itemId,
    this.redacted,
  })  : reasoning = true,
        call = null,
        usage = null,
        finishReason = null;
  const StreamChunk.tool(ToolCallPart this.call)
      : delta = '',
        reasoning = false,
        finishReason = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null,
        usage = null;
  const StreamChunk.finish(String this.finishReason)
      : delta = '',
        reasoning = false,
        call = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null,
        usage = null;
  const StreamChunk.usage(TokenUsage this.usage)
      : delta = '',
        reasoning = false,
        call = null,
        finishReason = null,
        reasoningIndex = 0,
        signature = null,
        encrypted = null,
        itemId = null,
        redacted = null;

  final String delta;
  final bool reasoning;

  /// Set when the model asked for a tool, delta is empty in that case
  final ToolCallPart? call;

  /// Provider-normalized stop reason, e.g. `length`, `stop`, `tool_calls`.
  final String? finishReason;

  /// Reasoning metadata is only meaningful while [isReasoning] is true.
  final int reasoningIndex;
  final String? signature;
  final String? encrypted;
  final String? itemId;
  final String? redacted;
  final TokenUsage? usage;

  bool get isFinish => finishReason != null;
  bool get isUsage => usage != null;
  bool get isText =>
      !reasoning && call == null && finishReason == null && usage == null;
  bool get isReasoning => reasoning;

  @override
  String toString() => call != null ? 'tool:${call!.name}' : (reasoning ? 'r:$delta' : 't:$delta');
}

class ChatTurn implements ChatTurnLike {
  const ChatTurn(this.role, this.content, {this.sourceId});
  @override
  final String role;
  @override
  final List<ContentPart> content;

  // the message this turn came from so attachments can be matched back
  final String? sourceId;
}

class StreamRequest {
  const StreamRequest({
    required this.provider,
    required this.key,
    required this.model,
    required this.system,
    required this.messages,
    required double temperature,
    required int maxOutput,
    this.params = ModelParams.none,
    this.net = const NetPolicy(),
    this.cancel,
    this.tools = const [],
    this.settings,
    this.sessionId,
    this.supportsVision = false,
  })  : _defaultTemperature = temperature,
        _defaultMaxOutput = maxOutput;

  final List<ToolSpec> tools;
  final Provider provider;
  final ResolvedKey key;
  final String model;
  final String system;
  final List<ChatTurn> messages;
  final ModelParams params;
  final NetPolicy net;
  final AiCancel? cancel;

  final double _defaultTemperature;
  final int _defaultMaxOutput;

  double get temperature => params.temperature ?? _defaultTemperature;
  int get maxOutput => params.maxOutput ?? _defaultMaxOutput;

  /// Carries the global user agent and global headers down to the wire.
  final AiSettings? settings;

  /// A stable per conversation id, handed to the provider's session header
  /// when it names one. Only constancy matters, the value is never parsed.
  final String? sessionId;

  /// Whether the selected provider/model can see images. Wire adapters use
  /// this when deciding whether a tool result may carry an image block.
  final bool supportsVision;
}

abstract class ProviderAdapter {
  Stream<StreamChunk> stream(StreamRequest req);
}

final _openThink = RegExp(r'<\s*(think|thought)\s*>', caseSensitive: false);
final _closeThink = RegExp(r'<\s*/\s*(think|thought)\s*>', caseSensitive: false);
const _tagStems = ['<think', '</think', '<thought', '</thought'];

// length of the tail that could still grow into a tag
// an exact prefix test so short text is never held back by mistake
int _partialTagLength(String buffer) {
  final max = buffer.length < 12 ? buffer.length : 12;
  for (var len = max; len > 0; len--) {
    final tail = buffer.substring(buffer.length - len).toLowerCase();
    for (final stem in _tagStems) {
      if (stem.startsWith(tail)) return len;
    }
  }
  return 0;
}

// many openai compatible gateways inline the chain of thought in the text body
// this splits it out so the reasoning never leaks into the visible message
class ThinkSplitter {
  bool _thinking = false;
  String _hold = '';

  ({String reasoning, String text}) push(String delta) {
    var buffer = _hold + delta;
    _hold = '';
    final reasoning = StringBuffer();
    final text = StringBuffer();
    for (;;) {
      if (_thinking) {
        final m = _closeThink.firstMatch(buffer);
        if (m == null) {
          final keep = _partialTagLength(buffer);
          final cut = buffer.length - keep;
          reasoning.write(buffer.substring(0, cut));
          _hold = buffer.substring(cut);
          break;
        }
        reasoning.write(buffer.substring(0, m.start));
        buffer = buffer.substring(m.start + m.group(0)!.length);
        _thinking = false;
        continue;
      }
      final m = _openThink.firstMatch(buffer);
      if (m == null) {
        final keep = _partialTagLength(buffer);
        final cut = buffer.length - keep;
        text.write(buffer.substring(0, cut));
        _hold = buffer.substring(cut);
        break;
      }
      text.write(buffer.substring(0, m.start));
      buffer = buffer.substring(m.start + m.group(0)!.length);
      _thinking = true;
    }
    return (reasoning: reasoning.toString(), text: text.toString());
  }

  // an unclosed think block is normal mid stream so the tail is released on flush
  ({String reasoning, String text}) flush() {
    final rest = _hold;
    _hold = '';
    return (reasoning: '', text: _thinking ? '' : rest);
  }
}

// a turn with nothing at all carries no signal
List<ChatTurn> makeTurns(List<ChatTurn> messages) => messages
    .where((m) => m.content.any((part) => switch (part) {
          TextPart(:final text) => text.trim().isNotEmpty,
          ImagePart(:final data) => data.isNotEmpty,
          VideoPart(:final data) => data.isNotEmpty,
          ReasoningPart(:final text, :final signature, :final encrypted, :final redacted) =>
            text.trim().isNotEmpty || signature != null || encrypted != null || redacted != null,
          ToolCallPart() => true,
          ToolResultPart() => true,
        }))
    .toList();

/// Resolves blank paths and the legacy generic default to the protocol default.
String chatPathFor(Provider provider) {
  final path = provider.chatPath.trim();
  return path.isEmpty || path == defaultChatPath(ProviderKind.openaiChat) ? defaultChatPath(provider.kind) : path;
}

String defaultChatPath(ProviderKind kind) => switch (kind) {
      ProviderKind.openaiChat => '/chat/completions',
      ProviderKind.openaiResponses => '/responses',
      ProviderKind.anthropic => '/messages',
    };
