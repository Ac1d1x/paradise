import 'provider_model.dart';

final _scheme = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);
final _trailingSlashes = RegExp(r'/+$');
final _endpointSuffix = RegExp(r'/(?:chat/completions|responses|messages|models)$');

String _withScheme(String raw) {
  if (_scheme.hasMatch(raw) || raw.isEmpty) return raw;
  return raw.startsWith('//') ? 'https:$raw' : 'https://$raw';
}

String normalizeBaseUrl(String raw) {
  final url = _withScheme(raw.trim());
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasAuthority) return url.replaceFirst(_trailingSlashes, '');
  final path = uri.path.replaceFirst(_trailingSlashes, '').replaceFirst(_endpointSuffix, '');
  return uri.replace(path: path.replaceFirst(_trailingSlashes, '')).toString();
}

ProviderKind guessProtocol(String baseUrl) {
  final uri = Uri.tryParse(_withScheme(baseUrl.trim()));
  final host = uri?.host ?? '';
  if (host == 'anthropic.com' || host.endsWith('.anthropic.com')) return ProviderKind.anthropic;
  if (host == 'generativelanguage.googleapis.com') return ProviderKind.gemini;
  if (uri?.path.replaceFirst(_trailingSlashes, '').endsWith('/responses') ?? false) {
    return ProviderKind.openaiResponses;
  }
  return ProviderKind.openaiChat;
}
