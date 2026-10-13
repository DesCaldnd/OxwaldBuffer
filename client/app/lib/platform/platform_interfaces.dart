import 'dart:async';
import 'dart:typed_data';

import 'package:buffer_core/buffer_core.dart'
    show ClipPayload, FileSource, UploadRecord;

import 'clipboard_formats.dart';

export 'clipboard_formats.dart' show ClipboardHtml, ClipboardWriteData;

/// One read of the system clipboard: the content and whether it is marked
/// concealed/transient by a password manager, taken from the same snapshot
/// (no race between the check and the read).
class ClipboardSnapshot {
  const ClipboardSnapshot(this.payload, {this.concealed = false, this.html});
  final ClipPayload? payload;
  final bool concealed;

  /// HTML in the same snapshot (with its plain-text fallback), when the
  /// clipboard holds rich text and [payload] is not an image. [payload]
  /// stays the plain text: pushing HTML is the caller's decision.
  final ClipboardHtml? html;
}

/// The system clipboard could not be read — as opposed to being empty
/// (a null [ClipboardSnapshot.payload]).
class ClipboardReadException implements Exception {
  const ClipboardReadException(this.message, [this.cause]);
  final String message;
  final Object? cause;

  @override
  String toString() => 'ClipboardReadException: $message'
      '${cause == null ? '' : ' ($cause)'}';
}

/// System clipboard (text + images).
abstract interface class ClipboardService {
  /// Reads the clipboard; with both formats present, [preferImage] decides.
  /// Null when it is empty or unreadable.
  Future<ClipPayload?> read({bool preferImage = true});

  /// Reads the clipboard together with its password-manager marker
  /// (org.nspasteboard.ConcealedType etc.) from one snapshot. With
  /// [skipConcealed] the content of concealed data is not read at all
  /// ([ClipboardSnapshot.payload] is null). Throws
  /// [ClipboardReadException] when the clipboard could not be read.
  Future<ClipboardSnapshot> snapshot(
      {bool preferImage = true, bool skipConcealed = false});

  /// Writes [payload]; HTML clips go in as HTML + plain text
  /// ([ClipboardWriteData]). With [sensitive] (contract v1.2 secret clips)
  /// the entry is marked for clipboard managers / the OS: macOS
  /// `org.nspasteboard.ConcealedType`, Windows
  /// `ExcludeClipboardContentFromMonitorProcessing` +
  /// `CanIncludeInClipboardHistory = 0` + `CanUploadToCloudClipboard = 0`,
  /// Android `ClipDescription.EXTRA_IS_SENSITIVE`, Linux
  /// `x-kde-passwordManagerHint: secret`.
  Future<void> write(ClipPayload payload, {bool sensitive = false});

  /// Empties the system clipboard (secret clip expired / clear delay).
  Future<void> clear();
}

/// A clipboard that can clear the app's own secret clip without reading
/// the clipboard: Android 10+ gives no read access to an app without window
/// focus, so the content comparison of `ClipboardWiper` is impossible in
/// the background.
abstract interface class OwnSecretClipboard {
  /// Clears the clipboard if it still holds the last secret clip this app
  /// wrote (as far as the platform can tell: nothing else was copied
  /// since, as seen by the app). True when cleared.
  Future<bool> clearOwnSecret();
}

/// Network reachability reports (connectivity_plus). `true` when some
/// network interface is up; emits only on changes.
abstract interface class ConnectivityService {
  Stream<bool> get changes;
}

/// Notifies about system clipboard changes (desktop).
abstract interface class ClipboardWatcherService {
  Stream<void> get changes;
  Future<void> start();
  Future<void> stop();
}

enum HotkeyAction { push, pull, showWindow }

/// A keyboard shortcut in a platform-neutral form.
class HotkeyBinding {
  const HotkeyBinding({
    required this.key,
    this.shift = false,
    this.meta = false,
    this.control = false,
    this.alt = false,
  });

