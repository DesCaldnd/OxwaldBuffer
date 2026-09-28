import 'package:buffer_core/buffer_core.dart' show NamespaceColor;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/colors.dart';

/// File type groups of DESIGN.md §2.4 (icon + color).
enum FileKind { pdf, image, video, audio, archive, document, other }

const _ext = <String, String>{
  'pdf': 'application/pdf',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
  'heic': 'image/heic',
  'heif': 'image/heif',
  'bmp': 'image/bmp',
  'svg': 'image/svg+xml',
  'tif': 'image/tiff',
  'tiff': 'image/tiff',
  'mp4': 'video/mp4',
  'mov': 'video/quicktime',
  'mkv': 'video/x-matroska',
  'webm': 'video/webm',
  'avi': 'video/x-msvideo',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'wav': 'audio/wav',
  'flac': 'audio/flac',
  'ogg': 'audio/ogg',
  'aac': 'audio/aac',
  'zip': 'application/zip',
  '7z': 'application/x-7z-compressed',
  'rar': 'application/vnd.rar',
  'tar': 'application/x-tar',
  'gz': 'application/gzip',
  'tgz': 'application/gzip',
  'txt': 'text/plain',
  'md': 'text/markdown',
  'csv': 'text/csv',
  'json': 'application/json',
  'rtf': 'application/rtf',
  'doc': 'application/msword',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel',
  'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint',
  'pptx':
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt': 'application/vnd.oasis.opendocument.text',
  'pages': 'application/vnd.apple.pages',
};

String _extOf(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? '' : name.substring(i + 1).toLowerCase();
}

/// Extensions of files that run code (or install / change the system)
/// when opened with the default handler: Windows executables and scripts,
/// macro-enabled Office documents, macOS apps / installers / shell
/// scripts, Linux launchers and packages, Android packages.
const _risky = {
  // Windows
  'exe', 'msi', 'msp', 'msix', 'appx', 'appinstaller', 'bat', 'cmd',
  'com', 'scr', 'pif', 'cpl', 'dll', 'ocx', 'sys', 'inf', 'reg', 'lnk',
  'url', 'scf', 'msc', 'hta', 'chm', 'ps1', 'psm1', 'psd1', 'vb', 'vbs',
  'vbe', 'js', 'jse', 'ws', 'wsf', 'wsh', 'wsc', 'jar', 'appref-ms',
  'application', 'gadget', 'library-ms', 'settingcontent-ms', 'iso',
  'img', 'vhd', 'vhdx', 'docm', 'dotm', 'xlsm', 'xltm', 'xlam', 'pptm',
  'potm', 'ppam', 'ppsm',
  // macOS
  'app', 'command', 'tool', 'terminal', 'pkg', 'mpkg', 'dmg', 'workflow',
  'scpt', 'scptd', 'applescript', 'webloc', 'fileloc', 'inetloc',
  // Linux / Unix
  'sh', 'bash', 'zsh', 'csh', 'ksh', 'run', 'bin', 'desktop', 'appimage',
  'deb', 'rpm', 'py', 'pl', 'rb',
  // Android
  'apk', 'apks', 'xapk', 'aab',
};

/// True if opening [name] with its default handler may run code: the
/// user is asked first. Windows ignores trailing dots and spaces
/// (`evil.exe.` runs as `evil.exe`), so they are stripped.
bool isRiskyToOpen(String name) {
  final n = name.replaceFirst(RegExp(r'[. ]+$'), '');
  return _risky.contains(_extOf(n));
}

/// MIME type guessed from the extension ('' when unknown).
String mimeForName(String name) => _ext[_extOf(name)] ?? '';

FileKind fileKindOf(String? name, [String? mime]) {
  var m = (mime ?? '').toLowerCase();
  if (m.isEmpty || m == 'application/octet-stream') m = mimeForName(name ?? '');
  if (m == 'application/pdf') return FileKind.pdf;
  if (m.startsWith('image/')) return FileKind.image;
  if (m.startsWith('video/')) return FileKind.video;
  if (m.startsWith('audio/')) return FileKind.audio;
  if (m.contains('zip') ||
      m.contains('compressed') ||
      m.contains('x-tar') ||
      m.contains('rar') ||
      m == 'application/gzip') {
    return FileKind.archive;
  }
  if (m.startsWith('text/') ||
      m.contains('word') ||
      m.contains('document') ||
      m.contains('spreadsheet') ||
      m.contains('presentation') ||
      m.contains('ms-excel') ||
      m.contains('powerpoint') ||
      m == 'application/json' ||
      m == 'application/rtf' ||
      m.contains('pages')) {
    return FileKind.document;
  }
  return FileKind.other;
}

extension FileKindX on FileKind {
  IconData get icon => switch (this) {
        FileKind.pdf || FileKind.document => LucideIcons.fileText,
        FileKind.image => LucideIcons.image,
        FileKind.video => LucideIcons.fileVideo,
        FileKind.audio => LucideIcons.fileAudio,
        FileKind.archive => LucideIcons.fileArchive,
        FileKind.other => LucideIcons.file,
      };

  NamespaceColor get paletteColor => switch (this) {
        FileKind.pdf => NamespaceColor.rose,
        FileKind.image => NamespaceColor.sky,
        FileKind.video => NamespaceColor.violet,
        FileKind.audio => NamespaceColor.green,
        FileKind.archive => NamespaceColor.amber,
        FileKind.document => NamespaceColor.indigo,
        FileKind.other => NamespaceColor.slate,
      };

  /// Icon color (theme-adjusted palette color).
  Color color(BufferColors c) => c.namespace(paletteColor);

  /// Upper-case short type for S19 «4,2 МБ · PDF».
  String? label(String? name) {
    final e = _extOf(name ?? '');
    return e.isEmpty || e.length > 5 ? null : e.toUpperCase();
  }
}
