import 'content.dart' show ReasoningPart, ToolCallPart;
import 'errors.dart' show AiCancel, AiError;
import 'gateway.dart' show AiGateway;
import 'schema.dart' show ReasoningEffort;
import 'wire.dart' show ChatTurn, ToolSpec;

export 'content.dart' show ReasoningPart, ToolCallPart;
export 'errors.dart' show AiCancel, AiError, AiErrorKind;
export 'wire.dart' show ChatTurn, ToolSpec;

/// Lightweight reference to the model that executed or is executing a pass.
class ModelRef {
  const ModelRef({required this.providerId, required this.modelId});

  final String providerId;
  final String modelId;
}

abstract interface class ConversationModel {
  /// Returns a localized failure reason if no model is runnable, else null.
  String? unavailableReason();

  /// Runs one model pass; [onCompact] returns replacement history on success.
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<List<ChatTurn>?> Function(ModelRef?)? onCompact,
  });
}

class ConversationPass {
  const ConversationPass({
    this.text = '',
    this.toolCalls = const [],
    this.reasoningParts = const [],
    this.error,
    this.unavailableReason,
    this.finishReason,
  });

  final String text;
  final List<ToolCallPart> toolCalls;
  final List<ReasoningPart> reasoningParts;
  final AiError? error;
  final String? unavailableReason;
  final String? finishReason;

  bool get truncated => finishReason == 'length';
}

class GatewayConversationModel implements ConversationModel {
  const GatewayConversationModel({
    required AiGateway gateway,
    required String sessionId,
    this.overrideProviderId = '',
    this.overrideModelId = '',
    this.overrideReasoning,
    this.allowFallback = true,
    void Function(String)? onServing,
  })  : _gateway = gateway,
        _sessionId = sessionId,
        _onServing = onServing;

  final AiGateway _gateway;
  final String _sessionId;
  final String overrideProviderId;
  final String overrideModelId;
  final ReasoningEffort? overrideReasoning;
  final bool allowFallback;
  final void Function(String)? _onServing;

  @override
  String? unavailableReason() => _gateway.unavailableReason(
        sessionId: _sessionId,
        overrideProviderId: overrideProviderId,
        overrideModelId: overrideModelId,
        allowFallback: allowFallback,
      );

  @override
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<List<ChatTurn>?> Function(ModelRef?)? onCompact,
  }) async {
    final preReason = unavailableReason();
    final res = await _gateway.runPooled(
      system: system,
      messages: messages,
      tools: tools,
      cancel: cancel,
      sessionId: _sessionId,
      overrideProviderId: overrideProviderId,
      overrideModelId: overrideModelId,
      overrideReasoning: overrideReasoning,
      allowFallback: allowFallback,
      onTarget: (target) => _onServing?.call(target.modelId),
      onChunk: (chunk) {
        if (chunk.isText) {
          onText(chunk.delta);
        } else if (chunk.isReasoning && chunk.delta.isNotEmpty) {
          onReasoning?.call(chunk.delta);
        }
      },
      onCompact: onCompact == null
          ? null
          : (target) => onCompact(
                ModelRef(providerId: target.provider.id, modelId: target.modelId),
              ),
    );
    final err = res.error;
    return ConversationPass(
      text: res.text,
      toolCalls: res.toolCalls,
      reasoningParts: res.reasoningParts,
      error: err,
      finishReason: res.finishReason,
      unavailableReason: preReason != null && err?.isAborted != true
          ? (err?.message ?? preReason)
          : null,
    );
  }
}
