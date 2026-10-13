import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// Non-visual widget (installed by `BufferApp`) that forwards app lifecycle
/// and connectivity changes to the core, so the event stream is not left on
/// a socket the OS killed while the app was in the background:
///
/// * mobile `paused` → [BufferClient.onAppPaused] (stream closed gracefully,
///   pushes queued); desktop keeps syncing in the background (tray,
///   auto-receive), so pause is not forwarded there;
/// * `resumed` → [BufferClient.onAppResumed] (immediate reconnect on a fresh
///   connection unless the stream is demonstrably alive);
/// * connectivity → [BufferClient.onNetworkChanged];
/// * `hidden` → [BufferClient.flushCache] (pending offline-cache writes).
class ConnectionLifecycle extends ConsumerStatefulWidget {
  const ConnectionLifecycle({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ConnectionLifecycle> createState() =>
      _ConnectionLifecycleState();
}

class _ConnectionLifecycleState extends ConsumerState<ConnectionLifecycle> {
  late final AppLifecycleListener _listener;
  StreamSubscription<bool>? _net;

  @override
  void initState() {
    super.initState();
    final platform = ref.read(platformServicesProvider);
    final client = ref.read(bufferClientProvider);
    _listener = AppLifecycleListener(
      onPause: platform.isDesktop ? null : client.onAppPaused,
      onResume: client.onAppResumed,
      // The offline cache is written in batches: persist before the app
      // may be killed (mobile) or quit from the tray (desktop).
      onHide: () => unawaited(client.flushCache()),
    );
    _net = platform.connectivity.changes.listen(client.onNetworkChanged);
  }

  @override
  void dispose() {
    _listener.dispose();
    unawaited(_net?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
