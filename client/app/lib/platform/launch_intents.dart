import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/services.dart';

/// Things that open the app from outside (README §7.3, Android extras):
///
/// * [LinkLaunch] — a connect link `buffer://host:port/<name>#fp=<sha256>`
///   opened as a deep link (Android intent-filter, macOS URL scheme);
/// * [QuickActionLaunch] — the Android Quick Settings tile «Buffer: send
///   clipboard» or a home-screen widget button. Android 10+ lets only the
///   focused app read the clipboard, so these start MainActivity, which
///   delivers the action once its window has focus.
sealed class LaunchIntent {
  const LaunchIntent();
}

class LinkLaunch extends LaunchIntent {
  const LinkLaunch(this.url);
  final String url;

  @override
  bool operator ==(Object other) => other is LinkLaunch && other.url == url;
  @override
  int get hashCode => url.hashCode;
  @override
  String toString() => 'LinkLaunch($url)';
}

enum QuickAction {
  /// «Отправить буфер»: push the system clipboard.
  sendClipboard,

  /// «Скопировать последний»: pull the latest clip into the clipboard.
  copyLatest,
}

class QuickActionLaunch extends LaunchIntent {
  const QuickActionLaunch(this.action);
  final QuickAction action;

  @override
  bool operator ==(Object other) =>
      other is QuickActionLaunch && other.action == action;
  @override
  int get hashCode => action.hashCode;
  @override
  String toString() => 'QuickActionLaunch(${action.name})';
}

/// Source of [LaunchIntent]s.
abstract interface class LaunchIntentService {
  /// Launch intents, including the one that started the app (delivered
  /// once the first listener subscribes). Single subscription.
  Stream<LaunchIntent> get intents;

  /// Reports the result of a [QuickActionLaunch]: the platform shows
  /// [message] (Android: a toast) and, if [background] is true and the
  /// app was not visible before the action, moves the app to the back.
  Future<void> finishQuickAction(
      {required String message, required bool ok, required bool background});

  /// A quick action is waiting for delivery or running (Android: queued in
  /// MainActivity until the window has focus). The app lock defers its
  /// automatic prompt meanwhile: the prompt would take focus (the clipboard
  /// becomes unreadable) and be cancelled when the app goes back.
  Future<bool> quickActionBusy();
}

/// No launch intents (desktop without URL scheme support, tests).
class NoopLaunchIntents implements LaunchIntentService {
  const NoopLaunchIntents();
  @override
  Stream<LaunchIntent> get intents => const Stream.empty();
  @override
  Future<void> finishQuickAction(
          {required String message,
          required bool ok,
          required bool background}) async {}
  @override
  Future<bool> quickActionBusy() async => false;
}

/// Channel `app.buffer/launch` (Android MainActivity.kt, macOS
/// AppDelegate.swift).
///
/// * Dart → platform `ready`: Dart listens; the platform then sends every
///   pending intent (the cold-start one too).
/// * platform → Dart `intent` `{type: "link", url}` or
///   `{type: "action", action: "send_clipboard" | "copy_latest"}`.
/// * Dart → platform `finishAction` `{message, ok, background}`.
/// * Dart → platform `actionBusy` → bool (Android; false elsewhere).
class ChannelLaunchIntents implements LaunchIntentService {
  ChannelLaunchIntents(
      [this._channel = const MethodChannel('app.buffer/launch')]);

  final MethodChannel _channel;
  StreamController<LaunchIntent>? _ctl;

  /// Maps a platform `intent` payload; null for unknown ones.
  static LaunchIntent? decode(Object? args) {
    if (args is! Map) return null;
    switch (args['type']) {
      case 'link':
        final url = args['url'];
        return url is String && url.isNotEmpty ? LinkLaunch(url) : null;
      case 'action':
        return switch (args['action']) {
          'send_clipboard' => const QuickActionLaunch(QuickAction.sendClipboard),
          'copy_latest' => const QuickActionLaunch(QuickAction.copyLatest),
          _ => null,
        };
    }
    return null;
  }

  @override
  Stream<LaunchIntent> get intents {
    final existing = _ctl;
    if (existing != null) return existing.stream;
    late final StreamController<LaunchIntent> c;
    c = StreamController<LaunchIntent>(
      onListen: () {
        _channel.setMethodCallHandler((call) async {
          if (call.method != 'intent') return null;
          final i = decode(call.arguments);
          if (i != null && !c.isClosed) c.add(i);
          return null;
        });
        _channel.invokeMethod<void>('ready').catchError((Object _) {});
      },
      onCancel: () {
        _channel.setMethodCallHandler(null);
        _ctl = null;
      },
    );
    _ctl = c;
    return c.stream;
  }

  @override
  Future<void> finishQuickAction(
      {required String message,
      required bool ok,
      required bool background}) async {
    try {
      await _channel.invokeMethod<void>('finishAction',
          {'message': message, 'ok': ok, 'background': background});
    } on Object {
      // Platform without quick actions: nothing to finish.
    }
  }

  @override
  Future<bool> quickActionBusy() async {
    try {
      return await _channel.invokeMethod<bool>('actionBusy') ?? false;
    } on Object {
      return false; // macOS: no quick actions
    }
  }
}

/// What opening a connect link should do.
sealed class LinkTarget {
  const LinkTarget();
}

/// The namespace (same server address and name) is already on this
/// device: make it active.
class SwitchToNamespace extends LinkTarget {
  const SwitchToNamespace(this.namespace);
  final NamespaceConfig namespace;
}

/// Open the add-namespace flow prefilled with [link].
class AddFromLink extends LinkTarget {
  const AddFromLink(this.link);
  final ConnectLink link;
}

/// Not a valid connect link: open the add-namespace flow with the raw
/// text so the user sees the validation error.
class InvalidLink extends LinkTarget {
  const InvalidLink(this.raw);
  final String raw;
}

/// Decides what [url] opens, given the namespaces on this device.
LinkTarget resolveLink(String url, Iterable<NamespaceConfig> namespaces) {
  final link = ConnectLink.tryParse(url);
  if (link == null) return InvalidLink(url.trim());
  for (final n in namespaces) {
    if (n.address == link.address && n.name == link.namespace) {
      return SwitchToNamespace(n);
    }
  }
  return AddFromLink(link);
}
