import 'dart:convert';
import 'dart:io';

/// One parsed search result entry.
class WebSearchHit {
  const WebSearchHit({
    required this.title,
    required this.url,
    required this.snippet,
  });

  final String title;
  final String url;
  final String snippet;
}

class WebSearchException implements Exception {
  const WebSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Decodes Bing click-tracker URLs (`.../ck/a?...&u=a1<base64url>`) back to the
/// real target URL. Returns [rawUrl] unchanged if it is already a direct URL.
String decodeBingUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return trimmed;
  if (!uri.path.contains('/ck/a')) return trimmed;
  final u = uri.queryParameters['u'];
  if (u == null || u.length <= 2 || !u.startsWith('a1')) return trimmed;
  try {
    var payload = u.substring(2).replaceAll('-', '+').replaceAll('_', '/');
    while (payload.length % 4 != 0) {
      payload += '=';
    }
    final decoded = utf8.decode(base64Decode(payload)).trim();
    final target = Uri.tryParse(decoded);
    if (target != null &&
        (target.scheme == 'http' || target.scheme == 'https')) {
      return decoded;
    }
  } catch (_) {}
  return trimmed;
}

/// Detects whether Bing returned an actual verification/CAPTCHA page (ignoring
/// normal footer JS bundles that mention `PoWChallengeSolver`).
bool isBingChallenge(String html) {
  final visible = html
      .replaceAll(
        RegExp(r'<(script|style)\b[^>]*>[\s\S]*?</\1>', caseSensitive: false),
        ' ',
      )
      .toLowerCase();
  return visible.contains('verify you are human') ||
      visible.contains('please solve the challenge') ||
      visible.contains('b_challenge') ||
      visible.contains('turnstile') ||
      visible.contains('recaptcha');
}

/// Parses Bing HTML (`cn.bing.com` / `www.bing.com`) `<li class="b_algo">` items,
/// supporting both desktop (`<h2><a href>`) and mobile (`<a href><h2>`) layouts.
List<WebSearchHit> parseBingHtml(String html, {int maxResults = 6}) {
  final out = <WebSearchHit>[];
  final blockRe = RegExp(
    r'<li\b[^>]*class="[^"]*\bb_algo\b[^"]*"[^>]*>([\s\S]*?)</li>',
    caseSensitive: false,
  );
  final desktopLinkRe = RegExp(
    r'<h2\b[^>]*>[\s\S]*?<a\b[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
    caseSensitive: false,
  );
  final mobileLinkRe = RegExp(
    r'<a\b[^>]*href="([^"]+)"[^>]*>\s*<h2\b[^>]*>([\s\S]*?)</h2>\s*</a>',
    caseSensitive: false,
  );
  final snippetRe = RegExp(
    r'<p\b[^>]*>([\s\S]*?)</p>',
    caseSensitive: false,
  );
  final altSnippetRe = RegExp(
    r'<div\b[^>]*class="[^"]*\bb_caption\b[^"]*"[^>]*>([\s\S]*?)</div>',
    caseSensitive: false,
  );

  final seenUrls = <String>{};
  for (final match in blockRe.allMatches(html)) {
    if (out.length >= maxResults) break;
    final block = match.group(1) ?? '';
    final link =
        desktopLinkRe.firstMatch(block) ?? mobileLinkRe.firstMatch(block);
    if (link == null) continue;
    final rawHref = decodeHtmlEntities(link.group(1) ?? '').trim();
    final url = decodeBingUrl(rawHref);
    if (!url.startsWith('http://') && !url.startsWith('https://')) continue;
    if (!seenUrls.add(url)) continue;

    final title = _collapseInline(stripTags(link.group(2) ?? ''));
    if (title.isEmpty) continue;

    final pMatch =
        snippetRe.firstMatch(block) ?? altSnippetRe.firstMatch(block);
    final snippet =
        pMatch == null ? '' : _collapseInline(stripTags(pMatch.group(1) ?? ''));
    out.add(WebSearchHit(title: title, url: url, snippet: snippet));
  }
  if (out.isEmpty && isBingChallenge(html)) {
    throw const WebSearchException(
      'Bing returned a verification challenge. Try switching to Exa or retry later.',
    );
  }
  return out;
}

