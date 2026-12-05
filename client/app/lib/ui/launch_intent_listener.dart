import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ecosystem/buffer_account.dart';
import '../ecosystem/native_pass_login.dart';
import '../platform/launch_intents.dart';
import '../state/providers.dart';
import 'app_router.dart';
import 'routes.dart';
import 'util/action_text.dart';
import 'util/format.dart';

/// Launch intents (deep links, Android tile / widget). Overridden in
/// `main.dart` with [ChannelLaunchIntents] on Android and macOS.
final launchIntentsProvider =
    Provider<LaunchIntentService>((ref) => const NoopLaunchIntents());

/// How long a quick action waits for the first connection attempt (cold
/// start / resume) before running anyway (a push is then queued).
final quickActionConnectTimeoutProvider =
    Provider<Duration>((ref) => const Duration(seconds: 8));

/// Non-visual widget (installed by `BufferApp.builder`) that handles
/// [LaunchIntent]s one at a time:
///
/// * connect link → switch to the namespace if it is already on this
///   device (same address and name), else open the add-namespace flow
///   prefilled via [pendingConnectLinkProvider];
/// * quick action → the existing «Вставить» / «Скопировать» actions
///   ([ClipActionsNotifier]); the localized result goes back to the
///   platform ([LaunchIntentService.finishQuickAction]), which shows it and
///   returns to the previous app. Without an active namespace, or when the
///   user must act (session ended, missing key), the app stays open.
///
/// With the app lock engaged (S12) «copy latest» first asks for the
/// biometric unlock (it would put a clip — maybe a secret — into the
/// clipboard), and a link switching the namespace waits for the unlock.
/// While an action runs the lock gate shows no prompt of its own
/// ([quickActionRunningProvider]).
class LaunchIntentListener extends ConsumerStatefulWidget {
  const LaunchIntentListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LaunchIntentListener> createState() =>
      _LaunchIntentListenerState();
}

class _LaunchIntentListenerState extends ConsumerState<LaunchIntentListener> {
  StreamSubscription<LaunchIntent>? _sub;
  Future<void> _queue = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _sub = ref.read(launchIntentsProvider).intents.listen((i) {
      if (i is QuickActionLaunch) _actionsPending++;
      _running();
      _queue = _queue.then((_) => _handle(i)).catchError((Object e) {
        debugPrint('launch intent $i failed: $e');
      }).whenComplete(() {
        if (i is QuickActionLaunch) _actionsPending--;
        _running();
      });
    }, onError: (Object _) {});
  }

  /// Quick actions received and not yet finished.
  var _actionsPending = 0;

  void _running() {
    if (!mounted) return;
    ref.read(quickActionRunningProvider.notifier).state = _actionsPending > 0;
  }

  @override
  void dispose() {
    for (final c in _cancelWaits) {
      c();
    }
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _handle(LaunchIntent i) async {
    if (!mounted) return;
    switch (i) {
      case LinkLaunch(:final url):
        await _openLink(url);
      case QuickActionLaunch(:final action):
        await _runAction(action);
    }
  }

  Future<void> _openLink(String url) async {
    final login = ref.read(bufferAccountProvider)?.platform;
    final uri = Uri.tryParse(url);
    if (login is NativePassLogin && uri != null && login.handleCallback(uri)) {
      return;
    }
    final platform = ref.read(platformServicesProvider);
    // Desktop: the window may be hidden in the tray.
    if (platform.isDesktop) unawaited(platform.window.show().catchError((_) {}));
    final client = ref.read(bufferClientProvider);
    switch (resolveLink(url, client.state.namespaces.namespaces)) {
      case SwitchToNamespace(:final namespace):
        // Locked: switch once unlocked (a web page must not change the
        // active namespace behind the lock). Not awaited: later intents
        // do not wait for the unlock.
        if (ref.read(appLockProvider).locked) {
          unawaited(_unlocked().then((ok) async {
            if (ok && mounted) await _switchTo(namespace);
          }));
          return;
        }
        await _switchTo(namespace);
      case AddFromLink(:final link):
        _openAdd(link.toString());
      case InvalidLink(:final raw):
        _openAdd(raw);
    }
  }

  Future<void> _switchTo(NamespaceConfig namespace) async {
    final client = ref.read(bufferClientProvider);
    final router = ref.read(routerProvider);
    if (client.state.active?.id != namespace.id) {
      await ref.read(namespaceActionsProvider).switchTo(namespace.id);
    }
    if (mounted) router.go(Routes.home);
  }

  void _openAdd(String raw) {
    if (ref.read(bufferAccountProvider) != null) return;
    final router = ref.read(routerProvider);
    ref.read(pendingConnectLinkProvider.notifier).state = raw;
    if (router.state.matchedLocation != Routes.add) {
      unawaited(router.push(Routes.add));
    }
  }

  Future<void> _runAction(QuickAction action) async {
    final l = context.l10n;
    final launch = ref.read(launchIntentsProvider);
    final client = ref.read(bufferClientProvider);
    if (client.state.active == null) {
      await launch.finishQuickAction(
          message: l.quickActionNoNamespace, ok: false, background: false);
      return;
    }
    if (action == QuickAction.copyLatest &&
        ref.read(appLockProvider).locked) {
      // Never copy a clip (maybe a secret) out of a locked app.
      final ok = await ref.read(appLockProvider.notifier).unlock(l.lockReason);
      if (!mounted) return;
      if (!ok) {
        await launch.finishQuickAction(
            message: l.quickActionLocked, ok: false, background: false);
        return;
      }
    }
    await _awaitConnection(client);
    if (!mounted) return;
    final actions = ref.read(clipActionsProvider.notifier);
    final r = switch (action) {
      QuickAction.sendClipboard => await actions.push(),
      QuickAction.copyLatest => await actions.pull(),
    };
    if (!mounted) return;
    final stay = !r.ok &&
        (r.message == ActionMessage.sessionEnded ||
            r.message == ActionMessage.missingKey);
    await launch.finishQuickAction(
        message: actionText(l, r), ok: r.ok, background: !stay);
  }

  /// Completes with true once the app lock is not engaged (at once when
  /// it is off); false if the widget goes away first.
  Future<bool> _unlocked() async {
    if (!ref.read(appLockProvider).locked) return true;
    final done = Completer<bool>();
    final sub = ref.listenManual(appLockProvider.select((s) => s.locked),
        (_, locked) {
      if (!locked && !done.isCompleted) done.complete(true);
    });
    _cancelWaits.add(() {
      if (!done.isCompleted) done.complete(false);
    });
    try {
      return await done.future;
    } finally {
      sub.close();
    }
  }

  final _cancelWaits = <void Function()>[];

  /// Waits while the first (re)connection attempt runs, so a push is sent
  /// rather than queued before the app goes back to the background.
  Future<void> _awaitConnection(BufferClient client) async {
    bool pending(ClientState s) =>
        s.connection == ConnectionStatus.connecting ||
        s.connection == ConnectionStatus.reconnecting;
    if (!pending(client.state)) return;
    try {
      await client.states
          .firstWhere((s) => !pending(s))
          .timeout(ref.read(quickActionConnectTimeoutProvider));
    } on Object {
      // Timed out / stream closed: run the action anyway.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
