import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/golden.dart';

/// Loads bundled fonts before every test file so goldens render real text.
///
/// Goldens are rendered on macOS with the Flutter version pinned in CI
/// (.github/workflows/ci.yml); text rasterization differs on Linux and
/// Windows, so there the golden tests still build and pump their widgets but
/// skip the pixel comparison.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadAppFonts();
  if (!Platform.isMacOS) {
    goldenFileComparator = MacOSOnlyGoldenComparator(goldenFileComparator);
  }
  await testMain();
}

/// Accepts every image; refuses to (re)write goldens off macOS.
class MacOSOnlyGoldenComparator extends GoldenFileComparator {
  MacOSOnlyGoldenComparator(this.delegate);

  final GoldenFileComparator delegate;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async => true;

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) =>
      throw UnsupportedError(
          'Goldens are rendered on macOS; update them there ($golden).');

  @override
  Uri getTestUri(Uri key, int? version) => delegate.getTestUri(key, version);
}
