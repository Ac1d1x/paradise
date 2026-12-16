import 'dart:async';
import 'dart:isolate';
import 'dart:io' show HttpClient;
import 'package:http/io_client.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'sig_v4.dart';

/// Remote backup targets: where an automatic backup travels besides the phone.
///
/// Two shapes cover the self hosted setups this app is aimed at: WebDAV, which
/// every NAS and Nextcloud exposes, and S3, which MinIO and cloud object stores
/// speak. Both are built only on `package:http` and `package:crypto`, so neither
/// drags in a vendor SDK whose lifecycle the app would then have to follow.
///
/// This layer is deliberately ignorant of what a backup *is*: it moves opaque
/// bytes under a name and lists names, nothing more. Keeping the archive format
/// out of the transport means `backup.dart` can change shape without touching a
/// single line here.

/// Which protocol a [RemoteConfig] describes.
enum RemoteKind { webdav, s3 }

/// The outcome of a connectivity check. The message is written to be shown to a
/// user as-is, because the only reason to run a test is to explain a failure.
class RemoteResult {
  const RemoteResult(this.ok, this.message);

  final bool ok;
  final String message;
}

/// One object found on a remote. [name] is what the caller feeds back into
/// `download`, so it is a name relative to the target's root (no bucket, no
/// leading path), which lets a download rebuild the full key on its own.
class RemoteEntry {
  const RemoteEntry({required this.name, required this.size, this.modified});

  final String name;
  final int size;
  final DateTime? modified;
}

/// Object storage scoped to a configured backup directory.
abstract class RemoteBackup {
  /// Shown in settings next to the target, so it names the endpoint rather than
  /// just the protocol.
  String get label;

  /// Verifies credentials and reachability without side effects a user would
  /// have to clean up.
  Future<RemoteResult> test();

  Future<void> upload(Uint8List data, String name);

  Future<List<RemoteEntry>> list();

  Future<Uint8List> download(String name);
  Future<void> delete(String name);
}

String _digest(Uint8List data) => sha256.convert(data).toString();

Future<RemoteResult> _probe(RemoteBackup remote) async {
  final name = '.paradise-probe-${DateTime.now().microsecondsSinceEpoch}';
  try {
    await remote.upload(Uint8List.fromList([111, 107]), name);
    await remote.delete(name);
    return const RemoteResult(true, 'Writable.');
  } catch (error) {
    return RemoteResult(false, '$error');
  }
}

Future<http.Response> _send(String method, Uri uri, Map<String, String> headers,
    {Uint8List? data, bool archive = false}) async {
  final client =
      IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 30));
  const idle = Duration(seconds: 60);
  final maxBytes = archive ? 256 * 1024 * 1024 : 8 * 1024 * 1024;
  try {
    final req = http.Request(method, uri)
      ..headers.addAll(headers)
      ..followRedirects = false;
    if (data != null) req.bodyBytes = data;
    final response = await client
        .send(req)
        .timeout(data == null ? idle : const Duration(minutes: 15));
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(idle)) {
      if (bytes.length + chunk.length > maxBytes) {
        throw StateError('Remote response too large');
      }
      bytes.add(chunk);
    }
    return http.Response.bytes(bytes.takeBytes(), response.statusCode,
        headers: response.headers);
  } finally {
    client.close();
  }
}

void _checkName(String name) {
  if (name
          .split('/')
          .any((part) => part.isEmpty || part == '.' || part == '..') ||
      name.contains('\\')) {
    throw ArgumentError('Invalid remote object name');
  }
}

// ---------------------------------------------------------------- WebDAV

/// WebDAV target: PUT to write, GET to read, a `Depth: 1` PROPFIND to list.
///
/// PROPFIND rather than a filesystem listing because the server may be a
/// Nextcloud or a folder on a NAS, and the multistatus body is the one listing
/// every WebDAV server agrees on.
class WebDavBackup implements RemoteBackup {
  WebDavBackup({required String baseUrl, String user = '', String pass = ''})
      : _base = baseUrl.trim().replaceAll(RegExp(r'/+$'), ''),
        _user = user,
        _pass = pass;

  /// Stored without a trailing slash so appending a name is unambiguous; a
  /// doubled slash is rejected by some servers, and tolerated-but-ugly by the
  /// rest.
  final String _base;
  final String _user;
  final String _pass;

