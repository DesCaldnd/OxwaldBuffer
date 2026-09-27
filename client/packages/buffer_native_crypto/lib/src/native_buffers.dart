import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Native buffers of one AEAD call. Every buffer gets at least one byte so
/// zero-length inputs still have a valid pointer. Secret ones (keys,
/// plaintext) are zeroed before being freed; public ones (nonce, AAD,
/// ciphertext) are just freed.
final class NativeBuffers {
  final _all = <(Pointer<Uint8>, int, bool)>[];

  /// Copies [bytes] into a fresh native buffer of `bytes.length + extra`.
  Pointer<Uint8> copy(Uint8List bytes, {int extra = 0, bool secret = false}) {
    final p = alloc(bytes.length + extra, secret: secret);
    p.asTypedList(bytes.length).setAll(0, bytes);
    return p;
  }

  /// A native buffer of [length] (at least 1) bytes.
  Pointer<Uint8> alloc(int length, {bool secret = false}) {
    final p = malloc<Uint8>(length < 1 ? 1 : length);
    _all.add((p, length, secret));
    return p;
  }

  /// A Dart copy of the first [length] bytes of [p]. (Not an external
  /// typed list with a finalizer: results may leave the isolate through
  /// `Isolate.exit`, whose shutdown would run the finalizer.)
  Uint8List result(Pointer<Uint8> p, int length) =>
      Uint8List.fromList(p.asTypedList(length));

  /// Zeroes the secret buffers and frees every buffer.
  void free() {
    for (final (p, n, secret) in _all) {
      if (secret && n > 0) p.asTypedList(n).fillRange(0, n, 0);
      malloc.free(p);
    }
    _all.clear();
  }
}
