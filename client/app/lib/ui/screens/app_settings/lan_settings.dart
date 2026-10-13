import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../util/format.dart';
import 'settings_rows.dart';

/// «Доставка по локальной сети» (default on): clips also go directly to
/// nearby devices on the same Wi-Fi / LAN. Shown only where supported
/// ([localDeliverySupportedProvider]).
class LocalDeliveryRow extends ConsumerWidget {
  const LocalDeliveryRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SwitchRow(
      icon: LucideIcons.wifi,
      title: l.setLocalDelivery,
      subtitle: l.setLocalDeliveryHint,
      value: ref.watch(settingsProvider.select((s) => s.localNetworkDelivery)),
      onChanged: ref.read(settingsProvider.notifier).setLocalNetworkDelivery,
    );
  }
}
