import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows-only file helpers that avoid `cmd.exe` (file names received
/// from other devices may contain `&`, `^`, `%`, which `cmd /c start`
/// would interpret).

typedef _ShellExecuteC = IntPtr Function(IntPtr hwnd, Pointer<Utf16> verb,
    Pointer<Utf16> file, Pointer<Utf16> params, Pointer<Utf16> dir, Int32 show);
typedef _ShellExecuteDart = int Function(int hwnd, Pointer<Utf16> verb,
    Pointer<Utf16> file, Pointer<Utf16> params, Pointer<Utf16> dir, int show);

const _swShowNormal = 1;

_ShellExecuteDart? _shellExecute;

/// Opens [path] with its default handler via `ShellExecuteW(…, "open", …)`
/// (no shell command line is built). True on success.
bool windowsShellOpen(String path) {
  final fn = _shellExecute ??= DynamicLibrary.open('shell32.dll')
      .lookupFunction<_ShellExecuteC, _ShellExecuteDart>('ShellExecuteW');
  final verb = 'open'.toNativeUtf16();
  final file = path.toNativeUtf16();
  try {
    // Returns a value > 32 on success (HINSTANCE compatibility).
    return fn(0, verb, file, nullptr, nullptr, _swShowNormal) > 32;
  } finally {
    malloc.free(verb);
    malloc.free(file);
  }
}

/// Mark of the Web: tags [path] as downloaded from the Internet (zone 3)
/// through the `Zone.Identifier` NTFS alternate data stream, so SmartScreen
/// and Office Protected View treat received files like browser downloads.
/// Best effort: fails silently on FAT32/exFAT and network shares without
/// stream support.
Future<void> writeMarkOfTheWeb(String path) async {
  if (!Platform.isWindows) return;
  try {
    await File('$path:Zone.Identifier')
        .writeAsString('[ZoneTransfer]\r\nZoneId=3\r\n', flush: true);
  } on Object {
    // no ADS support
  }
}
