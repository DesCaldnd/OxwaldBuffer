// Test CA helpers for CA mode / pin migration tests. Fixtures:
// test/fixtures/gen_test_ca.sh.
import 'dart:convert';
import 'dart:io';

import 'package:buffer_core/src/api/channel_factory.dart';
import 'package:buffer_core/src/api/pinned_tls.dart' show sha256Sync;
import 'package:buffer_core/src/crypto/bytes.dart';

import 'fake/fake_server.dart';

/// SHA-256 of the self-signed test/fixtures/server.crt.
const selfSignedPin =
    'c9716255d3eaae05f292966fcbf7d4e4a34474abe05418347c63bea94702d613';

List<int> testCaPem() =>
    File(FakeBufferServer.fixture('test_ca.crt')).readAsBytesSync();

/// SHA-256 of the DER of the first PEM certificate in fixture [name].
String fixturePin(String name) {
  final pem = File(FakeBufferServer.fixture(name)).readAsStringSync();
  final b64 = RegExp(r'-----BEGIN CERTIFICATE-----([^-]+)-----END CERTIFICATE-----')
      .firstMatch(pem)!
      .group(1)!
      .replaceAll(RegExp(r'\s'), '');
  return hexEncode(sha256Sync(base64.decode(b64)));
}

/// Trusts only the test CA and dials `*.test` hosts at 127.0.0.1.
ChannelFactory caFactory() => ChannelFactory(
    connectTimeout: const Duration(seconds: 3),
    trustedRootsPem: testCaPem(),
    resolveHost: (h) => h.endsWith('.test') ? '127.0.0.1' : h);