  /// Single uppercase letter/digit, e.g. "C".
  final String key;
  final bool shift, meta, control, alt;

  /// `⇧⌘C` on macOS, `Ctrl+Shift+C` elsewhere.
  String label({required bool mac}) {
    if (mac) {
      return '${control ? '⌃' : ''}${alt ? '⌥' : ''}${shift ? '⇧' : ''}${meta ? '⌘' : ''}$key';
    }
    return [
      if (control || meta) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      key,
    ].join('+');
  }

  Map<String, Object> toJson() =>
      {'key': key, 'shift': shift, 'meta': meta, 'control': control, 'alt': alt};

  factory HotkeyBinding.fromJson(Map<String, dynamic> j) => HotkeyBinding(
        key: j['key'] as String,
        shift: j['shift'] as bool? ?? false,
        meta: j['meta'] as bool? ?? false,
        control: j['control'] as bool? ?? false,
        alt: j['alt'] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is HotkeyBinding &&
      other.key == key &&
      other.shift == shift &&
      other.meta == meta &&
      other.control == control &&
      other.alt == alt;

  @override
  int get hashCode => Object.hash(key, shift, meta, control, alt);
}

/// Global hotkeys (desktop).
abstract interface class HotkeyService {
  Future<void> registerAll(
      Map<HotkeyAction, HotkeyBinding> bindings, void Function(HotkeyAction) onPressed);
  Future<void> unregisterAll();
}

/// What the tray menu shows (S14).
class TrayModel {
  const TrayModel({
    required this.namespaceLabel,
    required this.statusText,
    required this.preview,
    required this.namespaces,
    required this.activeNamespaceId,
    required this.autoSend,
    required this.autoReceive,
    required this.paused,
    required this.strings,
    this.error = false,
  });
  final String namespaceLabel;
  final String statusText;
  final String preview;
  final List<(String id, String label)> namespaces;
  final String? activeNamespaceId;
  final bool autoSend, autoReceive, paused, error;
  final TrayStrings strings;
}

class TrayStrings {
  const TrayStrings({
    required this.push,
    required this.pull,
    required this.namespace,
    required this.autoSend,
    required this.autoReceive,
    required this.pause15,
    required this.open,
    required this.quit,
    required this.pushHotkey,
    required this.pullHotkey,
    this.openHotkey = '',
  });
  final String push, pull, namespace, autoSend, autoReceive, pause15, open, quit;
  final String pushHotkey, pullHotkey, openHotkey;
}

sealed class TrayCommand {
  const TrayCommand();
}

class TrayPush extends TrayCommand {
  const TrayPush();
}

class TrayPull extends TrayCommand {
  const TrayPull();
}

class TraySwitchNamespace extends TrayCommand {
  const TraySwitchNamespace(this.id);
  final String id;
}

class TrayToggleAutoSend extends TrayCommand {
  const TrayToggleAutoSend();
}

class TrayToggleAutoReceive extends TrayCommand {
  const TrayToggleAutoReceive();
}

class TrayPause extends TrayCommand {
  const TrayPause();
}

class TrayOpen extends TrayCommand {
  const TrayOpen();
}

class TrayQuit extends TrayCommand {
  const TrayQuit();
}

abstract interface class TrayService {
  Future<void> init();
  Future<void> update(TrayModel model);
  Stream<TrayCommand> get commands;
}

abstract interface class WindowService {
  Future<void> init();
  Future<void> show();
  Future<void> hide();
  Future<bool> isVisible();
  Future<void> setMinimizeToTray(bool enabled);
  Future<void> quit();
}

abstract interface class NotificationService {
  Future<void> init();
  Future<void> show({required String title, required String body});
}

abstract interface class AutostartService {
  Future<void> setEnabled(bool enabled);
}

/// Saves an image clip to disk; returns the path.
abstract interface class FileSaver {
  Future<String?> saveImage(Uint8List bytes, String mime);
}

/// A local file chosen in a picker, dropped on the window (S17) or received
/// from the system share sheet (S18). On Android [path] may be a
/// `content://` URI (SAF / share intents); [size] is -1 when unknown.
class PickedFile {
  const PickedFile({
    required this.path,
    required this.name,
    required this.size,
    this.mime = '',
    this.isDirectory = false,
  });