  @override
  String get label {
    final host = Uri.tryParse(_base)?.host ?? '';
    return host.isEmpty ? 'WebDAV' : 'WebDAV ($host)';
  }

  /// Basic only when a user was given: an anonymous public share answers the
  /// same requests, and a bare `Basic Og==` is a confusing 401 rather than none.
  Map<String, String> get _auth {
    if (_user.isEmpty) return const <String, String>{};
    final token = base64.encode(utf8.encode('$_user:$_pass'));
    return {'Authorization': 'Basic $token'};
  }

  /// Builds the URL for an object. The name is split into segments and handed to
  /// [Uri] rather than concatenated, because a name is a file name and a `/` in
  /// it must stay a path separator while every other reserved character has to
  /// be percent-encoded once, not twice.
  Uri _uriFor(String name) {
    _checkName(name);
    final base = Uri.parse(_base);
    final segments = <String>[
      ...base.pathSegments.where((s) => s.isNotEmpty),
      ...name.split('/').where((s) => s.isNotEmpty),
    ];
    return base.replace(pathSegments: segments);
  }

  @override
  Future<RemoteResult> test() => _probe(this);

  @override
  Future<void> delete(String name) async {
    final res = await _send('DELETE', _uriFor(name), _auth);
    if (res.statusCode != 404 &&
        (res.statusCode < 200 || res.statusCode >= 300)) {
      throw StateError('WebDAV deletion failed');
    }
  }

  @override
  Future<void> upload(Uint8List data, String name) async {
    final res = await _send('PUT', _uriFor(name), _auth, data: data);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('WebDAV upload failed (${res.statusCode}) for "$name".');
    }
  }

  @override
  Future<Uint8List> download(String name) async {
    final res = await _send('GET', _uriFor(name), _auth, archive: true);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError(
          'WebDAV download failed (${res.statusCode}) for "$name".');
    }
    return res.bodyBytes;
  }

  @override
  Future<List<RemoteEntry>> list() async {
    final res =
        await _send('PROPFIND', Uri.parse(_base), {..._auth, 'Depth': '1'});
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('WebDAV listing failed (${res.statusCode}).');
    }
    return _parsePropfind(utf8.decode(res.bodyBytes, allowMalformed: true));
  }

  /// A lighter parse than a real XML reader: the multistatus shape is fixed
  /// enough that one regex per element beats a dependency, and a listing that
  /// fails to parse degrades to fewer entries rather than an exception.
  List<RemoteEntry> _parsePropfind(String xml) {
    final entries = <RemoteEntry>[];
    final responses = RegExp(
      r'<(?:[\w.-]+:)?response\b[^>]*>(.*?)</(?:[\w.-]+:)?response>',
      dotAll: true,
    ).allMatches(xml);
    for (final r in responses) {
      final block = r.group(1)!;
      final href = _tag(block, 'href');
      if (href == null || href.isEmpty) continue;
      // A directory marks itself with a trailing slash; this target only holds
      // files, and a directory entry has no bytes to download.
      if (href.endsWith('/')) continue;
      var seg = href;
      final slash = seg.lastIndexOf('/');
      if (slash >= 0) seg = seg.substring(slash + 1);
      final cut = seg.indexOf(RegExp(r'[?#]'));
      if (cut >= 0) seg = seg.substring(0, cut);
      if (seg.isEmpty) continue;
      final sizeRaw = _tag(block, 'getcontentlength');
      final size = sizeRaw == null ? 0 : (int.tryParse(sizeRaw) ?? 0);
      final modRaw = _tag(block, 'getlastmodified');
      final modified = modRaw == null ? null : _parseHttpDate(modRaw);
      entries.add(RemoteEntry(
        name: Uri.decodeComponent(seg),
        size: size,
        modified: modified,
      ));
    }
    return entries;
  }
}

// ---------------------------------------------------------------- S3

/// S3 target, signed with AWS Signature Version 4.
///
/// Implemented by hand rather than with `aws_sigv4` or the AWS SDK: the request
/// surface here is three verbs, and the algorithm is small enough to own. It
/// also keeps the app's dependency list auditable, which matters for a client
/// that stores credentials.
///
/// Both addressing styles are supported because MinIO and a bucket without a
/// matching wildcard DNS record only answer path style, while a real S3 bucket
/// prefers virtual hosted style.
class S3Backup implements RemoteBackup {
  S3Backup({
    required String endpoint,
    required this.region,
    required this.bucket,
    required this.accessKey,
    required this.secretKey,
    String prefix = '',
    this.forcePathStyle = false,
    DateTime Function()? clock,
  })  : prefix = _stripSlashes(prefix),
        _endpoint = _parseEndpoint(endpoint),
        _clock = clock ?? DateTime.now;