/// Extracts clean, compact Markdown from an HTML document, stripping scripts,
/// styles, navigation chrome, and boilerplate.
({String title, String markdown}) extractReadableHtml(
  String html, {
  int maxChars = 10000,
}) {
  final titleMatch =
      RegExp(r'<title\b[^>]*>([\s\S]*?)</title>', caseSensitive: false)
          .firstMatch(html);
  final title = titleMatch == null
      ? ''
      : _collapseInline(stripTags(titleMatch.group(1) ?? ''));

  var cleaned = html.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ' ').replaceAll(
        RegExp(
          r'<(script|style|noscript|svg|iframe|canvas|form|nav|footer|aside)\b[^>]*>[\s\S]*?</\1>',
          caseSensitive: false,
        ),
        ' ',
      );

  // Prefer <article> or <main> when it carries substantial content.
  final mainMatch = RegExp(
    r'<(article|main)\b[^>]*>([\s\S]*?)</\1>',
    caseSensitive: false,
  ).firstMatch(cleaned);
  if (mainMatch != null) {
    final candidate = _collapseInline(stripTags(mainMatch.group(2) ?? ''));
    if (candidate.length >= 200) {
      cleaned = mainMatch.group(2)!;
    }
  } else {
    final bodyMatch =
        RegExp(r'<body\b[^>]*>([\s\S]*?)</body>', caseSensitive: false)
            .firstMatch(cleaned);
    if (bodyMatch != null) cleaned = bodyMatch.group(1)!;
  }

  // Convert structural tags to clean Markdown lines.
  cleaned = cleaned
      .replaceAllMapped(
        RegExp(r'<h([1-6])\b[^>]*>([\s\S]*?)</h\1>', caseSensitive: false),
        (m) {
          final level = int.tryParse(m.group(1) ?? '2') ?? 2;
          final text = _collapseInline(stripTags(m.group(2) ?? ''));
          if (text.isEmpty) return '\n';
          return '\n\n${'#' * level} $text\n\n';
        },
      )
      .replaceAllMapped(
        RegExp(r'<a\b[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
            caseSensitive: false),
        (m) {
          final href = decodeHtmlEntities(m.group(1) ?? '').trim();
          final text = _collapseInline(stripTags(m.group(2) ?? ''));
          if (text.isEmpty) return '';
          if (href.startsWith('http://') || href.startsWith('https://')) {
            return '[$text]($href)';
          }
          return text;
        },
      )
      .replaceAllMapped(
        RegExp(r'<li\b[^>]*>([\s\S]*?)</li>', caseSensitive: false),
        (m) {
          final text = _collapseInline(stripTags(m.group(1) ?? ''));
          return text.isEmpty ? '' : '\n- $text';
        },
      )
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</(p|div|section|blockquote|tr|pre)>', caseSensitive: false),
        '\n\n',
      );

  var text = decodeHtmlEntities(stripTags(cleaned));
  final lines = text
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t\r]+'), ' ').trim())
      .toList();
  final compacted = <String>[];
  var blankRun = 0;
  for (final l in lines) {
    if (l.isEmpty) {
      blankRun++;
      if (blankRun <= 1 && compacted.isNotEmpty) compacted.add('');
    } else {
      blankRun = 0;
      compacted.add(l);
    }
  }
  text = compacted.join('\n').trim();
  if (text.length > maxChars) {
    text = '${text.substring(0, maxChars).trimRight()}\n\n...(truncated)';
  }
  return (title: title, markdown: text);
}

String stripTags(String s) => s.replaceAll(RegExp(r'<[^>]+>'), ' ');

String _collapseInline(String s) =>
    decodeHtmlEntities(s).replaceAll(RegExp(r'\s+'), ' ').trim();

String decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  const named = <String, String>{
    'amp': '&',
    'lt': '<',
    'gt': '>',
    'quot': '"',
    'apos': "'",
    'nbsp': ' ',
    'mdash': '—',
    'ndash': '–',
    'hellip': '…',
    'middot': '·',
    'copy': '©',
    'laquo': '«',
    'raquo': '»',
  };
  return input.replaceAllMapped(RegExp(r'&(#x?[0-9a-fA-F]+|[a-zA-Z]+);'), (m) {
    final token = m.group(1)!;
    if (token.startsWith('#x') || token.startsWith('#X')) {
      final code = int.tryParse(token.substring(2), radix: 16);
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    }
    if (token.startsWith('#')) {
      final code = int.tryParse(token.substring(1));
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    }
    return named[token.toLowerCase()] ?? m.group(0)!;
  });
}

/// Blocks local/internal hostnames against SSRF.
bool isBlockedHost(String host) {
  final h = host.trim().toLowerCase().replaceFirst(RegExp(r'\.+$'), '');
  if (h.isEmpty) return true;
  if (h == 'localhost' ||
      h.endsWith('.localhost') ||
      h.endsWith('.local') ||
      h.endsWith('.internal')) {
    return true;
  }
  final parsed = InternetAddress.tryParse(h);
  if (parsed != null) return isBlockedAddress(parsed);
  return false;
}

/// Blocks loopback, RFC1918 private, link-local, CGNAT, and multicast IPs.
bool isBlockedAddress(InternetAddress addr) {
  if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
  final b = addr.rawAddress;
  if (addr.type == InternetAddressType.IPv4 && b.length == 4) {
    final a = b[0], c = b[1];
    if (a == 0 || a == 10 || a == 127) return true;
    if (a == 169 && c == 254) return true;
    if (a == 172 && c >= 16 && c <= 31) return true;
    if (a == 192 && (c == 168 || c == 0 || (c == 88 && b[2] == 99))) {
      return true;
    }
    if (a == 198 && (c == 18 || c == 19 || (c == 51 && b[2] == 100))) {
      return true;
    }
    if (a == 203 && c == 0 && b[2] == 113) return true;
    if (a >= 224) return true;
    if (a == 100 && c >= 64 && c <= 127) return true;
    return false;
  }
  if (addr.type == InternetAddressType.IPv6 && b.length == 16) {
    // Permit global unicast only, excluding documentation and transition
    // networks. This also rejects unspecified, compatible and NAT64 addresses.
    if (b[0] == 0x20 && b[1] == 2) return true;
    if (b[0] == 0x20 && b[1] == 1 && (b[2] < 2 || (b[2] == 13 && b[3] == 184))) {
      return true;
    }
    final isV4Mapped =
        b.sublist(0, 10).every((v) => v == 0) && b[10] == 0xff && b[11] == 0xff;
    if (isV4Mapped) {
      return isBlockedAddress(
        InternetAddress('${b[12]}.${b[13]}.${b[14]}.${b[15]}'),
      );
    }
    return (b[0] & 0xe0) != 0x20;
  }
  return false;
}
