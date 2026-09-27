import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import 'share_sheet.dart';

/// Receives «Поделиться → Buffer» intents (S18) — at cold start and while
/// running — and opens [ShareSheet] over the current screen via
/// [navigatorKey]. Installed by `BufferApp.builder`.
class ShareIntentListener extends ConsumerStatefulWidget {
  const ShareIntentListener({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<ShareIntentListener> createState() =>
      _ShareIntentListenerState();
}

class _ShareIntentListenerState extends ConsumerState<ShareIntentListener> {
  StreamSubscription<List<SharedPayload>>? _sub;

  @override
  void initState() {
    super.initState();
    final intents = ref.read(platformServicesProvider).shareIntents;
    _sub = intents.stream.listen(_handle, onError: (_) {});
    intents.initial().then(_handle, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _handle(List<SharedPayload> items) async {
    if (items.isEmpty || !mounted) return;
    final p = ref.read(platformServicesProvider);
    final files = <PickedFile>[];
    final texts = <String>[];
    for (final i in items) {
      if (i.isText) {
        texts.add(i.text!);
      } else {
        final f = await p.fileSystem.stat(i.path!, mime: i.mime);
        if (f != null) files.add(f);
      }
    }
    await p.shareIntents.reset();
    if (files.isEmpty && texts.isEmpty) return;
    // The navigator may not exist yet at cold start.
    for (var n = 0; n < 50; n++) {
      final ctx = widget.navigatorKey.currentContext;
      if (ctx != null && ctx.mounted) {
        await ShareSheet.show(
          ctx,
          files: files,
          text: files.isEmpty ? texts.join('\n') : null,
        );
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