  final String region;
  final String bucket;
  final String accessKey;
  final String secretKey;

  /// Where "now" comes from. A SigV4 signature is a pure function of the
  /// request and the timestamp, so a signer that reaches for the wall clock
  /// cannot be checked against the published AWS vectors — the test would have
  /// to guess the second it ran in. Taking the clock as a parameter costs one
  /// field and makes the signature reproducible.
  final DateTime Function() _clock;

  /// Folder the backup lives under, normalised to have no leading or trailing
  /// slash so `prefix + '/' + name` is always a valid key.
  final String prefix;
  final bool forcePathStyle;

  /// Scheme, host and port only: a path on the endpoint would collide with the
  /// object path this class appends.
  final Uri _endpoint;

  /// sha256 of the empty payload. Every read request signs with this value, so
  /// folding it once avoids hashing an empty list on every call.
  static final String _emptyPayload = sha256.convert(const <int>[]).toString();

  @override
  String get label => 'S3 ($bucket)';

  // ---------------------------------------------------------- addressing

  /// The Host header (and, by extension, the authority of every request URL).
  /// Virtual hosted style lifts the bucket into the host name; path style keeps
  /// it in the path.
  String get _host {
    final authority = _endpoint.authority;
    return forcePathStyle ? authority : '$bucket.$authority';
  }

  /// The canonical URI, i.e. the percent-encoded path S3 will sign. Built once
  /// here so the URL that is sent and the string that is signed cannot drift.
  String _pathFor(String name) {
    _checkName(name);
    final segments = <String>[
      if (forcePathStyle) bucket,
      if (prefix.isNotEmpty) ...prefix.split('/'),
      if (name.isNotEmpty) ...name.split('/'),
    ];
    return '/${segments.where((s) => s.isNotEmpty).map(awsUriEncode).join('/')}';
  }

  Uri _uriFor(String path, Map<String, String> query) {
    final q = query.isEmpty ? '' : '?${canonicalQueryString(query)}';
    return Uri.parse('${_endpoint.scheme}://$_host$path$q');
  }

  // ---------------------------------------------------------- requests

