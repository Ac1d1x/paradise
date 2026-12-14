import 'dart:convert';

import 'package:crypto/crypto.dart';

/// AWS Signature Version 4, as a pure function.
///
/// It lives apart from [S3Backup] because signing has nothing to do with a
/// bucket: the same code signs a GET, a PUT and a list, and the only thing that
/// varies between them is the inputs. Keeping it out here is what lets the
/// published AWS test vectors be replayed in a test with no network, no
/// credentials and no clock.
///
/// The clock is a parameter rather than a call to `DateTime.now()`. That is not
/// cosmetic: a signer that reads the wall clock cannot be checked against a
/// fixed vector, because the expected signature was computed for a timestamp
/// the test would have to guess. Handing the time in makes the whole thing
/// deterministic, and the caller still passes `DateTime.now()` in production.

/// Builds the four headers every signed request carries.
///
/// [host] is the Host header value. Signing it here keeps the signature and the
/// wire in step, because the client derives the authority of the request URL
/// from the same string.
Map<String, String> sigV4Headers({
  required String host,
  required String region,
  required String accessKey,
  required String secretKey,
  required String method,
  required String path,
  required Map<String, String> query,
  required String payloadHash,
  required DateTime at,
}) {
  final utc = at.toUtc();
  final amzDate = amzTimestamp(utc);
  final dateStamp = amzDate.substring(0, 8);
  final scope = '$dateStamp/$region/s3/aws4_request';
  final canonicalQuery = canonicalQueryString(query);

  // Sorted by header name: the signer and the server must agree on the order,
  // and the alphabetical order is the one the spec pins.
  final canonicalHeaders = 'host:$host\n'
      'x-amz-content-sha256:$payloadHash\n'
      'x-amz-date:$amzDate\n';
  const signedHeaders = 'host;x-amz-content-sha256;x-amz-date';

  final canonicalRequest =
      '$method\n$path\n$canonicalQuery\n$canonicalHeaders\n$signedHeaders\n$payloadHash';
  final stringToSign = 'AWS4-HMAC-SHA256\n$amzDate\n$scope\n'
      '${sha256.convert(utf8.encode(canonicalRequest))}';

  final kSigning = sigV4SigningKey(
    secretKey: secretKey,
    dateStamp: dateStamp,
    region: region,
    service: 's3',
  );
  final signature = Hmac(sha256, kSigning).convert(utf8.encode(stringToSign)).toString();

  return {
    'Host': host,
    'x-amz-date': amzDate,
    'x-amz-content-sha256': payloadHash,
    'Authorization': 'AWS4-HMAC-SHA256 '
        'Credential=$accessKey/$scope, '
        'SignedHeaders=$signedHeaders, '
        'Signature=$signature',
  };
}

/// The key derivation chain, one HMAC per scope level.
///
/// It is a function of its own because it is the one part of SigV4 with a
/// published expected output that does not depend on which headers this client
/// chooses to sign. AWS documents the exact bytes for the
/// `20120215 / us-east-1 / iam` example, so the derivation can be checked
/// against a number nobody here produced.
///
/// The chain, not the secret alone, is what scopes a signature to one day, one
/// region and one service: reuse the secret as the key directly and a leaked
/// signature is replayable against every bucket in every region.
List<int> sigV4SigningKey({
  required String secretKey,
  required String dateStamp,
  required String region,
  required String service,
}) {
  final kDate = Hmac(sha256, utf8.encode('AWS4$secretKey'))
      .convert(utf8.encode(dateStamp))
      .bytes;
  final kRegion = Hmac(sha256, kDate).convert(utf8.encode(region)).bytes;
  final kService = Hmac(sha256, kRegion).convert(utf8.encode(service)).bytes;
  return Hmac(sha256, kService).convert(utf8.encode('aws4_request')).bytes;
}

/// `yyyyMMdd'T'HHmmss'Z'`, always UTC: the date is part of the signature and a
/// local-time skew makes every request fail as if the key were wrong.
String amzTimestamp(DateTime t) {
  final u = t.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year.toString().padLeft(4, '0')}${two(u.month)}${two(u.day)}T'
      '${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

/// Canonical query string: parameters sorted by name, both halves encoded with
/// the AWS rules, joined by `&`.
String canonicalQueryString(Map<String, String> params) {
  final keys = params.keys.toList()..sort();
  return keys.map((k) => '${awsUriEncode(k)}=${awsUriEncode(params[k]!)}').join('&');
}

/// AWS percent-encoding: unreserved characters stay literal, a slash survives
/// only when the caller says so, everything else becomes an uppercase escape.
/// A lowercase hex digit here is the classic reason a hand rolled signer gets a
/// 403 with a "signature does not match" body and no other clue.
String awsUriEncode(String input, {bool encodeSlash = true}) {
  final out = StringBuffer();
  for (final b in utf8.encode(input)) {
    final unreserved = (b >= 0x41 && b <= 0x5A) || // A-Z
        (b >= 0x61 && b <= 0x7A) || // a-z
        (b >= 0x30 && b <= 0x39) || // 0-9
        b == 0x2D || // -
        b == 0x2E || // .
        b == 0x5F || // _
        b == 0x7E; // ~
    if (unreserved) {
      out.writeCharCode(b);
    } else if (b == 0x2F && !encodeSlash) {
      out.write('/');
    } else {
      out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}
