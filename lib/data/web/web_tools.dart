import '../ai/errors.dart';
import '../conversation/reply_tool.dart';
import 'web_client.dart';
import 'web_config.dart';
import 'web_html.dart';

/// Builds standalone `web_search` and `web_fetch` tools powered by Exa.
List<HTool> buildWebTools({
  required WebConfig config,
  WebClient? client,
  AiCancel? cancel,
}) {
  if (!config.enabled) return const [];
  WebClient http() => client ?? WebClient(cancel: HTool.cancellation ?? cancel);

  return [
    HTool(
      'web_search',
      'Search the web for current info. Returns titles, URLs, and snippets; use web_fetch for full text.',
      {
        'query': {
          'type': 'string',
          'description': 'Search query.',
        },
        'max_results': {
          'type': 'integer',
          'description': 'Max results (1-8, default 5).',
        },
      },
      (args) async {
        final query = '${args['query'] ?? ''}'.trim();
        if (query.isEmpty) throw ArgumentError('query is required');
        final maxResults = args['max_results'] is num
            ? (args['max_results'] as num).round()
            : 5;
        try {
          final hits = await http().search(
            query,
            maxResults: maxResults,
          );
          if (hits.isEmpty) return 'No search results for "$query".';
          final lines = <String>[
            'Search results (${config.engine.name}) for "$query":',
          ];
          for (var i = 0; i < hits.length; i++) {
            final h = hits[i];
            lines.add('');
            lines.add('[${i + 1}] ${h.title}');
            if (h.url.isNotEmpty) lines.add('URL: ${h.url}');
            if (h.snippet.isNotEmpty) lines.add(h.snippet);
          }
          return lines.join('\n');
        } on WebSearchException catch (e) {
          throw WebSearchException(e.message);
        } catch (e) {
          throw WebSearchException('web search failed ($e)');
        }
      },
      required: const ['query'],
    ),
    HTool(
      'web_fetch',
      'Fetch readable Markdown from an http(s) URL.',
      {
        'url': {
          'type': 'string',
          'description': 'http(s) URL.',
        },
      },
      (args) async {
        final url = '${args['url'] ?? ''}'.trim();
        if (url.isEmpty) throw ArgumentError('url is required');
        try {
          final page = await http().fetch(
            url,
            jsFallback: config.jsFallback,
          );
          final out = <String>[
            if (page.title.isNotEmpty) '# ${page.title}',
            'URL: ${page.url}',
            '',
            page.content.isEmpty ? '(empty page)' : page.content,
          ];
          return out.join('\n');
        } on WebSearchException catch (e) {
          throw WebSearchException(e.message);
        } catch (e) {
          throw WebSearchException('failed to fetch page ($e)');
        }
      },
      required: const ['url'],
    ),
  ];
}