  Future<http.Response> _listResponse({String? token}) async {
    // `list-type=2` is ListObjectsV2; `prefix` is only sent when set so a
    // pristine bucket listing stays cheap.
    final query = <String, String>{
      'list-type': '2',
      if (prefix.isNotEmpty) 'prefix': '$prefix/',
      if (token != null) 'continuation-token': token,
    };
    final path = forcePathStyle ? '/${awsUriEncode(bucket)}' : '/';
    final headers = _signedHeaders(
      method: 'GET',
      path: path,
      query: query,
      payloadHash: _emptyPayload,
    );
    final res = await _send('GET', _uriFor(path, query), headers);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('S3 listing failed (${res.statusCode}).');
    }
    return res;
  }

  @override
  Future<RemoteResult> test() => _probe(this);

  @override
  Future<void> delete(String name) async {
    final path = _pathFor(name);
    final headers = _signedHeaders(
        method: 'DELETE',
        path: path,
        query: const {},
        payloadHash: _emptyPayload);
    final res = await _send('DELETE', _uriFor(path, const {}), headers);
    if (res.statusCode != 404 &&
        (res.statusCode < 200 || res.statusCode >= 300)) {
      throw StateError('S3 deletion failed');
    }
  }

  @override
  Future<List<RemoteEntry>> list() async {
    final seen = <String>{};
    final entries = <RemoteEntry>[];
    String? token;
    do {
      final res = await _listResponse(token: token);
      final xml = utf8.decode(res.bodyBytes, allowMalformed: true);
      entries.addAll(_parseListXml(xml));
      token = _tag(xml, 'NextContinuationToken');
      if (token == null && _tag(xml, 'IsTruncated') != 'true') return entries;
      if (token == null || token.isEmpty || !seen.add(token)) {
        throw StateError('Missing or repeated continuation token');
      }
    } while (seen.length < 1000);
    throw StateError('Too many S3 pages');
  }

  @override
  Future<void> upload(Uint8List data, String name) async {
    final path = _pathFor(name);
    final headers = _signedHeaders(
      method: 'PUT',
      path: path,
      query: const {},
      payloadHash: await Isolate.run(() => _digest(data)),
    );
    final res =
        await _send('PUT', _uriFor(path, const {}), headers, data: data);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('S3 upload failed (${res.statusCode}) for "$name".');
    }
  }

  @override
  Future<Uint8List> download(String name) async {
    final path = _pathFor(name);
    final headers = _signedHeaders(
      method: 'GET',
      path: path,
      query: const {},
      payloadHash: _emptyPayload,
    );
    final res =
        await _send('GET', _uriFor(path, const {}), headers, archive: true);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError('S3 download failed (${res.statusCode}) for "$name".');
    }
    return res.bodyBytes;
  }

  /// Turns the `ListObjectsV2` body into relative names. The prefix is stripped
  /// so the same string that [list] returns is accepted by [download], which
  /// puts the prefix back when it rebuilds the key.
  List<RemoteEntry> _parseListXml(String xml) {
    final entries = <RemoteEntry>[];
    final contents = RegExp(
      r'<(?:[\w.-]+:)?Contents\b[^>]*>(.*?)</(?:[\w.-]+:)?Contents>',
      dotAll: true,
    ).allMatches(xml);
    for (final c in contents) {
      final block = c.group(1)!;
      final key = _tag(block, 'Key');
      if (key == null || key.isEmpty) continue;
      final folder = prefix.isEmpty ? '' : '$prefix/';
      if (!key.startsWith(folder)) continue;
      final name = key.substring(folder.length);
      if (name.isEmpty || name.endsWith('/')) continue;
      final sizeRaw = _tag(block, 'Size');
      final lmRaw = _tag(block, 'LastModified');
      entries.add(RemoteEntry(
        name: name,
        size: sizeRaw == null ? 0 : (int.tryParse(sizeRaw) ?? 0),
        modified: lmRaw == null ? null : DateTime.tryParse(lmRaw),
      ));
    }
    return entries;
  }

  // ---------------------------------------------------------- signing

  /// Builds the four headers every signed request carries. The Host header is
  /// included because the client derives it from the request URL, which already
  /// carries the bucket in virtual hosted style, so signing it here keeps the
  /// signature and the wire in step.
  Map<String, String> _signedHeaders({
    required String method,
    required String path,
    required Map<String, String> query,
    required String payloadHash,
  }) =>
      sigV4Headers(
        host: _host,
        region: region,
        accessKey: accessKey,
        secretKey: secretKey,
        method: method,
        path: path,
        query: query,
        payloadHash: payloadHash,
        at: _clock(),
      );

  // ---------------------------------------------------------- parsing endpoint

  /// Accepts an endpoint with or without a scheme and keeps only the parts this
  /// class needs, so a trailing path a user copied from a console cannot leak
  /// into an object key.
  static Uri _parseEndpoint(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return Uri.parse('https://localhost');
    if (!s.contains('://')) s = 'https://$s';
    final u = Uri.parse(s);
    return Uri(
      scheme: u.scheme.isEmpty ? 'https' : u.scheme,
      host: u.host,
      port: u.hasPort ? u.port : null,
    );
  }

  /// Removes the slashes a user tends to include when naming a folder, so the
  /// prefix is always a bare path that can be joined with `/`.
  static String _stripSlashes(String p) {
    var s = p.trim();
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}

// ---------------------------------------------------------------- config

/// The persistable half of a remote target, stored as one JSON blob in
/// SharedPreferences.
///
/// Kept as plain fields rather than the live [RemoteBackup] because the screen
/// edits it field by field and only builds a target to run a test. Nothing here
/// talks to the network, so the settings UI never needs a device.
class RemoteConfig {
  RemoteConfig({
    this.kind = RemoteKind.webdav,
    this.enabled = false,
    this.keepDaily = 30,
    this.url = '',
    this.user = '',
    this.pass = '',
    this.endpoint = '',
    this.region = 'us-east-1',
    this.bucket = '',
    this.accessKey = '',
    this.secretKey = '',
    this.prefix = '',
    this.forcePathStyle = false,
  });

