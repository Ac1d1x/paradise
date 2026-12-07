import '../ai_config.dart';
import 'adapter.dart';
import 'chain.dart';
import 'errors.dart';
import 'fetcher.dart';
import 'health.dart';
import 'provider_model.dart';
import 'request_log.dart';
import 'router.dart';
import 'tool_wire.dart';

class AiGateway {
  AiGateway(this._config);

  final AiConfig _config;

  HealthBook get health => _config.health;
  RequestLog get log => _config.requestLog;

  RoutePlan plan({List<ChainNode>? nodes}) => throw UnimplementedError();

  Future<ChainOutcome> run({required RoutePlan plan, required String system, required List<ChatTurn> messages,
    List<ToolSpec> tools = const [], required ChainOptions options, String kind = 'chat'}) => throw UnimplementedError();

  Future<String> complete({Provider? provider, String? key, String? model, RoutePlan? plan,
    required String system, required List<ChatTurn> messages, AiCancel? cancel}) => throw UnimplementedError();

  Future<ProbeResult> probe(Provider provider, {String? keyId, String? model, String? draftKey, AiCancel? cancel}) =>
      throw UnimplementedError();

  Future<ModelListResult> listModels(Provider provider, {String? keyId, String? draftKey, AiCancel? cancel}) =>
      throw UnimplementedError();
}

class ProbeResult {
  const ProbeResult({required this.ok, required this.latencyMs, this.replySnippet, this.error});

  final bool ok;
  final int latencyMs;
  final String? replySnippet;
  final AiError? error;
}
