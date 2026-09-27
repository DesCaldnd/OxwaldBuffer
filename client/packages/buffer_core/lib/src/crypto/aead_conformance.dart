import 'dart:typed_data';

import 'aead.dart';
import 'bytes.dart';

/// Checks an [AeadBackend] against the protocol test vectors at the AEAD
/// level (every clip/file chunk, file meta and envelope of
/// `testvectors/{clip,file,envelope}.json`, given as decoded JSON) plus
/// tamper, empty-input and large-chunk cross checks against
/// [DartAeadBackend]. Returns human-readable failures (empty = conformant).
Future<List<String>> aeadConformanceFailures(
  AeadBackend b, {
  required Map<String, dynamic> clipVectors,
  required Map<String, dynamic> fileVectors,
  required Map<String, dynamic> envelopeVectors,
}) async {
  final failures = <String>[];
  var checked = 0;

  Future<void> kat(String what, Uint8List key, Uint8List nonce, Uint8List pt,
      Uint8List aad, Uint8List want) async {
    checked++;
    try {
      final ct = await b.aes256GcmEncrypt(key, nonce, pt, aad);
      if (hexEncode(ct) != hexEncode(want)) {
        failures.add('$what: encrypt mismatch');
      }
      final back = await b.aes256GcmDecrypt(key, nonce, want, aad);
      if (hexEncode(back) != hexEncode(pt)) {
        failures.add('$what: decrypt mismatch');
      }
      final bad = Uint8List.fromList(want)..[want.length - 1] ^= 1;
      if (!await _rejects(b.aes256GcmDecrypt(key, nonce, bad, aad))) {
        failures.add('$what: tampered tag accepted');
      }
      final badAad = Uint8List.fromList([...aad, 0]);
      if (!await _rejects(b.aes256GcmDecrypt(key, nonce, want, badAad))) {
        failures.add('$what: wrong aad accepted');
      }
    } on Object catch (e) {
      failures.add('$what: threw $e');
    }
  }

  for (final (tag, d) in [('clip', clipVectors), ('file', fileVectors)]) {
    for (final v in (d['vectors'] as List).cast<Map<String, dynamic>>()) {
      final key = hexDecode(v['key_hex'] as String);
      final pt = hexDecode(v['plaintext_hex'] as String? ?? '');
      final h = v['header'] as Map<String, dynamic>;
      final cs = h['chunk_size'] as int;
      for (final c in (v['chunks'] as List).cast<Map<String, dynamic>>()) {
        final i = c['index'] as int;
        final end = (i + 1) * cs < pt.length ? (i + 1) * cs : pt.length;
        await kat(
          '$tag ${v['name']} chunk $i',
          key,
          hexDecode(c['nonce_hex'] as String),
          Uint8List.sublistView(pt, i * cs, end),
          hexDecode(c['aad_hex'] as String),
          hexDecode(c['ciphertext_hex'] as String),
        );
      }
      if (tag == 'file') {
        await kat(
          'file ${v['name']} meta',
          key,
          hexDecode(h['meta_nonce_hex'] as String),
          hexDecode(v['meta_plaintext_hex'] as String),
          hexDecode(v['meta_aad_hex'] as String),
          hexDecode(h['encrypted_meta_hex'] as String),
        );
      }
    }
  }
  for (final v
      in (envelopeVectors['vectors'] as List).cast<Map<String, dynamic>>()) {
    await kat(
      'envelope ${v['name']}',
      hexDecode(v['wrap_key_hex'] as String),
      hexDecode(v['nonce_hex'] as String),
      hexDecode(v['k_ns_hex'] as String),
      hexDecode(v['context_hex'] as String),
      hexDecode(v['ciphertext_hex'] as String),
    );
  }
  if (checked == 0) failures.add('no vectors checked');

  // Cross-check against the reference for empty and 1 MiB (+odd) inputs.
  const ref = DartAeadBackend();
  final key = Uint8List.fromList(List.generate(32, (i) => i * 7 + 1));
  final nonce = Uint8List.fromList(List.generate(12, (i) => 255 - i));
  for (final n in [0, 1, 15, 17, (1 << 20) + 3]) {
    final pt = Uint8List.fromList(List.generate(n, (i) => (i * 31) & 0xff));
    final aad = Uint8List.fromList(List.generate(n % 40, (i) => i));
    await kat('cross $n', key, nonce, pt, aad,
        await ref.aes256GcmEncrypt(key, nonce, pt, aad));
  }
  if (!await _rejects(
      b.aes256GcmDecrypt(key, nonce, Uint8List(16), Uint8List(0)))) {
    failures.add('all-zero tag accepted');
  }
  return failures;
}

Future<bool> _rejects(Future<Object?> f) async {
  try {
    await f;
    return false;
  } on CryptoAuthException {
    return true;
  }
}
