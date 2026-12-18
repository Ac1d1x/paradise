import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/ai/content.dart';
import 'package:paradise/data/conversation/capability_assembler.dart';
import 'package:paradise/data/conversation/tool_concurrency.dart';
import 'package:paradise/data/web/web_client.dart';
import 'package:paradise/data/web/web_config.dart';
import 'package:paradise/data/web/web_html.dart';
import 'package:paradise/data/web/web_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('unresolved hosts stop before transport or JS fallback', () async {
    var sent = false;
    final web = WebClient(
      lookup: (_) async => throw const SocketException('offline'),
      get: (uri, {headers = const {}}) async {
        sent = true;
        throw StateError('unexpected fetch');
      },
    );
    await expectLater(
        web.fetch('https://example.com'), throwsA(isA<WebSearchException>()));
    expect(sent, isFalse);
  });
  test('extractReadableHtml strips boilerplate and formats Markdown', () {
    final html = '''
      <html>
        <head><title>Guide &amp; Notes</title><style>.x{color:red}</style></head>
        <body>
          <nav>Home | Menu</nav>
          <article>
            <h1>Main Heading</h1>
            <p>First paragraph with a <a href="https://example.org/x">link</a> and enough body text so the article extractor confidently selects this main region over navigation chrome and sidebars across the page.</p>
            <ul><li>Item one</li><li>Item two</li></ul>
          </article>
          <footer>Copyright 2026</footer>
          <script>alert("hi")</script>
        </body>
      </html>
    ''';
    final res = extractReadableHtml(html);
    expect(res.title, 'Guide & Notes');
    expect(res.markdown, contains('# Main Heading'));
    expect(res.markdown, contains('[link](https://example.org/x)'));
    expect(res.markdown, contains('- Item one'));
    expect(res.markdown, isNot(contains('Home | Menu')));
    expect(res.markdown, isNot(contains('Copyright')));
    expect(res.markdown, isNot(contains('alert')));
  });

  test('malformed MCP JSON becomes a web error', () async {
    final client = WebClient(
        post: (uri, {required headers, required body}) async =>
            const WebHttpResponse(status: 200, body: '{bad'));
    await expectLater(client.search('x'), throwsA(isA<WebSearchException>()));
  });

  test('SSRF guard blocks local and private hosts and IPs', () {
    for (final host in [
      '::',
      '64:ff9b::7f00:1',
      '2002:7f00:1::',
      '198.18.0.1',
      '192.0.2.1',
      '240.0.0.1'
    ]) {
      expect(isBlockedHost(host), isTrue, reason: host);
    }
    expect(isBlockedHost('localhost'), isTrue);
    expect(isBlockedHost('service.local'), isTrue);
    expect(isBlockedHost('127.0.0.1'), isTrue);
    expect(isBlockedHost('192.168.1.10'), isTrue);
    expect(isBlockedHost('10.0.0.5'), isTrue);
    expect(isBlockedHost('169.254.169.254'), isTrue);
    expect(isBlockedAddress(InternetAddress('172.16.0.1')), isTrue);
    expect(isBlockedAddress(InternetAddress('::1')), isTrue);
    expect(isBlockedAddress(InternetAddress('1.1.1.1')), isFalse);
    expect(isBlockedHost('docs.flutter.dev'), isFalse);
  });

  test('WebClient parses Exa SSE Highlights response and sends objective',
      () async {
    Map<String, dynamic>? sentBody;
    final client = WebClient(
      post: (uri, {required headers, required body}) async {
        expect(uri, WebClient.exaMcpUri);
        sentBody = jsonDecode(body) as Map<String, dynamic>;
        const sse = 'event: message\n'
            'data: {"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"Title: Flutter 3.50\\nURL: https://flutter.dev/news\\nHighlights:\\nBig performance boost in Impeller."}]}}\n\n';
        return const WebHttpResponse(status: 200, body: sse);
      },
    );

    final hits = await client.search(
      'Flutter 3.50',
      maxResults: 3,
    );
    expect((sentBody!['params'] as Map)['name'], 'web_search_exa');
    final args = (sentBody!['params'] as Map)['arguments'] as Map;
    expect(args['query'], 'Flutter 3.50');
    expect(args['objective'], 'Flutter 3.50');
    expect(hits.single.title, 'Flutter 3.50');
    expect(hits.single.url, 'https://flutter.dev/news');
    expect(hits.single.snippet, contains('Impeller'));
  });

  test(
      'WebClient.fetch falls back to web_fetch_exa with urls array on JS shell',
      () async {
    Map<String, dynamic>? exaArgs;
    final client = WebClient(
      get: (uri, {headers = const {}}) async => const WebHttpResponse(
        status: 200,
        body:
            '<html><head><title>SPA</title></head><body><div id="root"></div></body></html>',
        contentType: 'text/html',
      ),
      post: (uri, {required headers, required body}) async {
        final rpc = jsonDecode(body) as Map<String, dynamic>;
        expect((rpc['params'] as Map)['name'], 'web_fetch_exa');
        exaArgs = (rpc['params'] as Map)['arguments'] as Map<String, dynamic>;
        return const WebHttpResponse(
          status: 200,
          body:
              '{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"Rendered SPA content from Exa."}]}}',
        );
      },
    );

    final page = await client.fetch('https://example.com/spa');
    expect(page.source, 'exa');
    expect(page.content, 'Rendered SPA content from Exa.');
    expect(exaArgs!['urls'], ['https://example.com/spa']);
  });

  test('web tools mount cleanly, support parallel reads, and persist config',
      () async {
    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final cfg = WebConfig.fromPrefs(sp);
    expect(cfg.enabled, isTrue);
    expect(cfg.engine, WebSearchEngine.exa);

    SharedPreferences.setMockInitialValues({'web.engine': 'bing'});
    final legacyPrefs = await SharedPreferences.getInstance();
    final legacy = WebConfig.fromPrefs(legacyPrefs);
    expect(legacy.engine, WebSearchEngine.exa);
    expect(legacy.exportBackup()['engine'], 'exa');
    legacy.importBackup({'engine': 'future-backend'});
    expect(legacy.engine, WebSearchEngine.exa);

    SharedPreferences.setMockInitialValues({});
    final cleanPrefs = await SharedPreferences.getInstance();
    final clean = WebConfig.fromPrefs(cleanPrefs);
    clean.setJsFallback(false);
    final reloaded = WebConfig.fromPrefs(cleanPrefs);
    expect(reloaded.engine, WebSearchEngine.exa);
    expect(reloaded.jsFallback, isFalse);

    final tools = buildWebTools(config: reloaded);
    expect(tools.map((t) => t.name), ['web_search', 'web_fetch']);

    final assembled = const CapabilityAssembler().assemble(
      switches: const CapabilitySwitches(
        baseToolsEnabled: false,
        mcpEnabled: false,
        skillsEnabled: false,
        webEnabled: true,
      ),
      inputs: CapabilityInputs(webTools: tools),
    );
    expect(assembled.tools.map((t) => t.name), ['web_fetch', 'web_search']);
    expect(
      isReadOnlyParallelSafe(
        const ToolCallPart(id: '1', name: 'web_search', args: {'query': 'hi'}),
        tools.first,
        needsApproval: false,
      ),
      isTrue,
    );
    expect(
      isReadOnlyParallelSafe(
        const ToolCallPart(
            id: '2', name: 'web_fetch', args: {'url': 'https://a.com'}),
        tools.last,
        needsApproval: false,
      ),
      isTrue,
    );
  });
}
