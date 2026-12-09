import '../ai/tool_wire.dart';

class HTool {
  HTool(
    this.name,
    this.description,
    this.props,
    this.run, {
    this.required = const [],
    this.external = false,
  });

  final String name;
  final String description;
  final Map<String, dynamic> props;
  final List<String> required;
  final bool external;
  final Future<String> Function(Map<String, dynamic> args) run;

  ToolSpec get spec => ToolSpec(
        name: name,
        description: description,
        parameters: {
          'type': 'object',
          'properties': props,
          if (required.isNotEmpty) 'required': required,
        },
      );
}
