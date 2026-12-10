import '../models.dart';
import 'engine/human_engine_prompt.dart';
import 'hub.dart';
import 'tools/human_tools_prompt.dart';

export 'engine/human_engine_prompt.dart' show humanEngineStaticPrompt;
export 'tools/human_tools_prompt.dart' show hasEditableWorld, humanToolsStaticPrompt;

/// Compatibility facade: the old single-call prompt, now composed from the
/// engine contract and the optional tool guidance. New callers should choose
/// the half that matches the switches they actually have on.
String humanStaticPrompt(HumanHub hub, Chat c, {required bool editableWorld}) =>
    [
      humanEngineStaticPrompt(hub, c, hasTools: true),
      humanToolsStaticPrompt(hub, c, editableWorld: editableWorld),
    ].join('\n\n');
