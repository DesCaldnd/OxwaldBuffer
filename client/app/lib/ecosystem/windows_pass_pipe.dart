import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:oxwald_auth/oxwald_auth.dart';
import 'package:win32/win32.dart';

class WindowsPassPipe implements WindowsPipeTransport {
  const WindowsPassPipe();

  @override
  Future<bool> isPipeAvailable(String pipeName) => Isolate.run(() {
    final wait = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(Pointer<Utf16>, Uint32),
          int Function(Pointer<Utf16>, int)
        >('WaitNamedPipeW');
    final name = pipeName.toNativeUtf16(allocator: calloc);
    try {
      return wait(name, 10) != 0;
    } finally {
      calloc.free(name);
    }
  });

  @override
  Future<Uint8List?> sendAndReceive(
    String pipeName,
    Uint8List requestFrame,
    Duration timeout,
  ) => Isolate.run(() => _exchange(pipeName, requestFrame, timeout));

  static Future<Uint8List?> _exchange(
    String pipeName,
    Uint8List requestFrame,
    Duration timeout,
  ) async {
    final name = pipeName.toNativeUtf16(allocator: calloc);
    final pipe = CreateFile(
      name,
      GENERIC_READ | GENERIC_WRITE,
      0,
      nullptr,
      OPEN_EXISTING,
      0,
      NULL,
    );
    calloc.free(name);
    if (pipe == INVALID_HANDLE_VALUE) return null;

    final storage = calloc<Uint8>(maxDesktopSsoMessageBytes + 4);
    final transferred = calloc<Uint32>();
    final available = calloc<Uint32>();
    try {
      storage.asTypedList(requestFrame.length).setAll(0, requestFrame);
      if (WriteFile(pipe, storage, requestFrame.length, transferred, nullptr) ==
              0 ||
          transferred.value != requestFrame.length) {
        return null;
      }
      final clock = Stopwatch()..start();
      var received = 0;
      var target = 4;
      while (received < target && clock.elapsed < timeout) {
        if (PeekNamedPipe(pipe, nullptr, 0, nullptr, available, nullptr) == 0) {
          return null;
        }
        if (available.value == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 35));
          continue;
        }
        final count = available.value.clamp(1, target - received);
        if (ReadFile(pipe, storage + received, count, transferred, nullptr) ==
                0 ||
            transferred.value == 0) {
          return null;
        }
        received += transferred.value;
        if (received == 4 && target == 4) {
          final length = ByteData.sublistView(
            storage.asTypedList(4),
          ).getUint32(0);
          if (length == 0 || length > maxDesktopSsoMessageBytes) return null;
          target += length;
        }
      }
      return received == target
          ? Uint8List.fromList(storage.asTypedList(received))
          : null;
    } finally {
      CloseHandle(pipe);
      calloc.free(storage);
      calloc.free(transferred);
      calloc.free(available);
    }
  }
}
