import 'dart:async';
import 'dart:io';

import 'package:buffer_core/buffer_core.dart' show ConnectionStatus;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/providers.dart';
import '../ui/app_router.dart';
import '../ui/routes.dart';
import 'buffer_account.dart';

final bufferFcmAvailableProvider = StateProvider<bool>((_) => false);

/// Keeps the Android installation's token and two independent delivery flags
/// synchronized with Buffer. FCM payloads contain only a kind and a notice ID.
class BufferPushRegistration extends ConsumerStatefulWidget {
  const BufferPushRegistration({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<BufferPushRegistration> createState() => _PushState();
}

class _PushState extends ConsumerState<BufferPushRegistration> {
  late final AppLifecycleListener _lifecycle;
  FirebaseMessaging? _fcm;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _openSubscription;
  Future<void> _pending = Future<void>.value();
  Future<void> _vaultPending = Future<void>.value();
  (String, String, bool, bool)? _current;
  bool _requestedPermission = false;
  bool _signingOut = false;
  String? _openWhenSignedIn;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _schedule);
    final service = ref.read(bufferAccountProvider);
    if (service == null) return;
    ref.listenManual(
      bufferAccountProvider.select((a) => a?.principal?.deviceId),
      (_, next) {
        if (next != null) {
          _signingOut = false;
          final route = _openWhenSignedIn;
          _openWhenSignedIn = null;
          if (route != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) ref.read(routerProvider).go(route);
            });
          }
        }
        unawaited(_restoreVault(service));
        _schedule();
      },
    );
    ref.listenManual(
      settingsProvider.select((s) => (s.notifyFiles, s.notifyClips)),
      (_, value) {
        _schedule();
        _vaultPending = _vaultPending
            .then((_) => service.vault.save(files: value.$1, clips: value.$2))
            .then((_) {}, onError: (Object _) {});
      },
    );
    if (!Platform.isAndroid) return;
    service.beforeSignOut = _unregister;
    ref.listenManual(clientStateProvider.select((s) => s.connection), (
      _,
      next,
    ) {
      if (next == ConnectionStatus.online) _schedule();
    });
    unawaited(_init());
  }

  Future<void> _restoreVault(BufferAccount account) async {
    final userId = account.principal?.userId;
    if (userId == null) return;
    try {
      final settings = await account.vault.restore(userId);
      if (!mounted || settings == null || account.principal?.userId != userId) {
        return;
      }
      await ref
          .read(settingsProvider.notifier)
          .update(
            (current) => current.copyWith(
              notifyFiles: settings.files,
              notifyClips: settings.clips,
            ),
          );
    } on Exception {
      // Preferences remain usable while Vault is offline.
    }
  }

  Future<void> _init() async {
    try {
      await Firebase.initializeApp();
      if (!mounted) return;
      final messaging = _fcm = FirebaseMessaging.instance;
      ref.read(bufferFcmAvailableProvider.notifier).state = true;
      _tokenSubscription = messaging.onTokenRefresh.listen((_) => _schedule());
      _openSubscription = FirebaseMessaging.onMessageOpenedApp.listen(_open);
      final initial = await messaging.getInitialMessage();
      if (initial != null) _open(initial);
      _schedule();
    } on Exception {
      // Developer builds may not include a Firebase app configuration.
    }
  }

  void _open(RemoteMessage notice) {
    if (!mounted) return;
    final kind = notice.data['kind'];
    if (kind == 'file' || kind == 'clip') {
      final route = kind == 'file' ? Routes.files : Routes.home;
      if (ref.read(bufferAccountProvider)?.principal == null) {
        _openWhenSignedIn = route;
      } else {
        ref.read(routerProvider).go(route);
      }
    }
  }

  void _schedule() {
    _pending = _pending
        .then((_) => _sync())
        .then((_) {}, onError: (Object _) {});
  }

  Future<void> _sync() async {
    final messaging = _fcm;
    if (!mounted || messaging == null || _signingOut) return;
    final device = ref.read(bufferAccountProvider)?.principal?.deviceId;
    if (device == null) return;
    final settings = ref.read(settingsProvider);
    final files = settings.notifyFiles;
    final clips = settings.notifyClips;
    var permissions = await messaging.getNotificationSettings();
    if (!_requestedPermission &&
        (files || clips) &&
        permissions.authorizationStatus != AuthorizationStatus.authorized) {
      _requestedPermission = true;
      permissions = await messaging.requestPermission();
    }
    final allowed =
        permissions.authorizationStatus == AuthorizationStatus.authorized ||
        permissions.authorizationStatus == AuthorizationStatus.provisional;
    final token = allowed && (files || clips)
        ? await messaging.getToken() ?? ''
        : '';
    final desired = (device, token, files, clips);
    if (!mounted || _signingOut || _current == desired) return;
    await ref
        .read(bufferClientProvider)
        .setPushRegistration(token, files: files, clips: clips);
    _current = desired;
  }

  Future<void> _unregister() async {
    _signingOut = true;
    await _pending;
    if (!mounted || _fcm == null) return;
    try {
      await ref
          .read(bufferClientProvider)
          .setPushRegistration('', files: false, clips: false);
    } finally {
      _current = null;
      await _fcm?.deleteToken();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_tokenSubscription?.cancel());
    unawaited(_openSubscription?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
