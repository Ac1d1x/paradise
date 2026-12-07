import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/adapter.dart';
import 'package:paradise/data/ai/endpoint_probe.dart';
import 'package:paradise/data/ai/fetcher.dart';
import 'package:paradise/data/ai/provider_model.dart';

void main() {
  group('normalizeBaseUrl', () {
    const cases = {
      '  api.deepseek.com/v1/chat/completions///  ': 'https://api.deepseek.com/v1',
      'https://api.openai.com/v1/responses/': 'https://api.openai.com/v1',
      'https://api.anthropic.com/v1/messages': 'https://api.anthropic.com/v1',
      'generativelanguage.googleapis.com/v1beta/models/': 'https://generativelanguage.googleapis.com/v1beta',
      'http://127.0.0.1:8080/models': 'http://127.0.0.1:8080',
      'https://relay.example/v1/my-models///': 'https://relay.example/v1/my-models',
      'https://relay.example/v1/responses/?tenant=a': 'https://relay.example/v1?tenant=a',
      '//relay.example/api/': 'https://relay.example/api',
      '   ': '',
    };
    for (final entry in cases.entries) {
      test('normalizes ${entry.key}', () => expect(normalizeBaseUrl(entry.key), entry.value));
    }
  });

  group('guessProtocol', () {
    const cases = {
      'https://api.anthropic.com/v1': ProviderKind.anthropic,
      'anthropic.com/v1/responses': ProviderKind.anthropic,
      'https://generativelanguage.googleapis.com/v1beta/models': ProviderKind.gemini,
      ' relay.example/v1/responses/?tenant=a#debug ': ProviderKind.openaiResponses,
      'relay.example/v1/chat/completions': ProviderKind.openaiChat,
      'https://anthropic.com.relay.example/v1': ProviderKind.openaiChat,
      'https://relay.example/v1?path=/responses': ProviderKind.openaiChat,
      '': ProviderKind.openaiChat,
    };
    for (final entry in cases.entries) {
      test('guesses from ${entry.key}', () => expect(guessProtocol(entry.key), entry.value));
    }
  });

  group('chat paths', () {
    const defaults = {
      ProviderKind.openaiChat: '/chat/completions',
      ProviderKind.openaiResponses: '/responses',
      ProviderKind.anthropic: '/messages',
      ProviderKind.gemini: '/models',
    };
    for (final entry in defaults.entries) {
      test('${entry.key.name} resolves omitted, blank and legacy paths', () {
        final provider = Provider.defaults(id: 'fixture', name: 'Fixture', kind: entry.key);
        expect(defaultChatPath(entry.key), entry.value);
        expect(chatPathFor(provider), entry.value);
        expect(chatPathFor(provider..chatPath = '  '), entry.value);
        expect(chatPathFor(provider..chatPath = '/chat/completions'), entry.value);
        expect(chatPathFor(provider..chatPath = ' /gateway/chat?tenant=a '), '/gateway/chat?tenant=a');
      });
    }

    test('a non-default path is not replaced just because another protocol uses it', () {
      final provider = Provider.defaults(
        id: 'fixture', name: 'Fixture', kind: ProviderKind.openaiResponses, chatPath: '/messages',
      );
      expect(chatPathFor(provider), '/messages');
      provider.chatPath = 'https://relay.example/v1/chat/completions';
      expect(chatPathFor(provider), provider.chatPath);
    });
  });

  group('joinUrl', () {
    test('adds the path before the query preserved by normalization', () {
      final base = normalizeBaseUrl('relay.example/v1/responses?tenant=oak');
      expect(joinUrl(base, '/models'), 'https://relay.example/v1/models?tenant=oak');
    });

    test('endpoint query overrides matching names and keeps other repeated parameters', () {
      final url = Uri.parse(joinUrl(
        'https://relay.example/v1/?tenant=old&tag=one&tag=two#base-fragment',
        '/models?tenant=new&limit=10#endpoint-fragment',
      ));
      expect(url.path, '/v1/models');
      expect(url.queryParametersAll, {'tenant': ['new'], 'tag': ['one', 'two'], 'limit': ['10']});
      expect(url.hasFragment, isFalse);
    });

    test('an absolute override retains its own authority and inherits the base query', () {
      final url = joinUrl('https://relay.example/v1?tenant=oak#base', 'https://edge.example/custom?limit=10#override');
      expect(url, 'https://edge.example/custom?tenant=oak&limit=10');
    });

    test('does not add a path for a query-only override or re-encode a single query', () {
      expect(joinUrl('https://relay.example/v1/#base', '?tenant=live#override'), 'https://relay.example/v1?tenant=live');
      expect(joinUrl('https://relay.example/v1%2Ftenant/?tenant=oak%20tree', '/models'),
          'https://relay.example/v1%2Ftenant/models?tenant=oak%20tree');
    });
  });
}
