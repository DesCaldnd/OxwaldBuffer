import 'package:buffer_core/src/crypto/uuid.dart';
import 'package:test/test.dart';

void main() {
  test('uuidv7 is canonical and time ordered', () {
    final a = uuidV7(now: DateTime.utc(2026, 1, 1));
    final b = uuidV7(now: DateTime.utc(2026, 1, 2));
    expect(isUuidV7(a), isTrue);
    expect(isUuidV7(b), isTrue);
    expect(a.compareTo(b), lessThan(0));
    expect(uuidV7(), isNot(uuidV7()));
    expect(isUuidV7('01923f4e-6b7a-4c3d-8e9f-0a1b2c3d4e5f'), isFalse);
  });
}
