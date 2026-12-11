import 'provider_types.dart';

// a turn carries text plus optionally a base64 image, so every adapter can pick
// its own envelope instead of guessing from a magic string

sealed class ContentPart {
  const ContentPart();
}

class TextPart extends ContentPart {
  const TextPart(this.text, {this.ephemeral = false});
  final String text;

  /// True for turn-local tail blocks (dynamic world lore, live context,
  /// wrap-up notices) that will not remain in future turns' history.
  final bool ephemeral;
}

// base64 image with its mime, loaded on demand and never written to storage
class ImagePart extends ContentPart {
  const ImagePart(this.data, this.mime, {this.pixelWidth, this.pixelHeight});
  final String data;
  final String mime;

  /// Resolution read out of the encoded header, null for a format nobody
  /// here can parse. Nothing on the wire reads these; they exist so the
  /// context estimate can price the picture the way the provider bills it,
  /// which is by pixel count rather than by byte count.
  final int? pixelWidth;
  final int? pixelHeight;
}

// base64 video with its mime, same on-demand loading as ImagePart. The three
// wire protocols do not send it today; it is kept as attachment/history data
// and every adapter drops it rather than sending an invalid text lead.
class VideoPart extends ContentPart {
  const VideoPart(this.data, this.mime, {this.seconds});
  final String data;
  final String mime;

  /// Length in whole seconds when the message recorded one. Video endpoints
  /// bill by sampled frame, so this is what the estimate needs; the byte
  /// length stands in when the clip came from somewhere that did not time it.
  final int? seconds;
}

/// A tool invocation the model asked for. Kept in the turn history so the next
/// request can replay it next to its result.
class ToolCallPart extends ContentPart {
  const ToolCallPart({required this.id, required this.name, required this.args});
  final String id;
  final String name;
  final Map<String, dynamic> args;
}

/// Provider reasoning carried across tool-loop turns.
///
/// The readable text is used by DeepSeek `reasoning_content` and Anthropic
/// `thinking`. Opaque replay data is only valid for the protocol, provider and
/// model that produced it, so converters drop the part when any of those stop
/// matching.
class ReasoningPart extends ContentPart {
  const ReasoningPart(
    this.text, {
    this.signature,
    this.encrypted,
    this.itemId,
    this.redacted,
    this.providerKind,
    this.sourceProvider,
    this.sourceModel,
  });

  final String text;
  final String? signature;
  final String? encrypted;
  final String? itemId;
  final String? redacted;
  final ProviderKind? providerKind;
  final String? sourceProvider;
  final String? sourceModel;

  bool belongsTo(ProviderKind kind, String providerId, String modelId) =>
      providerKind == kind &&
      (sourceProvider == null || sourceProvider == providerId) &&
      (sourceModel == null || sourceModel == modelId);
}

class ToolResultPart extends ContentPart {
  const ToolResultPart({required this.callId, required this.name, required this.result, this.isError = false, this.images = const []});
  final String callId;
  final String name;
  final String result;
  final bool isError;

  /// Images returned alongside the text result. Protocols that cannot attach
  /// an image to a tool result fall back to [result] alone.
  final List<ImagePart> images;
}

ContentPart textPart(String text) => TextPart(text);

String partsToText(List<ContentPart> parts) => parts.whereType<TextPart>().map((p) => p.text).join('\n\n');
