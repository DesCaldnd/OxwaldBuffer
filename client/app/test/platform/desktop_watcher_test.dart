import 'package:buffer_app/platform/desktop_watcher.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Windows detects clipboard changes without a window message', () async {
    const channel = MethodChannel('clipboard_watcher');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'listener-unavailable');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var sequence = 5;
    var changes = 0;
    final watcher = DesktopClipboardWatcher(sequenceNumber: () => sequence);
    final subscription = watcher.changes.listen((_) => changes++);
    addTearDown(watcher.stop);
    addTearDown(subscription.cancel);
    await watcher.start();
    expect(changes, 0);

    sequence++;
    await watcher.changes.first.timeout(const Duration(seconds: 2));
    expect(changes, 1);

    sequence++;
    watcher.onClipboardChanged();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    expect(changes, 2);

    await watcher.stop();
    sequence++;
    await Future<void>.delayed(const Duration(milliseconds: 180));
    expect(changes, 2);
  });
}
