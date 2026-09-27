import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'support/golden.dart';

/// Loads bundled fonts before every test file so goldens render real text.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  await loadAppFonts();
  await testMain();
}
