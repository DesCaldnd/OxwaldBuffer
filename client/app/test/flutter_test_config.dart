import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/golden.dart';

/// Share of pixels (0..1) a golden may differ by on CI.
///
/// Goldens are rendered on a developer Mac; GitHub's macOS runners (same
/// pinned Flutter) anti-alias a few glyph edges differently: every mismatch
/// seen there was 15–120 px, at most 0.02 % of the image. 0.1 % absorbs that
/// and still catches a missing icon or a changed label.
const ciGoldenTolerance = 0.001;

/// Loads bundled fonts before every test file so goldens render real text.
///
/// Goldens are rendered on macOS with the Flutter version pinned in CI
/// (.github/workflows/ci.yml); text rasterization differs on Linux and
/// Windows, so there the golden tests still build and pump their widgets but
/// skip the pixel comparison. On macOS CI (`CI=true`) the comparison allows
/// [ciGoldenTolerance]; locally it stays exact.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadAppFonts();
  final current = goldenFileComparator;
  if (!Platform.isMacOS) {
    goldenFileComparator = MacOSOnlyGoldenComparator(current);
  } else if (Platform.environment['CI'] == 'true' &&
      current is LocalFileComparator) {
    goldenFileComparator = TolerantGoldenComparator(
        current.basedir.resolve('flutter_test_config.dart'), ciGoldenTolerance);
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

/// [LocalFileComparator] that passes an image of the golden's size differing
/// in at most [tolerance] of its pixels.
class TolerantGoldenComparator extends LocalFileComparator {
  TolerantGoldenComparator(super.testFile, this.tolerance);

  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
        imageBytes, await getGoldenBytes(golden));
    try {
      if (result.passed || result.diffPercent <= tolerance) return true;
      throw FlutterError(await generateFailureOutput(result, golden, basedir));
    } finally {
      result.dispose();
    }
  }
}
