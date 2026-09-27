import 'package:buffer_core/src/crypto/connect_link.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

void main() {
  final d = loadVectors('connect_link.json');
  for (final v in (d['valid'] as List).cast<Map<String, dynamic>>()) {
    test('valid ${v['input']}', () {
      final l = ConnectLink.parse(v['input'] as String);
      expect(l.host, v['host']);
      expect(l.port, v['port']);
      expect(l.namespace, v['namespace']);
      expect(l.certSha256Hex, v['cert_sha256_hex']);
      expect(l.address.toString(), v['address']);
      expect(l.toString(), v['canonical']);
      expect(ConnectLink.parse(l.toString()), l);
      expect(l.hashCode, ConnectLink.parse(l.toString()).hashCode);
    });
  }
  for (final v in (d['invalid'] as List).cast<Map<String, dynamic>>()) {
    test('invalid ${v['name']}', () {
      expect(() => ConnectLink.parse(v['input'] as String),
          throwsFormatException);
      expect(ConnectLink.tryParse(v['input'] as String), isNull);
    });
  }
  test('looksLikeLink', () {
    expect(ConnectLink.looksLikeLink(' BUFFER://x'), isTrue);
    expect(ConnectLink.looksLikeLink('clip.example.com:7443'), isFalse);
  });

  group('server address', () {
    test('parses host:port and default port', () {
      expect(ServerAddress.parse('Clip.Example.com:8443'),
          const ServerAddress('clip.example.com', 8443));
      expect(ServerAddress.parse(' clip.example.com ').port, 7443);
      expect(ServerAddress.parse('[::1]:9').host, '::1');
      expect(ServerAddress.parse('[::1]:9').toString(), '[::1]:9');
      expect(ServerAddress.parse('10.0.0.1').toString(), '10.0.0.1:7443');
    });
    test('rejects junk', () {
      for (final s in ['', 'https://x', 'a b', 'x:0', 'x:', 'x/y', '[zz]']) {
        expect(ServerAddress.tryParse(s), isNull, reason: s);
      }
    });
  });
}
