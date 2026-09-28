import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:buffer_core/src/crypto/clip_crypto.dart';
import 'package:buffer_core/src/crypto/envelope.dart';
import 'package:buffer_core/src/crypto/primitives.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

ClipHeader headerFrom(Map<String, dynamic> h) => ClipHeader(
      clipId: h['clip_id'] as String,
      epoch: h['epoch'] as int,
      senderDeviceId: h['sender_device_id'] as String,
      kind: ClipKind.valueOf(h['kind'] as int),
      mime: h['mime'] as String,
      plaintextSize: Int64(h['plaintext_size'] as int),
      chunkSize: h['chunk_size'] as int,
      chunkCount: h['chunk_count'] as int,
      noncePrefix: hx(h['nonce_prefix_hex'] as String),
      createdAt: Timestamp(
          seconds: Int64(h['created_at_seconds'] as int),
          nanos: h['created_at_nanos'] as int),
      sensitiveTtlSeconds: h['sensitive_ttl_seconds'] as int?,
    );

List<EncryptedChunk> chunksFrom(List<dynamic> cs) => [
      for (final c in cs.cast<Map<String, dynamic>>())
        EncryptedChunk(
            index: c['index'] as int,
            isLast: c['is_last'] as bool,
            ciphertext: hx(c['ciphertext_hex'] as String)),
    ];

