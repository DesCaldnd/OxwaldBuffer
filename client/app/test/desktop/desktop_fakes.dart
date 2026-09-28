import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_app/platform/platform_services.dart';
import 'package:buffer_core/buffer_core.dart';

import '../support/fakes.dart';

/// [FakeBufferClient] that records pushed payloads (remembered content:
/// [FakeBufferClient.remembered]).
class RecordingClient extends FakeBufferClient {
  RecordingClient([super.initial]);

  final pushed = <(ClipPayload, bool)>[];

  @override
  Future<PushResult> push(ClipPayload p, {bool auto = false}) {
    pushed.add((p, auto));
    return super.push(p, auto: auto);
  }

  @override
  Future<PushOutcome> pushClip(ClipPayload p,
      {bool auto = false, Duration? sensitiveTtl}) {
    pushed.add((p, auto));
    return super.pushClip(p, auto: auto, sensitiveTtl: sensitiveTtl);
  }
}

/// Clipboard with separate text / image content (format preference).
class FakeClipboard implements ClipboardService {
  String? text;
  Uint8List? image;
  bool concealed = false;

  /// Rich text next to [text] in snapshots.
  ClipboardHtml? html;
  final reads = <bool>[];
  final writes = <ClipPayload>[];

  /// `sensitive` flag of each write, in order.
  final sensitiveWrites = <bool>[];
  var clears = 0;

  @override
  Future<void> clear() async {
    clears++;
    text = null;
    image = null;
  }

  @override
  Future<ClipPayload?> read({bool preferImage = true}) async {
    reads.add(preferImage);
    final t = text == null ? null : ClipPayload.text(text!);
    final i = image == null ? null : ClipPayload.image(image!);
    return preferImage ? (i ?? t) : (t ?? i);
  }

  @override
  Future<void> write(ClipPayload payload, {bool sensitive = false}) async {
    writes.add(payload);
    sensitiveWrites.add(sensitive);
    if (payload.isText) {
      text = payload.text;
      image = null;
    } else {
      image = payload.bytes;
      text = null;
    }
  }

  @override
  Future<ClipboardSnapshot> snapshot(
      {bool preferImage = true, bool skipConcealed = false}) async {
    if (concealed && skipConcealed) {
      return const ClipboardSnapshot(null, concealed: true);
    }
    final p = await read(preferImage: preferImage);
    return ClipboardSnapshot(p,
        concealed: concealed, html: p == null || p.isImage ? null : html);
  }
}

class FakeWatcher implements ClipboardWatcherService {
  final ctl = StreamController<void>.broadcast();
  var started = false;
  @override
  Stream<void> get changes => ctl.stream;
  @override
  Future<void> start() async => started = true;
  @override
  Future<void> stop() async => started = false;
}

class RecordingHotkeys implements HotkeyService {
  final registrations = <Map<HotkeyAction, HotkeyBinding>>[];
  void Function(HotkeyAction)? handler;
  var unregistered = 0;

  @override
  Future<void> registerAll(Map<HotkeyAction, HotkeyBinding> bindings,
      void Function(HotkeyAction) onPressed) async {
    registrations.add(bindings);
    handler = onPressed;
  }

  @override
  Future<void> unregisterAll() async => unregistered++;
}

class RecordingTray implements TrayService {
  final models = <TrayModel>[];
  final ctl = StreamController<TrayCommand>.broadcast();
  @override
  Future<void> init() async {}
  @override
  Future<void> update(TrayModel model) async => models.add(model);
  @override
  Stream<TrayCommand> get commands => ctl.stream;
}

class FakeWindow implements WindowService {
  bool visible = true;
  bool? toTray;
  var shown = 0;
  var quitCalled = false;
  @override
  Future<void> init() async {}
  @override
  Future<void> show() async {
    shown++;
    visible = true;
  }

  @override
  Future<void> hide() async => visible = false;
  @override
  Future<bool> isVisible() async => visible;
  @override
  Future<void> setMinimizeToTray(bool enabled) async => toTray = enabled;
  @override
  Future<void> quit() async => quitCalled = true;
}

class RecordingNotifications implements NotificationService {
  final shown = <(String, String)>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async =>
      shown.add((title, body));
}

class RecordingAutostart implements AutostartService {
  final calls = <bool>[];
  @override
  Future<void> setEnabled(bool enabled) async => calls.add(enabled);
}

/// All desktop fakes bundled.
class DesktopFakes {
  DesktopFakes({this.desktop = true, this.mac = true});
  final bool desktop, mac;
  final clipboard = FakeClipboard();
  final watcher = FakeWatcher();
  final hotkeys = RecordingHotkeys();
  final tray = RecordingTray();
  final window = FakeWindow();
  final notifications = RecordingNotifications();
  final autostart = RecordingAutostart();

  late final services = PlatformServices(
    clipboard: clipboard,
    watcher: watcher,
    hotkeys: hotkeys,
    tray: tray,
    window: window,
    notifications: notifications,
    autostart: autostart,
    files: NoopFileSaver(),
    isDesktop: desktop,
    isMac: mac,
  );
}

/// Lets pending microtasks/futures run.
Future<void> pump([int times = 5]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
