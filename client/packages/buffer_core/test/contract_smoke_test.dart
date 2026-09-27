import 'package:buffer_core/buffer_core.dart';
import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

void main() {
  test('generated contract round-trips through the wire format', () {
    final header = ClipHeader(
      clipId: '01923f4e-6b7a-7c3d-8e9f-0a1b2c3d4e5f',
      epoch: 1,
      kind: ClipKind.CLIP_KIND_TEXT,
      mime: 'text/plain; charset=utf-8',
      plaintextSize: Int64(5),
      chunkSize: 1048576,
      chunkCount: 1,
      createdAt: Timestamp(seconds: Int64(1700000000), nanos: 5),
    );
    final decoded = ClipHeader.fromBuffer(header.writeToBuffer());
    expect(decoded, equals(header));
  });

  test('error reasons are addressable by their full enum name', () {
    final byName = {for (final r in ErrorReason.values) r.name: r};
    expect(byName['ERROR_REASON_RATE_LIMITED'], ErrorReason.ERROR_REASON_RATE_LIMITED);
  });
}
