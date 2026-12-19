import 'dart:async';

import '../ai/content.dart';
import '../ai/errors.dart';
import '../ai/wire.dart';

enum ToolPerm { allow, ask, deny }

ToolPerm permOf(String? raw) => ToolPerm.values.firstWhere(
      (permission) => permission.name == raw,
      orElse: () => ToolPerm.allow,
    );

/// A tool result before it is attached to the transcript.
///
/// Most tools only return text. A vision tool also returns the image blocks
/// that should travel with it; keeping them out of [text] means a text-only
/// model can still read the result without receiving base64 noise.
class ToolRunResult {
  const ToolRunResult(this.text, {this.images = const [], this.isError = false});
  final String text;
  final List<ImagePart> images;
  final bool isError;
}

class HTool {
  // Parallel calls have separate deadlines and share only their parent run.
  static final _cancelKey = Object();
  static AiCancel? get cancellation => Zone.current[_cancelKey] as AiCancel?;
  Future<ToolRunResult> invoke(Map<String, dynamic> args, AiCancel cancel) =>
      runZoned(() => runResult(args), zoneValues: {_cancelKey: cancel});

  HTool(
    this.name,
    this.description,
    this.props,
    Future<String> Function(Map<String, dynamic> args) run, {
    this.required = const [],
    this.external = false,
  })  : _textRun = run,
        _richRun = null;

  /// Builds a tool that can return images as well as text.
  HTool.rich(
    this.name,
    this.description,
    this.props,
    Future<ToolRunResult> Function(Map<String, dynamic> args) run, {
    this.required = const [],
    this.external = false,
  })  : _textRun = null,
        _richRun = run;

  final String name;
  final String description;
  final Map<String, dynamic> props;
  final List<String> required;
  final bool external;
  final Future<String> Function(Map<String, dynamic> args)? _textRun;
  final Future<ToolRunResult> Function(Map<String, dynamic> args)? _richRun;

  /// Text-only compatibility entry point used by existing tools and tests.
  Future<String> run(Map<String, dynamic> args) async {
    final rich = _richRun;
    if (rich != null) return (await rich(args)).text;
    return _textRun!(args);
  }

  Future<ToolRunResult> runResult(Map<String, dynamic> args) async {
    final rich = _richRun;
    if (rich != null) return rich(args);
    return ToolRunResult(await _textRun!(args));
  }

  ToolSpec get spec => ToolSpec(
        name: name,
        description: description,
        parameters: normalizeToolParameters(props, required),
      );
}
