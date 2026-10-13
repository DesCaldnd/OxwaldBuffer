// Conformance with the contract v1.2 vectors (spec/crypto.md §8.2
// extension, §14, §15): clip_sensitive.json, signing_key_proof.json,
// clip_signature.json, file_signature.json, opaque.json.
import 'dart:convert';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/crypto.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';
import 'clip_crypto_test.dart' show headerFrom, chunksFrom;
import 'file_crypto_test.dart' show fileHeaderFrom;

typedef J = Map<String, dynamic>;

List<J> _list(J d, String k) => (d[k] as List).cast<J>();

Future<List<List<int>>> _hashes(List<EncryptedChunk> cs) async =>
    [for (final c in cs) await chunkHash(c.ciphertext)];

void main() {
  group('clip_sensitive.json', () {
    final d = loadVectors('clip_sensitive.json');
    for (final v in _list(d, 'vectors')) {
      group(v['name'], () {
        final ns = v['namespace'] as String;
        final h = headerFrom(v['header'] as J);
        final key = hx(v['key_hex'] as String);
        final pt = hx(v['plaintext_hex'] as String);
        test('canonical header (with extension) and aad_base', () async {
          expect(hexEncode(canonicalClipHeader(ns, h)), v['canonical_header_hex']);
          expect(hexEncode(await clipAadBase(ns, h)), v['aad_base_hex']);
          final ttl = (v['header'] as J)['sensitive_ttl_seconds'] as int? ?? 0;
          expect(
              hexEncode(canonicalClipHeader(ns, h))
                  .endsWith(hexEncode(concatBytes([
                [0, 0, 0, 9],
                utf8.encode('sensitive'),
                [ttl >> 24 & 0xff, ttl >> 16 & 0xff, ttl >> 8 & 0xff, ttl & 0xff]
              ]))),
              ttl != 0);
        });
        test('encrypt reproduces every chunk', () async {
          final got = await ClipEncryptor(namespace: ns, key: key, header: h)
              .encrypt(pt)
              .toList();
          final want = _list(v, 'chunks');
          expect(got.length, want.length);
          for (var i = 0; i < got.length; i++) {
            expect(hexEncode(got[i].ciphertext), want[i]['ciphertext_hex']);
            expect(got[i].isLast, want[i]['is_last']);
          }
        });
        test('decrypt', () async {
          final out = await decryptClip(
              namespace: ns,
              key: key,
              header: h,
              chunks: chunksFrom(v['chunks'] as List));
          expect(hexEncode(out), hexEncode(pt));
          if (h.kind == ClipKind.CLIP_KIND_OPAQUE) {
            final inner = decodeOpaque(out);
            expect(inner.content, isNotEmpty);
          } else if (v['plaintext_utf8'] != null) {
            expect(utf8.decode(out), v['plaintext_utf8']);
          }
        });
      });
    }
    for (final v in _list(d, 'negative')) {
      test('negative ${v['name']}', () async {
        await expectLater(
            decryptClip(
                namespace: v['namespace'] as String,
                key: hx(v['key_hex'] as String),
                header: headerFrom(v['header'] as J),
                chunks: chunksFrom(v['chunks'] as List)),
            throwsA(isA<CryptoAuthException>()));
      });
    }
    test('TTL range', () {
      for (final ok in [0, 10, 60, 86400]) {
        validateSensitiveTtl(ok);
      }
      for (final bad in [1, 9, 86401, 1 << 31]) {
        expect(() => validateSensitiveTtl(bad),
            throwsA(isA<CryptoFormatException>()));
        expect(
            () => newClipHeader(
                clipId: 'c',
                epoch: 1,
                senderDeviceId: 's',
                kind: ClipKind.CLIP_KIND_TEXT,
                mime: textMime,
                plaintextSize: 1,
                sensitiveTtlSeconds: bad),
            throwsA(isA<CryptoFormatException>()));
      }
      final h = newClipHeader(
          clipId: 'c',
          epoch: 1,
          senderDeviceId: 's',
          kind: ClipKind.CLIP_KIND_TEXT,
          mime: textMime,
          plaintextSize: 1);
      expect(h.hasSensitiveTtlSeconds(), isFalse);
      validateClipHeader(h);
      expect(() => validateClipHeader(h.deepCopy()..sensitiveTtlSeconds = 5),
          throwsA(isA<CryptoFormatException>()));
    });
  });

  group('signing_key_proof.json', () {
    final d = loadVectors('signing_key_proof.json');
    for (final v in _list(d, 'vectors')) {
      test(v['name'], () async {
        final seed = hx(v['signing_seed_hex'] as String);
        final pub = await signingPublicKey(seed);
        expect(hexEncode(pub), v['signing_public_key_hex']);
        final ns = v['namespace'] as String;
        final id = v['device_id'] as String;
        expect(hexEncode(signingKeyProofInput(ns, id, pub)), v['input_hex']);
        final pk = hx(v['proof_key_hex'] as String);
        final proof = await computeSigningKeyProof(
            proofKey: pk, namespace: ns, deviceId: id, signingPublicKey: pub);
        expect(hexEncode(proof), v['proof_hex']);
        expect(
            await verifySigningKeyProof(
                proofKey: pk,
                namespace: ns,
                deviceId: id,
                signingPublicKey: pub,
                proof: proof),
            isTrue);
      });
    }
    for (final v in _list(d, 'negative')) {
      test('negative ${v['name']}', () async {
        expect(
            await verifySigningKeyProof(
                proofKey: hx(v['proof_key_hex'] as String),
                namespace: v['namespace'] as String,
                deviceId: v['device_id'] as String,
                signingPublicKey: hx(v['signing_public_key_hex'] as String),
                proof: hx(v['proof_hex'] as String)),
            isFalse);
      });
    }
    test('argument checks', () async {
      expect(() => signingPublicKey([1, 2]), throwsArgumentError);
      expect(
          () => computeSigningKeyProof(
              proofKey: List.filled(32, 1),
              namespace: 'n',
              deviceId: 'd',
              signingPublicKey: [1]),
          throwsArgumentError);
      expect(generateSigningSeed().length, 32);
    });
  });

  group('clip_signature.json', () {
    final d = loadVectors('clip_signature.json');
    for (final v in _list(d, 'vectors')) {
      test(v['name'], () async {
        final ns = v['namespace'] as String;
        final h = headerFrom(v['header'] as J);
        final key = hx(v['key_hex'] as String);
        final seed = hx(v['signing_seed_hex'] as String);
        final pub = hx(v['signing_public_key_hex'] as String);
        final chunks = await ClipEncryptor(namespace: ns, key: key, header: h)
            .encrypt(hx(v['plaintext_hex'] as String))
            .toList();
        final want = _list(v, 'chunks');
        final hasher = ChunkHasher();
        for (var i = 0; i < chunks.length; i++) {
          expect(hexEncode(chunks[i].ciphertext), want[i]['ciphertext_hex']);
          expect(hexEncode(await hasher.add(chunks[i].ciphertext)),
              want[i]['chunk_hash_hex']);
        }
        expect(hasher.length, chunks.length);
        final ch = await hasher.sum();
        expect(hexEncode(ch), v['chunks_hash_hex']);
        expect(hexEncode(await clipAadBase(ns, h)), v['aad_base_hex']);
        final msg = await clipSignatureMessageFor(ns, h, ch);
        expect(hexEncode(msg), v['message_hex']);
        final sig = await signClipHash(seed, ns, h, ch);
        expect(hexEncode(sig), v['signature_hex']);
        expect(await ed25519Verify(pub, msg, sig), isTrue);
        // Resume-style: hashes added from storage give the same result.
        final h2 = ChunkHasher();
        for (final x in hasher.hashes) {
          h2.addHash(x);
        }
        expect(await h2.sum(), ch);
      });
    }
    for (final v in _list(d, 'negative')) {
      test('negative ${v['name']} (${v['error']})', () async {
        final ns = v['namespace'] as String;
        final h = headerFrom(v['header'] as J);
        final sig = hx(v['signature_hex'] as String);
        final ch = await chunksHashOf(
            await _hashes(chunksFrom(v['chunks'] as List)));
        final msg = await clipSignatureMessageFor(ns, h, ch);
        expect(
            await ed25519Verify(
                hx(v['signing_public_key_hex'] as String), msg, sig),
            isFalse);
        if (v['error'] == 'malformed') expect(sig.length, isNot(64));
      });
    }
  });

  test('ed25519Verify: many concurrent checks (helper isolates) stay exact',
      () async {
    final seed = List<int>.generate(32, (i) => i);
    final pub = await signingPublicKey(seed);
    final msgs = [
      for (var i = 0; i < 3 * ed25519VerifyConcurrency + 1; i++)
        utf8.encode('message $i')
    ];
    final sigs = [for (final m in msgs) await ed25519Sign(seed, m)];
    final results = await Future.wait([
      for (var i = 0; i < msgs.length; i++)
        // Odd ones checked against the wrong message.
        ed25519Verify(pub, msgs[i.isOdd ? (i + 1) % msgs.length : i], sigs[i]),
    ]);
    expect(results, [for (var i = 0; i < msgs.length; i++) i.isEven]);
    // Non-Uint8List inputs and malformed lengths.
    expect(await ed25519Verify([...pub], [...msgs[0]], [...sigs[0]]), isTrue);
    expect(await ed25519Verify(pub, msgs[0], sigs[0].sublist(1)), isFalse);
  });

  group('file_signature.json', () {
    final d = loadVectors('file_signature.json');
    for (final v in _list(d, 'vectors')) {
      test(v['name'], () async {
        final ns = v['namespace'] as String;
        final h = fileHeaderFrom(v['header'] as J);
        final key = hx(v['key_hex'] as String);
        final seed = hx(v['signing_seed_hex'] as String);
        final pub = hx(v['signing_public_key_hex'] as String);
        final pt = hx(v['plaintext_hex'] as String? ?? '');
        final chunks = await FileEncryptor(namespace: ns, key: key, header: h)
            .encryptStream(Stream.value(pt))
            .toList();
        final want = _list(v, 'chunks');
        final hasher = ChunkHasher();
        for (var i = 0; i < chunks.length; i++) {
          expect(hexEncode(chunks[i].ciphertext), want[i]['ciphertext_hex']);
          expect(hexEncode(await hasher.add(chunks[i].ciphertext)),
              want[i]['chunk_hash_hex']);
        }
        final ch = await hasher.sum();
        expect(hexEncode(ch), v['chunks_hash_hex']);
        expect(hexEncode(await fileAadBase(ns, h)), v['aad_base_hex']);
        expect(hexEncode(await fileMetaHash(h.metaNonce, h.encryptedMeta)),
            v['meta_hash_hex']);
        final msg = await fileSignatureMessageFor(ns, h, ch);
        expect(hexEncode(msg), v['message_hex']);
        final sig = await signFileHash(seed, ns, h, ch);
        expect(hexEncode(sig), v['signature_hex']);
        expect(await ed25519Verify(pub, msg, sig), isTrue);
      });
    }
    for (final v in _list(d, 'negative')) {
      test('negative ${v['name']}', () async {
        final ns = v['namespace'] as String;
        final h = fileHeaderFrom(v['header'] as J);
        final ch = await chunksHashOf(
            await _hashes(chunksFrom(v['chunks'] as List)));
        final msg = await fileSignatureMessageFor(ns, h, ch);
        expect(
            await ed25519Verify(hx(v['signing_public_key_hex'] as String), msg,
                hx(v['signature_hex'] as String)),
            isFalse);
      });
    }
  });

  group('opaque.json', () {
    final d = loadVectors('opaque.json');
    test('padding', () {
      for (final p in _list(d, 'padding')) {
        final l = p['l'] as int;
        expect(padme(l), p['padme'], reason: 'padme($l)');
        expect(opaquePaddedSize(l), p['padded_size'], reason: 'padded($l)');
      }
    });
    for (final v in _list(d, 'vectors')) {
      test('encode/decode ${v['name']}', () {
        final c = OpaqueContent(
            kind: ClipKind.valueOf(v['kind'] as int)!,
            mime: v['mime'] as String,
            content: hx(v['content_hex'] as String));
        final env = encodeOpaque(c);
        expect(hexEncode(env), v['envelope_hex']);
        expect(env.length, v['padded_size']);
        expect(
            opaquePlaintextSize(c.mime.length, c.content.length), v['padded_size']);
        final back = decodeOpaque(env);
        expect(back.kind, c.kind);
        expect(back.mime, c.mime);
        expect(back.content, c.content);
      });
    }
    for (final v in _list(d, 'invalid')) {
      test('invalid ${v['name']}', () {
        expect(() => decodeOpaque(hx(v['envelope_hex'] as String)),
            throwsA(isA<CryptoFormatException>()));
      });
    }
    for (final v in _list(d, 'clips')) {
      test('clip ${v['name']}', () async {
        final ns = v['namespace'] as String;
        final h = headerFrom(v['header'] as J);
        expect(hexEncode(canonicalClipHeader(ns, h)), v['canonical_header_hex']);
        expect(hexEncode(await clipAadBase(ns, h)), v['aad_base_hex']);
        final pt = await decryptClip(
            namespace: ns,
            key: hx(v['key_hex'] as String),
            header: h,
            chunks: chunksFrom(v['chunks'] as List));
        expect(hexEncode(pt), v['plaintext_hex']);
        final inner = decodeOpaque(pt);
        final png = _list(d, 'vectors').firstWhere((x) => x['name'] == 'png_300');
        expect(inner.kind, ClipKind.CLIP_KIND_IMAGE);
        expect(inner.mime, 'image/png');
        expect(hexEncode(inner.content), png['content_hex']);
      });
    }
    test('encoder rejects what the decoder would reject', () {
      for (final c in [
        OpaqueContent(
            kind: ClipKind.CLIP_KIND_OPAQUE, mime: opaqueMime, content: hx('01')),
        OpaqueContent(kind: ClipKind.CLIP_KIND_TEXT, mime: textMime, content: hx('')),
        OpaqueContent(
            kind: ClipKind.CLIP_KIND_TEXT, mime: 'image/png', content: hx('01')),
      ]) {
        expect(() => encodeOpaque(c), throwsA(isA<CryptoFormatException>()));
      }
    });
  });
}
