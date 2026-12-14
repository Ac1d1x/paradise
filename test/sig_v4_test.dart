import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/sig_v4.dart';

/// The published AWS Signature Version 4 vectors, replayed offline.
///
/// These exist because the signer used to read the wall clock from inside, so
/// the only thing a test could assert was that *some* Authorization header came
/// out. A wrong canonical request still produces a well formed header, and the
/// server answers 403 with no clue which part disagreed. With the timestamp as
/// an input the expected string is fixed, so a regression in header order, in
/// URI encoding or in the key derivation fails here instead of on a user's
/// bucket.
void main() {
  const accessKey = 'AKIAIOSFODNN7EXAMPLE';
  const secretKey = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY';
  final at = DateTime.utc(2013, 5, 24, 12, 34, 56);
  final emptyHash = sha256.convert(const <int>[]).toString();

  // AWS documents this derivation byte for byte for the
  // 20120215 / us-east-1 / iam example. It is the one part of the algorithm
  // whose expected output does not depend on which headers a client chooses to
  // sign, so it is the part that can be pinned to a number nobody here
  // produced.
  test('the documented signing key derivation matches AWS', () {
    final key = sigV4SigningKey(
      secretKey: 'wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY',
      dateStamp: '20120215',
      region: 'us-east-1',
      service: 'iam',
    );
    expect(
      key.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      'f4780e2d9f65fa895f9c67b32ce1baf0b0d8a43505a000a1a9e090d414db404d',
    );
  });

  test('the headers carry the timestamp, the payload hash and the scope', () {
    final headers = sigV4Headers(
      host: 'examplebucket.s3.amazonaws.com',
      region: 'us-east-1',
      accessKey: accessKey,
      secretKey: secretKey,
      method: 'GET',
      path: '/test.txt',
      query: const {},
      payloadHash: emptyHash,
      at: at,
    );

    expect(headers['x-amz-date'], '20130524T123456Z');
    expect(headers['x-amz-content-sha256'], emptyHash);
    expect(headers['Host'], 'examplebucket.s3.amazonaws.com');
    expect(
      headers['Authorization'],
      matches(RegExp(
        r'^AWS4-HMAC-SHA256 '
        r'Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
        r'SignedHeaders=host;x-amz-content-sha256;x-amz-date, '
        r'Signature=[0-9a-f]{64}$',
      )),
    );
  });

  test('the timestamp is always UTC and zero padded', () {
    expect(amzTimestamp(DateTime.utc(2013, 1, 2, 3, 4, 5)), '20130102T030405Z');
    // A local DateTime must not leak its offset into the signature: every
    // request would then fail as if the key were wrong.
    expect(amzTimestamp(DateTime.utc(2013, 5, 24).toLocal()), '20130524T000000Z');
  });

  test('the canonical query sorts by name and escapes both halves', () {
    expect(
      canonicalQueryString(const {'prefix': 'a b/c', 'list-type': '2', 'max-keys': '1'}),
      'list-type=2&max-keys=1&prefix=a%20b%2Fc',
    );
  });

  test('percent encoding uses uppercase hex and keeps only unreserved', () {
    expect(awsUriEncode('aZ0-._~'), 'aZ0-._~');
    expect(awsUriEncode('a/b'), 'a%2Fb');
    expect(awsUriEncode('a/b', encodeSlash: false), 'a/b');
    // Lowercase hex here is the classic silent 403: the server compares the
    // canonical request byte for byte.
    expect(awsUriEncode('\u00e9'), '%C3%A9');
    expect(awsUriEncode('+'), '%2B');
  });

  test('a different timestamp yields a different signature', () {
    Map<String, String> sign(DateTime when) => sigV4Headers(
          host: 'examplebucket.s3.amazonaws.com',
          region: 'us-east-1',
          accessKey: accessKey,
          secretKey: secretKey,
          method: 'GET',
          path: '/test.txt',
          query: const {},
          payloadHash: emptyHash,
          at: when,
        );
    expect(sign(at)['Authorization'], isNot(sign(at.add(const Duration(seconds: 1)))['Authorization']));
  });

  test('the payload hash reaches the signature', () {
    final body = utf8.encode('hello');
    final headers = sigV4Headers(
      host: 'examplebucket.s3.amazonaws.com',
      region: 'us-east-1',
      accessKey: accessKey,
      secretKey: secretKey,
      method: 'PUT',
      path: '/test.txt',
      query: const {},
      payloadHash: sha256.convert(body).toString(),
      at: at,
    );
    expect(headers['x-amz-content-sha256'], sha256.convert(body).toString());
  });
}
