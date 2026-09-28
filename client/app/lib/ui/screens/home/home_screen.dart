import 'dart:async';

import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_banner.dart';
import '../../widgets/clip_card.dart';
import '../history/history_item_actions.dart';
import 'home_actions.dart';
import 'home_header.dart';
import 'local_clip_card.dart';
import 'waiting_key_view.dart';

/// S05 «Буфер» (a text, b image, c empty, d offline) and S07 (waiting for
/// the key). Compact: app bar with the namespace switcher, ClipCard, action
/// buttons above the bottom navigation. Medium/expanded: header with
/// toggles, ClipCard, actions, «Мой буфер сейчас» (desktop only).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  var _highlight = false;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _flash() {
    _timer?.cancel();
    setState(() => _highlight = true);
    _timer = Timer(Motion.newHighlight, () {
      if (mounted) setState(() => _highlight = false);
    });
  }

  void _openClip(HistoryItem? item) {
    if (item == null) return;
    context.push(Routes.clipOf(item.id));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(syncEventsProvider, (_, next) {
      if (next.valueOrNull case ClipAddedEvent(:final item) when !item.fromSelf) {
        _flash();
      }
    });
    final compact = context.isCompact;
    final l = context.l10n;
    final waiting = ref.watch(waitingForKeyProvider);
    final offline =
        ref.watch(connectionStatusProvider) == ConnectionStatus.offline;
    final item = ref.watch(currentClipProvider);
    final now = ref.watch(clockProvider)();
    final features = ref.watch(featuresProvider);
    final showLocal = !compact &&
        ref.watch(platformServicesProvider.select((p) => p.isDesktop));

    final banner = offline && !waiting
        ? AppBanner(
            tone: BannerTone.warning,
            icon: LucideIcons.wifiOff,
            title: l.bannerOffline,
            text: l.bannerOfflineHint)
        : features.signatureDowngrade
            ? AppBanner(
                tone: BannerTone.danger,
                icon: LucideIcons.shieldAlert,
                title: l.bannerDowngrade,
                text: l.bannerDowngradeHint)
            : null;

    Widget card({required bool expand}) => waiting
        ? WaitingKeyView(compact: compact)
        : Builder(
            builder: (anchor) => ClipCard(
              item: item,
              now: now,
              compact: compact,
              expand: expand,
              fromCache: offline,
              highlight: _highlight,
              maxTextLines: compact ? (offline ? 10 : 14) : 8,
              onTap: item == null ? null : () => _openClip(item),
              showSignature: features.showSignatures,
              // Item menu (pin / unpin…) on v1.2 servers with pinning.
              onMore: item == null || !features.pinning
                  ? null
                  : () => compact
                      ? showHistoryItemSheet(context, ref, item)
                      : showHistoryItemMenu(context, ref, item, anchor),
            ),
          );

    if (compact) {
      return Column(children: [
        const HomeAppBar(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(spacing: 12, children: [
              ?banner,
              Expanded(child: card(expand: true)),
            ]),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: HomeActions(compact: true),
        ),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const HomeHeader(),
      Expanded(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 18,
                children: [
                  ?banner,
                  card(expand: false),
                  const HomeActions(compact: false),
                  if (showLocal && !waiting) const LocalClipCard(),
                ],
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