void main() {
  final d = loadVectors('clip.json');
  for (final v in (d['vectors'] as List).cast<Map<String, dynamic>>()) {
    group('vector ${v['name']}', () {
      final ns = v['namespace'] as String;
      final header = headerFrom(v['header'] as Map<String, dynamic>);
      final key = hx(v['key_hex'] as String);
      final pt = hx(v['plaintext_hex'] as String);
      test('canonical header and aad', () async {
        expect(hexEncode(canonicalClipHeader(ns, header)),
            v['canonical_header_hex']);
        expect(hexEncode(await clipAadBase(ns, header)), v['aad_base_hex']);
      });
      test('encrypt reproduces chunks', () async {
        final enc = ClipEncryptor(namespace: ns, key: key, header: header);
        final got = await enc.encrypt(pt).toList();
        final want = (v['chunks'] as List).cast<Map<String, dynamic>>();
        expect(got.length, want.length);
        for (var i = 0; i < got.length; i++) {
          expect(got[i].index, want[i]['index']);
          expect(got[i].isLast, want[i]['is_last']);
          expect(hexEncode(got[i].ciphertext), want[i]['ciphertext_hex']);
          expect(hexEncode(chunkNonce(header.noncePrefix, i)),
              want[i]['nonce_hex']);
          expect(
              hexEncode(chunkAad(await clipAadBase(ns, header), i,
                  want[i]['is_last'] as bool)),
              want[i]['aad_hex']);
        }
      });
      test('decrypt', () async {
        final pt2 = await decryptClip(
            namespace: ns,
            key: key,
            header: header,
            chunks: chunksFrom(v['chunks'] as List));
        expect(hexEncode(pt2), hexEncode(pt));
      });
    });
  }

  for (final v in (d['negative'] as List).cast<Map<String, dynamic>>()) {
    test('negative ${v['name']} (${v['error']})', () async {
      await expectLater(
        decryptClip(
            namespace: v['namespace'] as String,
            key: hx(v['key_hex'] as String),
            header: headerFrom(v['header'] as Map<String, dynamic>),
            chunks: chunksFrom(v['chunks'] as List)),
        throwsA(anyOf(isA<CryptoAuthException>(), isA<CryptoFormatException>(),
            isA<ClipSequenceException>())),
      );
    });
  }

  group('kind/mime allow-list (spec §8.5, Go ValidateKindMime)', () {
    final key = List<int>.filled(32, 7);
    ClipHeader h(ClipKind kind, String mime) => newClipHeader(
        clipId: 'c',
        epoch: 1,
        senderDeviceId: 's',
        kind: kind,
        mime: mime,
        plaintextSize: 3,
        chunkSize: 16);

    test('allowed pairs', () {
      validateClipKindMime(ClipKind.CLIP_KIND_TEXT, textMime);
      validateClipKindMime(ClipKind.CLIP_KIND_TEXT, htmlMime);
      validateClipKindMime(ClipKind.CLIP_KIND_TEXT, markdownMime);
      validateClipKindMime(ClipKind.CLIP_KIND_OPAQUE, opaqueMime);
      for (final m in ['image/png', 'image/jpeg', 'image/webp', 'image/gif']) {
        validateClipKindMime(ClipKind.CLIP_KIND_IMAGE, m);
      }
      expect(imageMimes, ['image/png', 'image/jpeg', 'image/webp', 'image/gif']);
    });

    for (final (kind, mime) in [
      (ClipKind.CLIP_KIND_TEXT, 'text/plain'),
      (ClipKind.CLIP_KIND_TEXT, 'text/html'),
      (ClipKind.CLIP_KIND_TEXT, 'text/html;charset=utf-8'),
      (ClipKind.CLIP_KIND_TEXT, opaqueMime),
      (ClipKind.CLIP_KIND_OPAQUE, textMime),
      (ClipKind.CLIP_KIND_IMAGE, opaqueMime),
      (ClipKind.CLIP_KIND_TEXT, 'image/png'),
      (ClipKind.CLIP_KIND_IMAGE, 'image/svg+xml'),
      (ClipKind.CLIP_KIND_IMAGE, textMime),
      (ClipKind.CLIP_KIND_UNSPECIFIED, textMime),
    ]) {
      test('rejects $kind "$mime" on encrypt and decrypt', () async {
        expect(() => validateClipKindMime(kind, mime),
            throwsA(isA<CryptoFormatException>()));
        final header = h(kind, mime);
        expect(() => ClipEncryptor(namespace: 'ns', key: key, header: header),
            throwsA(isA<CryptoFormatException>()));
        expect(() => ClipDecryptor(namespace: 'ns', key: key, header: header),
            throwsA(isA<CryptoFormatException>()));
        // The receiver checks the header before opening any chunk.
        final ok = h(ClipKind.CLIP_KIND_TEXT, textMime);
        final bad = ok.deepCopy()
          ..kind = kind
          ..mime = mime;
        await expectLater(
            decryptClip(namespace: 'ns', key: key, header: bad, chunks: []),
            throwsA(isA<CryptoFormatException>()));
      });
    }
  });

  group('builder and decryptor edge cases', () {
    test('newClipHeader computes chunk count with default chunk size', () {
      final h = newClipHeader(
          clipId: 'c',
          epoch: 1,
          senderDeviceId: 's',
          kind: ClipKind.CLIP_KIND_IMAGE,
          mime: 'image/png',
          plaintextSize: 2 * defaultChunkSize + 1);
      expect(h.chunkCount, 3);
      expect(h.chunkSize, defaultChunkSize);
      expect(h.noncePrefix.length, 8);
      expect(h.hasCreatedAt(), isTrue);
      expect(expectedChunkCount(0, 16), 1);
    });

    test('round trip multi-chunk random data', () async {
      final key = randomBytes(32);
      final pt = randomBytes(100);
      final h = newClipHeader(
          clipId: 'c',
          epoch: 2,
          senderDeviceId: 's',
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: textMime,
          plaintextSize: pt.length,
          chunkSize: 7);
      final chunks = await ClipEncryptor(namespace: 'n', key: key, header: h)
          .encrypt(pt)
          .toList();
      expect(chunks.length, 15);
      final dec = ClipDecryptor(namespace: 'n', key: key, header: h);
      for (final c in chunks) {
        expect(dec.isComplete, isFalse);
        await dec.add(c);
      }
      expect(dec.isComplete, isTrue);
      expect(dec.finish(), pt);
    });

    test('decryptor refuses input after error and early finish', () async {
      final key = randomBytes(32);
      final h = newClipHeader(
          clipId: 'c',
          epoch: 2,
          senderDeviceId: 's',
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: textMime,
          plaintextSize: 10,
          chunkSize: 4);
      final chunks = await ClipEncryptor(namespace: 'n', key: key, header: h)
          .encrypt(Uint8List(10))
          .toList();
      final dec = ClipDecryptor(namespace: 'n', key: key, header: h);
      expect(dec.finish, throwsA(isA<ClipSequenceException>()));
      await expectLater(dec.add(chunks[1]), throwsA(isA<ClipSequenceException>()));
      await expectLater(dec.add(chunks[0]), throwsA(isA<ClipSequenceException>()));
      expect(ClipSequenceException('x').toString(), contains('x'));
    });

    test('encrypt rejects plaintext size mismatch and bad key', () async {
      final h = newClipHeader(
          clipId: 'c',
          epoch: 1,
          senderDeviceId: 's',
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: textMime,
          plaintextSize: 3);
      expect(
          () => ClipEncryptor(namespace: 'n', key: randomBytes(32), header: h)
              .encrypt([1, 2]).toList(),
          throwsA(isA<CryptoFormatException>()));
      expect(() => ClipEncryptor(namespace: 'n', key: [1], header: h),
          throwsA(isA<CryptoFormatException>()));
    });

    test('header validation', () {
      ClipHeader base() => newClipHeader(
          clipId: 'c',
          epoch: 1,
          senderDeviceId: 's',
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: textMime,
          plaintextSize: 3,
          chunkSize: 2);
      validateClipHeader(base());
      for (final mutate in <void Function(ClipHeader)>[
        (h) => h.noncePrefix = [1, 2],
        (h) => h.chunkSize = 0,
        (h) => h.chunkCount = 5,
        (h) => h.createdAt = Timestamp(nanos: 1000000000),
        (h) => h.plaintextSize = Int64(-1),
      ]) {
        final h = base();
        mutate(h);
        expect(() => validateClipHeader(h), throwsA(isA<CryptoFormatException>()));
      }
    });
  });
}
