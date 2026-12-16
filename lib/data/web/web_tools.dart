import '../ai/errors.dart';
import '../conversation/reply_tool.dart';
import 'web_client.dart';
import 'web_config.dart';
import 'web_html.dart';

/// Builds standalone `web_search` and `web_fetch` tools powered by Exa / Bing.
List<HTool> buildWebTools({
  required WebConfig config,
  WebClient? client,
  AiCancel? cancel,
}) {
  if (!config.enabled) return const [];
  final http = client ?? WebClient(cancel: cancel);

  return [
    HTool(
      'web_search',
      'Search the live web for up-to-date facts, news, documentation, or '
          'links. Returns concise titles, URLs, and snippets. Follow up with '
          'web_fetch only when you need the full text of a specific page.',
      {
        'query': {
          'type': 'string',
          'description': 'Focused search query.',
        },
        'max_results': {
          'type': 'integer',
          'description': 'Number of results to return (1–8, default 5).',
        },
      },
      (args) async {
        final query = '${args['query'] ?? ''}'.trim();
        if (query.isEmpty) return 'Error: query is required.';
        final maxResults =
            args['max_results'] is num ? (args['max_results'] as num).round() : 5;
        try {
          final hits = await http.search(
            query,
            engine: config.engine,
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
          return 'Error: ${e.message}';
        } catch (e) {
          return 'Error: web search failed ($e).';
        }
      },
      required: const ['query'],
    ),
    HTool(
      'web_fetch',
      'Fetch and extract the main readable Markdown content from an http(s) '
          'web page URL. Use after web_search or when the user shares a link.',
      {
        'url': {
          'type': 'string',
          'description': 'Full http:// or https:// URL to read.',
        },
      },
      (args) async {
        final url = '${args['url'] ?? ''}'.trim();
        if (url.isEmpty) return 'Error: url is required.';
        try {
          final page = await http.fetch(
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
          return 'Error: ${e.message}';
        } catch (e) {
          return 'Error: failed to fetch page ($e).';
        }
      },
      required: const ['url'],
    ),
  ];
}
