import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:buffer_core/api.dart';
import 'package:buffer_core/src/crypto/bytes.dart';
import 'package:buffer_core/src/crypto/clip_crypto.dart' show chunkAad, chunkNonce;
import 'package:buffer_core/src/crypto/envelope.dart';
import 'package:buffer_core/src/crypto/file_crypto.dart';
import 'package:buffer_core/src/crypto/primitives.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

import '../support/vectors.dart';

FileHeader fileHeaderFrom(Map<String, dynamic> h) => FileHeader(
      fileId: h['file_id'] as String,
      epoch: h['epoch'] as int,
      senderDeviceId: h['sender_device_id'] as String,
      plaintextSize: Int64(h['plaintext_size'] as int),
      chunkSize: h['chunk_size'] as int,
      chunkCount: h['chunk_count'] as int,
      noncePrefix: hx(h['nonce_prefix_hex'] as String),
      createdAt: Timestamp(
          seconds: Int64(h['created_at_seconds'] as int),
          nanos: h['created_at_nanos'] as int),
      metaNonce: hx(h['meta_nonce_hex'] as String),
      encryptedMeta: hx(h['encrypted_meta_hex'] as String),
    );

List<EncryptedChunk> chunksFrom(List<dynamic> cs) => [
      for (final c in cs.cast<Map<String, dynamic>>())
        EncryptedChunk(
            index: c['index'] as int,
            isLast: c['is_last'] as bool,
            ciphertext: hx(c['ciphertext_hex'] as String)),
    ];

final _failure = throwsA(anyOf(isA<CryptoAuthException>(),
    isA<CryptoFormatException>(), isA<FileSequenceException>()));

