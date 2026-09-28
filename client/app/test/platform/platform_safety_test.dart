import 'dart:typed_data';

import 'package:buffer_app/platform/desktop_misc.dart';
import 'package:buffer_app/ui/util/file_kinds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('saveImage', () {
    test('maps only known image types to extensions', () {
      expect(imageExtensions['image/png'], 'png');
      expect(imageExtensions['image/jpeg'], 'jpg');
      expect(imageExtensions['image/webp'], 'webp');
      expect(imageExtensions['image/gif'], 'gif');
    });

    test('refuses peer MIME types that are not allow-listed', () async {
      final saver = DownloadsFileSaver();
      final bytes = Uint8List.fromList([1, 2, 3]);
      for (final mime in [
        r'image/..\..\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup\x.bat',
        'image/../../.bashrc',
        'image/svg+xml',
        'text/plain',
        '',
      ]) {
        expect(await saver.saveImage(bytes, mime), isNull, reason: mime);
      }
    });
  });

  test('notification markup is escaped', () {
    expect(escapeNotificationMarkup('<a href="x">A & B</a>'),
        '&lt;a href="x"&gt;A &amp; B&lt;/a&gt;');
    expect(escapeNotificationMarkup('plain'), 'plain');
  });

  test('isRiskyToOpen', () {
    for (final n in [
      'setup.exe',
      'RUN.BAT',
      'x.ps1',
      'report.docm',
      'link.lnk',
      'evil.exe.',
      'evil.exe . ',
      'Installer.pkg',
      'tool.command',
      'app.apk',
      'script.sh',
    ]) {
      expect(isRiskyToOpen(n), isTrue, reason: n);
    }
    for (final n in ['report.pdf', 'photo.jpg', 'notes.txt', 'exe', 'a.docx']) {
      expect(isRiskyToOpen(n), isFalse, reason: n);
    }
  });
}
