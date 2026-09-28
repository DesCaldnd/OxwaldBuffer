import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens links from clips (text action chips, rendered HTML / Markdown)
/// and `tel:` URIs. Only ever called on an explicit tap.
abstract interface class UrlOpener {
  /// True if some app handled [uri].
  Future<bool> open(Uri uri);
}

/// url_launcher in an external application (browser / dialer), never an
/// in-app web view.
class LauncherUrlOpener implements UrlOpener {
  const LauncherUrlOpener();

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on Object catch (e) {
      debugPrint('open $uri failed: $e');
      return false;
    }
  }
}

/// Records opened URIs (tests).
class RecordingUrlOpener implements UrlOpener {
  RecordingUrlOpener({this.result = true});
  final opened = <Uri>[];
  bool result;

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return result;
  }
}