  final String path;
  final String name;
  final int size;
  final String mime;

  /// Dropped folders are rejected («Папки не поддерживаются»).
  final bool isDirectory;

  @override
  String toString() => 'PickedFile($name, $size${isDirectory ? ', dir' : ''})';
}

/// File system access of the files feed (S16–S19): pickers, default
/// download folder, open / reveal / share. Implemented with file_selector
/// (desktop), file_picker (mobile), path_provider, open_filex, share_plus.
abstract interface class FileSystemService {
  /// System multi-file picker; empty when cancelled.
  Future<List<PickedFile>> pickFiles();

  /// Stats [path] (drag & drop, share intents); null if it does not exist.
  Future<PickedFile?> stat(String path, {String? name, String? mime});

  /// Upload source for [file] (streamed from disk or a `content://` URI;
  /// never loaded into memory).
  Future<FileSource> openSource(PickedFile file);

  /// The upload of [file] finished or was cancelled: deletes it if it is a
  /// temporary copy made by a picker / share plugin (iOS document picker),
  /// drops the persisted read grant of a picked content URI (Android).
  Future<void> releaseSource(PickedFile file);

  /// Re-opens the source of an upload interrupted before an app restart
  /// (contract v1.2 resumable uploads; `BufferClient.resolveUploadSource`):
  /// filesystem paths and still-readable content URIs whose size is
  /// unchanged. Null = the upload cannot resume (the core drops it).
  Future<FileSource?> resolveUploadSource(UploadRecord record);

  /// Native "Save as…" dialog with a path result (desktop only).
  bool get canChooseSaveLocation;
  Future<String?> chooseSaveLocation(String suggestedName);

  /// Native folder picker returning a usable path (desktop only).
  bool get canChooseDirectory;
  Future<String?> chooseDirectory({String? initial});

  /// `~/Downloads/Buffer` (desktop), `Download/Buffer` (Android), app
  /// Documents (iOS).
  Future<String?> defaultDownloadDirectory();

  /// Creates [directory] if missing.
  Future<void> ensureDirectory(String directory);

  /// Scratch folder for mobile «Скачать в…» (download, then export).
  Future<String?> temporaryDirectory();

  /// Mobile «Скачать в…»: hands the downloaded file at [path] to the system
  /// save dialog (SAF on Android: streamed copy; document picker on iOS:
  /// moved). True if saved; the caller deletes [path] afterwards.
  Future<bool> exportFile(String path, String name);

  /// Whether a file is at [path] (a cheap stat; `content://` URIs count as
  /// existing).
  bool exists(String path);
  Future<void> delete(String path);

  /// A received file was fully written to [path]: tags it as coming from
  /// the Internet (Mark of the Web on Windows; no-op elsewhere).
  Future<void> markDownloaded(String path);

  /// Opens [path] with the default app.
  Future<bool> open(String path);

  /// «Показать в папке» (desktop).
  bool get canReveal;
  Future<bool> reveal(String path);

  /// «Поделиться…» (mobile share sheet).
  Future<bool> share(String path);
}

/// Something another app shared with Buffer (S18).
class SharedPayload {
  const SharedPayload.file(String this.path, {this.mime = ''}) : text = null;
  const SharedPayload.text(String this.text)
      : path = null,
        mime = 'text/plain';

  final String? path;
  final String? text;
  final String mime;
  bool get isText => text != null;
}

/// «Поделиться → Buffer» on Android/iOS (receive_sharing_intent).
abstract interface class ShareIntentService {
  /// Items that launched the app (cold start).
  Future<List<SharedPayload>> initial();

  /// Items shared while the app is running.
  Stream<List<SharedPayload>> get stream;

  /// Forget the handled intent.
  Future<void> reset();
}