void main() {
  final d = loadVectors('file.json');

  for (final v in (d['vectors'] as List).cast<Map<String, dynamic>>()) {
    group('vector ${v['name']}', () {
      final ns = v['namespace'] as String;
      final header = fileHeaderFrom(v['header'] as Map<String, dynamic>);
      final key = hx(v['key_hex'] as String);
      final pt = hx(v['plaintext_hex'] as String? ?? '');
      final m = v['meta'] as Map<String, dynamic>;
      final meta = FileMeta(
          name: m['name'] as String,
          mime: m['mime'] as String,
          mtimeMs: m['mtime_ms'] as int);

      test('canonical header, aad_base, meta aad', () async {
        expect(hexEncode(canonicalFileHeader(ns, header)),
            v['canonical_header_hex']);
        final base = await fileAadBase(ns, header);
        expect(hexEncode(base), v['aad_base_hex']);
        expect(hexEncode(fileMetaAad(base)), v['meta_aad_hex']);
        validateFileHeader(header);
      });

      test('meta encode/seal/decrypt', () async {
        expect(hexEncode(encodeFileMeta(meta)), v['meta_plaintext_hex']);
        final sealed =
            await sealFileMeta(key, ns, header, header.metaNonce, meta);
        expect(hexEncode(sealed), v['header']['encrypted_meta_hex']);
        final got = await decryptFileMeta(key, ns, header);
        expect(got, meta);
        expect(got.hashCode, meta.hashCode);
      });

      test('encrypt reproduces chunks (list and stream source)', () async {
        final want = (v['chunks'] as List).cast<Map<String, dynamic>>();
        final enc = FileEncryptor(namespace: ns, key: key, header: header);
        // Feed the plaintext in odd-sized pieces to exercise re-chunking.
        Stream<List<int>> src() async* {
          for (var i = 0; i < pt.length; i += 5) {
            yield pt.sublist(i, i + 5 > pt.length ? pt.length : i + 5);
          }
          if (pt.isEmpty) yield const [];
        }

        final got = await enc.encryptStream(src()).toList();
        expect(got.length, want.length);
        final base = await fileAadBase(ns, header);
        for (var i = 0; i < got.length; i++) {
          expect(got[i].index, want[i]['index']);
          expect(got[i].isLast, want[i]['is_last']);
          expect(hexEncode(got[i].ciphertext), want[i]['ciphertext_hex']);
          expect(hexEncode(chunkNonce(header.noncePrefix, i)),
              want[i]['nonce_hex']);
          expect(hexEncode(chunkAad(base, i, want[i]['is_last'] as bool)),
              want[i]['aad_hex']);
        }
      });

      test('decrypt full and resume from from_chunk', () async {
        final chunks = chunksFrom(v['chunks'] as List);
        final full = await decryptFileChunks(
            namespace: ns, key: key, header: header, chunks: chunks);
        expect(hexEncode(full), hexEncode(pt));
        final from = v['from_chunk'] as int;
        final tail = await decryptFileChunks(
            namespace: ns,
            key: key,
            header: header,
            fromChunk: from,
            chunks: chunks.skip(from));
        expect(hexEncode(tail), v['resume_plaintext_hex'] ?? '');
        expect(resumeChunk(header, from * header.chunkSize + 1), from);
      });
    });
  }

  for (final v in (d['negative'] as List).cast<Map<String, dynamic>>()) {
    test('negative ${v['name']} (${v['target']}, ${v['error']})', () async {
      final ns = v['namespace'] as String;
      final key = hx(v['key_hex'] as String);
      final h = fileHeaderFrom(v['header'] as Map<String, dynamic>);
      if (v['target'] == 'meta') {
        await expectLater(decryptFileMeta(key, ns, h), _failure);
      } else {
        final from = v['from_chunk'] as int;
        await expectLater(
            decryptFileChunks(
                namespace: ns,
                key: key,
                header: h,
                fromChunk: from,
                chunks: chunksFrom(v['chunks'] as List? ?? const [])),
            _failure);
      }
    });
  }

  for (final v
      in (d['meta_decode_invalid'] as List).cast<Map<String, dynamic>>()) {
    test('meta_decode_invalid ${v['name']}', () {
      expect(() => decodeFileMeta(hx(v['meta_plaintext_hex'] as String)),
          throwsA(isA<CryptoFormatException>()));
    });
  }

  group('sanitize', () {
    for (final v in (d['sanitize'] as List).cast<Map<String, dynamic>>()) {
      final input = v['input'] as String;
      test('"${input.length > 40 ? '${input.substring(0, 40)}…' : input}"', () {
        final out = sanitizeFileName(input);
        expect(out, v['output']);
        expect(utf8.encode(out).length, lessThanOrEqualTo(255));
      });
    }
    test('lone surrogates are replaced like invalid UTF-8', () {
      expect(sanitizeFileName('a\uD800b'), 'a_b');
    });
  });

  group('collision', () {
    for (final v in (d['collision'] as List).cast<Map<String, dynamic>>()) {
      test('${v['n']}', () {
        expect(fileNameWithSuffix(v['input'] as String, v['n'] as int),
            v['output']);
      });
    }
  });

  group('builder, meta and stream edge cases', () {
    final key = randomBytes(32);

    Future<FileHeader> build(int size, {int chunkSize = 7}) async {
      final h = newFileHeader(
          fileId: 'f',
          epoch: 2,
          senderDeviceId: 's',
          plaintextSize: size,
          chunkSize: chunkSize);
      await encryptFileMeta(key, 'n', h,
          const FileMeta(name: 'a.txt', mime: 'text/plain', mtimeMs: 5));
      return h;
    }

    test('newFileHeader defaults and meta fields', () async {
      final h = newFileHeader(
          fileId: 'f', epoch: 1, senderDeviceId: 's', plaintextSize: 0);
      expect(h.chunkSize, defaultFileChunkSize);
      expect(h.chunkCount, 1);
      expect(h.noncePrefix.length, 8);
      final h2 = await build(20);
      expect(h2.metaNonce.length, 12);
      expect(h2.encryptedMeta.length, greaterThanOrEqualTo(33));
      expect((await decryptFileMeta(key, 'n', h2)).name, 'a.txt');
    });

    test('round trip, empty file and fingerprint', () async {
      for (final size in [0, 1, 7, 8, 100]) {
        final h = await build(size);
        final pt = randomBytes(size);
        final chunks = await FileEncryptor(namespace: 'n', key: key, header: h)
            .encryptStream(Stream.value(pt))
            .toList();
        expect(chunks.length, h.chunkCount);
        expect(
            await decryptFileChunks(
                namespace: 'n', key: key, header: h, chunks: chunks),
            pt);
      }
      final a = await build(10);
      final b = a.deepCopy();
      expect(await fileHeaderFingerprint('n', a),
          await fileHeaderFingerprint('n', b));
      b.encryptedMeta = [...b.encryptedMeta]..[0] ^= 1;
      expect(await fileHeaderFingerprint('n', a),
          isNot(await fileHeaderFingerprint('n', b)));
    });

    test('source shorter or longer than plaintext_size aborts', () async {
      final h = await build(10);
      final enc = FileEncryptor(namespace: 'n', key: key, header: h);
      await expectLater(
          enc.encryptStream(Stream.value(Uint8List(9))).toList(),
          throwsA(isA<FileSourceChangedException>()));
      await expectLater(
          enc.encryptStream(Stream.value(Uint8List(11))).toList(),
          throwsA(isA<FileSourceChangedException>()));
      expect(FileSourceChangedException(1, 2).toString(), contains('2'));
    });

    test('decryptor sequence rules', () async {
      final h = await build(20);
      final chunks = await FileEncryptor(namespace: 'n', key: key, header: h)
          .encryptStream(Stream.value(Uint8List(20)))
          .toList();
      final dec = FileDecryptor(namespace: 'n', key: key, header: h);
      expect(dec.nextIndex, 0);
      expect(dec.isComplete, isFalse);
      await expectLater(dec.open(chunks[1]), throwsA(isA<FileSequenceException>()));
      await expectLater(dec.open(chunks[0]), throwsA(isA<FileSequenceException>()));
      final dec2 = FileDecryptor(namespace: 'n', key: key, header: h);
      for (final c in chunks) {
        await dec2.open(c);
      }
      expect(dec2.isComplete, isTrue);
      await expectLater(dec2.open(chunks.last), throwsA(isA<FileSequenceException>()));
      expect(FileSequenceException('x').toString(), contains('x'));
      final wrongLen = EncryptedChunk(
          index: 0, isLast: false, ciphertext: chunks[0].ciphertext.sublist(1));
      await expectLater(FileDecryptor(namespace: 'n', key: key, header: h).open(wrongLen),
          throwsA(isA<FileSequenceException>()));
      final wrongLast =
          EncryptedChunk(index: 0, isLast: true, ciphertext: chunks[0].ciphertext);
      await expectLater(FileDecryptor(namespace: 'n', key: key, header: h).open(wrongLast),
          throwsA(isA<FileSequenceException>()));
    });

    test('constructor checks', () async {
      final h = await build(3);
      expect(() => FileEncryptor(namespace: 'n', key: [1], header: h),
          throwsA(isA<CryptoFormatException>()));
      expect(() => FileDecryptor(namespace: 'n', key: [1], header: h),
          throwsA(isA<CryptoFormatException>()));
      expect(() => FileDecryptor(namespace: 'n', key: key, header: h, fromChunk: -1),
          throwsA(isA<CryptoFormatException>()));
      expect(
          () => newFileHeader(
              fileId: 'f', epoch: 1, senderDeviceId: 's', plaintextSize: 1, chunkSize: 0),
          throwsA(isA<CryptoFormatException>()));
    });

    test('header validation', () async {
      final base = await build(3);
      validateFileHeader(base);
      for (final mutate in <void Function(FileHeader)>[
        (h) => h.noncePrefix = [1, 2],
        (h) => h.chunkSize = 0,
        (h) => h.chunkCount = 5,
        (h) => h.createdAt = Timestamp(nanos: 1000000000),
        (h) => h.createdAt = Timestamp(nanos: -1),
        (h) => h.plaintextSize = Int64(-1),
      ]) {
        final h = base.deepCopy();
        mutate(h);
        expect(() => validateFileHeader(h), throwsA(isA<CryptoFormatException>()));
      }
    });

    test('meta sender-side rules', () {
      for (final bad in [
        const FileMeta(name: '', mime: '', mtimeMs: 0),
        FileMeta(name: 'x' * 1025, mime: '', mtimeMs: 0),
        FileMeta(name: 'a', mime: 'x' * 256, mtimeMs: 0),
        const FileMeta(name: 'a', mime: 'тип', mtimeMs: 0),
        const FileMeta(name: 'a\uD800', mime: '', mtimeMs: 0),
      ]) {
        expect(() => encodeFileMeta(bad), throwsA(isA<CryptoFormatException>()));
      }
      expect(const FileMeta(name: 'a', mime: '', mtimeMs: 1).toString(),
          contains('a'));
    });

    test('meta nonce / length checks', () async {
      final h = await build(3);
      expect(() => sealFileMeta(key, 'n', h, [1],
              const FileMeta(name: 'a', mime: '', mtimeMs: 0)),
          throwsA(isA<CryptoFormatException>()));
      final short = h.deepCopy()..encryptedMeta = Uint8List(32);
      await expectLater(decryptFileMeta(key, 'n', short),
          throwsA(isA<CryptoFormatException>()));
      final long = h.deepCopy()..encryptedMeta = Uint8List(4097);
      await expectLater(decryptFileMeta(key, 'n', long),
          throwsA(isA<CryptoFormatException>()));
    });

    test('resumeChunk caps and handles degenerate headers', () async {
      final h = await build(20); // chunk 7 → 3 chunks
      expect(resumeChunk(h, 0), 0);
      expect(resumeChunk(h, 13), 1);
      expect(resumeChunk(h, 14), 2);
      expect(resumeChunk(h, 1000), 2);
      expect(resumeChunk(FileHeader(), 10), 0);
    });

    test('splitFileExtension', () {
      expect(splitFileExtension('a.tar.gz'), ('a.tar', '.gz'));
      expect(splitFileExtension('.bashrc'), ('.bashrc', ''));
      expect(splitFileExtension('x.${'y' * 16}'), ('x.${'y' * 16}', ''));
    });
  });
}
