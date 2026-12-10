import 'adapter.dart' show ChatTurn;
import 'chain.dart' show ChainEventKind, ChainOptions;
import 'content.dart' show ReasoningPart, ToolCallPart;
import 'errors.dart' show AiCancel, AiError, AiErrorKind;
import 'gateway.dart' show AiGateway;
import 'provider_model.dart' show ChainNode, ModelParams;
import 'tool_wire.dart' show ToolSpec;

export 'adapter.dart' show ChatTurn;
export 'content.dart' show ReasoningPart, ToolCallPart;
export 'errors.dart' show AiCancel, AiError, AiErrorKind;
export 'provider_model.dart' show ChainNode;
export 'tool_wire.dart' show ToolSpec;

abstract interface class ConversationModel {
  /// Returns the current route failure, or null if a route is available.
  String? unavailableReason();

  /// The caller may update [messages] in place during [onCompact].
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<void> Function(ChainNode?)? onCompact,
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

  /// The routing failure reported by this pass, not a new availability check.
  final String? unavailableReason;

  /// Provider-normalized stop reason for this pass.
  final String? finishReason;

  bool get truncated => finishReason == 'length';
}

class GatewayConversationModel implements ConversationModel {
  const GatewayConversationModel({
    required AiGateway gateway,
    required List<ChainNode> Function() nodes,
    required String sessionId,
    void Function(String)? onServing,
  })  : _gateway = gateway,
        _nodes = nodes,
        _sessionId = sessionId,
        _onServing = onServing;

  final AiGateway _gateway;
  final List<ChainNode> Function() _nodes;
  final String _sessionId;
  final void Function(String)? _onServing;

  @override
  String? unavailableReason() {
    final plan = _gateway.plan(nodes: _nodes());
    return plan.runnable ? null : _gateway.unavailableMessage(plan);
  }

  @override
  Future<ConversationPass> runPass({
    required String system,
    required List<ChatTurn> messages,
    List<ToolSpec> tools = const [],
    required AiCancel cancel,
    required void Function(String) onText,
    void Function(String)? onReasoning,
    Future<void> Function(ChainNode?)? onCompact,
  }) async {
    final plan = _gateway.plan(nodes: _nodes());
    var attemptNode = plan.targets.firstOrNull?.node;
    final outcome = await _gateway.run(
      plan: plan,
      system: system,
      messages: messages,
      tools: tools,
      options: ChainOptions(
        cancel: cancel,
        sessionId: _sessionId,
        onChunk: (chunk) {
          if (chunk.isText) {
            onText(chunk.delta);
          } else if (chunk.isReasoning && chunk.delta.isNotEmpty) {
            onReasoning?.call(chunk.delta);
          }
        },
        onEvent: (event) {
          final node = event.node;
          if (event.kind != ChainEventKind.node || node == null) return;
          attemptNode = node;
          _onServing?.call(node.modelId);
        },
        onCompact: onCompact == null ? null : () => onCompact(attemptNode),
      ),
    );
    final error = outcome.error;
    return ConversationPass(
      text: outcome.text,
      toolCalls: outcome.toolCalls,
      reasoningParts: outcome.reasoningParts,
      error: error,
      finishReason: outcome.finishReason,
      unavailableReason: plan.runnable || error?.kind == AiErrorKind.aborted
          ? null
          : error?.message,
    );
  }
}

List<ChainNode> conversationChain(
  List<ChainNode> chain, {
  required String conversationId,
  required String providerId,
  required String modelId,
  required bool allowFallback,
}) {
  final enabled = chain.where((node) => node.enabled);
  final overrideProviderId = providerId.trim();
  final overrideModelId = modelId.trim();
  if (overrideProviderId.isEmpty || overrideModelId.isEmpty) {
    return enabled.toList();
  }

  bool matchesOverride(ChainNode node) =>
      node.providerId == overrideProviderId && node.modelId == overrideModelId;
  final defaults = enabled.where(matchesOverride).firstOrNull;
  return [
    ChainNode(
      id: 'persona_$conversationId',
      providerId: overrideProviderId,
      modelId: overrideModelId,
      retries: 1,
      params: defaults?.params ?? ModelParams.none,
      net: defaults?.net,
    ),
    if (allowFallback) ...enabled.where((node) => !matchesOverride(node)),
  ];
}
