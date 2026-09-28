import 'package:buffer_core/buffer_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core_providers.dart';

/// Mirrors [BufferClient.states] as a synchronous value.
class ClientStateNotifier extends Notifier<ClientState> {
  @override
  ClientState build() {
    final client = ref.watch(bufferClientProvider);
    final sub = client.states.listen((s) => state = s);
    ref.onDispose(sub.cancel);
    return client.state;
  }
}

final clientStateProvider =
    NotifierProvider<ClientStateNotifier, ClientState>(ClientStateNotifier.new);

/// All namespaces (sidebar / switcher).
final namespacesProvider = Provider<List<NamespaceConfig>>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.namespaces.namespaces)));

final activeNamespaceProvider = Provider<NamespaceConfig?>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.active)));

/// Ids of namespaces needing a password login ("Требуется вход").
final needsLoginProvider = Provider<Set<String>>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.needsLogin)));

final sessionStateProvider = Provider<SessionState>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.session)));

final connectionStatusProvider = Provider<ConnectionStatus>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.connection)));

final keyStateProvider = Provider<KeyState>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.keys)));

/// Newest clip (ClipCard "Общий буфер"), null when empty.
final currentClipProvider = Provider<HistoryItem?>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.current)));

/// History, newest first.
final historyProvider = Provider<List<HistoryItem>>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.history)));

final epochProvider = Provider<EpochInfo?>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.epoch)));

/// Devices ordered for S10: this device, then online, then offline.
final devicesProvider = Provider<List<DeviceView>>((ref) {
  final list = [...ref.watch(clientStateProvider.select((s) => s.devices))];
  int rank(DeviceView d) => d.isSelf ? 0 : (d.info.online ? 1 : 2);
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : a.info.displayName.compareTo(b.info.displayName);
  });
  return list;
});

/// True while the active device waits for K_ns (S07).
final waitingForKeyProvider = Provider<bool>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.waitingForKey)));

final hasNamespacesProvider = Provider<bool>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.hasNamespaces)));

/// Stream of sync events (toasts, auto-receive).
final syncEventsProvider = StreamProvider<SyncEvent>(
    (ref) => ref.watch(bufferClientProvider).events);

/// Contract v1.2 capabilities of the active session (pinning, rich
/// content, signing, upload resume…); all off on pre-v1.2 servers.
final featuresProvider = Provider<SessionFeatures>(
    (ref) => ref.watch(clientStateProvider.select((s) => s.features)));
