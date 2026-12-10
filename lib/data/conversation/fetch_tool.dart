import 'reply_tool.dart';

typedef FetchPage = Future<({int statusCode, String body})> Function(
  Uri url, {
  required Map<String, String> headers,
});

/// The shared `fetch_url` base tool.
///
/// It lives in the conversation layer so the standard and humanized pipelines
/// can offer the same tool without either importing the other.
HTool fetchUrlTool({required FetchPage fetchPage}) => HTool(
      'fetch_url',
      'Download one url and return the readable text of the page. Useful for a link the user pasted or a fact you need to check.',
      {
        'url': {'type': 'string', 'description': 'the full http or https url'},
        'max_chars': {
          'type': 'integer',
          'description':
              'how much of the page to return, 500-20000, default 6000.'
        },
      },
      (args) async {
        final url = (args['url'] ?? '').toString().trim();
        if (!url.startsWith('https://') && !url.startsWith('http://')) {
          return 'Error: only http and https urls can be fetched.';
        }
        final value = args['max_chars'];
        final cap =
            (value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 6000)
                .clamp(500, 20000);
        try {
          final response = await fetchPage(
            Uri.parse(url),
            headers: const {'User-Agent': 'Mozilla/5.0 (Android)'},
          ).timeout(const Duration(seconds: 20));
          if (response.statusCode != 200) {
            return 'Error: the page answered ${response.statusCode}.';
          }
          final body = _readable(response.body);
          return body.length > cap
              ? '${body.substring(0, cap)}\n\n[truncated, ${body.length} characters in total]'
              : body;
        } catch (error) {
          return 'Error: $error';
        }
      },
      required: ['url'],
    );

String _readable(String html) => html
    .replaceAll(
        RegExp(r'<(script|style|noscript|svg|head)[^>]*>.*?</\1>',
            caseSensitive: false, dotAll: true),
        ' ')
    .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ' ')
    .replaceAllMapped(
        RegExp(r'<(title|h[1-6])\b[^>]*>(.*?)</\1>',
            caseSensitive: false, dotAll: true),
        (match) => ' ${match.group(2)} ')
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'</(p|div|li|tr|h[1-6])>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>', dotAll: true), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();