  RemoteKind kind;
  bool enabled;
  int keepDaily;

  // WebDAV
  String url;
  String user;
  String pass;

  // S3
  String endpoint;
  String region;
  String bucket;
  String accessKey;
  String secretKey;
  String prefix;
  bool forcePathStyle;

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'enabled': enabled,
        'keepDaily': keepDaily,
        'url': url,
        'user': user,
        'pass': pass,
        'endpoint': endpoint,
        'region': region,
        'bucket': bucket,
        'accessKey': accessKey,
        'secretKey': secretKey,
        'prefix': prefix,
        'forcePathStyle': forcePathStyle,
      };

  factory RemoteConfig.fromJson(Map<String, dynamic> j) => RemoteConfig(
        kind: j['kind'] == 's3' ? RemoteKind.s3 : RemoteKind.webdav,
        enabled: j['enabled'] as bool? ?? false,
        keepDaily: (j['keepDaily'] as num?)?.toInt() ?? 30,
        url: j['url'] as String? ?? '',
        user: j['user'] as String? ?? '',
        pass: j['pass'] as String? ?? '',
        endpoint: j['endpoint'] as String? ?? '',
        region: j['region'] as String? ?? 'us-east-1',
        bucket: j['bucket'] as String? ?? '',
        accessKey: j['accessKey'] as String? ?? '',
        secretKey: j['secretKey'] as String? ?? '',
        prefix: j['prefix'] as String? ?? '',
        forcePathStyle: j['forcePathStyle'] as bool? ?? false,
      );

  /// Builds the live target for the current [kind]. It returns an object even
  /// when fields are missing, so the UI can hold one and let [isConfigured]
  /// decide whether an upload is allowed, instead of juggling nulls.
  RemoteBackup build() => switch (kind) {
        RemoteKind.webdav => WebDavBackup(baseUrl: url, user: user, pass: pass),
        RemoteKind.s3 => S3Backup(
            endpoint: endpoint,
            region: region,
            bucket: bucket,
            accessKey: accessKey,
            secretKey: secretKey,
            prefix: prefix,
            forcePathStyle: forcePathStyle,
          ),
      };

  /// Whether the fields a target cannot work without are present, which is what
  /// gates the "back up now" button rather than a full reachability test.
  bool get isConfigured => switch (kind) {
        RemoteKind.webdav => url.isNotEmpty,
        RemoteKind.s3 => endpoint.isNotEmpty &&
            bucket.isNotEmpty &&
            accessKey.isNotEmpty &&
            secretKey.isNotEmpty,
      };
}

// ---------------------------------------------------------------- helpers

/// Pulls the text of the first `name` element, whatever namespace prefix the
/// server chose, and unescapes the handful of entities XML actually produces in
/// a listing. Returns null when the element is absent.
String? _tag(String xml, String name) {
  final m = RegExp(
    '<(?:[\\w.-]+:)?$name\\b[^>]*>(.*?)</(?:[\\w.-]+:)?$name>',
    dotAll: true,
  ).firstMatch(xml);
  if (m == null) return null;
  return _xmlUnescape(m.group(1)!.trim());
}

/// The inverse of the escaping an XML serialiser applies to text nodes. `&amp;`
/// is replaced last so an encoded `&amp;lt;` does not become `<`.
String _xmlUnescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

/// Parses the RFC 1123 timestamp WebDAV uses for `getlastmodified`, e.g.
/// `Wed, 21 Oct 2015 07:28:00 GMT`. Returns null instead of throwing because a
/// missing modified time is not worth failing a listing over.
DateTime? _parseHttpDate(String raw) {
  final m = RegExp(
    r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{1,2}):(\d{2}):(\d{2})',
  ).firstMatch(raw);
  if (m == null) return null;
  const months = {
    'Jan': 1,
    'Feb': 2,
    'Mar': 3,
    'Apr': 4,
    'May': 5,
    'Jun': 6,
    'Jul': 7,
    'Aug': 8,
    'Sep': 9,
    'Oct': 10,
    'Nov': 11,
    'Dec': 12,
  };
  final month = months[m.group(2)!];
  if (month == null) return null;
  try {
    return DateTime.utc(
      int.parse(m.group(3)!),
      month,
      int.parse(m.group(1)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
  } catch (_) {
    return null;
  }
}
